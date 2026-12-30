import 'dart:math' as math;

import 'package:flame/components.dart';
import 'package:flame/game.dart';
import 'package:flutter/foundation.dart' show ValueNotifier;
import 'package:flutter/painting.dart' show EdgeInsets;
import 'package:flutter/services.dart';

import '../engine/ball_type.dart';
import '../engine/game_engine.dart';
import '../engine/mechanics.dart';
import 'components/ball_component.dart';
import 'components/bottle_component.dart';
import 'components/sparkles.dart';

/// Visual mechanic moments the UI may accompany with sound.
enum MechanicEvent { reveal, lockedTap, unlock, iceCrack, iceBreak, frozenTap }

/// Callbacks from the board to the surrounding Flutter UI.
class BoardListener {
  const BoardListener({
    this.onChanged,
    this.onInvalid,
    this.onSelected,
    this.onBallLanded,
    this.onBottleCompleted,
    this.onWinStarted,
    this.onSolved,
    this.onSettled,
    this.onMechanic,
    this.onBlocked,
  });

  /// Board state changed (move count, undo availability…).
  final VoidCallback? onChanged;
  final void Function(InvalidReason reason)? onInvalid;
  final VoidCallback? onSelected;
  final void Function(BallType type)? onBallLanded;
  final VoidCallback? onBottleCompleted;

  /// The winning ball landed; the victory animation starts.
  final VoidCallback? onWinStarted;

  /// Fired after the victory animation has played.
  final VoidCallback? onSolved;

  /// A player move finished animating and no other transfer is in flight,
  /// and the board is not won. The UI checks for failure here.
  final VoidCallback? onSettled;

  /// A mystery ball revealed, a lock opened, ice cracked or broke…
  final void Function(MechanicEvent event)? onMechanic;

  /// Tap on a locked or frozen [bottle] (the UI explains why).
  final void Function(int bottle, InvalidReason reason)? onBlocked;
}

/// Renders a [GameEngine] and turns taps into animated moves.
///
/// All rule decisions are delegated to the engine; this class is only
/// responsible for visuals, input and feedback.
class BallSortGame extends FlameGame {
  BallSortGame({
    required this.engine,
    this.listener = const BoardListener(),
    this.hapticsEnabled = _alwaysTrue,
    this.reduceMotion = _alwaysFalse,
  });

  static bool _alwaysTrue() => true;
  static bool _alwaysFalse() => false;

  final GameEngine engine;
  final BoardListener listener;
  final bool Function() hapticsEnabled;
  final bool Function() reduceMotion;

  /// Transfers whose ball has not landed yet.
  int _inFlight = 0;
  bool get isAnimatingTransfer => _inFlight > 0;

  final List<BottleComponent> _bottles = [];
  final List<List<BallComponent>> _balls = [];

  double _d = 48; // ball diameter
  List<Rect> _rects = [];
  bool _celebrating = false;

  @override
  Color backgroundColor() => const Color(0x00000000);

  @override
  Future<void> onLoad() async {
    _rebuild(animateIn: true);
  }

  @override
  void onGameResize(Vector2 size) {
    super.onGameResize(size);
    if (isLoaded) _relayout(animate: false);
  }

  // ------------------------------------------------------------------ layout

  /// Computes bottle rects for [count] bottles within the current canvas.
  void _computeLayout(int count) {
    final cap = engine.state.capacity;
    final rows = count <= 5 ? 1 : 2;
    final perRow = (count / rows).ceil();
    final w = size.x, h = size.y;
    const margin = 16.0;
    // In ball diameters:
    const bottleW = 1.24, gap = 0.55, headroom = 0.5, base = 0.12;
    const liftRoom = 1.25, rowGap = 0.35;
    final bottleH = cap + headroom + base;
    final byWidth = (w - margin * 2) / (perRow * bottleW + (perRow - 1) * gap);
    final byHeight = (h - 24) / (rows * (bottleH + liftRoom) + (rows - 1) * rowGap);
    // Always fits the canvas: a fixed minimum would push bottles over the
    // UI around a small board (iPhone SE, landscape).
    _d = math.max(1, math.min(math.min(byWidth, byHeight), 74));

    final totalH = rows * (bottleH + liftRoom) * _d + (rows - 1) * rowGap * _d;
    var top = (h - totalH) / 2 + liftRoom * _d;
    _rects = [];
    var i = 0;
    for (var r = 0; r < rows; r++) {
      final inRow = math.min(perRow, count - i);
      final rowW = inRow * bottleW * _d + (inRow - 1) * gap * _d;
      var x = (w - rowW) / 2;
      for (var k = 0; k < inRow; k++) {
        _rects.add(Rect.fromLTWH(x, top, bottleW * _d, bottleH * _d));
        x += (bottleW + gap) * _d;
        i++;
      }
      top += (bottleH + liftRoom + rowGap) * _d;
    }
  }

  /// Bottle bounds in game coordinates (used by UI tests).
  Rect bottleRect(int index) => _rects[index];

  /// Components on the board (previews and tests).
  BottleComponent bottleAt(int index) => _bottles[index];
  BallComponent ballAt(int bottle, int slot) => _balls[bottle][slot];

  /// Current ball diameter.
  double get ballDiameter => _d;

  Vector2 _slot(int bottle, int index) {
    final r = _rects[bottle];
    return Vector2(r.center.dx, r.bottom - _d * 0.12 - _d / 2 - index * _d);
  }

  Vector2 _liftPos(int bottle) {
    final r = _rects[bottle];
    return Vector2(r.center.dx, r.top - _d * 0.62);
  }

  EdgeInsets get _hitPadding =>
      EdgeInsets.fromLTRB(_d * 0.27, _d * 1.2, _d * 0.27, _d * 0.3);

  void _rebuild({bool animateIn = false}) {
    for (final b in _bottles) {
      b.front.removeFromParent();
      b.removeFromParent();
    }
    for (final list in _balls) {
      for (final ball in list) {
        ball.removeFromParent();
      }
    }
    _bottles.clear();
    _balls.clear();
    _celebrating = false;
    _inFlight = 0; // removed balls never land

    final state = engine.state;
    _computeLayout(state.bottleCount);
    for (var i = 0; i < state.bottleCount; i++) {
      _addBottle(i);
      final list = <BallComponent>[];
      for (var k = 0; k < state.bottles[i].length; k++) {
        final ball = BallComponent(
          type: state.bottles[i][k],
          diameter: _d,
          position: _slot(i, k),
          reduceMotion: reduceMotion(),
        );
        ball.setHidden(state.isHidden(i, k));
        if (animateIn) ball.popIn(0.15 + i * 0.05 + k * 0.06);
        list.add(ball);
        add(ball);
      }
      _balls.add(list);
    }
    boardRevision.value++;
  }

  /// True once the board has bottles laid out (the accessibility layer
  /// waits for it).
  bool get boardReady => _rects.length == engine.state.bottleCount && _bottles.length == _rects.length;

  void _addBottle(int i) {
    final r = _rects[i];
    final bottle = BottleComponent(
      index: i,
      onTap: _onBottleTap,
      position: Vector2(r.left, r.top),
      size: Vector2(r.width, r.height),
      hitPadding: _hitPadding,
    )..completed = engine.state.isComplete(i);
    _bottles.add(bottle);
    _mirrorModifier(i, animate: false);
    add(bottle);
    add(bottle.front);
  }

  // ------------------------------------------------------------------ mechanics

  /// Mirrors the engine's lock / ice state of bottle [i] on its component.
  void _mirrorModifier(int i, {required bool animate}) {
    final state = engine.state;
    final bottle = _bottles[i];
    switch (state.modifiers[i]) {
      case LockModifier(:final key):
        final wasLocked = bottle.locked;
        bottle.setLock(key, locked: state.isBlocked(i), animate: animate && !reduceMotion());
        if (animate && wasLocked && !bottle.locked) {
          _haptic(HapticFeedback.mediumImpact);
          listener.onMechanic?.call(MechanicEvent.unlock);
          if (!reduceMotion()) {
            final at = _rects[i].topLeft + Offset(_rects[i].width / 2, _rects[i].height * 0.13);
            add(sparkleBurst(Vector2(at.dx, at.dy), _d / 56, count: 10, palette: goldPalette));
          }
        }
      case final IceModifier ice:
        final before = bottle.iceRemaining;
        final remaining = ice.remaining(state);
        bottle.setIce(ice.thawMoves, remaining, animate: animate && !reduceMotion());
        if (animate && remaining < before) {
          if (remaining == 0) {
            _haptic(HapticFeedback.mediumImpact);
            listener.onMechanic?.call(MechanicEvent.iceBreak);
          } else {
            listener.onMechanic?.call(MechanicEvent.iceCrack);
          }
        }
      case null:
        break;
    }
  }

  /// Brings every bottle and ball in line with the engine. [animate] plays
  /// reveals, cracks, thaws and unlocks for forward changes; going back
  /// (undo) never hides a revealed ball and re-freezes / re-locks at once.
  /// [locks] = false leaves locks for later (they open when the completing
  /// ball has landed).
  void _syncMechanics({required bool animate, bool locks = true}) {
    final state = engine.state;
    for (var i = 0; i < _bottles.length && i < state.bottleCount; i++) {
      if (locks || state.modifiers[i] is! LockModifier) _mirrorModifier(i, animate: animate);
      final list = _balls[i];
      for (var k = 0; k < list.length && k < state.bottles[i].length; k++) {
        final ball = list[k];
        final hidden = state.isHidden(i, k);
        if (ball.hidden && !hidden) {
          ball.setHidden(false, animate: animate);
          if (animate) {
            _haptic(HapticFeedback.lightImpact);
            listener.onMechanic?.call(MechanicEvent.reveal);
            if (!reduceMotion()) add(sparkleBurst(ball.position.clone(), _d / 56, count: 8));
          }
        }
      }
    }
  }

  void _relayout({required bool animate}) {
    _computeLayout(_bottles.length);
    boardRevision.value++;
    for (var i = 0; i < _bottles.length; i++) {
      final r = _rects[i];
      _bottles[i]
        ..position = Vector2(r.left, r.top)
        ..size = Vector2(r.width, r.height)
        ..hitPadding = _hitPadding;
      for (var k = 0; k < _balls[i].length; k++) {
        final ball = _balls[i][k]..resize(_d);
        final selected = engine.selected == i && k == _balls[i].length - 1;
        final target = selected ? _liftPos(i) : _slot(i, k);
        if (animate && !isAnimatingTransfer && !reduceMotion()) {
          ball.moveTo(target, duration: 0.35);
          ball.lifted = selected;
        } else {
          ball.placeAfterResize(target, selected: selected);
        }
      }
    }
  }

  // ------------------------------------------------------------------ input

  void _haptic(Future<void> Function() fn) {
    if (hapticsEnabled()) fn();
  }

  /// Same as a player's tap on bottle [index] (previews, tests).
  void tapBottle(int index) => _onBottleTap(index);

  /// Bumped whenever bottles move, change or get selected, so the
  /// accessibility layer over the canvas can follow (board_semantics.dart).
  final boardRevision = ValueNotifier<int>(0);

  void _onBottleTap(int index) {
    _onBottleTapInner(index);
    boardRevision.value++;
  }

  void _onBottleTapInner(int index) {
    if (_celebrating) return;
    final previous = engine.selected;
    final result = engine.tap(index);
    switch (result) {
      case null:
        return;
      case BallSelected(:final bottle):
        _bottles[bottle].selected = true;
        _balls[bottle].last.lift(_liftPos(bottle));
        _haptic(HapticFeedback.selectionClick);
        listener.onSelected?.call();
      case BallDeselected(:final bottle):
        _bottles[bottle].selected = false;
        final list = _balls[bottle];
        list.last.dropTo(_slot(bottle, list.length - 1));
      case BallMoved(:final move, :final completedBottle, :final solved):
        if (previous != null) _bottles[previous].selected = false;
        _animateTransfer(
          move.from,
          move.to,
          onLand: () {
            _haptic(HapticFeedback.lightImpact);
            if (completedBottle != null) _completeBottle(completedBottle);
            _syncMechanics(animate: true); // locks open once the key ball landed
            if (solved) _celebrate();
          },
          onSettled: () {
            // Win is checked first; failure checks only on a still-open board.
            if (_inFlight == 0 && !_celebrating && !engine.isSolved) {
              listener.onSettled?.call();
            }
          },
        );
        // The ball above a mystery ball just left; ice counts the move.
        _syncMechanics(animate: true, locks: false);
        listener.onChanged?.call();
      case MoveRejected(:final target, :final reason, :final selected):
        // Invalid input: never changes the board, only feedback.
        _bottles[target].shake();
        if (selected != null) _balls[selected].last.wiggle();
        _haptic(HapticFeedback.lightImpact);
        listener.onInvalid?.call(reason);
        if (reason == InvalidReason.locked || reason == InvalidReason.frozen) {
          final blocked = engine.state.isBlocked(target) ? target : (selected ?? target);
          if (reason == InvalidReason.locked) _bottles[blocked].nudgeLock();
          listener.onMechanic?.call(reason == InvalidReason.locked ? MechanicEvent.lockedTap : MechanicEvent.frozenTap);
          listener.onBlocked?.call(blocked, reason);
        }
    }
  }

  void _animateTransfer(int from, int to, {VoidCallback? onLand, VoidCallback? onSettled}) {
    final ball = _balls[from].removeLast();
    _balls[to].add(ball);
    ball.priority = 10; // fly above other balls
    _inFlight++;
    ball.flyTo(
      liftPos: _liftPos(from),
      above: _liftPos(to),
      slot: _slot(to, _balls[to].length - 1),
      onLand: () {
        ball.priority = 5;
        listener.onBallLanded?.call(ball.type);
        onLand?.call();
      },
      onSettled: () {
        _inFlight--;
        onSettled?.call();
      },
    );
  }

  void _completeBottle(int index) {
    final bottle = _bottles[index];
    bottle
      ..completed = true
      ..celebrate();
    listener.onBottleCompleted?.call();
    final top = Vector2(_rects[index].center.dx, _rects[index].top);
    if (reduceMotion()) return; // glow + cap only
    add(ShockRing(center: top, maxRadius: _rects[index].width * 0.9));
    add(sparkleBurst(top, _d / 56, count: 14));
  }

  void _dropSelection() {
    final sel = engine.selected;
    if (sel == null) return;
    engine.clearSelection();
    _bottles[sel].selected = false;
    final list = _balls[sel];
    list.last.dropTo(_slot(sel, list.length - 1));
  }

  void _celebrate() {
    _celebrating = true;
    _haptic(HapticFeedback.heavyImpact);
    listener.onWinStarted?.call();
    var delay = 0.25;
    for (var i = 0; i < _balls.length; i++) {
      for (var k = _balls[i].length - 1; k >= 0; k--) {
        _balls[i][k].hop(delay + (_balls[i].length - 1 - k) * 0.05);
      }
      if (_balls[i].isNotEmpty && !reduceMotion()) {
        final at = Vector2(_rects[i].center.dx, _rects[i].top);
        final bottle = _bottles[i];
        add(TimerComponent(
          period: delay + 0.2,
          removeOnFinish: true,
          onTick: () {
            bottle.celebrate(); // golden pulse travels across the board
            add(sparkleBurst(at, _d / 56, count: 8));
          },
        ));
      }
      delay += 0.09;
    }
    add(TimerComponent(
      period: delay + 0.7,
      removeOnFinish: true,
      onTick: () => listener.onSolved?.call(),
    ));
  }

  // ------------------------------------------------------------------ power-ups

  /// Animated undo. Returns false if there is nothing to undo.
  bool undo() {
    if (_celebrating) return false;
    _dropSelection();
    final move = engine.undo();
    if (move == null) return false;
    _bottles[move.to].completed = false;
    _animateTransfer(move.to, move.from);
    _syncMechanics(animate: false); // re-freeze / re-lock, never re-hide
    boardRevision.value++;
    listener.onChanged?.call();
    return true;
  }

  /// Adds an empty bottle and slides everything into the new layout.
  bool addExtraBottle() => _addExtraBottle(animate: true);

  // The rescue overlay is about to restore the toolbar and resize the board.
  // Do not start a visible slide towards the temporary, taller layout.
  bool addRescueBottle() => _addExtraBottle(animate: false);

  bool _addExtraBottle({required bool animate}) {
    if (_celebrating) return false;
    _dropSelection();
    if (!engine.addExtraBottle()) return false;
    _computeLayout(engine.state.bottleCount);
    _addBottle(engine.state.bottleCount - 1);
    _balls.add([]);
    _relayout(animate: animate);
    listener.onChanged?.call();
    return true;
  }

  /// Shuffles unfinished bottles. Returns false if no shuffle was possible.
  bool shuffle(math.Random random) {
    if (_celebrating) return false;
    _dropSelection();
    if (!engine.shuffle(random)) return false;
    _rebuild(animateIn: true);
    listener.onChanged?.call();
    return true;
  }

  /// Restores the level's starting layout.
  void restart() {
    engine.reset();
    _rebuild(animateIn: true);
    listener.onChanged?.call();
  }
}
