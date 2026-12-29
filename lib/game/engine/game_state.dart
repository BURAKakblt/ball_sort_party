import 'ball_type.dart';
import 'mechanics.dart';

/// A single ball transfer between two bottles.
class Move {
  const Move(this.from, this.to);

  final int from;
  final int to;

  @override
  bool operator ==(Object other) =>
      other is Move && other.from == from && other.to == to;

  @override
  int get hashCode => Object.hash(from, to);

  @override
  String toString() => 'Move($from -> $to)';
}

/// Immutable snapshot of the board. Each bottle lists balls bottom → top.
///
/// Besides the balls it carries the level's bottle [modifiers] (lock, ice),
/// the number of successful [transfers] (what ice counts) and which balls
/// are still [hidden] (mystery). Rules never depend on [hidden]; it only
/// controls what the player is shown (see [visibleTypeAt]).
class GameState {
  GameState(
    List<List<BallType>> bottles, {
    this.capacity = 4,
    Map<int, BottleModifier> modifiers = const {},
    this.transfers = 0,
    Set<BallPos> hidden = const {},
  }) : bottles = List.unmodifiable(
         bottles.map((b) => List<BallType>.unmodifiable(b)),
       ),
       modifiers = modifiers.isEmpty ? const {} : Map.unmodifiable(modifiers) {
    this.hidden = hidden.isEmpty ? const {} : Set.unmodifiable(_stillHidden(hidden));
  }

  /// Parses the compact format: one string per bottle, bottom → top.
  /// Example: `['BFS', 'SB', '']`.
  factory GameState.parse(
    List<String> layout, {
    int capacity = 4,
    LevelMechanics mechanics = LevelMechanics.none,
  }) {
    return GameState(
      [
        for (final bottle in layout)
          [for (final c in bottle.split('')) BallType.fromCode(c)],
      ],
      capacity: capacity,
      modifiers: mechanics.modifiers,
      hidden: mechanics.hidden.toSet(),
    );
  }

  final List<List<BallType>> bottles;
  final int capacity;

  /// Bottle index → modifier; bottles without an entry are plain.
  final Map<int, BottleModifier> modifiers;

  /// Successful transfers since the level start (undo takes one back;
  /// shuffles and extra bottles don't count).
  final int transfers;

  /// Positions of balls whose identity has not been revealed yet. A ball is
  /// revealed as soon as nothing covers it (or its bottle is complete) and
  /// never hidden again.
  late final Set<BallPos> hidden;

  int get bottleCount => bottles.length;

  BallType? topOf(int index) =>
      bottles[index].isEmpty ? null : bottles[index].last;

  bool isEmpty(int index) => bottles[index].isEmpty;

  bool isFull(int index) => bottles[index].length >= capacity;

  /// A bottle is complete when it is full and holds a single ball type.
  bool isComplete(int index) {
    final b = bottles[index];
    return b.length == capacity && b.every((t) => t == b.first);
  }

  /// True when some bottle is complete with [type] balls.
  bool hasCompleted(BallType type) {
    for (var i = 0; i < bottles.length; i++) {
      if (bottles[i].isNotEmpty && bottles[i].first == type && isComplete(i)) {
        return true;
      }
    }
    return false;
  }

  int countOf(BallType type) =>
      bottles.fold(0, (n, b) => n + b.where((t) => t == type).length);

  /// True while a modifier (lock, ice) keeps balls out of and in [index].
  bool isBlocked(int index) => _blocked.contains(index);

  /// Computed once per board: lock checks scan the bottles.
  late final Set<int> _blocked = modifiers.isEmpty
      ? const {}
      : {
          for (final e in modifiers.entries)
            if (e.key < bottles.length && e.value.blocks(this, e.key)) e.key,
        };

  /// True when an ice bottle still waits for transfers.
  bool get hasPendingThaw {
    for (final e in modifiers.entries) {
      if (e.value is IceModifier && e.value.blocks(this, e.key)) return true;
    }
    return false;
  }

  bool isHidden(int bottle, int slot) => hidden.contains((bottle, slot));

  /// What the player may see at a position: null for a mystery ball.
  BallType? visibleTypeAt(int bottle, int slot) =>
      isHidden(bottle, slot) ? null : bottles[bottle][slot];

  /// Solved when every bottle is either empty or complete.
  bool get isSolved {
    for (var i = 0; i < bottles.length; i++) {
      if (bottles[i].isNotEmpty && !isComplete(i)) return false;
    }
    return true;
  }

  bool canMove(int from, int to) {
    if (from == to) return false;
    if (from < 0 || to < 0 || from >= bottleCount || to >= bottleCount) {
      return false;
    }
    if (isEmpty(from) || isComplete(from)) return false;
    if (isFull(to)) return false;
    if (isBlocked(from) || isBlocked(to)) return false;
    final target = topOf(to);
    return target == null || target == topOf(from);
  }

  GameState apply(Move move) {
    assert(canMove(move.from, move.to), 'Illegal move $move');
    return _transfer(move.from, move.to, 1);
  }

  /// Takes back the move [to] → [from] without validation (used for undo):
  /// the ball returns and the transfer no longer counts.
  GameState transferUnchecked(int from, int to) => _transfer(from, to, -1);

  GameState _transfer(int from, int to, int counted) {
    final next = [for (final b in bottles) List<BallType>.of(b)];
    next[to].add(next[from].removeLast());
    return _with(next, transfers: transfers + counted < 0 ? 0 : transfers + counted);
  }

  /// Same mechanics and counters with other ball positions (shuffle).
  GameState withBottles(List<List<BallType>> next) => _with(next);

  GameState _with(List<List<BallType>> next, {int? transfers}) => GameState(
    next,
    capacity: capacity,
    modifiers: modifiers,
    transfers: transfers ?? this.transfers,
    hidden: hidden,
  );

  GameState withExtraBottle() => _with([...bottles, const []]);

  Iterable<Move> validMoves() sync* {
    for (var f = 0; f < bottleCount; f++) {
      for (var t = 0; t < bottleCount; t++) {
        if (canMove(f, t)) yield Move(f, t);
      }
    }
  }

  bool get hasValidMoves => validMoves().isNotEmpty;

  /// Key used for solver de-duplication: two boards with the same key have
  /// the same future. Plain bottles (and bottles whose modifier no longer
  /// blocks — that is permanent going forward) are interchangeable, so they
  /// are sorted; blocked bottles keep their position and state.
  String get canonicalKey {
    final plain = <String>[];
    final blocked = <String>[];
    for (var i = 0; i < bottles.length; i++) {
      final content = bottles[i].map((t) => t.code).join();
      if (isBlocked(i)) {
        blocked.add('$i:${modifiers[i]!.keyPart(this, i)}:$content');
      } else {
        plain.add(content);
      }
    }
    plain.sort();
    return blocked.isEmpty ? plain.join('|') : '${plain.join('|')}#${blocked.join('|')}';
  }

  List<String> toLayout() => [
    for (final b in bottles) b.map((t) => t.code).join(),
  ];

  /// Hidden positions that are still covered by another ball and not in a
  /// completed bottle.
  Set<BallPos> _stillHidden(Set<BallPos> candidates) => {
    for (final p in candidates)
      if (p.$1 >= 0 &&
          p.$1 < bottles.length &&
          p.$2 >= 0 &&
          p.$2 < bottles[p.$1].length - 1 &&
          !isComplete(p.$1))
        p,
  };

  @override
  String toString() => 'GameState(${toLayout()})';
}
