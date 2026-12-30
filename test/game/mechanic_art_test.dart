import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:ball_sort_party/game/flame/components/bottle_component.dart';
import 'package:ball_sort_party/game/flame/components/mechanic_overlays.dart';
import 'package:ball_sort_party/game/render/ball_painter.dart';
import 'package:flame/components.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';

/// Renders [paint] into a [w]×[h] image and returns its RGBA bytes.
Future<List<int>> _pixels(int w, int h, void Function(Canvas c) paint) async {
  final rec = ui.PictureRecorder();
  final c = Canvas(rec)..drawColor(const Color(0xFF1E1A5E), BlendMode.src);
  paint(c);
  final img = await rec.endRecording().toImage(w, h);
  return (await img.toByteData())!.buffer.asUint8List();
}

void main() {
  group('ice counter digits', () {
    test('are vector glyphs inside their box, distinct for every digit', () async {
      final images = <List<int>>[];
      for (var d = 0; d <= 9; d++) {
        final b = Numerals.glyph(d).getBounds();
        expect(b.isEmpty, isFalse, reason: '$d');
        expect(b.left, greaterThanOrEqualTo(-0.01));
        expect(b.right, lessThanOrEqualTo(1.01));
        expect(b.top, greaterThanOrEqualTo(-0.12)); // bounds include curve control points
        expect(b.bottom, lessThanOrEqualTo(1.52));
        images.add(await _pixels(40, 40, (c) => Numerals.paint(c, d, const Offset(20, 20), 28)));
      }
      for (var i = 0; i < 10; i++) {
        for (var j = i + 1; j < 10; j++) {
          var n = 0;
          for (var k = 0; k < images[i].length; k += 4) {
            if ((images[i][k] - images[j][k]).abs() > 60) n++;
          }
          expect(n, greaterThan(25), reason: 'digits $i and $j look alike');
        }
      }
    });

    test('3, 2 and 1 render as different strokes, not a filled box (no font involved)', () async {
      // The badge used text; without a real font it showed a white box.
      final images = <int, List<int>>{};
      for (final n in [3, 2, 1, 12]) {
        images[n] = await _pixels(40, 40, (c) => Numerals.paint(c, n, const Offset(20, 20), 28));
      }
      for (final n in images.keys) {
        var white = 0;
        for (var i = 0; i < images[n]!.length; i += 4) {
          if (images[n]![i] > 230 && images[n]![i + 1] > 230 && images[n]![i + 2] > 230) white++;
        }
        // A digit covers some of its box; a glyph box would cover all of it.
        expect(white, inInclusiveRange(30, 40 * 28 * 0.45), reason: '$n: $white white px');
      }
      int diff(List<int> a, List<int> b) {
        var n = 0;
        for (var i = 0; i < a.length; i += 4) {
          if ((a[i] - b[i]).abs() > 60) n++;
        }
        return n;
      }

      expect(diff(images[3]!, images[2]!), greaterThan(40));
      expect(diff(images[2]!, images[1]!), greaterThan(40));
      expect(diff(images[3]!, images[1]!), greaterThan(40));
    });
  });

  group('ice stages', () {
    test('untouched ice has no cracks; every counted move adds some; the last one cuts it into fragments', () {
      for (var total = 2; total <= 6; total++) {
        expect(IceOverlay.crackCount(total, total), 0, reason: 'whole at $total/$total');
        var previous = 0;
        for (var remaining = total - 1; remaining >= 1; remaining--) {
          final n = IceOverlay.crackCount(remaining, total);
          expect(n, greaterThan(previous), reason: '$remaining/$total');
          previous = n;
        }
        expect(previous, IceOverlay.maxCracks, reason: 'ready to break at 1/$total');
      }
    });

    test('the ice block is solid frosted glass, cracked areas are brighter', () async {
      final body = (BottleComponent(
        index: 0,
        onTap: (_) {},
        position: Vector2.zero(),
        size: Vector2(62, 231),
        hitPadding: EdgeInsets.zero,
      ).bodyPath()..close());
      final ice = IceOverlay.forSize(62, 231, body);
      Future<double> brightness(int remaining) async {
        final px = await _pixels(62, 231, (c) => ice.paint(c, remaining: remaining, total: 3, counter: false));
        var sum = 0;
        for (var i = 0; i < px.length; i += 4) {
          sum += px[i] + px[i + 1] + px[i + 2];
        }
        return sum / (px.length / 4);
      }

      final whole = await brightness(3), cracked = await brightness(2), ready = await brightness(1);
      expect(cracked, greaterThan(whole));
      expect(ready, greaterThan(cracked));
      expect(ice.fragments, hasLength(IceOverlay.radialCount * 2));
    });
  });

  test('the American football uses the largest oval that stays clear of glass and neighbours', () {
    // Slot radius 1: bottle half width and rounded bottom are 1.24 away,
    // minus the outline; neighbours are circles of radius 1 at ±2.
    const a = BallArt.ovalRx, b = BallArt.ovalRy, t = BallArt.ovalTilt;
    final halfW = math.sqrt(a * a * math.cos(t) * math.cos(t) + b * b * math.sin(t) * math.sin(t));
    final halfH = math.sqrt(a * a * math.sin(t) * math.sin(t) + b * b * math.cos(t) * math.cos(t));
    expect(a, lessThanOrEqualTo(1.18), reason: 'tip inside the rounded bottom');
    expect(halfW, lessThanOrEqualTo(1.18), reason: 'inside the walls');
    expect(halfH, lessThan(1), reason: 'clear of the balls above and below');
    expect(a / b, inInclusiveRange(1.45, 1.7), reason: 'still reads as a football');
    expect(a * b, greaterThan(0.97 * 0.62 * 1.3), reason: 'clearly larger than 1.1 build 1 (0.97 × 0.62)');
  });

  test('the padlock key ball is at least a third of the ball size', () {
    for (final d in [22.0, 25.0, 40.0, 74.0]) {
      final lock = LockOverlay.forSize(d * 1.24, d * 4.62);
      expect(lock.keyRadius * 2, greaterThanOrEqualTo(d * 0.6), reason: 'key at $d px');
      // The shackle stays within the room above the bottle.
      expect(lock.lockCenter.dy - lock.lockBody.outerRect.height * 0.7, greaterThan(-d * 0.3));
    }
  });
}
