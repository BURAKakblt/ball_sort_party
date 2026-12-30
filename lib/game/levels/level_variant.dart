import 'dart:math';

import '../engine/game_engine.dart';
import '../engine/game_state.dart';
import 'level.dart';

/// Creates a safe starting board for a new attempt.
///
/// Tutorial levels stay fixed so their teaching sequence is stable. L6–50
/// levels use the same fill levels, ball count and capacity, but a bounded
/// solver-checked redistribution of unfinished bottles. [GameEngine.shuffle]
/// only returns success after its solver finds a solution, so a failed search
/// falls back to the published board instead of exposing an unverified board.
class LevelVariantFactory {
  LevelVariantFactory._();

  static final _last = <int, String>{};

  static Level forNewAttempt(Level level, {Random? random, int attempts = 12}) {
    // Keep the authored puzzles and exact move targets for the new campaign.
    // Levels with mechanics are authored around exact positions.
    if (level.number <= 5 || level.number >= 51 || !level.mechanics.isEmpty) {
      return level;
    }
    final rng = random ?? Random.secure();
    final base = level.createState();
    final originalKey = _equivalenceKey(base);
    final previousKey = _last[level.number];

    for (var i = 0; i < attempts; i++) {
      final engine = GameEngine(base);
      if (!engine.shuffle(rng, attempts: 8)) continue;
      final candidate = engine.state;
      final key = _equivalenceKey(candidate);
      if (key == originalKey || key == previousKey) continue;
      final variant = Level(
        number: level.number,
        layout: candidate.toLayout(),
        par: level.par,
        capacity: level.capacity,
        sourceSignature: level.signature,
      );
      _last[level.number] = key;
      return variant;
    }

    // A bounded search is a safety feature. The static board is already
    // solver-verified and is always preferable to blocking the UI.
    _last[level.number] = originalKey;
    return level;
  }

  /// Test-only reset for deterministic variant tests.
  static void resetForTests() => _last.clear();

  /// Canonicalizes bottle order and color names, so a mere bottle reorder or
  /// color rename is not counted as a genuinely different combination.
  static String _equivalenceKey(GameState state) {
    final names = <String, String>{};
    var next = 0;
    final bottles = <String>[];
    for (final bottle in state.bottles) {
      final normalized = StringBuffer();
      for (final type in bottle) {
        final code = type.code;
        final name = names.putIfAbsent(
          code,
          () => String.fromCharCode(65 + next++),
        );
        normalized.write(name);
      }
      bottles.add(normalized.toString());
    }
    bottles.sort();
    return bottles.join('|');
  }
}
