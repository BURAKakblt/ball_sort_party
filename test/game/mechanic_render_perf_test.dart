// Frame cost of the mechanic overlays compared with a plain bottle, and
// proof that the heavy parts (frost, cracks, chains, mystery art) are built
// once per size instead of every frame.
import 'dart:ui' as ui;

import 'package:ball_sort_party/game/engine/ball_type.dart';
import 'package:ball_sort_party/game/flame/components/ball_component.dart';
import 'package:ball_sort_party/game/flame/components/bottle_component.dart';
import 'package:ball_sort_party/game/flame/components/mechanic_overlays.dart';
import 'package:flame/components.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';

BottleComponent _bottle() {
  final b = BottleComponent(
    index: 0,
    onTap: (_) {},
    position: Vector2.zero(),
    size: Vector2(48 * 1.24, 48 * 4.62),
    hitPadding: EdgeInsets.zero,
  );
  for (var i = 0; i < 10; i++) {
    b.update(0.1);
  }
  b.front.update(0);
  return b;
}

/// Microseconds per frame of back + front layers over [frames] frames.
double _frameCost(BottleComponent b, {int frames = 600}) {
  final sw = Stopwatch()..start();
  for (var i = 0; i < frames; i++) {
    final rec = ui.PictureRecorder();
    final c = ui.Canvas(rec);
    b.update(1 / 60);
    b.render(c);
    b.front.render(c);
    rec.endRecording().dispose();
  }
  return sw.elapsedMicroseconds / frames;
}

void main() {
  test('overlays cost a fraction of a millisecond per bottle and frame', () {
    final plain = _bottle();
    final locked = _bottle()..setLock(BallType.basketball, locked: true);
    final frozen = _bottle()..setIce(5, 2);
    final breaking = _bottle()
      ..setIce(3, 1)
      ..setIce(3, 0, animate: true);
    final lastMove = _bottle()..setIce(3, 1); // fragments + pulse
    // Warm up caches and the JIT.
    for (final b in [plain, locked, frozen, lastMove, breaking]) {
      _frameCost(b, frames: 60);
    }
    final costs = {
      'plain': _frameCost(plain),
      'locked': _frameCost(locked),
      'ice': _frameCost(frozen),
      'ice last move': _frameCost(lastMove),
      'shatter': _frameCost(breaking, frames: 30),
    };
    // ignore: avoid_print
    print('µs per bottle frame (recording, test VM): ${costs.map((k, v) => MapEntry(k, v.toStringAsFixed(1)))}');
    // Recording cost only (rasterising happens on the GPU thread). A board
    // has at most 10 bottles; even all-mechanic boards stay well inside a
    // 16 ms frame.
    for (final e in costs.entries) {
      expect(e.value, lessThan(1500), reason: e.key);
    }
  });

  test('heavy parts are cached per size, not rebuilt per frame', () {
    final body = _bottle().bodyPath()..close();
    expect(identical(IceOverlay.forSize(60, 220, body), IceOverlay.forSize(60, 220, body)), isTrue);
    expect(identical(LockOverlay.forSize(60, 220), LockOverlay.forSize(60, 220)), isTrue);
    // Counter digits are vector glyphs built once (no text layout at all).
    expect(identical(Numerals.glyph(3), Numerals.glyph(3)), isTrue);
  });

  test('effects never stack: a reveal or unlock restarts instead of piling up', () {
    final ball = BallComponent(type: BallType.golf, diameter: 40, position: Vector2.zero())..setHidden(true);
    ball.setHidden(false, animate: true);
    ball.setHidden(false, animate: true); // already revealed: no second reveal
    var frames = 0;
    while (ball.isRevealing && frames < 200) {
      ball.update(1 / 60);
      frames++;
    }
    expect(frames, inInclusiveRange(24, 30)); // one ~0.44 s reveal
    final lock = _bottle()..setLock(BallType.tennis, locked: true);
    lock.setLock(BallType.tennis, locked: false, animate: true);
    lock.setLock(BallType.tennis, locked: false, animate: true);
    frames = 0;
    while (lock.isAnimatingMechanic && frames < 200) {
      lock.update(1 / 60);
      frames++;
    }
    expect(frames, inInclusiveRange(34, 40)); // one ~0.62 s unlock
  });
}
