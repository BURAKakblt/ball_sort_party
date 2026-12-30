import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/animation.dart';
import 'package:flutter/painting.dart';

import '../../engine/ball_type.dart';
import '../../render/ball_painter.dart';

/// Gold chain + padlock drawn over a locked bottle (front layer).
///
/// Everything that depends only on the bottle size is built once and cached;
/// a frame only draws cached paths with a transform.
class LockOverlay {
  LockOverlay._(this.w, this.h) {
    final rnd = math.Random(41);
    // Two chains crossing the glass diagonally; gaps keep the balls visible.
    for (final (a, b) in [
      (Offset(-w * 0.05, h * 0.2), Offset(w * 1.05, h * 0.78)),
      (Offset(w * 1.05, h * 0.2), Offset(-w * 0.05, h * 0.78)),
    ]) {
      const n = 13;
      for (var i = 0; i < n; i++) {
        final t = (i + 0.5) / n;
        links.add((
          at: Offset.lerp(a, b, t)!,
          angle: math.atan2(b.dy - a.dy, b.dx - a.dx),
          flat: i.isOdd,
          // Where the fragment flies when the chain breaks.
          drift: Offset(rnd.nextDouble() * 2 - 1, -0.4 - rnd.nextDouble()) * w * 1.4,
          spin: (rnd.nextDouble() - 0.5) * 8,
        ));
      }
    }
    final linkW = w * 0.24, linkH = w * 0.14;
    link = RRect.fromRectAndRadius(
      Rect.fromCenter(center: Offset.zero, width: linkW, height: linkH),
      Radius.circular(linkH / 2),
    );
    chainPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = math.max(1.4, w * 0.052)
      ..shader = ui.Gradient.linear(Offset(0, -linkH / 2), Offset(0, linkH / 2), [
        const Color(0xFFFFF0A6),
        const Color(0xFFE5A21C),
        const Color(0xFF9A5A06),
      ], [0, 0.5, 1]);
    chainShadow = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = math.max(2.2, w * 0.08)
      ..color = const Color(0x66120630);
    final bw = w * 0.74, bh = w * 0.58;
    lockBody = RRect.fromRectAndRadius(
      Rect.fromCenter(center: Offset(0, bh * 0.18), width: bw, height: bh),
      Radius.circular(w * 0.13),
    );
    bodyPaint = Paint()
      ..shader = ui.Gradient.linear(lockBody.outerRect.topLeft, lockBody.outerRect.bottomRight, [
        const Color(0xFFFFF3B0),
        const Color(0xFFFFC53D),
        const Color(0xFFD9850D),
        const Color(0xFF8E5200),
      ], [0, 0.35, 0.75, 1]);
    shackle = Path()
      ..addArc(
        Rect.fromCenter(center: Offset(0, -bh * 0.2), width: bw * 0.62, height: bh * 0.95),
        math.pi,
        math.pi,
      );
    shacklePaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = w * 0.12
      ..shader = ui.Gradient.linear(Offset(-bw / 2, 0), Offset(bw / 2, 0), [
        const Color(0xFF9E6A10),
        const Color(0xFFFFF0A6),
        const Color(0xFFC98612),
      ], [0, 0.45, 1]);
    insetCenter = Offset(0, bh * 0.2);
    insetRadius = w * 0.2;
  }

  static final Map<(int, int), LockOverlay> _cache = {};

  static LockOverlay forSize(double w, double h) =>
      _cache.putIfAbsent((w.round(), h.round()), () => LockOverlay._(w, h));

  final double w, h;
  final links = <({Offset at, double angle, bool flat, Offset drift, double spin})>[];
  late final RRect link, lockBody;
  late final Path shackle;
  late final Paint chainPaint, chainShadow, bodyPaint, shacklePaint;
  late final Offset insetCenter;
  late final double insetRadius;

  static final _inset = Paint()..color = const Color(0xFF1B1250);
  static final _insetRing = Paint()
    ..style = PaintingStyle.stroke
    ..color = const Color(0xFF6B4A00);
  static final _shine = Paint()..color = const Color(0xB3FFFFFF);
  static final _glow = Paint()..maskFilter = const MaskFilter.blur(BlurStyle.normal, 10);

  /// Padlock centre in bottle coordinates.
  Offset get lockCenter => Offset(w / 2, h * 0.13);

  /// [open] 0 = locked … 1 = unlocked animation finished. [wobble] swings
  /// the padlock (tap on a locked bottle).
  void paint(Canvas canvas, BallType key, {double open = 0, double wobble = 0, bool chains = true}) {
    if (open >= 1) return;
    final fade = open < 0.55 ? 1.0 : 1 - Curves.easeIn.transform((open - 0.55) / 0.45);
    // Chains: intact, then flying apart as fragments.
    final breakT = open < 0.35 ? 0.0 : Curves.easeOutCubic.transform(((open - 0.35) / 0.65).clamp(0, 1));
    // The cached paint is shared by every bottle of this size: set its
    // opacity on every call.
    chainPaint.color = Color.fromRGBO(255, 255, 255, 1 - breakT);
    chainShadow.color = Color.fromRGBO(18, 6, 48, 0.4 * (1 - breakT));
    for (final l in chains ? links : const <Never>[]) {
      canvas.save();
      canvas.translate(l.at.dx + l.drift.dx * breakT, l.at.dy + l.drift.dy * breakT + w * 2 * breakT * breakT);
      canvas.rotate(l.angle + l.spin * breakT);
      if (l.flat) canvas.scale(1, 0.45);
      canvas.drawRRect(link.shift(Offset(w * 0.012, w * 0.02)), chainShadow);
      canvas.drawRRect(link, chainPaint);
      canvas.restore();
    }
    // Padlock: glows, the shackle springs open, then it fades upwards.
    final glow = open <= 0 ? 0.0 : math.sin((open / 0.5).clamp(0, 1) * math.pi);
    final lift = open < 0.2 ? 0.0 : Curves.easeOutBack.transform(((open - 0.2) / 0.3).clamp(0, 1));
    canvas.save();
    canvas.translate(lockCenter.dx, lockCenter.dy - w * 0.25 * math.max(0, open - 0.5));
    canvas.rotate(math.sin(wobble * math.pi * 5) * 0.22 * wobble);
    if (glow > 0) {
      _glow.color = Color.fromRGBO(255, 214, 92, 0.75 * glow);
      canvas.drawCircle(Offset.zero, w * 0.62, _glow);
    }
    canvas.saveLayer(null, Paint()..color = Color.fromRGBO(0, 0, 0, fade));
    canvas.save();
    // The shackle lifts and swings open around its right foot.
    canvas.translate(lockBody.outerRect.width * 0.31, 0);
    canvas.rotate(-0.9 * lift);
    canvas.translate(-lockBody.outerRect.width * 0.31, -w * 0.14 * lift);
    canvas.drawPath(shackle, shacklePaint);
    canvas.restore();
    canvas.drawRRect(lockBody, bodyPaint);
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(lockBody.left + w * 0.06, lockBody.top + w * 0.05, lockBody.width * 0.5, w * 0.07),
        Radius.circular(w * 0.04),
      ),
      _shine,
    );
    // The key ball in a dark round window.
    canvas.drawCircle(insetCenter, insetRadius, _inset);
    _insetRing.strokeWidth = math.max(1, w * 0.03);
    canvas.drawCircle(insetCenter, insetRadius, _insetRing);
    canvas.save();
    canvas.translate(insetCenter.dx, insetCenter.dy);
    BallArt.draw(canvas, key, insetRadius * 0.82);
    canvas.restore();
    canvas.restore(); // layer
    canvas.restore();
  }
}

/// Crystal ice over a frozen bottle (front layer): frost, edge crystals,
/// cracks that grow with every counted move, a snowflake and a counter
/// badge; shatters into shards when the bottle thaws.
class IceOverlay {
  IceOverlay._(this.w, this.h, Path body) {
    final rnd = math.Random(w.round() * 31 + h.round());
    clip = body;
    fill = Paint()
      ..shader = ui.Gradient.linear(Offset(0, 0), Offset(w, h), [
        const Color(0x80D9F6FF),
        const Color(0x5CA6E3FF),
        const Color(0x707CCBF2),
      ], [0, 0.55, 1]);
    // Frost: irregular crystalline strokes, recorded once.
    final rec = ui.PictureRecorder();
    final c = Canvas(rec);
    final frostPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = math.max(0.8, w * 0.018)
      ..color = const Color(0x8CFFFFFF);
    for (var i = 0; i < 14; i++) {
      var p = Offset(rnd.nextDouble() * w, rnd.nextDouble() * h);
      var a = rnd.nextDouble() * math.pi * 2;
      final path = Path()..moveTo(p.dx, p.dy);
      for (var k = 0; k < 4; k++) {
        a += (rnd.nextDouble() - 0.5) * 1.6;
        p += Offset(math.cos(a), math.sin(a)) * w * (0.12 + rnd.nextDouble() * 0.18);
        path.lineTo(p.dx, p.dy);
        if (rnd.nextBool()) {
          final b = a + (rnd.nextBool() ? 0.9 : -0.9);
          final q = p + Offset(math.cos(b), math.sin(b)) * w * 0.1;
          path
            ..lineTo(q.dx, q.dy)
            ..moveTo(p.dx, p.dy);
        }
      }
      c.drawPath(path, frostPaint);
    }
    // Frozen crystals along both edges: irregular clusters, not a pattern.
    final crystal = Paint()..color = const Color(0x8CF2FCFF);
    final crystalEdge = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = math.max(0.6, w * 0.012)
      ..color = const Color(0xCCFFFFFF);
    for (final left in [true, false]) {
      var y = h * (0.05 + rnd.nextDouble() * 0.08);
      while (y < h * 0.86) {
        final x = left ? 0.0 : w;
        final dir = left ? 1.0 : -1.0;
        final shards = 1 + rnd.nextInt(3);
        for (var k = 0; k < shards; k++) {
          final s = w * (0.05 + rnd.nextDouble() * 0.11);
          final cy = y + (rnd.nextDouble() - 0.5) * w * 0.12;
          final tip = Offset(x + dir * s * (1.2 + rnd.nextDouble() * 1.3), cy + (rnd.nextDouble() - 0.5) * s * 1.5);
          final shard = Path()
            ..moveTo(x, cy - s * 0.55)
            ..lineTo(tip.dx, tip.dy)
            ..lineTo(x, cy + s * 0.55)
            ..close();
          c.drawPath(shard, crystal);
          c.drawPath(shard, crystalEdge);
        }
        y += w * (0.22 + rnd.nextDouble() * 0.5);
      }
    }
    // A large faint snowflake in the body.
    _snowflake(c, Offset(w / 2, h * 0.55), w * 0.34, Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = math.max(1, w * 0.035)
      ..color = const Color(0x59FFFFFF));
    frost = rec.endRecording();

    // Cracks, ordered: the first ones appear first.
    for (var i = 0; i < 9; i++) {
      var p = Offset(w * (0.2 + rnd.nextDouble() * 0.6), h * (0.15 + rnd.nextDouble() * 0.75));
      var a = rnd.nextDouble() * math.pi * 2;
      final path = Path()..moveTo(p.dx, p.dy);
      for (var k = 0; k < 5; k++) {
        a += (rnd.nextDouble() - 0.5) * 1.2;
        p += Offset(math.cos(a), math.sin(a)) * w * (0.1 + rnd.nextDouble() * 0.12);
        path.lineTo(p.dx, p.dy);
      }
      cracks.add(path);
      crackMetrics.add(path.computeMetrics().toList());
    }
    // Shards for the shatter.
    for (var i = 0; i < 14; i++) {
      final at = Offset(w * (0.1 + rnd.nextDouble() * 0.8), h * (0.08 + rnd.nextDouble() * 0.84));
      final s = w * (0.1 + rnd.nextDouble() * 0.14);
      final shard = Path()
        ..moveTo(0, -s)
        ..lineTo(s * (0.5 + rnd.nextDouble() * 0.4), s * 0.3)
        ..lineTo(-s * (0.4 + rnd.nextDouble() * 0.4), s * 0.6)
        ..close();
      final away = (at - Offset(w / 2, h / 2));
      final dir = away.distance < 1 ? const Offset(0, -1) : away / away.distance;
      shards.add((
        path: shard,
        at: at,
        velocity: (dir + Offset((rnd.nextDouble() - 0.5) * 0.6, -0.5)) * w * (1.6 + rnd.nextDouble()),
        spin: (rnd.nextDouble() - 0.5) * 10,
      ));
    }
    badgeCenter = Offset(w / 2, h * 0.1);
    badgeRadius = w * 0.27;
  }

  static final Map<(int, int), IceOverlay> _cache = {};

  static IceOverlay forSize(double w, double h, Path body) =>
      _cache.putIfAbsent((w.round(), h.round()), () => IceOverlay._(w, h, body));

  final double w, h;
  late final Path clip;
  late final Paint fill;
  late final ui.Picture frost;
  final cracks = <Path>[];
  final crackMetrics = <List<ui.PathMetric>>[];
  final shards = <({Path path, Offset at, Offset velocity, double spin})>[];
  late final Offset badgeCenter;
  late final double badgeRadius;

  static final _crack = Paint()
    ..style = PaintingStyle.stroke
    ..strokeCap = StrokeCap.round
    ..strokeJoin = StrokeJoin.round;
  static final _crackGlow = Paint()
    ..style = PaintingStyle.stroke
    ..strokeCap = StrokeCap.round;
  static final _shard = Paint();
  static final _shardEdge = Paint()..style = PaintingStyle.stroke;
  static final _flash = Paint()..maskFilter = const MaskFilter.blur(BlurStyle.normal, 12);
  static final _badge = Paint()..color = const Color(0xF0142A6B);
  static final _badgeRing = Paint()..style = PaintingStyle.stroke;
  static final _badgeFlake = Paint()
    ..style = PaintingStyle.stroke
    ..strokeCap = StrokeCap.round
    ..color = const Color(0x99BFEFFF);

  /// How many cracks show for [remaining] of [total] moves: a few small ones
  /// at first, clearly more at 2 left, dense at the last one.
  static int crackCount(int remaining, int total) {
    if (total <= 0 || remaining >= total) return 0;
    if (remaining <= 1) return 9;
    if (remaining == 2) return 6;
    return (3 * (total - remaining) / total).ceil().clamp(1, 3);
  }

  /// [alpha] fades the ice in/out (re-freeze after undo); [grow] 0..1 draws
  /// the newest cracks growing; [shatter] 0..1 plays the break (-1 = none).
  void paint(
    Canvas canvas, {
    required int remaining,
    required int total,
    required TextPainter? label,
    double alpha = 1,
    double grow = 1,
    double shatter = -1,
    int previousCracks = 0,
  }) {
    if (shatter >= 0) {
      _paintShatter(canvas, shatter);
      return;
    }
    if (alpha <= 0.01) return;
    final layer = alpha < 0.99;
    if (layer) canvas.saveLayer(null, Paint()..color = Color.fromRGBO(0, 0, 0, alpha));
    canvas.save();
    canvas.clipPath(clip);
    canvas.drawRect(Rect.fromLTWH(0, 0, w, h), fill);
    canvas.drawPicture(frost);
    final n = crackCount(remaining, total);
    final heavy = remaining <= 2;
    _crack
      ..strokeWidth = math.max(1, w * (heavy ? 0.04 : 0.025))
      ..color = const Color(0xE6FFFFFF);
    _crackGlow
      ..strokeWidth = math.max(2, w * (heavy ? 0.1 : 0.06))
      ..color = const Color(0x4D2E8BD6);
    for (var i = 0; i < n; i++) {
      final growing = i >= previousCracks && grow < 1;
      if (!growing) {
        canvas.drawPath(cracks[i], _crackGlow);
        canvas.drawPath(cracks[i], _crack);
      } else {
        for (final m in crackMetrics[i]) {
          final part = m.extractPath(0, m.length * Curves.easeOut.transform(grow));
          canvas.drawPath(part, _crackGlow);
          canvas.drawPath(part, _crack);
        }
      }
    }
    canvas.restore();
    // Counter badge with a small snowflake.
    canvas.drawCircle(badgeCenter, badgeRadius, _badge);
    _badgeRing
      ..strokeWidth = math.max(1.5, w * 0.045)
      ..color = const Color(0xFF8FE3FF);
    canvas.drawCircle(badgeCenter, badgeRadius, _badgeRing);
    _badgeFlake.strokeWidth = math.max(0.8, w * 0.02);
    _snowflake(canvas, badgeCenter, badgeRadius * 0.82, _badgeFlake);
    if (label != null) {
      label.paint(canvas, badgeCenter - Offset(label.width / 2, label.height / 2));
    }
    if (layer) canvas.restore();
  }

  void _paintShatter(Canvas canvas, double t) {
    final k = Curves.easeOutCubic.transform(t.clamp(0, 1));
    final flash = math.sin((t / 0.5).clamp(0, 1) * math.pi);
    if (flash > 0) {
      _flash.color = Color.fromRGBO(160, 230, 255, 0.7 * flash);
      canvas.drawOval(Rect.fromLTWH(-w * 0.15, h * 0.05, w * 1.3, h * 0.9), _flash);
    }
    _shard.color = Color.fromRGBO(214, 245, 255, 0.85 * (1 - k));
    _shardEdge
      ..strokeWidth = math.max(0.8, w * 0.02)
      ..color = Color.fromRGBO(255, 255, 255, 1 - k);
    for (final s in shards) {
      canvas.save();
      canvas.translate(s.at.dx + s.velocity.dx * k, s.at.dy + s.velocity.dy * k + w * 3 * t * t);
      canvas.rotate(s.spin * k);
      canvas.drawPath(s.path, _shard);
      canvas.drawPath(s.path, _shardEdge);
      canvas.restore();
    }
  }

  static void _snowflake(Canvas canvas, Offset c, double r, Paint paint) {
    for (var i = 0; i < 6; i++) {
      final a = i * math.pi / 3 - math.pi / 2;
      final dir = Offset(math.cos(a), math.sin(a));
      final tip = c + dir * r;
      canvas.drawLine(c, tip, paint);
      final mid = c + dir * r * 0.55;
      for (final side in [0.6, -0.6]) {
        final b = a + side;
        canvas.drawLine(mid, mid + Offset(math.cos(b), math.sin(b)) * r * 0.32, paint);
      }
    }
  }
}
