import 'package:ball_sort_party/app.dart';
import 'package:ball_sort_party/data/economy_config.dart';
import 'package:ball_sort_party/data/player_progress.dart';
import 'package:ball_sort_party/economy/economy_service.dart';
import 'package:ball_sort_party/screens/shop/shop_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../data/persistence_test.dart' show MemoryStore;
import 'economy_service_test.dart' show FakeServer;

void main() {
  testWidgets('server economy offline: the shop never shows a fake purchase', (tester) async {
    final now = DateTime(2026, 11, 29, 12);
    final p = PlayerProgress.withStore(MemoryStore(), clock: () => now);
    final server = FakeServer(() => now);
    final economy = EconomyService(progress: p, autoFlush: false);
    await tester.runAsync(() => economy.attach(server, 'uid-1', progressSynced: true));
    expect(p.serverEconomy, isTrue);
    server.online = false;

    tester.view.physicalSize = const Size(430, 932) * 3;
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      AppScope(progress: p, economy: economy, child: const MaterialApp(home: Scaffold(body: ShopScreen()))),
    );
    await tester.tap(find.text('${EconomyConfig.shufflePrice}').first);
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pump();

    expect(find.textContaining('Bağlantı yok'), findsOneWidget);
    expect(find.text('1 karıştırma eklendi'), findsNothing);
    expect(p.coins, 200);
    expect(p.shuffles, 3);
    await tester.pump(const Duration(seconds: 4)); // let the toast expire
  });
}
