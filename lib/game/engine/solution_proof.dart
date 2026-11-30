import '../levels/level.dart';
import 'ball_type.dart';
import 'game_state.dart';

/// Compact, replayable record of how a level was solved, sent with a level
/// reward claim and re-played by the server (functions/src/verify.ts).
///
/// Steps, concatenated:
///   `ft`        a move from bottle f to bottle t (single digits, ≤ 10 bottles)
///   `+`         one extra empty bottle (power-up / rescue; at most one)
///   `~L;`       a shuffle: the resulting layout L (bottles joined by `.`)
///
/// Undo removes the undone move from the record, so the record always replays
/// from the level's start to the current board.
abstract final class SolutionProof {
  /// Limits shared with the server.
  static const maxLength = 8192;
  static const maxMoves = 1500;
  static const maxShuffles = 10;

  static String move(int from, int to) => '$from$to';
  static const extraBottle = '+';
  static String shuffle(GameState s) => '~${s.toLayout().join('.')};';

  /// Replays [proof] from [level]'s start with the game rules. Returns the
  /// final board, or null when any step is illegal or the proof is malformed.
  static GameState? replay(Level level, String proof) {
    if (proof.length > maxLength) return null;
    var state = level.createState();
    var moves = 0, extras = 0, shuffles = 0;
    var i = 0;
    while (i < proof.length) {
      final c = proof[i];
      if (c == '+') {
        if (++extras > 1) return null;
        state = state.withExtraBottle();
        i++;
      } else if (c == '~') {
        final end = proof.indexOf(';', i);
        if (end < 0 || ++shuffles > maxShuffles) return null;
        final next = _parseLayout(proof.substring(i + 1, end), state.capacity);
        if (next == null || !isLegalShuffle(state, next)) return null;
        state = next;
        i = end + 1;
      } else {
        if (i + 1 >= proof.length) return null;
        final from = int.tryParse(proof[i]), to = int.tryParse(proof[i + 1]);
        if (from == null || to == null || !state.canMove(from, to) || ++moves > maxMoves) return null;
        state = state.apply(Move(from, to));
        i += 2;
      }
    }
    return state;
  }

  /// True when [proof] solves [level] by the rules.
  static bool solves(Level level, String proof) => replay(level, proof)?.isSolved ?? false;

  /// A shuffle may only rearrange balls of unfinished bottles, keeping every
  /// bottle's fill level and leaving completed bottles untouched (exactly what
  /// GameEngine.shuffle produces).
  static bool isLegalShuffle(GameState before, GameState after) {
    if (after.bottleCount != before.bottleCount) return false;
    final pool = <String>[], pool2 = <String>[];
    for (var b = 0; b < before.bottleCount; b++) {
      if (after.bottles[b].length != before.bottles[b].length) return false;
      if (before.isComplete(b)) {
        if (after.toLayout()[b] != before.toLayout()[b]) return false;
      } else {
        pool.addAll(before.bottles[b].map((t) => t.code));
        pool2.addAll(after.bottles[b].map((t) => t.code));
      }
    }
    pool.sort();
    pool2.sort();
    return pool.join() == pool2.join() && !after.isSolved;
  }

  static GameState? _parseLayout(String raw, int capacity) {
    try {
      final bottles = raw.split('.');
      if (bottles.any((b) => b.length > capacity)) return null;
      return GameState([
        for (final b in bottles) [for (final c in b.split('')) if (c.isNotEmpty) BallType.fromCode(c)],
      ], capacity: capacity);
    } catch (_) {
      return null;
    }
  }
}
