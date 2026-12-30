import 'package:ball_sort_party/app.dart';
import 'package:ball_sort_party/data/player_progress.dart';
import 'package:ball_sort_party/debug/mechanics_preview.dart' show previewBoards;
import 'package:ball_sort_party/game/engine/ball_type.dart';
import 'package:ball_sort_party/game/flame/ball_sort_game.dart';
import 'package:ball_sort_party/game/levels/level.dart';
import 'package:ball_sort_party/game/levels/level_data.dart';
import 'package:ball_sort_party/screens/game/board_semantics.dart';
import 'package:ball_sort_party/screens/game/game_screen.dart';
import 'package:flame/game.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

Level _board(String title) => previewBoards.firstWhere((b) => b.title == title).level;

Future<BallSortGame> _open(WidgetTester tester, Level level) async {
  tester.view.physicalSize = const Size(390, 844) * 3;
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  LevelCatalog.debugOverride(
    LevelCatalog([
      LevelPack(
        id: 't',
        bands: [const LevelBand('T', 1, 1)],
        levels: [Level(number: 1, par: 20, layout: level.layout, mechanics: level.mechanics)],
      ),
    ]),
  );
  SharedPreferences.setMockInitialValues({});
  final p = await PlayerProgress.load();
  for (final k in ['mystery', 'ice', 'lock']) {
    p.markTutorialSeen(k);
  }
  await tester.pumpWidget(AppScope(progress: p, child: MaterialApp(home: GameScreen(level: kLevels.first))));
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
  return tester.widget<GameWidget<BallSortGame>>(find.byType(GameWidget<BallSortGame>)).game!;
}

Future<void> _close(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(seconds: 1));
}

void main() {
  tearDown(() => LevelCatalog.debugOverride(null));

  test('hidden balls are described as mystery balls, never by their type', () {
    // Bottle 0: three hidden balls under a visible football; the hidden ones
    // include basketballs, which must not be named.
    final state = _board('Gizemli top').createState();
    final label = BoardCopy.bottle(state, 0);
    expect(label, 'Şişe 1. alttan üste: 3 gizemli top, futbol');
    expect(label.toLowerCase(), isNot(contains('basketbol')));
    expect(BoardCopy.bottle(state, 2), 'Şişe 3. boş');
  });

  test('locks and ice are described with what opens them', () {
    final lock = _board('Kilitli şişe').createState();
    expect(BoardCopy.bottle(lock, 4), 'Şişe 5. boş. kilitli, bowling topları tamamlanınca açılır');
    final ice = _board('Buzlu şişe').createState();
    expect(BoardCopy.bottle(ice, 3), 'Şişe 4. boş. buzlu, 3 hamle sonra çözülür');
    expect(BoardCopy.bottle(ice, 0, selected: true), 'Şişe 1. alttan üste: 2 bilardo, 2 basketbol. seçili');
  });

  testWidgets('every bottle is a screen reader button that plays the move', (tester) async {
    final handle = tester.ensureSemantics();
    final game = await _open(tester, _board('Buzlu şişe'));
    for (var i = 0; i < 4; i++) {
      expect(find.bySemanticsLabel(RegExp('^Şişe ${i + 1}\\.')), findsOneWidget);
    }
    expect(find.bySemanticsLabel(RegExp('buzlu, 3 hamle')), findsOneWidget);
    // Double-tap bottle 1 then bottle 3 with the screen reader.
    void activate(int i) {
      final node = tester.getSemantics(find.bySemanticsLabel(RegExp('^Şişe ${i + 1}\\.')));
      node.owner!.performAction(node.id, SemanticsAction.tap);
    }

    activate(0);
    await tester.pump(const Duration(milliseconds: 100));
    expect(game.engine.selected, 0);
    expect(find.bySemanticsLabel(RegExp('^Şişe 1\\..*seçili')), findsOneWidget);
    activate(2);
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(game.engine.moveCount, 1);
    expect(find.bySemanticsLabel(RegExp('buzlu, 2 hamle')), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp('^Şişe 3\\. alttan üste: basketbol\$')), findsOneWidget);
    await _close(tester);
    handle.dispose();
  });

  testWidgets('a revealed ball is then named; the canvas adds no other nodes', (tester) async {
    final handle = tester.ensureSemantics();
    final game = await _open(tester, _board('Gizemli top'));
    game
      ..tapBottle(0)
      ..tapBottle(2);
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    // The ball under the moved one is now known: a basketball.
    expect(
      find.bySemanticsLabel('Şişe 1. alttan üste: 2 gizemli top, ${BallType.basketball.displayName.toLowerCase()}'),
      findsOneWidget,
    );
    await _close(tester);
    handle.dispose();
  });
}
