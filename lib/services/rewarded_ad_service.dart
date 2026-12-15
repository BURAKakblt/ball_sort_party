import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart';

import '../economy/economy_backend.dart';
import '../economy/economy_service.dart';
import 'ad_config.dart';
import 'ad_consent_service.dart';

/// Result of showing a rewarded ad. `completed` means the SSV backend, not
/// just the device SDK, has credited the reward exactly once.
enum AdResult { completed, notCompleted }

/// What a rewarded ad unlocks. Names are also the validated server reward IDs.
enum AdPlacement { coins50, rescue, extraLife }

abstract class RewardedAdService extends ChangeNotifier {
  bool isReady(AdPlacement placement);
  Future<AdResult> show(AdPlacement placement);
}

class UnavailableRewardedAdService extends RewardedAdService {
  @override
  bool isReady(AdPlacement placement) => false;

  @override
  Future<AdResult> show(AdPlacement placement) async => AdResult.notCompleted;
}

/// Shared Mobile Ads initialisation. UMP must complete before either banner
/// or rewarded inventory starts loading.
class AdsRuntime {
  AdsRuntime(this.config, this.consent);

  final AdConfig config;
  final AdConsentService consent;
  Future<bool>? _start;

  Future<bool> start() => _start ??= _startOnce();

  Future<bool> _startOnce() async {
    if (!config.enabled) return false;
    await consent.initialize();
    if (!consent.canRequestAds) return false;
    await MobileAds.instance.updateRequestConfiguration(
      RequestConfiguration(testDeviceIds: config.testDeviceIds),
    );
    await MobileAds.instance.initialize();
    return true;
  }
}

/// Loads opt-in rewarded ads only while the device has a network route, UMP
/// permits requests, and Cloud Functions can issue an SSV-bound session.
class GoogleRewardedAdService extends RewardedAdService {
  GoogleRewardedAdService({
    required this.runtime,
    required this.economy,
    Connectivity? connectivity,
  }) : _connectivity = connectivity ?? Connectivity() {
    economy.addListener(_onEconomyChanged);
  }

  final AdsRuntime runtime;
  final EconomyService economy;
  final Connectivity _connectivity;
  final Map<AdPlacement, _LoadedRewardedAd> _ads = {};
  StreamSubscription<List<ConnectivityResult>>? _networkSubscription;
  bool _online = false;
  bool _started = false;
  bool _showing = false;

  Future<void> start() async {
    if (_started) return;
    _started = true;
    _networkSubscription = _connectivity.onConnectivityChanged.listen((
      results,
    ) {
      _online = !results.contains(ConnectivityResult.none);
      if (_online) unawaited(_loadAll());
      notifyListeners();
    });
    final initial = await _connectivity.checkConnectivity();
    _online = !initial.contains(ConnectivityResult.none);
    if (await runtime.start()) await _loadAll();
    notifyListeners();
  }

  void _onEconomyChanged() {
    if (_online) unawaited(_loadAll());
  }

  @override
  bool isReady(AdPlacement placement) =>
      !_showing && _ads.containsKey(placement);

  Future<void> _loadAll() async {
    if (!_online ||
        !runtime.config.enabled ||
        !runtime.consent.canRequestAds ||
        !economy.canUseServerVerifiedAds) {
      return;
    }
    for (final placement in AdPlacement.values) {
      if (!_ads.containsKey(placement)) unawaited(_load(placement));
    }
  }

  Future<void> _load(AdPlacement placement) async {
    if (_ads.containsKey(placement) || !economy.canUseServerVerifiedAds) return;
    final session = await economy.createAdRewardSession(placement.name);
    final id = runtime.config.rewardedUnitId;
    if (session == null || id == null || !_online) return;
    await RewardedAd.load(
      adUnitId: id,
      request: const AdRequest(),
      rewardedAdLoadCallback: RewardedAdLoadCallback(
        onAdLoaded: (ad) async {
          await ad.setServerSideOptions(
            ServerSideVerificationOptions(
              userId: session.userId,
              customData: session.customData,
            ),
          );
          if (_ads.containsKey(placement) || !_online) {
            ad.dispose();
            return;
          }
          _ads[placement] = _LoadedRewardedAd(ad, session);
          notifyListeners();
        },
        onAdFailedToLoad: (_) {
          // No retry timer: retry only on a future network/economy transition
          // or after the user asks again. This avoids offline request storms.
          notifyListeners();
        },
      ),
    );
  }

  @override
  Future<AdResult> show(AdPlacement placement) async {
    if (_showing) return AdResult.notCompleted;
    final loaded = _ads.remove(placement);
    if (loaded == null || !_online) return AdResult.notCompleted;
    _showing = true;
    notifyListeners();
    final closed = Completer<bool>();
    var earned = false;
    loaded.ad.fullScreenContentCallback = FullScreenContentCallback(
      onAdDismissedFullScreenContent: (ad) {
        ad.dispose();
        if (!closed.isCompleted) closed.complete(earned);
      },
      onAdFailedToShowFullScreenContent: (ad, _) {
        ad.dispose();
        if (!closed.isCompleted) closed.complete(false);
      },
    );
    try {
      await loaded.ad.show(onUserEarnedReward: (_, _) => earned = true);
      final sdkConfirmed = await closed.future;
      // The SDK completion is insufficient by design. Only this server poll
      // turns it into a game reward; duplicate client events cannot do so.
      return sdkConfirmed && await economy.waitForAdReward(loaded.session)
          ? AdResult.completed
          : AdResult.notCompleted;
    } catch (_) {
      return AdResult.notCompleted;
    } finally {
      _showing = false;
      unawaited(_load(placement));
      notifyListeners();
    }
  }

  @override
  void dispose() {
    economy.removeListener(_onEconomyChanged);
    _networkSubscription?.cancel();
    for (final ad in _ads.values) {
      ad.ad.dispose();
    }
    _ads.clear();
    super.dispose();
  }
}

class _LoadedRewardedAd {
  const _LoadedRewardedAd(this.ad, this.session);

  final RewardedAd ad;
  final AdRewardSession session;
}
