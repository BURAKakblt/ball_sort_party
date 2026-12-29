import 'dart:math';

import 'ball_type.dart';
import 'game_state.dart';
import 'mechanics.dart';
import 'solution_proof.dart';
import 'solver.dart';

/// Why a move was rejected.
enum InvalidReason {
  sameBottle,
  sourceEmpty,
  sourceComplete,
  targetFull,
  mismatch,

  /// The bottle is locked until its key balls are complete.
  locked,

  /// The bottle is frozen until enough transfers were made.
  frozen,
}

/// Outcome of tapping a bottle.
sealed class TapResult {
  const TapResult();
}

/// A ball was picked up from [bottle].
class BallSelected extends TapResult {
  const BallSelected(this.bottle);
  final int bottle;
}

/// The picked-up ball was put back into [bottle].
class BallDeselected extends TapResult {
  const BallDeselected(this.bottle);
  final int bottle;
}

/// The ball moved. [completedBottle] is set when the move completed a bottle.
class BallMoved extends TapResult {
  const BallMoved(this.move, {this.completedBottle, this.solved = false});
  final Move move;
  final int? completedBottle;
  final bool solved;
}

/// The move was rejected; selection is kept on [selected].
class MoveRejected extends TapResult {
  const MoveRejected(this.target, this.reason, {this.selected});
  final int target;
  final InvalidReason reason;
  final int? selected;
}

/// Gameplay rules: selection, moves, undo and power-ups. Contains no
/// rendering or animation code so it can be unit tested in isolation.
class GameEngine {
  GameEngine(
    GameState initial, {
    this.maxExtraBottles = 1,
    this.solver = const Solver(),
  }) : _state = initial,
       _initial = initial;

  /// Resumes a saved game. [current] must come from the same level as
  /// [initial]; [history] is used for undo.
  factory GameEngine.restore(
    GameState initial, {
    required GameState current,
    List<Move> history = const [],
    int moveCount = 0,
    int extraBottlesAdded = 0,
    int maxExtraBottles = 1,
    String? proof,
  }) {
    final engine = GameEngine(initial, maxExtraBottles: maxExtraBottles)
      .._state = current
      .._history.addAll(history)
      .._moveCount = moveCount
      .._extraBottlesAdded = extraBottlesAdded;
    if (proof == null) {
      engine._proofLost = true;
    } else {
      engine._proof.add(proof);
    }
    return engine;
  }

  final GameState _initial;
  final Solver solver;
  final int maxExtraBottles;

  GameState _state;
  final List<Move> _history = [];
  int? _selected;
  int _moveCount = 0;
  int _extraBottlesAdded = 0;
  bool _undoAllowed = true;

  /// Replayable record of this attempt (see [SolutionProof]); one entry per
  /// step (a restored record is kept as one leading entry).
  final List<String> _proof = [];
  bool _proofLost = false;

  GameState get state => _state;
  int? get selected => _selected;
  int get moveCount => _moveCount;
  bool get isSolved => _state.isSolved;
  bool get canUndo => _history.isNotEmpty;
  bool get canAddBottle => _extraBottlesAdded < maxExtraBottles && !isSolved;
  int get extraBottlesAdded => _extraBottlesAdded;
  List<Move> get history => List.unmodifiable(_history);
  GameState get initialState => _initial;

  /// How the current board was reached from the start, for server-side
  /// verification of a win; null when unknown (attempt restored from an old
  /// save without a record).
  String? get proof => _proofLost ? null : _proof.join();

  /// Session-level guard used to make FAILED/COMPLETED undo impossible even
  /// when a stale UI callback still holds the engine reference.
  void setUndoAllowed(bool allowed) => _undoAllowed = allowed;

  /// True when the player cannot make any move (and the puzzle isn't solved).
  bool get isStuck => !isSolved && !_state.hasValidMoves;

  /// Why bottle [index] can't take part in a move right now, if blocked.
  InvalidReason? blockedReason(int index) {
    if (!_state.isBlocked(index)) return null;
    return _state.modifiers[index] is IceModifier
        ? InvalidReason.frozen
        : InvalidReason.locked;
  }

  InvalidReason? validate(int from, int to) {
    if (from == to) return InvalidReason.sameBottle;
    final blocked = blockedReason(from) ?? blockedReason(to);
    if (blocked != null) return blocked;
    if (_state.isEmpty(from)) return InvalidReason.sourceEmpty;
    if (_state.isComplete(from)) return InvalidReason.sourceComplete;
    if (_state.isFull(to)) return InvalidReason.targetFull;
    final top = _state.topOf(to);
    if (top != null && top != _state.topOf(from)) return InvalidReason.mismatch;
    return null;
  }

  /// Handles a tap on bottle [index] following the select → target flow.
  TapResult? tap(int index) {
    if (isSolved || index < 0 || index >= _state.bottleCount) return null;
    final sel = _selected;
    if (sel == null) {
      final blocked = blockedReason(index);
      if (blocked != null) return MoveRejected(index, blocked);
      if (_state.isEmpty(index)) {
        return MoveRejected(index, InvalidReason.sourceEmpty);
      }
      if (_state.isComplete(index)) {
        return MoveRejected(index, InvalidReason.sourceComplete);
      }
      _selected = index;
      return BallSelected(index);
    }
    if (sel == index) {
      _selected = null;
      return BallDeselected(index);
    }
    final reason = validate(sel, index);
    if (reason != null) return MoveRejected(index, reason, selected: sel);
    _selected = null;
    return _commit(Move(sel, index));
  }

  /// Applies a move directly (bypassing selection). Returns null if invalid.
  BallMoved? move(int from, int to) {
    if (validate(from, to) != null) return null;
    _selected = null;
    return _commit(Move(from, to));
  }

  BallMoved _commit(Move m) {
    _state = _state.apply(m);
    _history.add(m);
    _proof.add(SolutionProof.move(m.from, m.to));
    _moveCount++;
    return BallMoved(
      m,
      completedBottle: _state.isComplete(m.to) ? m.to : null,
      solved: _state.isSolved,
    );
  }

  /// Reverts the last move. Returns the reverted move (from→to as played).
  Move? undo() {
    if (!_undoAllowed || _history.isEmpty) return null;
    final last = _history.removeLast();
    _state = _state.transferUnchecked(last.to, last.from);
    _dropLastMoveFromProof();
    _selected = null;
    _moveCount++;
    return last;
  }

  /// Undo reverts the last move since the last shuffle; only extra-bottle
  /// steps (which commute with moves) can follow it in the record.
  void _dropLastMoveFromProof() {
    for (var i = _proof.length - 1; i >= 0; i--) {
      final step = _proof[i];
      if (step == SolutionProof.extraBottle) continue;
      if (step.length == 2 && !step.startsWith('~')) {
        _proof.removeAt(i);
      } else {
        // The move is inside a restored record: trim its last two characters
        // (moves are the record's only 2-char steps after its last shuffle).
        final trimmed = _trimLastMove(step);
        if (trimmed == null) {
          _proofLost = true;
        } else {
          _proof[i] = trimmed;
        }
      }
      return;
    }
    _proofLost = true;
  }

  static String? _trimLastMove(String record) {
    var end = record.length;
    while (end > 0 && record[end - 1] == SolutionProof.extraBottle) {
      end--;
    }
    if (end < 2 || record[end - 1] == ';') return null;
    return record.substring(0, end - 2) + record.substring(end);
  }

  void clearSelection() => _selected = null;

  /// Adds an empty bottle. Returns false if the limit was reached.
  bool addExtraBottle() {
    if (!canAddBottle) return false;
    _state = _state.withExtraBottle();
    _extraBottlesAdded++;
    _proof.add(SolutionProof.extraBottle);
    _selected = null;
    return true;
  }

  /// Randomly redistributes balls of unfinished bottles, keeping each bottle's
  /// fill level, and guarantees the result is solvable and not already solved.
  /// Returns false if no valid shuffle was found.
  ///
  /// Mechanics are never bypassed: completed and BLOCKED bottles (locked,
  /// frozen) are left untouched, and mystery balls stay exactly where they
  /// are, so a shuffle can neither unlock, thaw nor reveal anything.
  bool shuffle(Random random, {int attempts = 40}) {
    if (isSolved) return false;
    // Mystery balls the player hasn't seen, plus those still hidden in the
    // replay of the record (a reveal that was undone is not in the record,
    // and the server must accept this shuffle too).
    final record = proof;
    final pinned = <BallPos>{
      ..._state.hidden,
      ...?(record == null ? null : SolutionProof.replayFrom(_initial, record)?.hidden),
    };
    final fixed = <int>{
      for (var i = 0; i < _state.bottleCount; i++)
        if (_state.isComplete(i) || _state.isBlocked(i)) i,
    };
    final pool = <BallType>[
      for (var i = 0; i < _state.bottleCount; i++)
        if (!fixed.contains(i))
          for (var k = 0; k < _state.bottles[i].length; k++)
            if (!pinned.contains((i, k))) _state.bottles[i][k],
    ];
    for (var a = 0; a < attempts; a++) {
      pool.shuffle(random);
      var cursor = 0;
      final next = <List<BallType>>[];
      for (var i = 0; i < _state.bottleCount; i++) {
        final bottle = _state.bottles[i];
        if (fixed.contains(i)) {
          next.add(bottle);
        } else {
          next.add([
            for (var k = 0; k < bottle.length; k++)
              pinned.contains((i, k)) ? bottle[k] : pool[cursor++],
          ]);
        }
      }
      final candidate = _state.withBottles(next);
      if (candidate.isSolved) continue;
      // Completing a bottle reveals its balls: a shuffle must not do that.
      if (pinned.any((p) => candidate.isComplete(p.$1))) continue;
      if (candidate.canonicalKey == _state.canonicalKey) continue;
      if (!solver.isSolvable(candidate)) continue;
      _state = candidate;
      _history.clear();
      _proof.add(SolutionProof.shuffle(candidate));
      _selected = null;
      return true;
    }
    return false;
  }

  /// Restores the starting layout.
  void reset() {
    _state = _initial;
    _history.clear();
    _selected = null;
    _moveCount = 0;
    _extraBottlesAdded = 0;
    _proof.clear();
    _proofLost = false;
  }
}
