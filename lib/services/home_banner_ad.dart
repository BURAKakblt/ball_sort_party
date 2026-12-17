import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/material.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart';

import 'ad_diagnostics.dart';
import 'rewarded_ad_service.dart';

/// A banner is created only in this widget, which is mounted solely by the
/// home tab. Until it loads it occupies no layout space, so controls never
/// jump or get covered by an empty ad slot.
class HomeBannerAd extends StatefulWidget {
  const HomeBannerAd({super.key, required this.runtime});

  final AdsRuntime runtime;

  @override
  State<HomeBannerAd> createState() => _HomeBannerAdState();
}

class _HomeBannerAdState extends State<HomeBannerAd> {
  BannerAd? _banner;
  StreamSubscription<List<ConnectivityResult>>? _network;
  Timer? _retry;
  bool _loading = false;

  @override
  void initState() {
    super.initState();
    widget.runtime.consent.addListener(_onConsentChanged);
    _network = Connectivity().onConnectivityChanged.listen((results) {
      if (!results.contains(ConnectivityResult.none)) {
        _retry?.cancel();
        _retry = null;
        unawaited(_load());
      }
    });
    unawaited(_load());
  }

  void _onConsentChanged() {
    if (widget.runtime.consent.canRequestAds) {
      _retry?.cancel();
      _retry = null;
      unawaited(_load());
    }
  }

  Future<void> _load() async {
    // Claim the slot before the first await: initState, a connectivity event
    // and a consent change can all call this at once, and two in-flight loads
    // would create two banners and leak the one that is not displayed.
    if (_banner != null || _loading) return;
    _loading = true;
    final bool started;
    final List<ConnectivityResult> network;
    try {
      started = await widget.runtime.start();
      network = await Connectivity().checkConnectivity();
    } catch (_) {
      _loading = false;
      return;
    }
    final unitId = widget.runtime.config.bannerUnitId;
    if (!started ||
        network.contains(ConnectivityResult.none) ||
        unitId == null ||
        !mounted) {
      _loading = false;
      return;
    }
    final ad = BannerAd(
      size: AdSize.banner,
      adUnitId: unitId,
      request: const AdRequest(),
      listener: BannerAdListener(
        onAdLoaded: (loaded) {
          if (!mounted) {
            loaded.dispose();
            return;
          }
          _loading = false;
          _retry?.cancel();
          _retry = null;
          widget.runtime.diagnostics.update('banner loaded', () {
            widget.runtime.diagnostics.banner = AdLoadEvent.loaded(
              DateTime.now(),
            );
          });
          setState(() => _banner = loaded as BannerAd);
        },
        onAdFailedToLoad: (failed, error) {
          failed.dispose();
          _loading = false;
          widget.runtime.diagnostics.update(
            'banner failed code=${error.code} domain=${error.domain} '
            'message=${error.message}',
            () {
              widget.runtime.diagnostics.banner = AdLoadEvent.failed(
                DateTime.now(),
                error.code,
                error.domain,
                error.message,
              );
            },
          );
          if (mounted && _retry == null) {
            _retry = Timer(const Duration(seconds: 15), () {
              _retry = null;
              unawaited(_load());
            });
          }
        },
      ),
    );
    try {
      await ad.load();
    } catch (_) {
      ad.dispose();
      _loading = false;
      if (mounted && _retry == null) {
        _retry = Timer(const Duration(seconds: 15), () {
          _retry = null;
          unawaited(_load());
        });
      }
    }
  }

  @override
  void dispose() {
    widget.runtime.consent.removeListener(_onConsentChanged);
    _network?.cancel();
    _retry?.cancel();
    _banner?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ad = _banner;
    if (ad == null) return const SizedBox.shrink();
    return SafeArea(
      top: false,
      child: SizedBox(
        width: ad.size.width.toDouble(),
        height: ad.size.height.toDouble(),
        child: AdWidget(ad: ad),
      ),
    );
  }
}
