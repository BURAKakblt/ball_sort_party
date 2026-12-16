import '../engine/failure_monitor.dart';
import '../engine/game_engine.dart';
import '../engine/game_state.dart';
import '../engine/solution_proof.dart';
import '../levels/level.dart';

/// Lifecycle of one attempt at a level.
enum LevelStatus { playing, failed, completed }

/// Persisted snapshot of an unfinished attempt (PLAYING or FAILED).
/// COMPLETED attempts are not stored.
class LevelRun {
  const LevelRun({
    required this.status,
    required this.layout,
    required this.history,
    required this.moveCount,
    required this.extraBottlesAdded,
    this.startLayout,
    this.baseLevelSig,
    this.failReason,
    this.failId,
    this.failureLifeCharged = false,
    this.levelSig,
    this.rev = 0,
    this.updatedAtMs,
    this.proof,
  });

  /// Signature of a level's starting layout. Saved with every attempt so an
  /// attempt never resumes on a level whose layout changed in an update.
  static String signatureOf(List<String> layout) => layout.join('|');

  factory LevelRun.fromEngine(
    GameEngine engine,
    LevelStatus status, {
    BoardStatus? failReason,
    String? failId,
    bool failureLifeCharged = false,
    String? baseLevelSig,
  }) {
    final failed = status == LevelStatus.failed;
    return LevelRun(
      status: status,
      layout: engine.state.toLayout(),
      history: engine.history,
      moveCount: engine.moveCount,
      extraBottlesAdded: engine.extraBottlesAdded,
      startLayout: engine.initialState.toLayout(),
      baseLevelSig: baseLevelSig,
      failReason: failed ? failReason : null,
      failId: failed ? failId : null,
      failureLifeCharged: failed ? failureLifeCharged : false,
      levelSig: signatureOf(engine.initialState.toLayout()),
      proof: engine.proof,
    );
  }

  final LevelStatus status;
  final List<String> layout;
  final List<Move> history;
  final int moveCount;
  final int extraBottlesAdded;

  /// The actual starting board for this attempt. New randomized attempts
  /// need this to survive an unexpected app close; old saves omit it and use
  /// the static level layout.
  final List<String>? startLayout;

  /// Signature of the published level definition used to create this attempt.
  final String? baseLevelSig;

  /// Why the attempt failed (deadlock / unsolvable), when FAILED.
  final BoardStatus? failReason;

  /// Unique id of this failure; rescue purchases use it for idempotency.
  final String? failId;

  /// Whether the one-life cost for this failed attempt was already applied.
  /// Older saves omit this field and are charged when they are verified as
  /// genuinely failed.
  final bool failureLifeCharged;

  /// [signatureOf] the level layout this attempt started from (null in saves
  /// written before this field existed).
  final String? levelSig;

  /// Save counter, +1 on every save of this level's attempt. Used to resolve
  /// conflicts between devices (cloud sync): higher revision wins.
  final int rev;

  /// When this attempt was last saved (device clock; informational).
  final int? updatedAtMs;

  /// [SolutionProof] record from the level start to [layout] (null in saves
  /// written before it existed; then rebuilt from [history] when possible).
  final String? proof;

  /// Same attempt with a new revision / timestamp.
  LevelRun stamped(int rev, int updatedAtMs) => LevelRun(
    status: status,
    layout: layout,
    history: history,
    moveCount: moveCount,
    extraBottlesAdded: extraBottlesAdded,
    startLayout: startLayout,
    baseLevelSig: baseLevelSig,
    failReason: failReason,
    failId: failId,
    failureLifeCharged: failureLifeCharged,
    levelSig: levelSig,
    rev: rev,
    updatedAtMs: updatedAtMs,
    proof: proof,
  );

  bool get isFailed => status == LevelStatus.failed;

  LevelRun copyWith({LevelStatus? status, BoardStatus? failReason}) => LevelRun(
    status: status ?? this.status,
    layout: layout,
    history: history,
    moveCount: moveCount,
    extraBottlesAdded: extraBottlesAdded,
    startLayout: startLayout,
    baseLevelSig: baseLevelSig,
    failReason: failReason ?? this.failReason,
    failId: failId,
    failureLifeCharged: failureLifeCharged,
    levelSig: levelSig,
    rev: rev,
    updatedAtMs: updatedAtMs,
    proof: proof,
  );

  /// Rebuilds the engine for [level].
  GameEngine toEngine(Level level) {
    final attempt = _attemptLevel(level);
    return GameEngine.restore(
      attempt.createState(),
      current: GameState.parse(layout, capacity: attempt.capacity),
      history: history,
      moveCount: moveCount,
      extraBottlesAdded: extraBottlesAdded,
      proof: proofFor(level),
    );
  }

  Level _attemptLevel(Level fallback) => startLayout == null
      ? fallback
      : Level(
          number: fallback.number,
          layout: startLayout!,
          par: fallback.par,
          capacity: fallback.capacity,
        );

  /// A record that provably leads from [level]'s start to [layout]: the saved
  /// one, or (older saves) one rebuilt from [history] — valid when no shuffle
  /// happened. Null when it can't be proven; the attempt still resumes, but
  /// a win can't be verified by the server.
  String? proofFor(Level level) {
    final attemptLevel = _attemptLevel(level);
    bool reaches(String p) =>
        SolutionProof.replay(attemptLevel, p)?.toLayout().join('|') ==
        layout.join('|');
    if (proof != null) return reaches(proof!) ? proof : null;
    if (extraBottlesAdded > 1) return null;
    // An extra bottle commutes with the moves around it, so it can lead.
    final rebuilt =
        '${extraBottlesAdded == 1 ? SolutionProof.extraBottle : ''}'
        '${history.map((m) => SolutionProof.move(m.from, m.to)).join()}';
    return reaches(rebuilt) ? rebuilt : null;
  }

  /// Guards against corrupted or outdated saves: same balls as the level,
  /// a sane bottle count and capacity, valid history indices.
  bool isValidFor(Level level) {
    try {
      final start = _attemptLevel(level).createState();
      final base = level.createState();
      final state = GameState.parse(layout, capacity: level.capacity);
      if (baseLevelSig != null && baseLevelSig != signatureOf(level.layout)) {
        return false;
      }
      if (baseLevelSig == null &&
          startLayout != null &&
          signatureOf(start.toLayout()) != signatureOf(level.layout)) {
        return false;
      }
      if (extraBottlesAdded < 0 || extraBottlesAdded > 1) return false;
      if (state.bottleCount != start.bottleCount + extraBottlesAdded) {
        return false;
      }
      if (state.bottles.any((b) => b.length > level.capacity)) return false;
      String balls(GameState s) =>
          (s.bottles.expand((b) => b).map((t) => t.code).toList()..sort())
              .join();
      if (balls(state) != balls(start)) return false;
      if (balls(start) != balls(base)) return false;
      if (history.any(
        (m) => m.from >= state.bottleCount || m.to >= state.bottleCount,
      )) {
        return false;
      }
      if (moveCount < 0 || state.isSolved) return false;
      if (levelSig != null) return levelSig == signatureOf(start.toLayout());
      // Older save without a signature: accept only if undoing its history
      // leads back exactly to this level's start (proves same layout).
      var back = state;
      for (final m in history.reversed) {
        if (back.isEmpty(m.to)) return false;
        back = back.transferUnchecked(m.to, m.from);
      }
      final expected = [
        ...start.toLayout(),
        for (var i = 0; i < extraBottlesAdded; i++) '',
      ];
      return back.toLayout().join('|') == expected.join('|');
    } catch (_) {
      return false;
    }
  }

  Map<String, Object?> toJson() => {
    'status': status.name,
    'reason': failReason?.name,
    'layout': layout,
    // Firestore does not allow an array to contain another array.  The old
    // local-save shape used `[from, to]` entries, so encode cloud/local
    // snapshots as maps while keeping the reader backward compatible below.
    'history': [
      for (final m in history) {'from': m.from, 'to': m.to},
    ],
    'moves': moveCount,
    'extra': extraBottlesAdded,
    if (failId != null) 'failId': failId,
    if (failureLifeCharged) 'lifeCharged': true,
    if (levelSig != null) 'sig': levelSig,
    if (rev > 0) 'rev': rev,
    if (updatedAtMs != null) 'at': updatedAtMs,
    if (proof != null) 'proof': proof,
    if (startLayout != null) 'start': startLayout,
    if (baseLevelSig != null) 'baseSig': baseLevelSig,
  };

  static LevelRun? fromJson(Object? json) {
    if (json is! Map) return null;
    try {
      final status = LevelStatus.values.byName(json['status'] as String);
      if (status == LevelStatus.completed) return null;
      final reason = json['reason'] as String?;
      return LevelRun(
        status: status,
        failReason: reason == null ? null : BoardStatus.values.byName(reason),
        layout: [for (final b in json['layout'] as List) b as String],
        startLayout: json['start'] == null
            ? null
            : [for (final b in json['start'] as List) b as String],
        baseLevelSig: json['baseSig'] as String?,
        history: [
          for (final m in json['history'] as List)
            if (m is Map)
              Move((m['from'] as num).toInt(), (m['to'] as num).toInt())
            else
              // Legacy local saves used nested [from, to] arrays.  They are
              // still accepted on read, but are never emitted again.
              Move((m as List)[0] as int, m[1] as int),
        ],
        moveCount: (json['moves'] as num).toInt(),
        extraBottlesAdded: (json['extra'] as num).toInt(),
        failId: json['failId'] as String?,
        failureLifeCharged: json['lifeCharged'] == true,
        levelSig: json['sig'] as String?,
        rev: (json['rev'] as num?)?.toInt() ?? 0,
        updatedAtMs: (json['at'] as num?)?.toInt(),
        proof: json['proof'] is String ? json['proof'] as String : null,
      );
    } catch (_) {
      return null;
    }
  }
}
