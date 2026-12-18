import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart';

import '../economy/economy_backend.dart';
import '../economy/economy_service.dart';
import '../data/player_progress.dart';
import 'ad_config.dart';
import 'ad_diagnostics.dart';
import 'ad_consent_service.dart';

/// Result of showing a rewarded ad. `completed` means the SDK earned-reward
/// callback fired and the selected local/server economy accepted one grant.
enum AdResult { completed, notCompleted }

/// What a rewarded ad unlocks. Names remain compatible with the future SSV
/// backend, while the current release applies them on the device.
enum AdPlacement { coins50, rescue, extraLife }

class RewardedAdStatus {
  const RewardedAdStatus({
    required this.sdkLoaded,
    required this.isReady,
    required this.online,
    required this.showing,
    required this.localRewardEligible,
    required this.remainingDailyRewards,
    required this.cooldownRemaining,
    required this.disabledReason,
    this.lastLoad,
    this.lastShow,
  });

  final bool sdkLoaded;
  final bool isReady;
  final bool online;
  final bool showing;
  final bool localRewardEligible;
  final int remainingDailyRewards;
  final Duration? cooldownRemaining;
  final String disabledReason;
  final AdLoadEvent? lastLoad;
  final AdShowEvent? lastShow;
}

abstract class RewardedAdService extends ChangeNotifier {
  bool isReady(AdPlacement placement);
  Future<AdResult> show(AdPlacement placement);

  /// Human-readable reason for a disabled button. Every screen reads this
  /// from the same service instance as [isReady].
  String disabledReason(AdPlacement placement) => 'REKLAM ŞU AN HAZIR DEĞİL';

  Duration? cooldownRemaining(AdPlacement placement) => null;

  int remainingDailyRewards(AdPlacement placement) => 0;

  bool isLoading(AdPlacement placement) => false;

  RewardedAdStatus statusFor(AdPlacement placement) => RewardedAdStatus(
    sdkLoaded: false,
    isReady: isReady(placement),
    online: false,
    showing: false,
    localRewardEligible: false,
    remainingDailyRewards: remainingDailyRewards(placement),
    cooldownRemaining: cooldownRemaining(placement),
    disabledReason: disabledReason(placement),
  );
}

class UnavailableRewardedAdService extends RewardedAdService {
  @override
  bool isReady(AdPlacement placement) => false;

  @override
  Future<AdResult> show(AdPlacement placement) async => AdResult.notCompleted;
}

/// How long a presented rewarded ad may stay open before the service stops
/// waiting for its dismiss callback. Real rewarded creatives (30 s video plus
/// an end card, or a backgrounded app) regularly exceed 30 seconds, so this
/// is a stuck-state safety net only, never a reward decision.
const rewardedDismissSafetyTimeout = Duration(minutes: 5);

/// Resolves a shown rewarded ad. [closed] completes with whether the SDK's
/// earned-reward callback fired before dismissal. If the dismiss callback
/// never arrives, the SDK's own earned flag decides: a user who earned the
/// reward keeps it, one who did not gets nothing.
Future<bool> rewardOutcome(
  Future<bool> closed,
  bool Function() earned, {
  Duration safety = rewardedDismissSafetyTimeout,
}) => closed.timeout(safety, onTimeout: earned);

/// Back-off after consecutive load failures (no fill, network error):
/// 15 s, 30 s, 60 s … capped at 5 minutes, so a no-fill streak does not keep
/// hammering the ad server every 15 seconds.
Duration adLoadRetryDelay(int consecutiveFailures) {
  final step = (consecutiveFailures - 1).clamp(0, 5);
  final seconds = 15 * (1 << step);
  return Duration(seconds: seconds > 300 ? 300 : seconds);
}

/// Shared Mobile Ads initialisation. UMP must complete before either banner
/// or rewarded inventory starts loading.
class AdsRuntime {
  AdsRuntime(this.config, this.consent, {AdDiagnostics? diagnostics})
    : diagnostics = diagnostics ?? AdDiagnostics() {
    this.diagnostics.update(
      'config env=${config.environment.name} enabled=${config.enabled}',
      () {
        this.diagnostics.environment = config.environment.name;
        this.diagnostics.adsDisabled = !config.enabled;
      },
    );
  }

  final AdConfig config;
  final AdConsentService consent;
  final AdDiagnostics diagnostics;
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
    if (!config.enabled) {
      diagnostics.update('init skipped: ads disabled', () {
        diagnostics.initResult = 'kapalı (yapılandırma)';
      });
      return false;
    }
    try {
      await consent.initialize();
      diagnostics.update(
        'consent ready=${consent.isReady} canRequestAds=${consent.canRequestAds} '
        'privacyOptionsRequired=${consent.privacyOptionsRequired}',
        () {
          diagnostics.consentReady = consent.isReady;
          diagnostics.canRequestAds = consent.canRequestAds;
          diagnostics.privacyOptionsRequired = consent.privacyOptionsRequired;
        },
      );
      if (!consent.canRequestAds) {
        _blockedByConsent = true;
        diagnostics.update('init blocked: UMP canRequestAds=false', () {
          diagnostics.initResult = 'UMP izin vermedi';
        });
        return false;
      }
      _blockedByConsent = false;
      await MobileAds.instance.updateRequestConfiguration(
        RequestConfiguration(testDeviceIds: config.testDeviceIds),
      );
      await MobileAds.instance.initialize();
      diagnostics.update('init ok', () => diagnostics.initResult = 'başarılı');
      return true;
    } catch (e) {
      // A failed start must not be cached forever: the next banner/rewarded
      // attempt tries again instead of leaving ads off for the whole session.
      _start = null;
      diagnostics.update('init failed: ${e.runtimeType}', () {
        diagnostics.initResult = 'hata: ${e.runtimeType}';
      });
      return false;
    }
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
  final Map<AdPlacement, int> _loadFailures = {};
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
    // The economy notifier also fires for local-only changes. Readiness can
    // change when a life is spent, a daily counter is consumed, or a
    // cooldown expires, so every screen must get the same refresh signal.
    notifyListeners();
    if (_online) unawaited(_loadAll());
  }

  void _onConsentChanged() {
    notifyListeners();
    if (_started && _online && runtime.consent.canRequestAds) {
      unawaited(_loadAll());
    }
  }

  @override
  bool isReady(AdPlacement placement) => _disabledReason(placement) == null;

  @override
  String disabledReason(AdPlacement placement) =>
      _disabledReason(placement) ?? '';

  @override
  Duration? cooldownRemaining(AdPlacement placement) =>
      economy.localAdRewardWait(placement.name);

  @override
  int remainingDailyRewards(AdPlacement placement) =>
      economy.localAdRewardsRemaining(placement.name);

  @override
  bool isLoading(AdPlacement placement) => _loading.contains(placement);

  @override
  RewardedAdStatus statusFor(AdPlacement placement) => RewardedAdStatus(
    sdkLoaded: _ads.containsKey(placement),
    isReady: isReady(placement),
    online: _online,
    showing: _showing,
    localRewardEligible: _canUseLocal(placement),
    remainingDailyRewards: remainingDailyRewards(placement),
    cooldownRemaining: cooldownRemaining(placement),
    disabledReason: disabledReason(placement),
    lastLoad: runtime.diagnostics.rewarded[placement.name],
    lastShow: runtime.diagnostics.rewardedShows[placement.name],
  );

  String? _disabledReason(AdPlacement placement) {
    if (!runtime.config.enabled) return 'REKLAMLAR KAPALI';
    if (!_online) return 'İNTERNET BAĞLANTISI YOK';
    if (!runtime.consent.isReady) return 'REKLAM YÜKLENİYOR';
    if (!runtime.consent.canRequestAds) {
      return 'REKLAM ŞU AN HAZIR DEĞİL';
    }
    if (_showing) return 'REKLAM GÖSTERİLİYOR';

    if (!economy.canUseServerVerifiedAds) {
      final remaining = economy.localAdRewardsRemaining(placement.name);
      if (remaining <= 0) return 'GÜNLÜK LİMİT DOLDU';
      final wait = economy.localAdRewardWait(placement.name);
      if (wait != null && wait > Duration.zero) {
        return '${formatAdDuration(wait)} SONRA TEKRAR DENE';
      }
      if (!_canUseLocal(placement)) {
        if (placement == AdPlacement.extraLife &&
            economy.progress.lives >= PlayerProgress.maxLives) {
          return 'CANLAR DOLU';
        }
        return 'REKLAM ŞU AN HAZIR DEĞİL';
      }
    }
    if (_ads.containsKey(placement)) return null;
    if (_loading.contains(placement)) return 'REKLAM YÜKLENİYOR';
    return 'REKLAM ŞU AN HAZIR DEĞİL';
  }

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
    _localRetryTimer?.cancel();
    _localRetryTimer = null;
    if (wait == null || wait <= Duration.zero) return;
    // Keep the disabled badge/countdown live while the two-minute coin
    // cooldown runs. At zero, reload inventory immediately.
    _localRetryTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      final remaining = economy.localAdRewardWait(AdPlacement.coins50.name);
      notifyListeners();
      if (remaining == null || remaining <= Duration.zero) {
        timer.cancel();
        _localRetryTimer = null;
        unawaited(_loadAll());
      }
    });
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
            _loadFailures.remove(placement);
            runtime.diagnostics.update('rewarded ${placement.name} loaded', () {
              runtime.diagnostics.rewarded[placement.name] = AdLoadEvent.loaded(
                DateTime.now(),
              );
            });
            _finishLoad(placement, retry: false);
          },
          onAdFailedToLoad: (error) {
            runtime.diagnostics.update(
              'rewarded ${placement.name} failed code=${error.code} '
              'domain=${error.domain} message=${error.message}',
              () {
                runtime.diagnostics.rewarded[placement.name] =
                    AdLoadEvent.failed(
                      DateTime.now(),
                      error.code,
                      error.domain,
                      error.message,
                    );
              },
            );
            _finishLoad(placement, retry: true);
          },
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
    final failures = _loadFailures[placement] =
        (_loadFailures[placement] ?? 0) + 1;
    _retryTimers[placement] = Timer(adLoadRetryDelay(failures), () {
      _retryTimers.remove(placement);
      if (_online) unawaited(_load(placement));
    });
  }

  @override
  Future<AdResult> show(AdPlacement placement) async {
    // Recheck every condition at the last possible moment. In particular do
    // not remove a loaded ad when the network, consent, daily cap, cooldown or
    // life-cap state changed while it was waiting on screen.
    if (_disabledReason(placement) != null) return AdResult.notCompleted;
    final loaded = _ads[placement];
    if (loaded == null) return AdResult.notCompleted;
    _ads.remove(placement);
    _showing = true;
    notifyListeners();
    final closed = Completer<bool>();
    var earned = false;
    var result = AdResult.notCompleted;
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
      final sdkConfirmed = await rewardOutcome(closed.future, () => earned);
      if (!sdkConfirmed) return result;
      if (loaded.session case final session?) {
        result = await economy.waitForAdReward(session)
            ? AdResult.completed
            : AdResult.notCompleted;
        return result;
      }
      result = economy.grantLocalAdReward(placement.name)
          ? AdResult.completed
          : AdResult.notCompleted;
      return result;
    } catch (_) {
      result = AdResult.notCompleted;
      return result;
    } finally {
      _showing = false;
      runtime.diagnostics.update(
        'rewarded ${placement.name} show ${result.name}',
        () => runtime.diagnostics.rewardedShows[placement.name] = AdShowEvent(
          DateTime.now(),
          result.name,
        ),
      );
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

String formatAdDuration(Duration duration) {
  final seconds = (duration.inMilliseconds / 1000).ceil();
  final minutes = seconds ~/ 60;
  final rest = seconds % 60;
  return '${minutes.toString().padLeft(2, '0')}:${rest.toString().padLeft(2, '0')}';
}
