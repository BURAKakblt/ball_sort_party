import 'package:app_tracking_transparency/app_tracking_transparency.dart';
import 'package:ball_sort_party/services/ad_consent_service.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final status in [
    TrackingStatus.authorized,
    TrackingStatus.denied,
    TrackingStatus.restricted,
    TrackingStatus.notDetermined,
  ]) {
    testWidgets('ATT respects $status and does not loop', (tester) async {
      final service = AdConsentService();
      addTearDown(service.dispose);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      var calls = 0;
      final result = service.resolveTracking(
        read: () async => status,
        request: () async {
          calls++;
          return TrackingStatus.notDetermined;
        },
      );
      for (var i = 0; i < 15; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      final undecided = status == TrackingStatus.notDetermined;
      expect(calls, undecided ? 2 : 0);
      expect(await result, !undecided);
    });
  }

  testWidgets('Wait for foreground and stop after denial', (tester) async {
    final service = AdConsentService();
    addTearDown(service.dispose);
    var calls = 0;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    final result = service.resolveTracking(
      read: () async => TrackingStatus.notDetermined,
      request: () async {
        calls++;
        return TrackingStatus.denied;
      },
    );
    await tester.pump();
    expect(calls, 0);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(calls, 1);
    expect(await result, isTrue);
  });
}
