// Close-ups of the mechanic art at board sizes, for visual review. Writes
// PNGs to artifacts/visual-review/ (git-ignored). Run on demand:
//
//   flutter test tool/visual_review/closeups_test.dart
import 'dart:io';
import 'dart:ui' as ui;

import 'package:ball_sort_party/game/engine/ball_type.dart';
import 'package:ball_sort_party/game/flame/components/ball_component.dart';
import 'package:ball_sort_party/game/flame/components/bottle_component.dart';
import 'package:flame/components.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';

/// Draws one bottle with [types] and a mechanic set up by [setup], at ball
/// diameter [d], with its top-left at [at].
void _bottle(
  Canvas canvas,
  Offset at,
  double d,
  List<BallType> types, {
  void Function(BottleComponent b)? setup,
  double seconds = 2,
}) {
  final bottle = BottleComponent(
    index: 0,
    onTap: (_) {},
    position: Vector2(at.dx, at.dy),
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
  void draw(PositionComponent c, void Function() paint) {
    canvas.save();
    canvas.translate(c.position.x - c.size.x * c.anchor.x, c.position.y - c.size.y * c.anchor.y);
    paint();
    canvas.restore();
  }

  draw(bottle, () => bottle.render(canvas));
  for (var k = 0; k < types.length; k++) {
    final ball = BallComponent(
      type: types[k],
      diameter: d,
      position: Vector2(at.dx + bottle.size.x / 2, at.dy + bottle.size.y - d * 0.12 - d / 2 - k * d),
    );
    draw(ball, () => ball.render(canvas));
  }
  draw(bottle.front, () => bottle.front.render(canvas));
}

Future<void> _save(String name, Size size, double scale, void Function(Canvas c) paint) async {
  final rec = ui.PictureRecorder();
  final c = Canvas(rec)
    ..scale(scale)
    ..drawColor(const Color(0xFF1E1A5E), BlendMode.src);
  paint(c);
  final img = await rec.endRecording().toImage((size.width * scale).round(), (size.height * scale).round());
  final png = await img.toByteData(format: ui.ImageByteFormat.png);
  Directory('artifacts/visual-review').createSync(recursive: true);
  File('artifacts/visual-review/$name.png').writeAsBytesSync(png!.buffer.asUint8List());
}

void main() {
  const balls = [BallType.golf, BallType.bowling, BallType.billiards];
  for (final (name, d) in [('large', 44.0), ('se_crowded', 24.0)]) {
    test('ice stages and lock, $name', () async {
      final step = d * 1.24 + d * 0.8;
      await _save('closeup_${name}__ice_lock', Size(step * 6 + d, d * 5.6), 3, (c) {
        var x = d * 0.5;
        _bottle(c, Offset(x, d * 0.6), d, balls, setup: (b) => b.setLock(BallType.basketball, locked: true));
        for (final left in [3, 2, 1]) {
          x += step;
          _bottle(c, Offset(x, d * 0.6), d, balls, setup: (b) => b.setIce(3, left));
        }
        x += step;
        _bottle(c, Offset(x, d * 0.6), d, balls, seconds: 0.18, setup: (b) {
          b.setIce(3, 1);
          b.setIce(3, 0, animate: true);
        });
        x += step;
        _bottle(c, Offset(x, d * 0.6), d, const [BallType.americanFootball, BallType.tennis, BallType.americanFootball, BallType.golf]);
      });
    });
  }

  test('key balls in the padlock, every type, crowded size', () async {
    const d = 24.0;
    final step = d * 1.24 + d * 0.5;
    await _save('closeup_lock_keys', Size(step * BallType.values.length + d, d * 2.2), 4, (c) {
      for (var i = 0; i < BallType.values.length; i++) {
        _bottle(c, Offset(d * 0.5 + i * step, d * 0.4), d, const [], setup: (b) => b.setLock(BallType.values[i], locked: true));
      }
    });
  });
}
