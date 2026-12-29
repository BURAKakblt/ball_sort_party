import '../engine/failure_monitor.dart';
import '../engine/game_engine.dart';
import '../engine/game_state.dart';
import '../engine/mechanics.dart';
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
    this.transfers,
    this.hidden,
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
      transfers: engine.state.transfers,
      hidden: engine.state.hidden.toList(),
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

  /// Successful transfers counted by ice (null in saves written before
  /// mechanics existed: then 0, those levels have no ice).
  final int? transfers;

  /// Mystery balls still hidden on [layout] (null in older saves: nothing
  /// hidden). Revealed balls are never hidden again, also after undo.
  final List<BallPos>? hidden;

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
    transfers: transfers,
    hidden: hidden,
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
    transfers: transfers,
    hidden: hidden,
  );

  /// Rebuilds the engine for [level].
  GameEngine toEngine(Level level) {
    final attempt = _attemptLevel(level);
    return GameEngine.restore(
      attempt.createState(),
      current: currentState(attempt),
      history: history,
      moveCount: moveCount,
      extraBottlesAdded: extraBottlesAdded,
      proof: proofFor(level),
    );
  }

  /// The saved board with the level's mechanics and their saved progress.
  GameState currentState(Level level) => GameState.parse(
    layout,
    capacity: level.capacity,
    mechanics: LevelMechanics(
      modifiers: level.mechanics.modifiers,
      hidden: hidden ?? const [],
    ),
  )._withTransfers(transfers ?? 0);

  Level _attemptLevel(Level fallback) => startLayout == null
      ? fallback
      : Level(
          number: fallback.number,
          layout: startLayout!,
          par: fallback.par,
          capacity: fallback.capacity,
          mechanics: fallback.mechanics,
        );

  /// A record that provably leads from [level]'s start to [layout]: the saved
  /// one, or (older saves) one rebuilt from [history] — valid when no shuffle
  /// happened. Null when it can't be proven; the attempt still resumes, but
  /// a win can't be verified by the server.
  String? proofFor(Level level) {
    final attemptLevel = _attemptLevel(level);
    // The record must lead to this board AND to the same ice progress.
    bool reaches(String p) {
      final end = SolutionProof.replay(attemptLevel, p);
      return end != null &&
          end.toLayout().join('|') == layout.join('|') &&
          (attemptLevel.mechanics.modifiers.isEmpty || end.transfers == (transfers ?? 0));
    }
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
      final state = currentState(level);
      if (baseLevelSig != null && baseLevelSig != level.signature) {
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
      if ((transfers ?? 0) < 0) return false;
      // Mystery balls can only stay where the level put them.
      final hiddenNow = hidden ?? const [];
      final hiddenAtStart = level.mechanics.hidden.toSet();
      if (hiddenNow.any((p) => !hiddenAtStart.contains(p) ||
          state.bottles[p.$1][p.$2] != base.bottles[p.$1][p.$2])) {
        return false;
      }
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
    if ((transfers ?? 0) > 0) 'xfer': transfers,
    if (hidden != null && hidden!.isNotEmpty)
      'hidden': [for (final (b, k) in hidden!) [b, k]],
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
        transfers: (json['xfer'] as num?)?.toInt(),
        hidden: json['hidden'] == null
            ? null
            : [
                for (final p in json['hidden'] as List)
                  ((p as List)[0] as int, p[1] as int),
              ],
      );
    } catch (_) {
      return null;
    }
  }
}

extension on GameState {
  GameState _withTransfers(int n) => n == transfers
      ? this
      : GameState(
          bottles,
          capacity: capacity,
          modifiers: modifiers,
          transfers: n,
          hidden: hidden,
        );
}
