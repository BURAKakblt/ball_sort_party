import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart';

import '../economy/economy_backend.dart';
import '../economy/economy_service.dart';
import 'ad_config.dart';
import 'ad_consent_service.dart';

/// Result of showing a rewarded ad. `completed` means the SDK earned-reward
/// callback fired and the selected local/server economy accepted one grant.
enum AdResult { completed, notCompleted }

/// What a rewarded ad unlocks. Names remain compatible with the future SSV
/// backend, while the current release applies them on the device.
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
  bool _blockedByConsent = false;

  Future<bool> start() {
    // Consent can change from the privacy-options screen after the first
    // attempt. Do not permanently cache the earlier "not allowed" result.
    if (_start != null && !(_blockedByConsent && consent.canRequestAds)) {
      return _start!;
    }
    return _start = _startOnce();
  }

  Future<bool> _startOnce() async {
    if (!config.enabled) return false;
    await consent.initialize();
    if (!consent.canRequestAds) {
      _blockedByConsent = true;
      return false;
    }
    _blockedByConsent = false;
    await MobileAds.instance.updateRequestConfiguration(
      RequestConfiguration(testDeviceIds: config.testDeviceIds),
    );
    await MobileAds.instance.initialize();
    return true;
  }
}

/// Loads opt-in rewarded ads only while the device has a network route and UMP
/// permits requests. Local rewards do not call Cloud Functions or SSV.
class GoogleRewardedAdService extends RewardedAdService {
  GoogleRewardedAdService({
    required this.runtime,
    required this.economy,
    Connectivity? connectivity,
  }) : _connectivity = connectivity ?? Connectivity() {
    economy.addListener(_onEconomyChanged);
    runtime.consent.addListener(_onConsentChanged);
  }

  final AdsRuntime runtime;
  final EconomyService economy;
  final Connectivity _connectivity;
  final Map<AdPlacement, _LoadedRewardedAd> _ads = {};
  final Set<AdPlacement> _loading = {};
  final Map<AdPlacement, Timer> _retryTimers = {};
  StreamSubscription<List<ConnectivityResult>>? _networkSubscription;
  Timer? _localRetryTimer;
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

  void _onConsentChanged() {
    notifyListeners();
    if (_started && _online && runtime.consent.canRequestAds) {
      unawaited(_loadAll());
    }
  }

  @override
  bool isReady(AdPlacement placement) =>
      !_showing &&
      _online &&
      _ads.containsKey(placement) &&
      (_canUseLocal(placement) || economy.canUseServerVerifiedAds);

  bool _canUseLocal(AdPlacement placement) =>
      economy.canUseLocalAdReward(placement.name);

  bool _canLoad(AdPlacement placement) =>
      _canUseLocal(placement) || economy.canUseServerVerifiedAds;

  Future<void> _loadAll() async {
    if (!_online || !runtime.config.enabled || !runtime.consent.canRequestAds) {
      return;
    }
    if (!_canLoad(AdPlacement.coins50) &&
        !_canLoad(AdPlacement.extraLife) &&
        !_canLoad(AdPlacement.rescue)) {
      _scheduleLocalRetry();
      return;
    }
    for (final placement in AdPlacement.values) {
      if (!_ads.containsKey(placement) && _canLoad(placement)) {
        unawaited(_load(placement));
      }
    }
    _scheduleLocalRetry();
  }

  void _scheduleLocalRetry() {
    final wait = economy.localAdRewardWait(AdPlacement.coins50.name);
    if (wait == null || wait <= Duration.zero) return;
    _localRetryTimer?.cancel();
    _localRetryTimer = Timer(wait, _loadAll);
  }

  Future<void> _load(AdPlacement placement) async {
    if (_ads.containsKey(placement) ||
        _loading.contains(placement) ||
        !_canLoad(placement)) {
      return;
    }
    _loading.add(placement);
    notifyListeners();
    try {
      final session = economy.canUseServerVerifiedAds
          ? await economy.createAdRewardSession(placement.name)
          : null;
      if (!economy.canUseServerVerifiedAds && !_canUseLocal(placement)) {
        _finishLoad(placement, retry: false);
        return;
      }
      final id = runtime.config.rewardedUnitIdFor(placement.name);
      if ((economy.canUseServerVerifiedAds && session == null) ||
          id == null ||
          !_online) {
        _finishLoad(placement, retry: false);
        return;
      }
      await RewardedAd.load(
        adUnitId: id,
        request: const AdRequest(),
        rewardedAdLoadCallback: RewardedAdLoadCallback(
          onAdLoaded: (ad) async {
            if (session case final s?) {
              await ad.setServerSideOptions(
                ServerSideVerificationOptions(
                  userId: s.userId,
                  customData: s.customData,
                ),
              );
            }
            if (_ads.containsKey(placement) || !_online) {
              ad.dispose();
              _finishLoad(placement, retry: false);
              return;
            }
            _ads[placement] = _LoadedRewardedAd(ad, session);
            _finishLoad(placement, retry: false);
          },
          onAdFailedToLoad: (_) => _finishLoad(placement, retry: true),
        ),
      );
    } catch (_) {
      _finishLoad(placement, retry: true);
    }
  }

  void _finishLoad(AdPlacement placement, {required bool retry}) {
    _loading.remove(placement);
    if (retry) _scheduleRetry(placement);
    notifyListeners();
  }

  void _scheduleRetry(AdPlacement placement) {
    if (!_online || _retryTimers.containsKey(placement)) return;
    _retryTimers[placement] = Timer(const Duration(seconds: 15), () {
      _retryTimers.remove(placement);
      if (_online) unawaited(_load(placement));
    });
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
      // A terminated/backgrounded ad process must not leave the service stuck
      // in the showing state forever. A timeout is treated exactly like an
      // incomplete ad: no callback, no reward.
      final sdkConfirmed = await closed.future.timeout(
        const Duration(seconds: 30),
        onTimeout: () => false,
      );
      if (!sdkConfirmed) return AdResult.notCompleted;
      if (loaded.session case final session?) {
        return await economy.waitForAdReward(session)
            ? AdResult.completed
            : AdResult.notCompleted;
      }
      return economy.grantLocalAdReward(placement.name)
          ? AdResult.completed
          : AdResult.notCompleted;
    } catch (_) {
      return AdResult.notCompleted;
    } finally {
      _showing = false;
      unawaited(_load(placement));
      _scheduleLocalRetry();
      notifyListeners();
    }
  }

  @override
  void dispose() {
    economy.removeListener(_onEconomyChanged);
    runtime.consent.removeListener(_onConsentChanged);
    _networkSubscription?.cancel();
    _localRetryTimer?.cancel();
    for (final timer in _retryTimers.values) {
      timer.cancel();
    }
    _retryTimers.clear();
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
  final AdRewardSession? session;
}
