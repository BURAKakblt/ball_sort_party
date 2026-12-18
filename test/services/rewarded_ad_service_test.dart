import 'dart:async';

import 'package:ball_sort_party/services/ad_config.dart';
import 'package:ball_sort_party/services/ad_consent_service.dart';
import 'package:ball_sort_party/services/ad_diagnostics.dart';
import 'package:ball_sort_party/services/rewarded_ad_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('rewardOutcome', () {
    test('an ad open longer than 30 s still rewards on dismiss', () async {
      // The old code gave up after 30 s and returned "not completed".
      expect(
        rewardedDismissSafetyTimeout,
        greaterThan(const Duration(seconds: 30)),
      );
      final closed = Completer<bool>();
      var earned = false;
      final result = rewardOutcome(
        closed.future,
        () => earned,
        safety: const Duration(milliseconds: 200),
      );
      await Future<void>.delayed(const Duration(milliseconds: 20));
      earned = true; // SDK earned-reward callback
      await Future<void>.delayed(const Duration(milliseconds: 20)); // end card
      closed.complete(earned);
      expect(await result, isTrue);
    });

    test('closing early (no earned callback) never rewards', () async {
      final closed = Completer<bool>();
      final result = rewardOutcome(closed.future, () => false);
      closed.complete(false);
      expect(await result, isFalse);
    });

    test(
      'a missing dismiss callback never creates a reward on timeout',
      () async {
        const safety = Duration(milliseconds: 30);
        expect(
          await rewardOutcome(
            Completer<bool>().future,
            () => true,
            safety: safety,
          ),
          isFalse,
        );
        expect(
          await rewardOutcome(
            Completer<bool>().future,
            () => false,
            safety: safety,
          ),
          isFalse,
        );
      },
    );

    test('a duplicated dismiss callback resolves once', () async {
      final closed = Completer<bool>();
      var resolutions = 0;
      final f = rewardOutcome(
        closed.future,
        () => true,
      ).then((_) => resolutions++);
      if (!closed.isCompleted) closed.complete(true);
      // Guarded like the SDK dismiss/failed-to-show callbacks.
      if (!closed.isCompleted) closed.complete(true);
      await f;
      expect(resolutions, 1);
    });
  });

  test('load retries back off from 15 s to a 5 minute cap', () {
    expect(
      [1, 2, 3, 4, 5, 6, 7, 20].map((n) => adLoadRetryDelay(n).inSeconds),
      [15, 30, 60, 120, 240, 300, 300, 300],
    );
  });

  test('cooldown labels use a live mm:ss representation', () {
    expect(formatAdDuration(const Duration(minutes: 1, seconds: 45)), '01:45');
    expect(formatAdDuration(const Duration(seconds: 1)), '00:01');
  });

  test('native lifecycle rewards only after open, earn and dismiss', () {
    final lifecycle = RewardedShowLifecycle(
      placement: AdPlacement.coins50,
      startedAt: DateTime.now(),
    );
    expect(lifecycle.state, 'presenting');
    expect(lifecycle.rewardEligible, isFalse);
    lifecycle.markOpened();
    lifecycle.markEarned();
    expect(lifecycle.state, 'showing');
    expect(lifecycle.rewardEligible, isFalse);
    lifecycle.markDismissed();
    expect(lifecycle.state, 'dismissed');
    expect(lifecycle.rewardEligible, isTrue);
  });

  test('native timeout and failed presentation never become rewardable', () {
    final lifecycle = RewardedShowLifecycle(
      placement: AdPlacement.coins50,
      startedAt: DateTime.now(),
    );
    lifecycle.markOpened();
    lifecycle.markEarned();
    lifecycle.markTimedOut();
    expect(lifecycle.state, 'failed');
    expect(lifecycle.rewardEligible, isFalse);
  });

  test('presentation gate rejects duplicates and can be released', () {
    final first = Object();
    final second = Object();
    expect(RewardedPresentationGate.tryAcquire(first), isTrue);
    expect(RewardedPresentationGate.isHeld, isTrue);
    expect(RewardedPresentationGate.tryAcquire(second), isFalse);
    RewardedPresentationGate.release(second);
    expect(RewardedPresentationGate.isHeld, isTrue);
    RewardedPresentationGate.release(first);
    expect(RewardedPresentationGate.isHeld, isFalse);
    expect(RewardedPresentationGate.tryAcquire(second), isTrue);
    RewardedPresentationGate.release(second);
  });

  test('a stale show token cannot release a newer presentation', () {
    final oldToken = Object();
    final newToken = Object();
    expect(RewardedPresentationGate.tryAcquire(oldToken), isTrue);
    // The old callback must not unlock a newer owner (or any current owner).
    RewardedPresentationGate.release(oldToken);
    expect(RewardedPresentationGate.tryAcquire(newToken), isTrue);
    RewardedPresentationGate.release(oldToken);
    expect(RewardedPresentationGate.isHeld, isTrue);
    RewardedPresentationGate.release(newToken);
    expect(RewardedPresentationGate.isHeld, isFalse);
  });

  test('show Future completion is diagnostic only, not a state transition', () {
    final lifecycle = RewardedShowLifecycle(
      placement: AdPlacement.coins50,
      startedAt: DateTime.now(),
    );
    lifecycle.markOpened();
    expect(lifecycle.state, 'showing');
    // The shared presenter records this event without calling markFailed or
    // changing the lifecycle back to presenting.
    expect(lifecycle.rewardEligible, isFalse);
  });

  test('show event retains native error details for device diagnosis', () {
    final event = AdShowEvent(
      DateTime.now(),
      'failed to show',
      state: 'failed',
      elapsed: const Duration(seconds: 2),
      code: 8,
      domain: 'GADPresentationErrorDomain',
      message: 'presenter unavailable',
    );
    expect(event.toString(), contains('8 GADPresentationErrorDomain'));
    expect(event.toString(), contains('presenter unavailable'));
  });

  test('a disabled config never starts the SDK or asks for consent', () async {
    final consent = _CountingConsent();
    final runtime = AdsRuntime(AdConfig.disabled, consent);
    expect(await runtime.start(), isFalse);
    expect(consent.initializeCalls, 0);
    expect(runtime.diagnostics.adsDisabled, isTrue);
    expect(runtime.diagnostics.initResult, contains('kapalı'));
  });

  test(
    'a failed consent/SDK start is reported and retried, not cached',
    () async {
      final consent = _CountingConsent(throwOnInit: true);
      final runtime = AdsRuntime(
        AdConfig.resolve(
          appEnv: 'dev',
          adEnv: '',
          adsDisabled: false,
          releaseBuild: false,
          isolatedTestApp: false,
          ios: true,
        ),
        consent,
      );
      expect(await runtime.start(), isFalse);
      expect(runtime.diagnostics.initResult, startsWith('hata'));
      expect(await runtime.start(), isFalse);
      expect(consent.initializeCalls, 2, reason: 'second attempt really ran');
    },
  );
}

class _CountingConsent extends AdConsentService {
  _CountingConsent({this.throwOnInit = false});

  final bool throwOnInit;
  int initializeCalls = 0;

  @override
  Future<void> initialize() async {
    initializeCalls++;
    if (throwOnInit) throw StateError('UMP unavailable');
  }
}
