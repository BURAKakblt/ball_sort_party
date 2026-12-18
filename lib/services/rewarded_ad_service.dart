import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/widgets.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart';

import '../economy/economy_backend.dart';
import '../economy/economy_service.dart';
import '../data/player_progress.dart';
import 'ad_config.dart';
import 'ad_diagnostics.dart';
import 'ad_consent_service.dart';
import 'rewarded_ad_presenter.dart';

export 'rewarded_ad_presenter.dart'
    show
        AdResult,
        RewardedPresentationGate,
        RewardedAdPresenter,
        RewardedPresentationEvent,
        rewardedDismissSafetyTimeout,
        rewardedOpeningTimeout,
        rewardedPresentationRecoveryTimeout;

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
    required this.showState,
    required this.showElapsed,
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
  final String showState;
  final Duration? showElapsed;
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
    showState: 'ready',
    showElapsed: null,
  );
}

class UnavailableRewardedAdService extends RewardedAdService {
  @override
  bool isReady(AdPlacement placement) => false;

  @override
  Future<AdResult> show(AdPlacement placement) async => AdResult.notCompleted;
}

/// Resolves a shown rewarded ad. A reward is accepted only when the SDK
/// earned-reward callback was followed by a real dismissal callback. A safety
/// timeout is never a reward decision.
Future<bool> rewardOutcome(
  Future<bool> closed,
  bool Function() earned, {
  Duration safety = rewardedDismissSafetyTimeout,
}) => closed.timeout(safety, onTimeout: () => false);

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
class GoogleRewardedAdService extends RewardedAdService
    with WidgetsBindingObserver {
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
  final Map<AdPlacement, String> _showStates = {};
  final Map<AdPlacement, DateTime> _showStartedAt = {};
  StreamSubscription<List<ConnectivityResult>>? _networkSubscription;
  Timer? _localRetryTimer;
  final Map<AdPlacement, RewardedShowLifecycle> _activeShows = {};
  final Set<AdPlacement> _nativeShowing = {};
  Future<void>? _loadAllInFlight;
  bool _online = false;
  bool _started = false;

  Future<void> start() async {
    if (_started) return;
    _started = true;
    WidgetsBinding.instance.addObserver(this);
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
  void didChangeAppLifecycleState(AppLifecycleState state) {
    notifyListeners();
    if (state == AppLifecycleState.resumed && _online) {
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
    showing:
        _activeShows.containsKey(placement) ||
        _nativeShowing.contains(placement),
    localRewardEligible: _canUseLocal(placement),
    remainingDailyRewards: remainingDailyRewards(placement),
    cooldownRemaining: cooldownRemaining(placement),
    disabledReason: disabledReason(placement),
    showState:
        _showStates[placement] ??
        (_ads.containsKey(placement) ? 'ready' : 'loading'),
    showElapsed: _showStartedAt[placement] == null
        ? null
        : DateTime.now().difference(_showStartedAt[placement]!),
    lastLoad: runtime.diagnostics.rewarded[placement.name],
    lastShow: runtime.diagnostics.rewardedShows[placement.name],
  );

  String? _disabledReason(AdPlacement placement) {
    if (!runtime.config.enabled) return 'REKLAMLAR KAPALI';
    if (!_online) return 'İNTERNET BAĞLANTISI YOK';
    final lifecycleState = WidgetsBinding.instance.lifecycleState;
    if (lifecycleState != null && lifecycleState != AppLifecycleState.resumed) {
      return 'UYGULAMA ÖN PLANDA DEĞİL';
    }
    if (!runtime.consent.isReady) return 'REKLAM YÜKLENİYOR';
    if (!runtime.consent.canRequestAds) {
      return 'REKLAM ŞU AN HAZIR DEĞİL';
    }
    if (RewardedPresentationGate.isHeld &&
        !_activeShows.containsKey(placement)) {
      return 'REKLAM GÖSTERİLİYOR';
    }
    if (_nativeShowing.isNotEmpty) return 'REKLAM GÖSTERİLİYOR';
    if (_activeShows.containsKey(placement)) return 'REKLAM AÇILIYOR';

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

  Future<void> _loadAll() {
    final inFlight = _loadAllInFlight;
    if (inFlight != null) return inFlight;
    final future = _loadAllImpl();
    late final Future<void> wrapped;
    wrapped = future.whenComplete(() {
      if (identical(_loadAllInFlight, wrapped)) {
        _loadAllInFlight = null;
      }
    });
    _loadAllInFlight = wrapped;
    return wrapped;
  }

  Future<void> _loadAllImpl() async {
    if (!_online || !runtime.config.enabled || !runtime.consent.canRequestAds) {
      return;
    }
    if (!_canLoad(AdPlacement.coins50) &&
        !_canLoad(AdPlacement.extraLife) &&
        !_canLoad(AdPlacement.rescue)) {
      _scheduleLocalRetry();
      return;
    }
    final pending = AdPlacement.values
        .where(
          (placement) => !_ads.containsKey(placement) && _canLoad(placement),
        )
        .toList(growable: false);
    // Google's iOS sample configuration intentionally uses one rewarded unit
    // ID for all local placements. Keep those loads serialized so the native
    // SDK cannot be asked to create several same-unit fullscreen objects at
    // once. Production placements have distinct IDs and retain the faster
    // parallel preloading behavior.
    final ids = pending
        .map((placement) => runtime.config.rewardedUnitIdFor(placement.name))
        .whereType<String>();
    if (shouldSerializeRewardedLoads(ids)) {
      for (final placement in pending) {
        await _load(placement);
      }
    } else {
      for (final placement in pending) {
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
    _showStates[placement] = 'loading';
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
      final ad = await _loadRewarded(id, placement);
      if (ad == null) {
        _finishLoad(placement, retry: true);
        return;
      }
      if (session case final s?) {
        try {
          await ad.setServerSideOptions(
            ServerSideVerificationOptions(
              userId: s.userId,
              customData: s.customData,
            ),
          );
        } catch (_) {
          ad.dispose();
          rethrow;
        }
      }
      if (_ads.containsKey(placement) || !_online) {
        ad.dispose();
        _finishLoad(placement, retry: false);
        return;
      }
      _ads[placement] = _LoadedRewardedAd(ad, session);
      _showStates[placement] = 'ready';
      _loadFailures.remove(placement);
      runtime.diagnostics.update('rewarded ${placement.name} loaded', () {
        runtime.diagnostics.rewarded[placement.name] = AdLoadEvent.loaded(
          DateTime.now(),
        );
      });
      _finishLoad(placement, retry: false);
    } catch (_) {
      _finishLoad(placement, retry: true);
    }
  }

  /// The plugin's load Future is not the SDK callback completion on all
  /// supported iOS versions. Resolve this Future only from onAdLoaded or
  /// onAdFailedToLoad, with a bounded no-fill fallback.
  Future<RewardedAd?> _loadRewarded(String id, AdPlacement placement) async {
    final completer = Completer<RewardedAd?>();
    Timer? timeout;
    void complete(RewardedAd? ad) {
      timeout?.cancel();
      if (!completer.isCompleted) {
        completer.complete(ad);
      } else {
        ad?.dispose();
      }
    }

    try {
      RewardedAd.load(
        adUnitId: id,
        request: const AdRequest(),
        rewardedAdLoadCallback: RewardedAdLoadCallback(
          onAdLoaded: (ad) {
            runtime.diagnostics.update(
              'rewarded ${placement.name} load callback',
              () {
                runtime.diagnostics.rewarded[placement.name] =
                    AdLoadEvent.loaded(DateTime.now());
              },
            );
            complete(ad);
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
            complete(null);
          },
        ),
      );
    } catch (_) {
      complete(null);
    }
    timeout = Timer(const Duration(seconds: 30), () => complete(null));
    return completer.future;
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
    final gateOwner = Object();
    if (!RewardedPresentationGate.tryAcquire(gateOwner)) {
      return AdResult.notCompleted;
    }
    _ads.remove(placement);
    final lifecycle = RewardedShowLifecycle(
      placement: placement,
      startedAt: DateTime.now(),
      ad: loaded.ad,
      gateOwner: gateOwner,
    );
    _activeShows[placement] = lifecycle;
    _showStates[placement] = 'presenting';
    _showStartedAt[placement] = lifecycle.startedAt;
    lifecycle.elapsedTimer = Timer.periodic(
      const Duration(seconds: 1),
      (_) => notifyListeners(),
    );
    _recordShowEvent(
      placement,
      'show requested',
      lifecycle,
      state: 'presenting',
    );
    notifyListeners();
    var result = AdResult.notCompleted;
    try {
      result = await RewardedAdPresenter.present(
        loaded.ad,
        owner: gateOwner,
        gateAlreadyAcquired: true,
        onEvent: (event) {
          if (!_isActive(lifecycle)) return;
          switch (event.name) {
            case 'fullscreen opened':
              lifecycle.markOpened();
              _nativeShowing.add(placement);
              _recordShowEvent(
                placement,
                event.name,
                lifecycle,
                state: 'showing',
              );
            case 'reward earned':
              lifecycle.markEarned();
              _recordShowEvent(
                placement,
                event.name,
                lifecycle,
                state: 'showing',
              );
            case 'dismissed':
              lifecycle.markDismissed();
              _nativeShowing.remove(placement);
              _recordShowEvent(
                placement,
                event.name,
                lifecycle,
                state: 'dismissed',
              );
            case 'failed to show':
              lifecycle.markFailed();
              _nativeShowing.remove(placement);
              _recordShowEvent(
                placement,
                event.name,
                lifecycle,
                state: 'failed',
                error: event.error,
              );
            case 'opening timeout':
              lifecycle.markTimedOut();
              _recordShowEvent(
                placement,
                event.name,
                lifecycle,
                state: 'failed',
              );
            case 'dismiss timeout':
              lifecycle.markTimedOut();
              _nativeShowing.remove(placement);
              _recordShowEvent(
                placement,
                event.name,
                lifecycle,
                state: 'failed',
              );
            default:
              // In particular, a late "show Future returned" event must not
              // move an already-open ad back to presenting.
              _recordShowEvent(
                placement,
                event.name,
                lifecycle,
                state: lifecycle.state,
                error: event.error,
                message: event.error?.message,
              );
          }
        },
        onReward: (_) {},
      );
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
      if (_isActive(lifecycle)) {
        _finishShow(
          lifecycle,
          state: result == AdResult.completed ? 'dismissed' : 'failed',
        );
      }
      _recordShowEvent(
        placement,
        'show completed',
        lifecycle,
        state: result == AdResult.completed ? 'dismissed' : 'failed',
      );
      unawaited(_load(placement));
      _scheduleLocalRetry();
      notifyListeners();
    }
  }

  bool _isActive(RewardedShowLifecycle lifecycle) =>
      identical(_activeShows[lifecycle.placement], lifecycle);

  void _recordShowEvent(
    AdPlacement placement,
    String event,
    RewardedShowLifecycle lifecycle, {
    required String state,
    int? code,
    String? domain,
    String? message,
    AdError? error,
  }) {
    final eventRecord = AdShowEvent(
      DateTime.now(),
      event,
      state: state,
      elapsed: DateTime.now().difference(lifecycle.startedAt),
      code: error?.code ?? code,
      domain: error?.domain ?? domain,
      message: error?.message ?? message,
    );
    runtime.diagnostics.update('rewarded ${placement.name} $event', () {
      runtime.diagnostics.rewardedShows[placement.name] = eventRecord;
      final history = runtime.diagnostics.rewardedHistory.putIfAbsent(
        placement.name,
        () => <AdShowEvent>[],
      );
      history.add(eventRecord);
      if (history.length > 20) history.removeRange(0, history.length - 20);
    });
    _showStates[placement] = state;
    notifyListeners();
  }

  void _finishShow(RewardedShowLifecycle lifecycle, {required String state}) {
    if (!_isActive(lifecycle)) return;
    lifecycle.openingTimer?.cancel();
    lifecycle.dismissTimer?.cancel();
    lifecycle.elapsedTimer?.cancel();
    RewardedPresentationGate.release(lifecycle.gateOwner);
    _activeShows.remove(lifecycle.placement);
    _nativeShowing.remove(lifecycle.placement);
    _showStates[lifecycle.placement] = state;
    _showStartedAt.remove(lifecycle.placement);
    notifyListeners();
  }

  @override
  void dispose() {
    economy.removeListener(_onEconomyChanged);
    runtime.consent.removeListener(_onConsentChanged);
    WidgetsBinding.instance.removeObserver(this);
    _networkSubscription?.cancel();
    _localRetryTimer?.cancel();
    for (final show in _activeShows.values) {
      show.openingTimer?.cancel();
      show.dismissTimer?.cancel();
      show.elapsedTimer?.cancel();
      RewardedPresentationGate.release(show.gateOwner);
      show.ad?.dispose();
    }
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

class RewardedShowLifecycle {
  RewardedShowLifecycle({
    required this.placement,
    required this.startedAt,
    this.gateOwner = const _LifecycleTestOwner(),
    this.ad,
  });

  final AdPlacement placement;
  final DateTime startedAt;
  final Object gateOwner;
  final RewardedAd? ad;
  final Completer<bool> openedOrTerminal = Completer<bool>();
  final Completer<bool> terminal = Completer<bool>();
  Timer? openingTimer;
  Timer? dismissTimer;
  Timer? elapsedTimer;
  bool opened = false;
  bool earned = false;
  bool timedOut = false;
  bool terminalCompleted = false;

  String state = 'presenting';

  bool get rewardEligible =>
      opened && earned && state == 'dismissed' && !timedOut;

  void markOpened() {
    opened = true;
    state = 'showing';
  }

  void markEarned() => earned = true;

  void markDismissed() {
    if (!timedOut) state = 'dismissed';
  }

  void markFailed() => state = 'failed';

  void markTimedOut() {
    timedOut = true;
    state = 'failed';
  }
}

class _LifecycleTestOwner {
  const _LifecycleTestOwner();
}

String formatAdDuration(Duration duration) {
  final seconds = (duration.inMilliseconds / 1000).ceil();
  final minutes = seconds ~/ 60;
  final rest = seconds % 60;
  return '${minutes.toString().padLeft(2, '0')}:${rest.toString().padLeft(2, '0')}';
}

/// Same-unit rewarded objects are serialized because the iOS sample setup
/// intentionally maps all local placements to one official test unit. A
/// production configuration with distinct IDs can preload in parallel.
bool shouldSerializeRewardedLoads(Iterable<String> unitIds) =>
    unitIds.toSet().length <= 1;
