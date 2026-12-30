import 'package:ball_sort_party/app.dart';
import 'package:ball_sort_party/data/player_progress.dart';
import 'package:ball_sort_party/debug/mechanics_preview.dart' show previewBoards;
import 'package:ball_sort_party/game/flame/ball_sort_game.dart';
import 'package:ball_sort_party/game/levels/level.dart';
import 'package:ball_sort_party/game/levels/level_data.dart';
import 'package:ball_sort_party/screens/game/game_screen.dart';
import 'package:ball_sort_party/screens/game/mechanic_tutorial.dart';
import 'package:flame/game.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// [level] installed as level 1 of a one-level catalog.
LevelCatalog _catalogWith(Level level) => LevelCatalog([
  LevelPack(
    id: 'test',
    bands: [const LevelBand('Test', 1, 1)],
    levels: [Level(number: 1, par: 20, layout: level.layout, mechanics: level.mechanics)],
  ),
]);

Future<void> _open(WidgetTester tester, PlayerProgress p) async {
  tester.view.physicalSize = const Size(390, 844) * 3;
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(AppScope(progress: p, child: MaterialApp(home: GameScreen(level: kLevels.first))));
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Future<void> _close(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(seconds: 1));
}

void main() {
  tearDown(() => LevelCatalog.debugOverride(null));

  testWidgets('each mechanic card shows once, in order, and never again', (tester) async {
    LevelCatalog.debugOverride(_catalogWith(previewBoards.firstWhere((b) => b.title == 'Üçü bir arada').level));
    SharedPreferences.setMockInitialValues({});
    final p = await PlayerProgress.load();
    await _open(tester, p);
    for (final kind in ['mystery', 'ice', 'lock']) {
      expect(find.text(MechanicCopy.tutorials[kind]!.title), findsOneWidget, reason: kind);
      expect(find.text(MechanicCopy.tutorials[kind]!.message), findsOneWidget);
      await tester.tap(find.text(MechanicCopy.gotIt));
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(p.hasSeenTutorial(kind), isTrue);
    }
    expect(find.text(MechanicCopy.gotIt), findsNothing);
    await _close(tester);

    // The choice is saved: a new session (reloaded save) shows nothing.
    await tester.pump(); // let the save write finish
    final reloaded = await PlayerProgress.load();
    expect(['mystery', 'ice', 'lock'].every(reloaded.hasSeenTutorial), isTrue);
    await _open(tester, reloaded);
    expect(find.text(MechanicCopy.gotIt), findsNothing);
    await _close(tester);
  });

  testWidgets('a mechanic is taught where it first appears, whatever the level number', (tester) async {
    LevelCatalog.debugOverride(_catalogWith(previewBoards.firstWhere((b) => b.title == 'Buzlu şişe').level));
    SharedPreferences.setMockInitialValues({});
    final p = await PlayerProgress.load()..markTutorialSeen('mystery');
    await _open(tester, p);
    expect(find.text(MechanicCopy.tutorials['ice']!.title), findsOneWidget);
    expect(find.text(MechanicCopy.tutorials['mystery']!.title), findsNothing);
    // Dismissing by tapping outside also counts as seen.
    await tester.tapAt(const Offset(8, 8));
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(p.hasSeenTutorial('ice'), isTrue);
    await _close(tester);
  });

  testWidgets('levels without mechanics show no card', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final p = await PlayerProgress.load();
    await _open(tester, p);
    expect(find.text(MechanicCopy.gotIt), findsNothing);
    await _close(tester);
  });

  testWidgets('a tap on a locked bottle explains its key in words', (tester) async {
    LevelCatalog.debugOverride(_catalogWith(previewBoards.firstWhere((b) => b.title == 'Kilitli şişe').level));
    SharedPreferences.setMockInitialValues({});
    final p = await PlayerProgress.load()..markTutorialSeen('lock');
    await _open(tester, p);
    final board = tester.widget<GameWidget<BallSortGame>>(find.byType(GameWidget<BallSortGame>)).game!;
    board.tapBottle(4);
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('Bowling toplarını tamamlayarak kilidi aç!'), findsOneWidget);
    expect(p.lives, PlayerProgress.maxLives);
    await _close(tester);
  });
}
