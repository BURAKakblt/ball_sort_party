// Golden tests for the 1.1 balls and mechanic visuals (no text → stable).
// Regenerate after an intended visual change:
//   flutter test --update-goldens test/goldens
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:ball_sort_party/game/engine/ball_type.dart';
import 'package:ball_sort_party/game/flame/components/ball_component.dart';
import 'package:ball_sort_party/game/flame/components/bottle_component.dart';
import 'package:ball_sort_party/game/render/ball_painter.dart';
import 'package:flame/components.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const _bg = Color(0xFF1E1A5E);
const _newTypes = [BallType.bowling, BallType.golf, BallType.billiards, BallType.americanFootball];

Widget _frame(Size size, Widget child) => Directionality(
  textDirection: TextDirection.ltr,
  child: Center(
    child: RepaintBoundary(
      child: SizedBox(width: size.width, height: size.height, child: ColoredBox(color: _bg, child: child)),
    ),
  ),
);

/// One bottle as the board draws it, with a mechanic state set up by [setup]
/// and [seconds] of animation advanced.
class _Bottle extends CustomPainter {
  _Bottle(this.types, {this.setup, this.hidden = const {}, this.reveal, this.seconds = 2});

  final List<BallType> types;
  final void Function(BottleComponent b)? setup;
  final Set<int> hidden;
  final double? reveal; // seconds into a reveal of the top-most hidden ball
  final double seconds;

  @override
  void paint(Canvas canvas, Size size) {
    const d = 40.0;
    final bottle = BottleComponent(
      index: 0,
      onTap: (_) {},
      position: Vector2((size.width - d * 1.24) / 2, 34),
      size: Vector2(d * 1.24, d * 4.62),
      hitPadding: EdgeInsets.zero,
    );
    for (var i = 0; i < 10; i++) {
      bottle.update(0.1);
    }
    setup?.call(bottle);
    for (var t = 0.0; t < seconds - 1e-9; t += 0.02) {
      bottle.update(0.02);
    }
    bottle.front.update(0);
    void at(PositionComponent c, void Function() draw) {
      canvas.save();
      canvas.translate(c.position.x - c.size.x * c.anchor.x, c.position.y - c.size.y * c.anchor.y);
      draw();
      canvas.restore();
    }

    at(bottle, () => bottle.render(canvas));
    for (var k = 0; k < types.length; k++) {
      final ball = BallComponent(
        type: types[k],
        diameter: d,
        position: Vector2(bottle.position.x + bottle.size.x / 2, 34 + bottle.size.y - d * 0.12 - d / 2 - k * d),
      )..setHidden(hidden.contains(k));
      final r = reveal;
      if (r != null && hidden.contains(k) && k == hidden.reduce(math.max)) {
        ball.setHidden(false, animate: true);
        ball.update(r);
      }
      at(ball, () => ball.render(canvas));
    }
    at(bottle.front, () => bottle.front.render(canvas));
  }

  @override
  bool shouldRepaint(_Bottle old) => true;
}

Widget _row(List<CustomPainter> painters) => Row(
  children: [for (final p in painters) Expanded(child: SizedBox.expand(child: CustomPaint(painter: p)))],
);

void main() {
  testWidgets('new sport balls and the mystery ball', (tester) async {
    Widget mystery(double s) => SizedBox(width: s, height: s, child: CustomPaint(painter: _MysteryPainter()));
    await tester.pumpWidget(
      _frame(
        const Size(420, 190),
        Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
              children: [for (final t in _newTypes) BallView(t, size: 72), mystery(72)],
            ),
            const SizedBox(height: 8),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
              children: [
                for (final t in BallType.values) BallView(t, size: 26, shadow: false),
                mystery(26),
              ],
            ),
          ],
        ),
      ),
    );
    await expectLater(find.byType(RepaintBoundary).first, matchesGoldenFile('balls_v11.png'));
  });

  testWidgets('locked bottle and ice stages (4 → 1 moves left)', (tester) async {
    const balls = [BallType.golf, BallType.bowling, BallType.billiards];
    await tester.pumpWidget(
      _frame(
        const Size(460, 270),
        _row([
          _Bottle(balls, setup: (b) => b.setLock(BallType.basketball, locked: true)),
          for (final left in [4, 3, 2, 1]) _Bottle(balls, setup: (b) => b.setIce(4, left)),
        ]),
      ),
    );
    await expectLater(find.byType(RepaintBoundary).first, matchesGoldenFile('mechanic_bottles.png'));
  });

  testWidgets('animation frames: reveal, unlock, ice shatter', (tester) async {
    const balls = [BallType.americanFootball, BallType.tennis, BallType.golf];
    await tester.pumpWidget(
      _frame(
        const Size(560, 270),
        _row([
          _Bottle(balls, hidden: const {0, 1}),
          _Bottle(balls, hidden: const {0, 1}, reveal: 0.12),
          _Bottle(balls, hidden: const {0, 1}, reveal: 0.3),
          _Bottle(balls, seconds: 0.25, setup: (b) {
            b.setLock(BallType.basketball, locked: true);
            b.setLock(BallType.basketball, locked: false, animate: true);
          }),
          _Bottle(balls, seconds: 0.18, setup: (b) {
            b.setIce(3, 1);
            b.setIce(3, 0, animate: true);
          }),
        ]),
      ),
    );
    await expectLater(find.byType(RepaintBoundary).first, matchesGoldenFile('mechanic_animations.png'));
  });

  testWidgets('all nine balls stay distinguishable at a crowded 22 px', (tester) async {
    // Average colour + texture (luminance spread) of each ball at board size
    // on a crowded iPhone SE board. Every pair must differ clearly.
    final features = <BallType, List<double>>{};
    await tester.runAsync(() async {
      for (final t in BallType.values) {
        features[t] = await _features((c) => BallArt.draw(c, t, 10.5));
      }
      features[BallType.values.first] = features[BallType.values.first]!;
    });
    final mystery = await tester.runAsync(() => _features((c) => BallArt.drawMystery(c, 10.5)));
    final all = {...features.map((k, v) => MapEntry(k.name, v)), 'mystery': mystery!};
    final names = all.keys.toList();
    var closest = double.infinity;
    var pair = '';
    for (var i = 0; i < names.length; i++) {
      for (var j = i + 1; j < names.length; j++) {
        final a = all[names[i]]!, b = all[names[j]]!;
        var dist = 0.0;
        for (var k = 0; k < a.length; k++) {
          dist += (a[k] - b[k]) * (a[k] - b[k]);
        }
        dist = math.sqrt(dist);
        if (dist < closest) {
          closest = dist;
          pair = '${names[i]} / ${names[j]}';
        }
      }
    }
    // Threshold: the closest pair of the five 1.0 balls (already approved
    // by players) is the reference; new balls may not come closer than 70 %.
    final classic = BallType.classic.map((t) => features[t]!).toList();
    var classicClosest = double.infinity;
    for (var i = 0; i < classic.length; i++) {
      for (var j = i + 1; j < classic.length; j++) {
        var dist = 0.0;
        for (var k = 0; k < classic[i].length; k++) {
          dist += (classic[i][k] - classic[j][k]) * (classic[i][k] - classic[j][k]);
        }
        classicClosest = math.min(classicClosest, math.sqrt(dist));
      }
    }
    // ignore: avoid_print
    print('closest pair: $pair = ${closest.toStringAsFixed(1)} (classic closest ${classicClosest.toStringAsFixed(1)})');
    expect(closest, greaterThan(classicClosest * 0.7), reason: pair);
  });
}

/// Mean R, G, B and luminance spread inside the ball, at 22 × 22 px.
Future<List<double>> _features(void Function(Canvas c) draw) async {
  final rec = ui.PictureRecorder();
  final c = Canvas(rec)..drawColor(_bg, BlendMode.src);
  c.translate(11, 11);
  draw(c);
  final img = await rec.endRecording().toImage(22, 22);
  final data = (await img.toByteData())!;
  var r = 0.0, g = 0.0, b = 0.0, n = 0;
  final lum = <double>[];
  for (var y = 0; y < 22; y++) {
    for (var x = 0; x < 22; x++) {
      if ((x - 10.5) * (x - 10.5) + (y - 10.5) * (y - 10.5) > 8 * 8) continue;
      final i = (y * 22 + x) * 4;
      final pr = data.getUint8(i).toDouble(), pg = data.getUint8(i + 1).toDouble(), pb = data.getUint8(i + 2).toDouble();
      r += pr;
      g += pg;
      b += pb;
      lum.add(0.3 * pr + 0.59 * pg + 0.11 * pb);
      n++;
    }
  }
  final mean = lum.reduce((a, c) => a + c) / lum.length;
  final spread = math.sqrt(lum.map((l) => (l - mean) * (l - mean)).reduce((a, c) => a + c) / lum.length);
  return [r / n, g / n, b / n, spread * 2];
}

class _MysteryPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    canvas.translate(size.width / 2, size.height / 2);
    BallArt.drawMystery(canvas, size.width / 2);
  }

  @override
  bool shouldRepaint(_MysteryPainter old) => false;
}
