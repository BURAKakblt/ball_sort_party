import '../engine/ball_type.dart';
import '../engine/game_state.dart';
import '../engine/mechanics.dart';

/// Static definition of a puzzle.
class Level {
  const Level({
    required this.number,
    required this.layout,
    required this.par,
    this.capacity = 4,
    this.sourceSignature,
    this.mechanics = LevelMechanics.none,
  });

  final int number;

  /// One string per bottle, bottom → top, using [BallType.code].
  final List<String> layout;

  /// Minimum moves to solve (computed by `tool/level_tool.dart`).
  final int par;

  final int capacity;

  /// Published layout signature when this is a randomized attempt variant.
  /// Null for the static definitions in [level_data.dart].
  final String? sourceSignature;

  /// Mystery balls and bottle modifiers (lock, ice). Empty for levels 1–200
  /// published so far.
  final LevelMechanics mechanics;

  GameState createState() =>
      GameState.parse(layout, capacity: capacity, mechanics: mechanics);

  /// Identifies this exact puzzle (layout + mechanics). Saved stars and
  /// attempts are tied to it. Levels without mechanics keep the plain layout
  /// signature used since 1.0, so their records stay valid.
  String get signature => mechanics.isEmpty
      ? layout.join('|')
      : '${layout.join('|')}#${mechanics.encode()}';

  Set<BallType> get ballTypes => {
    for (final b in layout)
      for (final c in b.split('')) BallType.fromCode(c),
  };

  /// 3 stars at par (+ small slack), 2 stars for a reasonable solve.
  ///
  /// [par] is computed with full knowledge of every ball, so each mystery
  /// ball adds one move of slack: the player may need a move to find out
  /// what it is.
  int starsFor(int moves) {
    final slack = mechanics.hidden.length;
    if (moves <= par + 2 + slack) return 3;
    if (moves <= (par * 1.5).ceil() + 3 + slack) return 2;
    return 1;
  }
}
