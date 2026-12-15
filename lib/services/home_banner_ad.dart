import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/material.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart';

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

  @override
  void initState() {
    super.initState();
    _network = Connectivity().onConnectivityChanged.listen((results) {
      if (!results.contains(ConnectivityResult.none)) unawaited(_load());
    });
    unawaited(_load());
  }

  Future<void> _load() async {
    if (_banner != null || !await widget.runtime.start()) return;
    final network = await Connectivity().checkConnectivity();
    final unitId = widget.runtime.config.bannerUnitId;
    if (network.contains(ConnectivityResult.none) ||
        unitId == null ||
        !mounted) {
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
          setState(() => _banner = loaded as BannerAd);
        },
        onAdFailedToLoad: (failed, _) => failed.dispose(),
      ),
    );
    await ad.load();
  }

  @override
  void dispose() {
    _network?.cancel();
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
