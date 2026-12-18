import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart';

import '../core/theme/app_colors.dart';
import '../core/theme/app_theme.dart';
import '../core/widgets/backgrounds.dart';
import '../services/ad_config.dart';
import '../services/rewarded_ad_service.dart';

/// A deliberately independent Google Mobile Ads probe. It exists only on the
/// isolated test app's diagnostics screen and never grants game economy.
class IsolatedRewardedAdProbe extends StatefulWidget {
  const IsolatedRewardedAdProbe({super.key, required this.runtime});

  final AdsRuntime runtime;

  @override
  State<IsolatedRewardedAdProbe> createState() =>
      _IsolatedRewardedAdProbeState();
}

class _IsolatedRewardedAdProbeState extends State<IsolatedRewardedAdProbe> {
  RewardedAd? _ad;
  bool _loading = false;
  bool _showing = false;
  Timer? _openingTimer;
  final List<String> _events = <String>[];
  String? _blocked;
  Map<String, dynamic>? _presenter;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  void _event(String value) {
    if (!mounted) return;
    setState(() {
      final now = DateTime.now();
      _events.insert(
        0,
        '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}:${now.second.toString().padLeft(2, '0')} $value',
      );
      if (_events.length > 20) _events.removeRange(20, _events.length);
    });
  }

  Future<void> _load() async {
    if (_loading || _ad != null || _showing) return;
    if (!widget.runtime.config.enabled) {
      setState(() => _blocked = 'ADS_DISABLED / yapılandırma kapalı');
      return;
    }
    if (!widget.runtime.consent.canRequestAds) {
      await widget.runtime.start();
    }
    if (!mounted) return;
    if (!widget.runtime.consent.canRequestAds) {
      setState(() => _blocked = 'UMP canRequestAds=false');
      _event('yükleme engellendi: UMP');
      return;
    }
    if (!RewardedPresentationGate.tryAcquire(this)) {
      setState(() => _blocked = 'başka tam ekran reklam açık');
      return;
    }
    // The gate is held only while the probe is presenting/loading. Release it
    // before returning so an ordinary ad can be loaded if this load fails.
    RewardedPresentationGate.release(this);
    setState(() {
      _loading = true;
      _blocked = null;
    });
    _event('test rewarded yükleme istendi');
    await RewardedAd.load(
      adUnitId: AdConfig.iosSampleRewarded,
      request: const AdRequest(),
      rewardedAdLoadCallback: RewardedAdLoadCallback(
        onAdLoaded: (ad) {
          if (!mounted) {
            ad.dispose();
            return;
          }
          setState(() {
            _ad = ad;
            _loading = false;
          });
          _event('test rewarded yüklendi');
        },
        onAdFailedToLoad: (error) {
          if (!mounted) return;
          setState(() {
            _loading = false;
            _blocked = 'yükleme hatası ${error.code}';
          });
          _event(
            'yükleme başarısız code=${error.code} domain=${error.domain} message=${error.message}',
          );
        },
      ),
    );
  }

  Future<void> _show() async {
    final ad = _ad;
    if (ad == null || _showing) return;
    if (!RewardedPresentationGate.tryAcquire(this)) {
      _event('gösterim engellendi: başka sunum aktif');
      return;
    }
    setState(() {
      _ad = null;
      _showing = true;
      _blocked = null;
    });
    _event('show requested');
    ad.fullScreenContentCallback = FullScreenContentCallback(
      onAdShowedFullScreenContent: (_) => _event('fullscreen opened'),
      onAdImpression: (_) => _event('impression received'),
      onAdFailedToShowFullScreenContent: (ad, error) {
        _openingTimer?.cancel();
        ad.dispose();
        RewardedPresentationGate.release(this);
        if (!mounted) return;
        setState(() {
          _showing = false;
          _blocked = 'gösterim hatası ${error.code}';
        });
        _event(
          'failed to show code=${error.code} domain=${error.domain} message=${error.message}',
        );
        unawaited(_load());
      },
      onAdDismissedFullScreenContent: (ad) {
        _openingTimer?.cancel();
        ad.dispose();
        RewardedPresentationGate.release(this);
        if (!mounted) return;
        setState(() => _showing = false);
        _event('dismissed (ödül uygulanmadı)');
        unawaited(_load());
      },
    );
    _openingTimer = Timer(const Duration(seconds: 15), () {
      if (_showing) _event('opening timeout (native callback bekleniyor)');
    });
    try {
      await ad.show(
        onUserEarnedReward: (_, reward) {
          _event('reward earned ${reward.amount} ${reward.type} (ekonomi yok)');
        },
      );
      _event('show Future returned');
    } catch (error) {
      _openingTimer?.cancel();
      ad.dispose();
      RewardedPresentationGate.release(this);
      if (!mounted) return;
      setState(() {
        _showing = false;
        _blocked = 'show Future hatası';
      });
      _event('show Future failed: $error');
      unawaited(_load());
    }
  }

  Future<void> _readPresenter() async {
    try {
      final result = await const MethodChannel(
        'ball_sort_party/native_ad_diagnostics',
      ).invokeMethod<Map<Object?, Object?>>('presenterInfo');
      if (!mounted) return;
      setState(
        () => _presenter = result?.map((key, value) => MapEntry('$key', value)),
      );
      _event('native presenter bilgisi alındı');
    } catch (error) {
      _event('native presenter bilgisi alınamadı: $error');
    }
  }

  @override
  void dispose() {
    _openingTimer?.cancel();
    _ad?.dispose();
    RewardedPresentationGate.release(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return GlassPanel(
      highlight: AppColors.gold,
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('İZOLE SDK REKLAM TESTİ', style: AppText.label),
          const SizedBox(height: 6),
          Text(
            'Resmî iOS test rewarded birimi. Oyun ekonomisine ödül vermez.',
            style: AppText.body.copyWith(fontSize: 12),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: ElevatedButton(
                  onPressed: _ad == null && !_loading && !_showing
                      ? _load
                      : null,
                  child: Text(_loading ? 'YÜKLENİYOR' : 'TEST REKLAMI YÜKLE'),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: ElevatedButton(
                  onPressed: _ad != null && !_showing ? _show : null,
                  child: Text(_showing ? 'AÇILIYOR' : 'TEST REKLAMI GÖSTER'),
                ),
              ),
            ],
          ),
          TextButton(
            onPressed: _readPresenter,
            child: const Text('NATIVE SUNUM BİLGİSİ'),
          ),
          if (_blocked case final reason?)
            Text(reason, style: AppText.body.copyWith(fontSize: 12)),
          if (_presenter case final info?)
            Text(
              info.entries.map((e) => '${e.key}: ${e.value}').join('\n'),
              style: AppText.body.copyWith(fontSize: 11),
            ),
          const SizedBox(height: 6),
          for (final event in _events)
            Text(event, style: AppText.body.copyWith(fontSize: 11)),
        ],
      ),
    );
  }
}
