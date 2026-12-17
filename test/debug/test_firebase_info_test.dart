import 'package:ball_sort_party/app.dart';
import 'package:ball_sort_party/build_identity.dart';
import 'package:ball_sort_party/cloud/sync_outbox.dart';
import 'package:ball_sort_party/cloud/sync_service.dart';
import 'package:ball_sort_party/data/player_progress.dart';
import 'package:ball_sort_party/data/progress_store.dart';
import 'package:ball_sort_party/screens/settings/settings_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('Firebase test identity card is compile-time isolated', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final progress = await PlayerProgress.load();
    final sync = SyncService(
      progress: progress,
      outbox: SyncOutbox(SharedPreferencesStore(prefs)),
      autoSync: false,
    );
    sync.setFirebaseIdentity(
      projectId: 'ball-sort-party-prod',
      appName: 'production',
      bundleId: 'com.ballsortparty.ballSortParty.test',
    );

    await tester.pumpWidget(
      AppScope(
        progress: progress,
        sync: sync,
        child: const MaterialApp(home: SettingsScreen()),
      ),
    );
    await tester.pump();

    final card = find.text('TEST UYGULAMASI — FIREBASE KİMLİĞİ');
    if (BuildIdentity.isIsolatedTestApp) {
      expect(card, findsOneWidget);
      expect(find.text('ball-sort-party-prod'), findsOneWidget);
      expect(
        find.text('com.ballsortparty.ballSortParty.test'),
        findsOneWidget,
      );
    } else {
      expect(card, findsNothing);
    }
  });
}
