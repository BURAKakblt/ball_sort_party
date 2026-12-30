import 'dart:math';

import 'ball_type.dart';
import 'game_state.dart';

/// A rule attached to one bottle that can make it unusable for a while
/// (lock, ice, …). While [blocks] is true no ball may be taken from or put
/// into that bottle.
///
/// Whether a bottle is blocked is always DERIVED from the board (completed
/// bottles, [GameState.transfers]), never stored separately, so undo, saves,
/// shuffles and the server replay stay consistent automatically. Once a
/// modifier stops blocking it never blocks again during forward play
/// (completed bottles and the transfer count never go back), which lets the
/// solver treat a released bottle like a plain one.
///
/// A new bottle mechanic = one subclass + its [decode] case (and the
/// mirror in functions/src/verify.ts). The engine, solver and shuffle only
/// talk to this interface.
sealed class BottleModifier {
  const BottleModifier();

  /// Stable id of the mechanic (tutorials, analytics); never a level number.
  String get kind;

  /// Short spec, e.g. `L:B` (locked until basketballs are complete) or
  /// `I:4` (frozen for 4 transfers). Used in level data and signatures.
  String encode();

  /// True while the bottle can neither give nor take balls.
  bool blocks(GameState state, int bottle);

  /// What distinguishes two boards whose futures differ while this bottle is
  /// blocked (part of [GameState.canonicalKey]).
  String keyPart(GameState state, int bottle);

  /// Problems with this modifier on [bottle] of [start] (empty = valid).
  List<String> validate(GameState start, int bottle);

  static BottleModifier decode(String spec) {
    final parts = spec.split(':');
    if (parts.length == 2) {
      switch (parts[0]) {
        case 'L':
          return LockModifier(BallType.fromCode(parts[1]));
        case 'I':
          final n = int.tryParse(parts[1]);
          if (n != null) return IceModifier(n);
      }
    }
    throw FormatException('Unknown bottle modifier', spec);
  }
}

/// Locked until every [key] ball sits in a completed bottle.
final class LockModifier extends BottleModifier {
  const LockModifier(this.key);

  final BallType key;

  @override
  String get kind => 'lock';

  @override
  String encode() => 'L:${key.code}';

  @override
  bool blocks(GameState state, int bottle) => !state.hasCompleted(key);

  @override
  String keyPart(GameState state, int bottle) => encode();

  @override
  List<String> validate(GameState start, int bottle) {
    final keys = start.countOf(key);
    return [
      if (keys == 0 || keys % start.capacity != 0)
        'lock $bottle: key ${key.code} cannot form a complete bottle ($keys balls)',
      if (start.bottles[bottle].contains(key))
        'lock $bottle: holds its own key ${key.code} and can never open',
    ];
  }

  @override
  bool operator ==(Object other) => other is LockModifier && other.key == key;

  @override
  int get hashCode => key.hashCode;
}

/// Frozen until [thawMoves] successful transfers have been made in total.
/// Undo takes a transfer back (the ice may freeze again); invalid moves,
/// selections, shuffles and extra bottles do not count.
final class IceModifier extends BottleModifier {
  const IceModifier(this.thawMoves);

  static const maxThawMoves = 30;

  final int thawMoves;

  @override
  String get kind => 'ice';

  /// Transfers still needed before the bottle thaws (0 = thawed).
  int remaining(GameState state) => max(0, thawMoves - state.transfers);

  @override
  String encode() => 'I:$thawMoves';

  @override
  bool blocks(GameState state, int bottle) => remaining(state) > 0;

  @override
  String keyPart(GameState state, int bottle) => 'I${remaining(state)}';

  @override
  List<String> validate(GameState start, int bottle) => [
    if (thawMoves < 1 || thawMoves > maxThawMoves)
      'ice $bottle: thaw moves must be 1..$maxThawMoves (got $thawMoves)',
  ];

  @override
  bool operator ==(Object other) => other is IceModifier && other.thawMoves == thawMoves;

  @override
  int get hashCode => thawMoves.hashCode;
}

/// A ball position: bottle index and slot counted from the bottom.
typedef BallPos = (int bottle, int slot);

/// Static mechanics of a level: hidden (mystery) balls and bottle modifiers.
///
/// Mystery balls change only what the player sees: the engine always knows
/// every ball's real type and the rules never look at visibility.
final class LevelMechanics {
  const LevelMechanics({this.hidden = const [], this.modifiers = const {}});

  static const none = LevelMechanics();

  /// Project limits shared with the level tooling and the server.
  static const maxBottles = 9; // + 1 extra bottle = 10 (single-digit proof)
  static const maxBallTypes = 7;

  /// Initially hidden balls (never the top ball of a bottle).
  final List<BallPos> hidden;

  /// Bottle index → modifier (at most one per bottle).
  final Map<int, BottleModifier> modifiers;

  bool get isEmpty => hidden.isEmpty && modifiers.isEmpty;

  /// Id of mystery balls (see [BottleModifier.kind] for bottle mechanics).
  static const mysteryKind = 'mystery';

  /// Mechanic ids present in this level, in tutorial order.
  List<String> get kinds => [
    if (hidden.isNotEmpty) mysteryKind,
    for (final k in const ['ice', 'lock'])
      if (modifiers.values.any((m) => m.kind == k)) k,
    // Mechanics added later appear after the known ones.
    ...{for (final m in modifiers.values) m.kind}.where((k) => k != 'ice' && k != 'lock'),
  ];

  /// Canonical text form, e.g. `H0.1,3.0;M2=L:B,4=I:3`. Empty when none.
  String encode() {
    if (isEmpty) return '';
    final h = [for (final (b, s) in hidden) '$b.$s']..sort();
    final m = [for (final k in modifiers.keys.toList()..sort()) '$k=${modifiers[k]!.encode()}'];
    return [if (h.isNotEmpty) 'H${h.join(',')}', if (m.isNotEmpty) 'M${m.join(',')}'].join(';');
  }

  static LevelMechanics decode(String text) {
    if (text.isEmpty) return none;
    final hidden = <BallPos>[];
    final modifiers = <int, BottleModifier>{};
    for (final part in text.split(';')) {
      if (part.startsWith('H')) {
        for (final p in part.substring(1).split(',')) {
          final xy = p.split('.');
          hidden.add((int.parse(xy[0]), int.parse(xy[1])));
        }
      } else if (part.startsWith('M')) {
        for (final p in part.substring(1).split(',')) {
          final i = p.indexOf('=');
          final bottle = int.parse(p.substring(0, i));
          // One modifier per bottle: e.g. ice + lock together is not allowed.
          if (modifiers.containsKey(bottle)) throw FormatException('Two modifiers on bottle $bottle', text);
          modifiers[bottle] = BottleModifier.decode(p.substring(i + 1));
        }
      } else {
        throw FormatException('Unknown mechanics part', part);
      }
    }
    return LevelMechanics(hidden: hidden, modifiers: modifiers);
  }

  /// Every problem that would make a level built from [layout] invalid or
  /// impossible regardless of how it is played (empty = valid). Solvability
  /// itself is proven separately by the solver.
  List<String> validate(List<String> layout, {int capacity = 4}) {
    final errors = <String>[];
    final GameState start;
    try {
      start = GameState.parse(layout, capacity: capacity);
    } on Object catch (e) {
      return ['layout: $e'];
    }
    if (start.bottleCount > maxBottles) {
      errors.add('${start.bottleCount} bottles (max $maxBottles + 1 extra)');
    }
    final types = {for (final b in start.bottles) ...b};
    if (types.length > maxBallTypes) errors.add('${types.length} ball types (max $maxBallTypes)');
    final seen = <BallPos>{};
    for (final pos in hidden) {
      final (b, s) = pos;
      if (!seen.add(pos)) errors.add('hidden $b.$s listed twice');
      if (b < 0 || b >= start.bottleCount || s < 0 || s >= start.bottles[b].length) {
        errors.add('hidden $b.$s is not a ball');
      } else if (s == start.bottles[b].length - 1) {
        errors.add('hidden $b.$s is a top ball');
      }
    }
    for (final e in modifiers.entries) {
      if (e.key < 0 || e.key >= start.bottleCount) {
        errors.add('modifier on missing bottle ${e.key}');
        continue;
      }
      errors.addAll(e.value.validate(start, e.key));
    }
    errors.addAll(_lockCycles(start));
    return errors;
  }

  /// Lock A waits for lock B when B holds a ball of A's key type. A cycle
  /// (A waits for B, B waits for A, …) can never open.
  List<String> _lockCycles(GameState start) {
    final locks = {
      for (final e in modifiers.entries)
        if (e.value is LockModifier && e.key >= 0 && e.key < start.bottleCount) e.key: (e.value as LockModifier).key,
    };
    final waits = {
      for (final a in locks.keys)
        a: [
          for (final b in locks.keys)
            if (b != a && start.bottles[b].contains(locks[a])) b,
        ],
    };
    final state = <int, int>{}; // 1 = visiting, 2 = done
    final errors = <String>[];
    bool visit(int n, List<int> path) {
      if (state[n] == 2) return false;
      if (state[n] == 1) {
        errors.add('locks wait on each other: ${[...path.skipWhile((x) => x != n), n].join(' → ')}');
        return true;
      }
      state[n] = 1;
      for (final m in waits[n]!) {
        if (visit(m, [...path, n])) return true;
      }
      state[n] = 2;
      return false;
    }

    for (final n in locks.keys) {
      if (visit(n, [])) break;
    }
    return errors;
  }
}
