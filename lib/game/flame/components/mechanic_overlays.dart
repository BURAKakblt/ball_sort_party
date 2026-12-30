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
    // Large enough that the key ball in its window reads on a crowded
    // iPhone SE board (see the readability test).
    final bw = w * 0.92, bh = w * 0.74;
    lockBody = RRect.fromRectAndRadius(
      Rect.fromCenter(center: Offset(0, bh * 0.18), width: bw, height: bh),
      Radius.circular(w * 0.16),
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
        Rect.fromCenter(center: Offset(0, -bh * 0.2), width: bw * 0.58, height: bh * 0.95),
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
    insetRadius = w * 0.3;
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
    ..color = const Color(0xFFFFF6D6);
  static final _insetRim = Paint()
    ..style = PaintingStyle.stroke
    ..color = const Color(0xFF6B4A00);
  static final _shine = Paint()..color = const Color(0xB3FFFFFF);
  static final _glow = Paint()..maskFilter = const MaskFilter.blur(BlurStyle.normal, 10);

  /// Padlock centre in bottle coordinates.
  Offset get lockCenter => Offset(w / 2, h * 0.115);

  /// Radius of the key ball drawn in the padlock window.
  double get keyRadius => insetRadius * 0.86;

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
    // A light ring separates the key ball from the gold body.
    _insetRim.strokeWidth = math.max(1.2, w * 0.05);
    canvas.drawCircle(insetCenter, insetRadius + w * 0.02, _insetRim);
    canvas.drawCircle(insetCenter, insetRadius, _inset);
    _insetRing.strokeWidth = math.max(1, w * 0.03);
    canvas.drawCircle(insetCenter, insetRadius, _insetRing);
    canvas.save();
    canvas.translate(insetCenter.dx, insetCenter.dy);
    BallArt.draw(canvas, key, keyRadius);
    canvas.restore();
    canvas.restore(); // layer
    canvas.restore();
  }
}

/// Crystal ice over a frozen bottle (front layer).
///
/// Untouched it is one clear, faceted block. Every counted move adds cracks
/// spreading from one impact point; on the last move the cracks close into
/// fragments that pulse, ready to break. The shatter throws those same
/// fragments. Built once per bottle size; a frame only draws cached shapes.
class IceOverlay {
  IceOverlay._(this.w, this.h, Path body) {
    final rnd = math.Random(w.round() * 31 + h.round());
    clip = body;
    // A solid cylinder of ice: denser towards both edges.
    fill = Paint()
      ..shader = ui.Gradient.linear(Offset.zero, Offset(w, 0), [
        const Color(0xB0E4F8FF),
        const Color(0x60A8E2FF),
        const Color(0x52A0DCFF),
        const Color(0xA6CDEFFF),
      ], [0, 0.3, 0.68, 1]);
    depth = Paint()
      ..shader = ui.Gradient.linear(Offset.zero, Offset(0, h), [
        const Color(0x38FFFFFF),
        const Color(0x00FFFFFF),
        const Color(0x302E6FB8),
      ], [0, 0.45, 1]);
    frost = _paintBlock(rnd);
    _buildCracks(rnd);
    badgeCenter = Offset(w / 2, h * 0.1);
    badgeRadius = w * 0.33;
  }

  static final Map<(int, int), IceOverlay> _cache = {};

  static IceOverlay forSize(double w, double h, Path body) =>
      _cache.putIfAbsent((w.round(), h.round()), () => IceOverlay._(w, h, body));

  /// Radial cracks, then two rings of cracks that cut the ice into
  /// fragments (inner ring around the impact, outer ring further out).
  static const radialCount = 8;
  static const maxCracks = radialCount * 3;

  final double w, h;
  late final Path clip;
  late final Paint fill, depth;
  late final ui.Picture frost;
  late final Offset impact;

  /// Crack paths in the order they appear (radials first, then rings).
  final cracks = <Path>[];
  final crackMetrics = <List<ui.PathMetric>>[];

  /// Inner fragments between two radials and their ring crack; they light up
  /// on the last move and fly apart in the shatter.
  final fragments = <({Path path, Offset at})>[];
  final shards = <({Path path, Offset at, Offset velocity, double spin})>[];
  late final Offset badgeCenter;
  late final double badgeRadius;

  static final _crack = Paint()
    ..style = PaintingStyle.stroke
    ..strokeCap = StrokeCap.round
    ..strokeJoin = StrokeJoin.round;
  static final _crackGlow = Paint()
    ..style = PaintingStyle.stroke
    ..strokeCap = StrokeCap.round
    ..strokeJoin = StrokeJoin.round;
  static final _fragment = Paint();
  static final _shard = Paint();
  static final _shardEdge = Paint()..style = PaintingStyle.stroke;
  static final _flash = Paint()..maskFilter = const MaskFilter.blur(BlurStyle.normal, 12);
  static final _badge = Paint()..color = const Color(0xF2142A6B);
  static final _badgeRing = Paint()..style = PaintingStyle.stroke;
  static final _badgeFlake = Paint()
    ..style = PaintingStyle.stroke
    ..strokeCap = StrokeCap.round
    ..color = const Color(0x66BFEFFF);

  /// How many cracks show for [remaining] of [total] moves: none while
  /// untouched, more radials with every counted move, and on the last move
  /// all radials plus the rings that cut the ice into fragments.
  static int crackCount(int remaining, int total) {
    if (total <= 0 || remaining >= total) return 0;
    if (remaining <= 1) return maxCracks;
    final f = (total - remaining) / (total - 1);
    return (f * radialCount).round().clamp(2, radialCount);
  }

  ui.Picture _paintBlock(math.Random rnd) {
    final rec = ui.PictureRecorder();
    final c = Canvas(rec);
    // Facets: a few large planes cut at angles, slightly lighter or darker,
    // so the block reads as cut crystal rather than flat tint.
    final facetEdge = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = math.max(0.6, w * 0.012)
      ..color = const Color(0x59FFFFFF);
    var top = <Offset>[Offset(-w * 0.1, h * 0.04), Offset(w * 1.1, h * 0.04)];
    var band = 0;
    while (top.first.dy < h) {
      final y = top.first.dy + h * (0.12 + rnd.nextDouble() * 0.1);
      final tilt = (rnd.nextDouble() - 0.5) * w * 0.9;
      final kink = Offset(w * (0.3 + rnd.nextDouble() * 0.4), y + (rnd.nextDouble() - 0.5) * w * 0.3);
      final bottom = [Offset(-w * 0.1, y - tilt / 2), kink, Offset(w * 1.1, y + tilt / 2)];
      final facet = Path()..moveTo(top.first.dx, top.first.dy);
      for (final p in top.skip(1)) {
        facet.lineTo(p.dx, p.dy);
      }
      for (final p in bottom.reversed) {
        facet.lineTo(p.dx, p.dy);
      }
      facet.close();
      c.drawPath(facet, Paint()..color = band.isEven ? const Color(0x26FFFFFF) : const Color(0x1C183E8C));
      c.drawPath(Path()..addPolygon(bottom, false), facetEdge);
      top = bottom;
      band++;
    }
    // Speculars: a broad soft stripe on the lit side, a thin one opposite.
    c.drawRRect(
      RRect.fromRectAndRadius(Rect.fromLTWH(w * 0.12, h * 0.07, w * 0.13, h * 0.84), Radius.circular(w * 0.06)),
      Paint()
        ..shader = ui.Gradient.linear(Offset(0, h * 0.07), Offset(0, h * 0.91), [
          const Color(0x00FFFFFF),
          const Color(0x80FFFFFF),
          const Color(0x4DFFFFFF),
          const Color(0x00FFFFFF),
        ], [0, 0.2, 0.7, 1]),
    );
    c.drawRRect(
      RRect.fromRectAndRadius(Rect.fromLTWH(w * 0.8, h * 0.12, w * 0.05, h * 0.7), Radius.circular(w * 0.03)),
      Paint()..color = const Color(0x40FFFFFF),
    );
    // Frozen surface just under the rim.
    final surface = Rect.fromCenter(center: Offset(w / 2, h * 0.075), width: w * 0.94, height: w * 0.3);
    c.drawOval(surface, Paint()..color = const Color(0x5CF2FCFF));
    c.drawOval(
      surface,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = math.max(0.8, w * 0.02)
        ..color = const Color(0x8CFFFFFF),
    );
    // Frozen crystals along both edges: irregular clusters, not a pattern.
    final crystal = Paint()..color = const Color(0x8CF2FCFF);
    final crystalEdge = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = math.max(0.6, w * 0.012)
      ..color = const Color(0xCCFFFFFF);
    for (final left in [true, false]) {
      var y = h * (0.12 + rnd.nextDouble() * 0.08);
      while (y < h * 0.86) {
        final x = left ? 0.0 : w;
        final dir = left ? 1.0 : -1.0;
        final shards = 1 + rnd.nextInt(3);
        for (var k = 0; k < shards; k++) {
          final s = w * (0.04 + rnd.nextDouble() * 0.08);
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
        y += w * (0.35 + rnd.nextDouble() * 0.6);
      }
    }
    // Fine frost near the glass.
    final speck = Paint()..color = const Color(0x8CFFFFFF);
    for (var i = 0; i < 46; i++) {
      final edge = rnd.nextBool();
      final x = edge ? rnd.nextDouble() * w * 0.16 : w - rnd.nextDouble() * w * 0.16;
      c.drawCircle(Offset(x, h * (0.1 + rnd.nextDouble() * 0.82)), w * (0.008 + rnd.nextDouble() * 0.014), speck);
    }
    // A faint snowflake and a few glints.
    _snowflake(c, Offset(w / 2, h * 0.58), w * 0.3, Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = math.max(1, w * 0.03)
      ..color = const Color(0x40FFFFFF));
    final glint = Paint()..color = const Color(0xE6FFFFFF);
    for (final (fx, fy, s) in const [(0.3, 0.22, 0.09), (0.72, 0.41, 0.06), (0.26, 0.7, 0.07), (0.68, 0.83, 0.05)]) {
      _sparkle(c, Offset(w * fx, h * fy), w * s, glint);
    }
    return rec.endRecording();
  }

  void _buildCracks(math.Random rnd) {
    impact = Offset(w * (0.42 + rnd.nextDouble() * 0.16), h * (0.48 + rnd.nextDouble() * 0.08));
    final inside = Rect.fromLTRB(-w * 0.05, h * 0.03, w * 1.05, h * 0.99);
    final radials = <List<Offset>>[];
    final ringAt = <int>[], outerAt = <int>[];
    for (var k = 0; k < radialCount; k++) {
      var a = -math.pi / 2 + k * 2 * math.pi / radialCount + (rnd.nextDouble() - 0.5) * 0.4;
      var p = impact;
      final pts = [p];
      while (pts.length < 18) {
        a += (rnd.nextDouble() - 0.5) * 0.6;
        p += Offset(math.cos(a), math.sin(a)) * w * (0.1 + rnd.nextDouble() * 0.07);
        pts.add(p);
        if (!inside.contains(p)) break;
      }
      radials.add(pts);
      ringAt.add(math.min(2, pts.length - 1));
      outerAt.add(math.min(6, pts.length - 1));
    }
    // Appearance order spreads the first cracks around the impact.
    const order = [0, 4, 2, 6, 1, 5, 3, 7];
    for (final k in order) {
      final pts = radials[k];
      final path = Path()..addPolygon(pts, false);
      // One short branch per crack.
      if (pts.length > 3) {
        final from = pts[pts.length ~/ 2];
        final d = pts[pts.length ~/ 2 + 1] - from;
        final b = math.atan2(d.dy, d.dx) + (rnd.nextBool() ? 0.8 : -0.8);
        path
          ..moveTo(from.dx, from.dy)
          ..lineTo(from.dx + math.cos(b) * w * 0.16, from.dy + math.sin(b) * w * 0.16);
      }
      cracks.add(path);
    }
    // Rings: connect neighbouring radials, closing the fragments.
    Offset bulge(Offset a, Offset b, double amount) {
      final mid = Offset.lerp(a, b, 0.5)!;
      final out = mid - impact;
      return mid + (out.distance < 1 ? Offset.zero : out / out.distance * w * amount * (0.5 + rnd.nextDouble()));
    }

    final inner = <int, Offset>{};
    for (final k in order) {
      final n = (k + 1) % radialCount;
      final a = radials[k][ringAt[k]], b = radials[n][ringAt[n]];
      final m = inner[k] = bulge(a, b, 0.06);
      cracks.add(Path()..addPolygon([a, m, b], false));
      fragments.add((
        path: Path()
          ..addPolygon([...radials[k].take(ringAt[k] + 1), m, ...radials[n].take(ringAt[n] + 1).toList().reversed], true),
        at: Offset((impact.dx + a.dx + m.dx + b.dx) / 4, (impact.dy + a.dy + m.dy + b.dy) / 4),
      ));
    }
    for (final k in order) {
      final n = (k + 1) % radialCount;
      final a = radials[k][outerAt[k]], b = radials[n][outerAt[n]];
      final m = bulge(a, b, 0.1);
      cracks.add(Path()..addPolygon([a, m, b], false));
      final ka = radials[k].sublist(ringAt[k], outerAt[k] + 1);
      final nb = radials[n].sublist(ringAt[n], outerAt[n] + 1);
      fragments.add((
        path: Path()..addPolygon([...ka, m, ...nb.reversed, inner[k]!], true),
        at: Offset((ka.first.dx + a.dx + m.dx + b.dx + nb.first.dx) / 5, (ka.first.dy + a.dy + m.dy + b.dy + nb.first.dy) / 5),
      ));
    }
    for (final c in cracks) {
      crackMetrics.add(c.computeMetrics().toList());
    }
    // Shatter: the fragments first, then smaller shards over the rest.
    for (final f in fragments) {
      final away = f.at - impact;
      final dir = away.distance < 1 ? const Offset(0, -1) : away / away.distance;
      shards.add((
        path: f.path.shift(-f.at),
        at: f.at,
        velocity: (dir + Offset((rnd.nextDouble() - 0.5) * 0.5, -0.4)) * w * (0.8 + rnd.nextDouble() * 0.6),
        spin: (rnd.nextDouble() - 0.5) * 8,
      ));
    }
    for (var i = 0; i < 12; i++) {
      final at = Offset(w * (0.1 + rnd.nextDouble() * 0.8), h * (0.08 + rnd.nextDouble() * 0.84));
      final s = w * (0.1 + rnd.nextDouble() * 0.14);
      final shard = Path()
        ..moveTo(0, -s)
        ..lineTo(s * (0.5 + rnd.nextDouble() * 0.4), s * 0.3)
        ..lineTo(-s * (0.4 + rnd.nextDouble() * 0.4), s * 0.6)
        ..close();
      final away = at - impact;
      final dir = away.distance < 1 ? const Offset(0, -1) : away / away.distance;
      shards.add((
        path: shard,
        at: at,
        velocity: (dir + Offset((rnd.nextDouble() - 0.5) * 0.6, -0.5)) * w * (1.6 + rnd.nextDouble()),
        spin: (rnd.nextDouble() - 0.5) * 10,
      ));
    }
  }

  /// [alpha] fades the ice in/out (re-freeze after undo); [grow] 0..1 draws
  /// the newest cracks growing; [shatter] 0..1 plays the break (-1 = none);
  /// [pulse] 0..1 breathes the fragments while one move is left.
  void paint(
    Canvas canvas, {
    required int remaining,
    required int total,
    bool counter = true,
    double alpha = 1,
    double grow = 1,
    double shatter = -1,
    int previousCracks = 0,
    double pulse = 0,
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
    canvas.drawRect(Rect.fromLTWH(0, 0, w, h), depth);
    canvas.drawPicture(frost);
    final n = crackCount(remaining, total);
    final ready = n >= maxCracks;
    if (ready) {
      // The cut fragments catch the light, alternately, and breathe.
      final settled = grow >= 1 ? 1.0 : Curves.easeOut.transform(grow);
      for (var i = 0; i < fragments.length; i++) {
        final a = (i.isEven ? 0.2 : 0.09) + 0.08 * pulse;
        _fragment.color = Color.fromRGBO(235, 250, 255, a * settled);
        canvas.drawPath(fragments[i].path, _fragment);
      }
    }
    // Cracks get bolder with every counted move.
    final f = total <= 1 ? 1.0 : ((total - remaining) / (total - 1)).clamp(0.0, 1.0);
    _crack
      ..strokeWidth = math.max(1, w * (0.02 + 0.022 * f))
      ..color = Color.fromRGBO(255, 255, 255, 0.75 + 0.25 * f);
    _crackGlow
      ..strokeWidth = math.max(2, w * (0.05 + 0.06 * f + (ready ? 0.03 * pulse : 0)))
      ..color = Color.fromRGBO(46, 139, 214, 0.25 + 0.2 * f + (ready ? 0.15 * pulse : 0));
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
    if (n > 0) {
      // The impact point: a small bright star.
      _sparkle(canvas, impact, w * (0.08 + 0.06 * f), Paint()..color = const Color(0xF2FFFFFF));
    }
    canvas.restore();
    if (counter && remaining > 0) {
      canvas.drawCircle(badgeCenter, badgeRadius, _badge);
      _badgeRing
        ..strokeWidth = math.max(1.5, w * 0.045)
        ..color = ready ? Color.lerp(const Color(0xFF8FE3FF), const Color(0xFFFFFFFF), pulse)! : const Color(0xFF8FE3FF);
      canvas.drawCircle(badgeCenter, badgeRadius, _badgeRing);
      _badgeFlake.strokeWidth = math.max(0.8, w * 0.018);
      _snowflake(canvas, badgeCenter, badgeRadius * 0.84, _badgeFlake);
      Numerals.paint(canvas, remaining, badgeCenter, badgeRadius * 1.08);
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

  static void _sparkle(Canvas canvas, Offset c, double r, Paint paint) {
    canvas.drawPath(
      Path()
        ..moveTo(c.dx, c.dy - r)
        ..quadraticBezierTo(c.dx, c.dy, c.dx + r, c.dy)
        ..quadraticBezierTo(c.dx, c.dy, c.dx, c.dy + r)
        ..quadraticBezierTo(c.dx, c.dy, c.dx - r, c.dy)
        ..quadraticBezierTo(c.dx, c.dy, c.dx, c.dy - r)
        ..close(),
      paint,
    );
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

/// Counter digits drawn as vector strokes: identical on every device and in
/// tests (no font, no text layout per frame).
abstract final class Numerals {
  /// Glyph box: 1 wide, 1.4 high.
  static const _glyphH = 1.4, _advance = 1.16;
  static final Map<int, Path> _glyphs = {};

  static Path glyph(int digit) => _glyphs.putIfAbsent(digit, () => _build(digit));

  static final _outline = Paint()
    ..style = PaintingStyle.stroke
    ..strokeCap = StrokeCap.round
    ..strokeJoin = StrokeJoin.round
    ..color = const Color(0xFF0A1540);
  static final _ink = Paint()
    ..style = PaintingStyle.stroke
    ..strokeCap = StrokeCap.round
    ..strokeJoin = StrokeJoin.round
    ..color = const Color(0xFFFFFFFF);

  /// Paints [value] centred on [center], [height] tall (digit body).
  static void paint(Canvas canvas, int value, Offset center, double height) {
    final digits = '$value'.codeUnits.map((c) => c - 48).toList();
    final s = height / _glyphH;
    final width = (digits.length - 1) * _advance + 1;
    canvas.save();
    canvas.translate(center.dx - width * s / 2, center.dy - height / 2);
    canvas.scale(s);
    _outline.strokeWidth = 0.44;
    _ink.strokeWidth = 0.26;
    for (var i = 0; i < digits.length; i++) {
      final g = glyph(digits[i]).shift(Offset(i * _advance, 0));
      canvas.drawPath(g, _outline);
      canvas.drawPath(g, _ink);
    }
    canvas.restore();
  }

  static Path _build(int d) {
    final p = Path();
    switch (d) {
      case 0:
        p.addOval(const Rect.fromLTWH(0.06, 0, 0.88, 1.4));
      case 1:
        p
          ..moveTo(0.2, 0.3)
          ..lineTo(0.58, 0)
          ..lineTo(0.58, 1.4);
      case 2:
        p
          ..moveTo(0.1, 0.36)
          ..cubicTo(0.1, -0.08, 0.92, -0.1, 0.9, 0.4)
          ..cubicTo(0.88, 0.72, 0.4, 0.95, 0.08, 1.4)
          ..lineTo(0.94, 1.4);
      case 3:
        p
          ..moveTo(0.1, 0.18)
          ..cubicTo(0.35, -0.06, 0.92, -0.02, 0.88, 0.34)
          ..cubicTo(0.85, 0.6, 0.6, 0.66, 0.4, 0.66)
          ..cubicTo(0.75, 0.66, 0.95, 0.82, 0.92, 1.06)
          ..cubicTo(0.88, 1.46, 0.3, 1.5, 0.06, 1.22);
      case 4:
        p
          ..moveTo(0.7, 1.4)
          ..lineTo(0.7, 0)
          ..lineTo(0.04, 0.98)
          ..lineTo(0.96, 0.98);
      case 5:
        p
          ..moveTo(0.88, 0)
          ..lineTo(0.2, 0)
          ..lineTo(0.12, 0.62)
          ..cubicTo(0.4, 0.48, 0.92, 0.52, 0.92, 0.96)
          ..cubicTo(0.92, 1.46, 0.3, 1.5, 0.06, 1.22);
      case 6:
        p
          ..moveTo(0.82, 0.08)
          ..cubicTo(0.4, -0.08, 0.08, 0.3, 0.08, 0.95)
          ..addOval(const Rect.fromLTWH(0.08, 0.5, 0.84, 0.9));
      case 7:
        p
          ..moveTo(0.06, 0)
          ..lineTo(0.94, 0)
          ..lineTo(0.38, 1.4);
      case 8:
        p
          ..addOval(const Rect.fromLTWH(0.14, 0, 0.72, 0.64))
          ..addOval(const Rect.fromLTWH(0.06, 0.6, 0.88, 0.8));
      default:
        p
          ..addOval(const Rect.fromLTWH(0.08, 0, 0.84, 0.9))
          ..moveTo(0.92, 0.45)
          ..cubicTo(0.92, 1.1, 0.6, 1.5, 0.18, 1.32);
    }
    return p;
  }
}
