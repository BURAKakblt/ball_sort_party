import 'dart:async';

import 'package:ball_sort_party/app.dart';
import 'package:ball_sort_party/core/widgets/game_button.dart';
import 'package:ball_sort_party/data/economy_config.dart';
import 'package:ball_sort_party/data/player_progress.dart';
import 'package:ball_sort_party/game/engine/failure_monitor.dart';
import 'package:ball_sort_party/game/engine/solver.dart';
import 'package:ball_sort_party/game/flame/ball_sort_game.dart';
import 'package:ball_sort_party/game/levels/level.dart';
import 'package:ball_sort_party/screens/game/game_screen.dart';
import 'package:ball_sort_party/screens/game/rescue_overlay.dart';
import 'package:ball_sort_party/services/rewarded_ad_service.dart';
import 'package:flame/game.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Solvable capacity-2 board where moving F (bottle 0) into the empty bottle
/// 3 leaves no valid move: ['B', 'BS', 'FS', 'F'].
const _trapLevel = Level(
  number: 1,
  par: 4,
  capacity: 2,
  layout: ['BF', 'BS', 'FS', ''],
);

/// Rewarded ad that always completes and credits like the real service.
class _FakeAds extends RewardedAdService {
  _FakeAds(this.progress);

  final PlayerProgress progress;
  int shown = 0;

  @override
  bool isReady(AdPlacement placement) => true;

  @override
  Future<AdResult> show(AdPlacement placement) async {
    shown++;
    return progress.grantLocalAdReward(placement.name)
        ? AdResult.completed
        : AdResult.notCompleted;
  }
}

class _Harness {
  _Harness(this.tester, this.progress, this.nav);

  final WidgetTester tester;
  final PlayerProgress progress;
  final GlobalKey<NavigatorState> nav;

  BallSortGame get game => tester
      .widget<GameWidget<BallSortGame>>(
        find.byType(GameWidget<BallSortGame>).last,
      )
      .game!;

  Future<void> tapBottle(int i) async {
    final origin = tester.getTopLeft(
      find.byType(GameWidget<BallSortGame>).last,
    );
    await tester.tapAt(origin + game.bottleRect(i).center);
    await tester.pump(const Duration(milliseconds: 50));
  }

  Future<void> settle() async {
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> tapText(String text) async {
    final exact = find.text(text);
    final finder = exact.evaluate().isNotEmpty
        ? exact.last
        : find
              .byWidgetPredicate(
                (w) => w is Text && (w.data ?? '').startsWith(text),
              )
              .first;
    await tester.ensureVisible(finder);
    await tester.tap(finder);
    await settle();
  }

  Future<void> fallIntoTrap() async {
    await tapBottle(0);
    await tapBottle(3);
    await settle();
  }

  RoundIconButton powerUp(String caption) => tester.widget<RoundIconButton>(
    find
        .byWidgetPredicate((w) => w is RoundIconButton && w.caption == caption)
        .last,
  );

  /// What a fresh app start would read from disk.
  Future<PlayerProgress> saved() async {
    await progress.flush();
    return PlayerProgress.load();
  }
}

Future<_Harness> _open(
  WidgetTester tester, {
  int lives = PlayerProgress.maxLives,
  BoardAnalyzer? analyzer,
  bool ads = false,
}) async {
  SharedPreferences.setMockInitialValues({});
  final p = await PlayerProgress.load();
  while (p.lives > lives) {
    p.loseLife();
  }
  tester.view.physicalSize = const Size(390, 844) * 3;
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  final nav = GlobalKey<NavigatorState>();
  await tester.pumpWidget(
    AppScope(
      progress: p,
      ads: ads ? _FakeAds(p) : null,
      child: MaterialApp(
        navigatorKey: nav,
        home: const Scaffold(body: Text('MENU')),
      ),
    ),
  );
  nav.currentState!.push(
    MaterialPageRoute<void>(
      builder: (_) => GameScreen(
        level: _trapLevel,
        analyzer: analyzer ?? BoardAnalyzer(check: BoardAnalyzer.syncCheck),
      ),
    ),
  );
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
  return _Harness(tester, p, nav);
}

void main() {
  testWidgets('the FAILED screen does not expose an undo rescue', (
    tester,
  ) async {
    final h = await _open(tester);
    await h.fallIntoTrap();
    expect(find.byType(RescueOverlay), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(RescueOverlay),
        matching: find.textContaining('GERİ AL'),
      ),
      findsNothing,
    );
  });

  testWidgets('FAILED: the board undo is disabled and a stale tap is ignored', (
    tester,
  ) async {
    final h = await _open(tester, lives: 1);
    await h.fallIntoTrap();
    expect(h.progress.lives, 0);
    expect(
      find.byWidgetPredicate(
        (w) => w is RoundIconButton && w.caption == 'Geri Al',
      ),
      findsNothing,
    );
    expect(h.game.engine.undo(), isNull); // stale callback cannot revive FAILED
    await h.settle();
    expect(h.progress.isLevelFailed(1), isTrue, reason: 'still FAILED');
    expect(h.game.engine.moveCount, 1);
    expect(h.progress.undos, EconomyConfig.startingUndos);
    expect(find.byType(RescueOverlay), findsOneWidget);
  });

  testWidgets('FAILED → system back (iOS swipe) ends the attempt', (
    tester,
  ) async {
    final h = await _open(tester);
    await h.fallIntoTrap();
    await h.nav.currentState!.maybePop();
    await h.settle();
    expect(find.text('MENU'), findsOneWidget);
    expect(h.progress.runFor(1), isNull);
    expect(h.progress.lives, PlayerProgress.maxLives - 1);
    final disk = await h.saved();
    expect(disk.runFor(1), isNull);
    expect(disk.lives, h.progress.lives);
  });

  testWidgets('FAILED at 0 lives → CAN YOK → ANA MENÜ ends the attempt', (
    tester,
  ) async {
    final h = await _open(tester, lives: 1);
    await h.fallIntoTrap();
    expect(h.progress.lives, 0);
    await h.tapText('CAN YOK');
    expect(find.text('CANIN BİTTİ!'), findsOneWidget);
    await h.tapText('ANA MENÜ');
    expect(find.text('MENU'), findsOneWidget);
    expect(h.progress.runFor(1), isNull, reason: 'Başla must not reopen it');
    expect(h.progress.canStartLevel(1), isFalse, reason: '0 lives');
    final disk = await h.saved();
    expect(disk.runFor(1), isNull);
    expect(disk.lives, 0);
  });

  testWidgets('a failure verdict arriving while leaving is ignored', (
    tester,
  ) async {
    final verdict = Completer<Solvability>();
    final h = await _open(
      tester,
      analyzer: BoardAnalyzer(check: (_) => verdict.future),
    );
    await h.tapBottle(1); // S → empty bottle: board still has moves
    await h.tapBottle(3);
    await h.settle();
    expect(h.game.engine.moveCount, 1);
    await tester.tap(find.byTooltip('Duraklat'));
    await h.settle();
    await tester.tap(find.text('ANA MENÜ'));
    await tester.pump(const Duration(milliseconds: 60)); // route animating
    verdict.complete(Solvability.unsolvable);
    await h.settle();
    expect(find.text('MENU'), findsOneWidget);
    expect(h.progress.lives, PlayerProgress.maxLives);
    expect(h.progress.runFor(1), isNull);
  });

  testWidgets('a won level at 0 lives cannot start a new attempt', (
    tester,
  ) async {
    final h = await _open(tester, lives: 1);
    h.progress.loseLife();
    expect(h.progress.lives, 0);
    for (final (from, to) in [(1, 3), (2, 3), (0, 2), (0, 1)]) {
      await h.tapBottle(from);
      await h.tapBottle(to);
      await h.settle();
    }
    for (var i = 0; i < 30; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.text('TEBRİKLER!'), findsOneWidget);
    await h.tapText('TEKRAR');
    await h.settle();
    expect(find.text('CANIN BİTTİ!'), findsOneWidget);
    await tester.pump(const Duration(seconds: 4));
  });

  testWidgets('FAILED → retry (double tap) opens one fresh attempt', (
    tester,
  ) async {
    final h = await _open(tester);
    await h.fallIntoTrap();
    final retry = find.text('TEKRAR DENE');
    await tester.tap(retry);
    await tester.tap(retry, warnIfMissed: false);
    await h.settle();
    expect(find.byType(RescueOverlay), findsNothing);
    expect(h.progress.lives, PlayerProgress.maxLives - 1);
    expect(h.game.engine.moveCount, 0);
    expect(h.game.engine.extraBottlesAdded, 0);
    expect(h.progress.runFor(1), isNull);
  });

  testWidgets('FAILED → coin rescue continues this attempt once', (
    tester,
  ) async {
    final h = await _open(tester);
    await h.fallIntoTrap();
    await h.tapText('200 ALTINLA KURTAR');
    await h.tapText('200 ALTINA AL');
    expect(find.byType(RescueOverlay), findsNothing);
    expect(h.game.engine.state.bottleCount, 5);
    expect(h.progress.coins, EconomyConfig.startingCoins - 200);
    expect(h.progress.lives, PlayerProgress.maxLives - 1);
    expect(h.powerUp('Geri Al').onPressed, isNotNull, reason: 'ACTIVE again');
    final disk = await h.saved();
    expect(disk.coins, h.progress.coins);
    expect(disk.lives, h.progress.lives);
    expect(disk.isLevelFailed(1), isFalse);
  });

  testWidgets('FAILED → ad rescue at 0 lives continues this attempt', (
    tester,
  ) async {
    final h = await _open(tester, lives: 1, ads: true);
    await h.fallIntoTrap();
    expect(h.progress.lives, 0);
    final bottles = h.progress.extraBottles;
    await h.tapText('REKLAMLA KURTAR');
    await h.settle();
    expect(find.byType(RescueOverlay), findsNothing);
    expect(h.game.engine.state.bottleCount, 5);
    expect(h.progress.isLevelFailed(1), isFalse);
    expect(h.progress.extraBottles, bottles, reason: 'no inventory leftover');
    expect(h.progress.lives, 0);
  });
}
