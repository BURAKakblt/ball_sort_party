import 'package:ball_sort_party/debug/mechanics_preview.dart' show previewBoards;
import 'package:ball_sort_party/game/engine/game_engine.dart';
import 'package:ball_sort_party/game/engine/mechanics.dart';
import 'package:ball_sort_party/game/flame/ball_sort_game.dart';
import 'package:ball_sort_party/game/levels/level.dart';
import 'package:flame/game.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

Level board(String title) => previewBoards.firstWhere((b) => b.title == title).level;

/// Mounts [level] on a real board and returns it with the recorded events.
Future<(BallSortGame, List<MechanicEvent>, List<(int, InvalidReason)>)> mount(
  WidgetTester tester,
  Level level, {
  Size size = const Size(390, 720),
  GameEngine? engine,
  bool reduceMotion = false,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);
  final events = <MechanicEvent>[];
  final blocked = <(int, InvalidReason)>[];
  final game = BallSortGame(
    engine: engine ?? GameEngine(level.createState()),
    reduceMotion: () => reduceMotion,
    hapticsEnabled: () => false,
    listener: BoardListener(onMechanic: events.add, onBlocked: (b, r) => blocked.add((b, r))),
  );
  await tester.pumpWidget(
    Directionality(textDirection: TextDirection.ltr, child: GameWidget<BallSortGame>(game: game)),
  );
  await frames(tester, 15);
  return (game, events, blocked);
}

Future<void> frames(WidgetTester tester, int n, [int ms = 50]) async {
  for (var i = 0; i < n; i++) {
    await tester.pump(Duration(milliseconds: ms));
  }
}

/// Every ball sits exactly in its slot and shows its state.
void expectBoardInSync(BallSortGame game) {
  final st = game.engine.state;
  for (var i = 0; i < st.bottleCount; i++) {
    final rect = game.bottleRect(i);
    final d = game.ballDiameter;
    for (var k = 0; k < st.bottles[i].length; k++) {
      final ball = game.ballAt(i, k);
      expect(ball.type, st.bottles[i][k]);
      expect(ball.hidden, st.isHidden(i, k), reason: 'ball $i.$k');
      expect(ball.position.x, closeTo(rect.center.dx, 0.01));
      expect(ball.position.y, closeTo(rect.bottom - d * 0.12 - d / 2 - k * d, 0.01), reason: 'ball $i.$k');
    }
  }
}

void main() {
  group('mystery ball visuals', () {
    testWidgets('a hidden ball never shows its real type before the reveal swap', (tester) async {
      final (game, events, _) = await mount(tester, board('Gizemli top'));
      final hidden = game.ballAt(0, 2);
      expect(hidden.hidden, isTrue);
      expect(hidden.showsMystery, isTrue);
      game
        ..tapBottle(0)
        ..tapBottle(2); // the ball above leaves
      expect(events, [MechanicEvent.reveal]);
      expect(hidden.isRevealing, isTrue);
      expect(hidden.showsMystery, isTrue); // swap happens mid-animation
      var swapped = 0.0;
      for (var t = 0; t < 600 && hidden.isRevealing; t += 20) {
        await tester.pump(const Duration(milliseconds: 20));
        if (!hidden.showsMystery && swapped == 0) swapped = t + 20.0;
      }
      expect(swapped, inInclusiveRange(140, 260));
      expect(hidden.isRevealing, isFalse);
      expect(hidden.showsMystery, isFalse);
      await frames(tester, 40); // landings with rebounds take ~1 s
      expectBoardInSync(game);
    });

    testWidgets('undo keeps it revealed and replays nothing; reloading never animates', (tester) async {
      final (game, events, _) = await mount(tester, board('Gizemli top'));
      game
        ..tapBottle(0)
        ..tapBottle(2);
      await frames(tester, 20);
      expect(game.undo(), isTrue);
      await frames(tester, 20);
      expect(game.ballAt(0, 2).hidden, isFalse);
      expect(game.ballAt(0, 2).isRevealing, isFalse);
      expect(events.where((e) => e == MechanicEvent.reveal), hasLength(1));
      expectBoardInSync(game);
      // A resumed attempt (same engine on a new board) draws known balls plainly.
      final (resumed, events2, _) = await mount(tester, board('Gizemli top'), engine: game.engine);
      expect(resumed.ballAt(0, 2).showsMystery, isFalse);
      expect(resumed.ballAt(0, 1).showsMystery, isTrue);
      expect(resumed.ballAt(0, 2).isRevealing, isFalse);
      expect(events2, isEmpty);
    });

    testWidgets('reduce motion reveals at once', (tester) async {
      final (game, events, _) = await mount(tester, board('Gizemli top'), reduceMotion: true);
      game
        ..tapBottle(0)
        ..tapBottle(2);
      expect(game.ballAt(0, 2).showsMystery, isFalse);
      expect(game.ballAt(0, 2).isRevealing, isFalse);
      expect(events, [MechanicEvent.reveal]);
    });
  });

  group('lock visuals', () {
    testWidgets('a locked bottle wobbles and explains; it opens when the key ball lands', (tester) async {
      final (game, events, blocked) = await mount(tester, board('Kilitli şişe'));
      final lock = game.bottleAt(4);
      expect(lock.locked, isTrue);
      game.tapBottle(4);
      expect(blocked, [(4, InvalidReason.locked)]);
      expect(events, [MechanicEvent.lockedTap]);
      expect(game.engine.moveCount, 0);
      game
        ..tapBottle(2)
        ..tapBottle(0); // last bowling ball
      expect(lock.locked, isTrue); // opens on landing, not on take-off
      await frames(tester, 14, 50);
      expect(lock.locked, isFalse);
      expect(lock.isAnimatingMechanic, isTrue);
      expect(events.last, MechanicEvent.unlock);
      await frames(tester, 16, 50);
      expect(lock.isAnimatingMechanic, isFalse);
      // Undo re-locks at once, without an animation.
      expect(game.undo(), isTrue);
      expect(lock.locked, isTrue);
      expect(lock.isAnimatingMechanic, isFalse);
      await frames(tester, 40); // landings with rebounds take ~1 s
      expectBoardInSync(game);
    });
  });

  group('ice visuals', () {
    testWidgets('each counted move cracks, the last one shatters, undo freezes again', (tester) async {
      final (game, events, blocked) = await mount(tester, board('Buzlu şişe'));
      final ice = game.bottleAt(3);
      expect(ice.iceRemaining, 3);
      game.tapBottle(3);
      expect(blocked, [(3, InvalidReason.frozen)]);
      game
        ..tapBottle(0)
        ..tapBottle(2);
      expect(ice.iceRemaining, 2);
      expect(events.last, MechanicEvent.iceCrack);
      await frames(tester, 12);
      game
        ..tapBottle(2)
        ..tapBottle(0);
      await frames(tester, 12);
      game
        ..tapBottle(0)
        ..tapBottle(2);
      expect(ice.iceRemaining, 0);
      expect(events.last, MechanicEvent.iceBreak);
      expect(ice.isAnimatingMechanic, isTrue);
      await frames(tester, 20);
      expect(ice.isAnimatingMechanic, isFalse);
      expect(game.undo(), isTrue);
      expect(ice.iceRemaining, 1);
      expect(ice.isAnimatingMechanic, isFalse);
      await frames(tester, 40); // landings with rebounds take ~1 s
      expectBoardInSync(game);
    });
  });

  testWidgets('rapid taps during animations keep balls, mechanics and engine in step', (tester) async {
    final (game, _, _) = await mount(tester, board('Üçü bir arada'));
    final taps = [0, 7, 1, 7, 7, 1, 3, 5, 4, 4, 6, 0, 2, 7, 5, 3, 3, 5, 1, 6, 2, 0];
    for (final t in taps) {
      game.tapBottle(t);
      await tester.pump(const Duration(milliseconds: 16));
    }
    while (game.engine.canUndo) {
      game.undo();
      await tester.pump(const Duration(milliseconds: 16));
    }
    await frames(tester, 40);
    expectBoardInSync(game);
    final st = game.engine.state;
    for (var i = 0; i < st.bottleCount; i++) {
      final m = st.modifiers[i];
      if (m is LockModifier) expect(game.bottleAt(i).locked, st.isBlocked(i));
      if (m is IceModifier) expect(game.bottleAt(i).iceRemaining, m.remaining(st));
    }
  });

  // Build 5 regression on mechanics boards: the rescue bottle is added
  // without a slide while the canvas shrinks back (power-up bar returns).
  for (final size in const [Size(375, 667), Size(390, 844), Size(440, 956), Size(834, 1194), Size(1032, 1376), Size(844, 390)]) {
    testWidgets('rescue bottle on a mechanics board keeps every ball in its slot on $size', (tester) async {
      final (game, _, _) = await mount(tester, board('Üçü bir arada'), size: size);
      game
        ..tapBottle(0)
        ..tapBottle(7);
      await frames(tester, 20);
      expect(game.addRescueBottle(), isTrue);
      await tester.pump(const Duration(milliseconds: 50));
      tester.view.physicalSize = Size(size.width, size.height - 110);
      await frames(tester, 40); // landings with rebounds take ~1 s
      expectBoardInSync(game);
      final st = game.engine.state;
      expect(game.bottleAt(4).iceRemaining, (st.modifiers[4]! as IceModifier).remaining(st));
      expect(game.bottleAt(6).locked, isTrue);
      for (var i = 0; i < st.bottleCount; i++) {
        final r = game.bottleRect(i);
        expect(r.left, greaterThanOrEqualTo(0));
        expect(r.right, lessThanOrEqualTo(game.size.x));
        expect(r.top - game.ballDiameter * 0.3, greaterThanOrEqualTo(0), reason: 'badge/lock room above bottle $i');
      }
    });
  }
}
