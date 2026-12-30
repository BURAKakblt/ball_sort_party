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
///
/// The format is unchanged by mechanics: the level's own definition supplies
/// locks, ice and mystery balls, and the replay applies the same rules as the
/// game (a locked or frozen bottle can't be used, ice counts the replayed
/// transfers, a shuffle can't touch blocked bottles or mystery balls).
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
  static GameState? replay(Level level, String proof) => replayFrom(level.createState(), proof);

  /// [replay] from an explicit starting board.
  static GameState? replayFrom(GameState start, String proof) {
    if (proof.length > maxLength) return null;
    var state = start;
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
        final bottles = _parseLayout(proof.substring(i + 1, end), state.capacity);
        if (bottles == null || bottles.length != state.bottleCount) return null;
        final next = state.withBottles(bottles);
        if (!isLegalShuffle(state, next)) return null;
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

  /// A shuffle may only rearrange balls of unfinished, unblocked bottles,
  /// keeping every bottle's fill level, leaving completed and blocked
  /// (locked / frozen) bottles and every mystery ball untouched, and must not
  /// reveal a mystery ball (exactly what GameEngine.shuffle produces).
  static bool isLegalShuffle(GameState before, GameState after) {
    if (after.bottleCount != before.bottleCount) return false;
    final pool = <String>[], pool2 = <String>[];
    for (var b = 0; b < before.bottleCount; b++) {
      final x = before.bottles[b], y = after.bottles[b];
      if (y.length != x.length) return false;
      if (before.isComplete(b) || before.isBlocked(b)) {
        for (var k = 0; k < x.length; k++) {
          if (x[k] != y[k]) return false;
        }
        continue;
      }
      for (var k = 0; k < x.length; k++) {
        if (before.isHidden(b, k)) {
          if (x[k] != y[k]) return false;
        } else {
          pool.add(x[k].code);
          pool2.add(y[k].code);
        }
      }
    }
    pool.sort();
    pool2.sort();
    return pool.join() == pool2.join() &&
        !after.isSolved &&
        after.hidden.length == before.hidden.length;
  }

  static List<List<BallType>>? _parseLayout(String raw, int capacity) {
    try {
      final bottles = raw.split('.');
      if (bottles.any((b) => b.length > capacity)) return null;
      return [
        for (final b in bottles) [for (final c in b.split('')) if (c.isNotEmpty) BallType.fromCode(c)],
      ];
    } catch (_) {
      return null;
    }
  }
}
