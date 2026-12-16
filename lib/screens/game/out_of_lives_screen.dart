import 'dart:async';

import 'package:flutter/material.dart';

import '../../app.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/backgrounds.dart';
import '../../core/widgets/game_button.dart';
import '../../core/widgets/game_dialog.dart';
import '../../core/widgets/resource_chips.dart';
import '../../audio/audio_service.dart';
import '../../economy/economy_service.dart';
import '../../data/economy_config.dart';
import '../../data/player_progress.dart';
import '../../services/rewarded_ad_service.dart';

/// Shown when the player has no lives (or taps "+" on the lives chip).
class OutOfLivesScreen extends StatefulWidget {
  const OutOfLivesScreen({super.key});

  @override
  State<OutOfLivesScreen> createState() => _OutOfLivesScreenState();
}

class _OutOfLivesScreenState extends State<OutOfLivesScreen> {
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      AppScope.read(context).tick();
      setState(() {});
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _buy(ShopItem item, String done) async {
    final outcome = await AppScope.economyOf(context).buy(item);
    if (!mounted || outcome == EconomyOutcome.busy) return;
    _show(outcome == EconomyOutcome.success, done, economyMessage(outcome));
  }

  /// The ad service has already applied the local grant (or refreshed the
  /// future server wallet) before this callback is invoked.
  void _adLife() {
    final p = AppScope.read(context);
    _show(p.lives > 0, '+1 can!', 'Reklam tamamlanmadı; ödül verilmedi');
  }

  void _show(bool ok, String done, String failure) {
    final audio = AppScope.audioOf(context);
    if (ok) {
      audio.play(Sfx.life);
      showToast(context, done);
      Navigator.of(context).pop();
    } else {
      audio.play(Sfx.invalid);
      showToast(context, failure);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = AppScope.of(context);
    final next = p.timeToNextLife;
    final empty = p.lives == 0;
    return Scaffold(
      body: GradientBackground(
        child: SafeArea(
          child: LayoutBuilder(
            builder: (context, c) => SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 24),
              child: ConstrainedBox(
                constraints: BoxConstraints(minHeight: c.maxHeight),
                child: IntrinsicHeight(
                  child: Column(
                    children: [
                      Align(
                        alignment: Alignment.centerLeft,
                        child: Padding(
                          padding: const EdgeInsets.only(top: 8),
                          child: RoundIconButton(
                            icon: Icons.close_rounded,
                            size: AppSizes.headerButton,
                            palette: ButtonPalette.navy,
                            tooltip: 'Kapat',
                            onPressed: () => Navigator.of(context).pop(),
                          ),
                        ),
                      ),
                      const Spacer(),
                      HeartIcon(size: 140, broken: empty),
                      const SizedBox(height: 8),
                      Text(
                        empty ? 'CANIN BİTTİ!' : 'CANLAR',
                        style: AppText.title,
                      ),
                      const SizedBox(height: 8),
                      Text(
                        empty
                            ? 'Biraz dinlen, canların zamanla yenilenir.'
                            : '${p.lives}/${PlayerProgress.maxLives} can',
                        textAlign: TextAlign.center,
                        style: AppText.body,
                      ),
                      const SizedBox(height: 22),
                      GlassPanel(
                        child: Column(
                          children: [
                            const Text('SONRAKİ CAN', style: AppText.label),
                            const SizedBox(height: 6),
                            Text(
                              next == null ? 'DOLU' : formatDuration(next),
                              style: AppText.title.copyWith(
                                color: AppColors.turquoise,
                              ),
                            ),
                            Text(
                              'Her ${PlayerProgress.lifeRegen.inMinutes} dakikada 1 can',
                              style: AppText.body.copyWith(fontSize: 13),
                            ),
                          ],
                        ),
                      ),
                      const Spacer(),
                      const SizedBox(height: 20),
                      Text(
                        'Beklersen canların ücretsiz yenilenir.',
                        style: AppText.body.copyWith(fontSize: 13),
                      ),
                      const SizedBox(height: 12),
                      GameButton(
                        label: '+1 CAN  •  ${EconomyConfig.oneLifePrice}',
                        icon: Icons.favorite_rounded,
                        palette: ButtonPalette.gold,
                        onPressed: p.canBuyLife
                            ? () => _buy(ShopItem.oneLife, '+1 can!')
                            : null,
                      ),
                      const SizedBox(height: 14),
                      GameButton(
                        label: p.canBuyLife
                            ? 'DOLDUR (${PlayerProgress.maxLives - p.lives})  •  ${p.refillPrice}'
                            : 'CANLAR DOLU',
                        icon: Icons.favorite_rounded,
                        palette: ButtonPalette.gold,
                        onPressed: p.canBuyLife
                            ? () => _buy(ShopItem.lifeRefill, 'Canların doldu!')
                            : null,
                      ),
                      const SizedBox(height: 14),
                      _AdLifeButton(onRewarded: _adLife),
                      const SizedBox(height: 14),
                      GameButton(
                        label: 'ANA MENÜ',
                        icon: Icons.home_rounded,
                        palette: ButtonPalette.navy,
                        onPressed: () =>
                            Navigator.of(context).popUntil((r) => r.isFirst),
                      ),
                      const SizedBox(height: 20),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _AdLifeButton extends StatelessWidget {
  const _AdLifeButton({required this.onRewarded});

  final VoidCallback onRewarded;

  @override
  Widget build(BuildContext context) {
    final ads = AppScope.adsOf(context);
    return ListenableBuilder(
      listenable: ads,
      builder: (context, _) {
        final progress = AppScope.of(context);
        final ready = ads.isReady(AdPlacement.extraLife);
        return GameButton(
          label: 'REKLAM İZLE  +1 CAN',
          icon: Icons.ondemand_video_rounded,
          palette: ButtonPalette.purple,
          badge: ready
              ? null
              : progress.lives >= PlayerProgress.maxLives
              ? 'CANLAR DOLU'
              : 'REKLAM ŞU ANDA KULLANILAMIYOR',
          onPressed: ready
              ? () async {
                  // Reward only after the ad SDK confirms completion.
                  if (await ads.show(AdPlacement.extraLife) ==
                      AdResult.completed) {
                    onRewarded();
                  }
                }
              : null,
        );
      },
    );
  }
}
