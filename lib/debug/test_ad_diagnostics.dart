import 'package:flutter/material.dart';

import '../app.dart';
import '../build_identity.dart';
import '../core/theme/app_colors.dart';
import '../core/theme/app_theme.dart';
import '../core/widgets/backgrounds.dart';
import '../services/rewarded_ad_service.dart';
import 'isolated_rewarded_ad_probe.dart';

/// Ad pipeline diagnostics for the isolated physical-device test app. The
/// call site is compile-time guarded by [BuildIdentity.isIsolatedTestApp].
/// Shows configuration and SDK results only: no IDs, tokens or user data.
class TestAdDiagnosticsCard extends StatelessWidget {
  const TestAdDiagnosticsCard({super.key});

  @override
  Widget build(BuildContext context) {
    final ads = AppScope.adsOf(context);
    if (ads is! GoogleRewardedAdService) return const SizedBox.shrink();
    final d = ads.runtime.diagnostics;
    return ListenableBuilder(
      listenable: Listenable.merge([d, ads]),
      builder: (context, _) => GlassPanel(
        highlight: AppColors.turquoise,
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('TEST UYGULAMASI — REKLAM TANILAMA', style: AppText.label),
            const SizedBox(height: 8),
            _line('Build commit', BuildIdentity.sourceCommit),
            _line('Reklam ortamı', d.environment),
            _line('adsDisabled', '${d.adsDisabled}'),
            _line('UMP hazır', _b(d.consentReady)),
            _line('canRequestAds', _b(d.canRequestAds)),
            _line('Gizlilik seçenekleri', _b(d.privacyOptionsRequired)),
            _line('Mobile Ads init', d.initResult),
            _line('Banner', d.banner?.toString()),
            for (final placement in AdPlacement.values) ...[
              _line('Ödüllü ${placement.name}', ''),
              _line('  SDK loaded', '${ads.statusFor(placement).sdkLoaded}'),
              _line('  isReady', '${ads.statusFor(placement).isReady}'),
              _line('  online', '${ads.statusFor(placement).online}'),
              _line('  showing', '${ads.statusFor(placement).showing}'),
              _line(
                '  localRewardEligible',
                '${ads.statusFor(placement).localRewardEligible}',
              ),
              _line(
                '  remainingDailyRewards',
                '${ads.statusFor(placement).remainingDailyRewards}',
              ),
              _line(
                '  cooldownRemaining',
                ads.statusFor(placement).cooldownRemaining == null
                    ? '-'
                    : formatAdDuration(
                        ads.statusFor(placement).cooldownRemaining!,
                      ),
              ),
              _line(
                '  disabledReason',
                ads.statusFor(placement).disabledReason,
              ),
              _line('  currentState', ads.statusFor(placement).showState),
              _line(
                '  showElapsed',
                ads.statusFor(placement).showElapsed == null
                    ? '-'
                    : '${ads.statusFor(placement).showElapsed!.inSeconds}s',
              ),
              _line(
                '  son yükleme',
                ads.statusFor(placement).lastLoad?.toString(),
              ),
              _line(
                '  son gösterim',
                ads.statusFor(placement).lastShow?.toString(),
              ),
              ..._historyLines(ads, placement),
            ],
            const SizedBox(height: 12),
            IsolatedRewardedAdProbe(runtime: ads.runtime),
          ],
        ),
      ),
    );
  }

  static String _b(bool? v) =>
      v == null ? 'Bekleniyor' : (v ? 'evet' : 'hayır');

  List<Widget> _historyLines(
    GoogleRewardedAdService ads,
    AdPlacement placement,
  ) {
    final history = ads.runtime.diagnostics.rewardedHistory[placement.name];
    if (history == null || history.isEmpty) {
      return [_line('  son 20 olay', 'Henüz olay yok')];
    }
    return [
      _line('  son 20 olay', ''),
      for (final event in history.reversed) _line('    •', event.toString()),
    ];
  }

  Widget _line(String label, String? value) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 3),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 132,
          child: Text(label, style: AppText.body.copyWith(fontSize: 12)),
        ),
        Expanded(
          child: SelectableText(
            value == null || value.isEmpty ? 'Bekleniyor' : value,
            style: AppText.body.copyWith(fontSize: 12),
          ),
        ),
      ],
    ),
  );
}
