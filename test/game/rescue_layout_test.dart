import 'package:ball_sort_party/game/engine/game_engine.dart';
import 'package:ball_sort_party/game/flame/ball_sort_game.dart';
import 'package:ball_sort_party/game/flame/components/ball_component.dart';
import 'package:ball_sort_party/game/levels/level_data.dart';
import 'package:flame/game.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final number in [36, 38]) {
    for (final size in [const Size(390, 720), const Size(820, 1050)]) {
      testWidgets('Rescue layout $number on $size', (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = size;
        addTearDown(tester.view.reset);
        final level = kLevels.singleWhere((l) => l.number == number);
        final game = BallSortGame(engine: GameEngine(level.createState()));
        await tester.pumpWidget(
          Directionality(
            textDirection: TextDirection.ltr,
            child: GameWidget<BallSortGame>(game: game),
          ),
        );
        for (var i = 0; i < 15; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        expect(game.addExtraBottle(), isTrue);
        await tester.pump(const Duration(milliseconds: 50));
        // Restoring the power-up bar shrinks the canvas during the slide.
        tester.view.physicalSize = Size(size.width, size.height - 110);
        for (var i = 0; i < 12; i++) {
          await tester.pump(const Duration(milliseconds: 50));
        }
        expect(game.size.y, closeTo(size.height - 110, 0.01));
        final balls = game.children.whereType<BallComponent>().toList();
        final state = game.engine.state;
        expect(state.bottleCount, level.layout.length + 1);
        for (var i = 0; i < state.bottleCount; i++) {
          final rect = game.bottleRect(i);
          final d = rect.width / 1.24;
          for (var j = 0; j < state.bottles[i].length; j++) {
            final y = rect.bottom - (j + 0.62) * d;
            final ball = balls.singleWhere(
              (b) => (b.position.x - rect.center.dx).abs() < 0.01 &&
                  (b.position.y - y).abs() < 0.01,
            );
            expect(ball.type, state.bottles[i][j]);
            expect(ball.size.x, closeTo(d, 0.01));
            balls.remove(ball);
          }
        }
        expect(balls, isEmpty);
      });
    }
  }

  test('A resize preserves one landing and one settlement', () {
    var landed = 0;
    var settled = 0;
    final ball = BallComponent(
      type: kLevels.first.createState().bottles.first.first,
      diameter: 32,
      position: Vector2.zero(),
    );
    ball.flyTo(
      liftPos: Vector2(0, 15),
      above: Vector2(100, 15),
      slot: Vector2(100, 200),
      onLand: () { landed++; },
      onSettled: () { settled++; },
    );
    ball.update(0.05);
    ball.placeAfterResize(Vector2(80, 150), selected: false);
    for (var i = 0; i < 60; i++) {
      ball.update(0.05);
    }
    expect(landed, 1);
    expect(settled, 1);
    expect(ball.position.x, closeTo(80, 0.01));
    expect(ball.position.y, closeTo(150, 0.01));
  });
}
