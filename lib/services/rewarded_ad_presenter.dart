import 'dart:async';

import 'package:google_mobile_ads/google_mobile_ads.dart';

enum AdResult { completed, notCompleted }

const rewardedDismissSafetyTimeout = Duration(minutes: 5);
const rewardedOpeningTimeout = Duration(seconds: 15);
// If iOS sends neither a shown nor a failed/dismissed callback, retain the
// presentation lease briefly. This avoids launching over a controller that
// is late to report, while still allowing a retry without restarting the app.
const rewardedPresentationRecoveryTimeout = Duration(seconds: 30);

/// Process-wide guard for native full-screen presenters.  Ownership is a
/// per-show opaque token, never a service/widget instance.
class RewardedPresentationGate {
  static Object? _owner;

  static bool tryAcquire(Object owner) {
    if (_owner != null) return false;
    _owner = owner;
    return true;
  }

  static void release(Object owner) {
    if (identical(_owner, owner)) _owner = null;
  }

  static bool get isHeld => _owner != null;
}

/// One native rewarded presentation.  Both the economy service and the
/// isolated device probe use this presenter so their SDK behaviour cannot
/// drift apart.
class RewardedPresentationEvent {
  const RewardedPresentationEvent(
    this.name, {
    this.error,
    required this.elapsed,
  });

  final String name;
  final AdError? error;
  final Duration elapsed;
}

class RewardedAdPresenter {
  const RewardedAdPresenter._();

  /// Presents [ad] and resolves only after a real dismiss/failure callback.
  /// A reward is accepted by callers only when the SDK reward callback and a
  /// successful dismiss both occurred.  A missing native callback never
  /// grants a reward.
  static Future<AdResult> present(
    RewardedAd ad, {
    required Object owner,
    bool gateAlreadyAcquired = false,
    void Function(RewardedPresentationEvent event)? onEvent,
    void Function(RewardItem reward)? onReward,
    Duration openingTimeout = rewardedOpeningTimeout,
    Duration dismissTimeout = rewardedDismissSafetyTimeout,
  }) async {
    if (!gateAlreadyAcquired && !RewardedPresentationGate.tryAcquire(owner)) {
      return AdResult.notCompleted;
    }

    final startedAt = DateTime.now();
    final result = Completer<AdResult>();
    var opened = false;
    var earned = false;
    var settled = false;
    Timer? openingTimer;
    Timer? dismissTimer;
    Timer? recoveryTimer;

    void emit(String name, [AdError? error]) {
      onEvent?.call(
        RewardedPresentationEvent(
          name,
          error: error,
          elapsed: DateTime.now().difference(startedAt),
        ),
      );
    }

    void release() {
      openingTimer?.cancel();
      dismissTimer?.cancel();
      recoveryTimer?.cancel();
      RewardedPresentationGate.release(owner);
    }

    void settle(AdResult value, {required bool dispose}) {
      if (settled) return;
      settled = true;
      release();
      if (dispose) ad.dispose();
      if (!result.isCompleted) result.complete(value);
    }

    void settleFromDismiss() {
      settle(
        opened && earned ? AdResult.completed : AdResult.notCompleted,
        dispose: true,
      );
    }

    ad.fullScreenContentCallback = FullScreenContentCallback(
      onAdShowedFullScreenContent: (_) {
        if (settled) return;
        opened = true;
        openingTimer?.cancel();
        recoveryTimer?.cancel();
        recoveryTimer = null;
        emit('fullscreen opened');
        dismissTimer = Timer(dismissTimeout, () {
          if (settled) return;
          // The native controller may still be visible. Keep the lease until
          // a late native callback or the short recovery grace period; no
          // reward is possible on this path.
          emit('dismiss timeout');
          recoveryTimer = Timer(
            rewardedPresentationRecoveryTimeout,
            () => settle(AdResult.notCompleted, dispose: false),
          );
        });
      },
      onAdImpression: (_) {
        if (!settled) emit('impression received');
      },
      onAdWillDismissFullScreenContent: (_) {
        if (!settled) emit('will dismiss');
      },
      onAdFailedToShowFullScreenContent: (failedAd, error) {
        if (settled) {
          failedAd.dispose();
          return;
        }
        emit('failed to show', error);
        settle(AdResult.notCompleted, dispose: true);
      },
      onAdDismissedFullScreenContent: (dismissedAd) {
        if (settled) {
          dismissedAd.dispose();
          return;
        }
        emit('dismissed');
        settleFromDismiss();
      },
    );

    emit('show requested');
    // Start the watchdog before entering the plugin channel. The returned
    // Future is intentionally observed independently; older iOS plugin
    // versions can complete it after fullscreen callbacks.
    openingTimer = Timer(openingTimeout, () {
      if (settled || opened) return;
      emit('opening timeout');
      recoveryTimer = Timer(
        rewardedPresentationRecoveryTimeout,
        () => settle(AdResult.notCompleted, dispose: false),
      );
    });

    try {
      final showFuture = ad.show(
        onUserEarnedReward: (_, reward) {
          if (settled) return;
          earned = true;
          emit('reward earned');
          onReward?.call(reward);
        },
      );
      unawaited(
        showFuture.then<void>(
          (_) => emit('show Future returned'),
          onError: (Object error, StackTrace stack) {
            if (settled) return;
            emit('show Future failed');
            settle(AdResult.notCompleted, dispose: true);
          },
        ),
      );
    } catch (_) {
      emit('show Future failed');
      settle(AdResult.notCompleted, dispose: true);
    }

    return result.future;
  }
}
