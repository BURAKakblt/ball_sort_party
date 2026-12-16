import '../../data/player_progress.dart';
import '../engine/failure_monitor.dart';
import '../engine/game_engine.dart';
import '../levels/level.dart';
import 'level_run.dart';
import '../../debug/session_trace.dart';

/// Result of asking to restart the level.
enum RestartResult {
  /// Free restart during normal play.
  restartedFree,

  /// FAILED level restarted; exactly one life was spent.
  restartedPaidLife,

  /// FAILED level and no lives: nothing changed.
  noLives,
}

/// State machine for one level attempt: PLAYING → FAILED → (rescue) PLAYING,
/// PLAYING → COMPLETED. Every transition is persisted via [PlayerProgress],
/// so FAILED survives leaving the level, switching levels and app restarts.
///
/// Rules:
/// - Starting / resuming a level is free; closing the app never costs a life.
/// - Manual restart is free while PLAYING.
/// - Restarting while FAILED costs exactly one life (if any).
/// - A successful bottle/coin/ad rescue or a win clears FAILED.
class LevelSession {
  LevelSession(this.level, this.progress) {
    final savedRun = progress.runFor(level.number);
    _blockedByLives = progress.lives <= 0 && !(savedRun?.isFailed ?? false);
    sessionId =
        '${DateTime.now().microsecondsSinceEpoch.toRadixString(16)}-${level.number}';
    final run = progress.runFor(level.number);
    if (run != null && run.isValidFor(level)) {
      _hasBeenPersisted = true;
      engine = run.toEngine(level);
      _status = run.status;
      _failReason = run.failReason;
      // Saves from before failIds existed get a stable one derived from the board.
      _failId =
          run.failId ??
          (run.isFailed
              ? 'legacy-${run.moveCount}-${run.layout.join('.')}'
              : null);
      _failureLifeCharged = run.failureLifeCharged;
    } else {
      engine = GameEngine(level.createState());
    }
    engine.setUndoAllowed(_status == LevelStatus.playing && !_blockedByLives);
    sessionTrace('session_open', {
      'level': level.number,
      'session': sessionId,
      'restored': run != null,
      'status': _status.name,
      'runRev': run?.rev,
      'lives': progress.lives,
    });
  }

  final Level level;
  final PlayerProgress progress;
  late final GameEngine engine;
  late final String sessionId;

  LevelStatus _status = LevelStatus.playing;
  BoardStatus? _failReason;
  String? _failId;
  bool _failureLifeCharged = false;
  int _coinsAwarded = 0;
  bool _hasBeenPersisted = false;
  bool _abandoned = false;
  late final bool _blockedByLives;

  /// A brand-new attempt cannot be created while the local life balance is 0.
  /// A saved FAILED attempt is deliberately exempt so it can still be rescued.
  bool get canPlay => !_blockedByLives;

  /// Idempotency key for paid rescues of the current failure.
  String? get rescueRequestId =>
      isFailed ? 'rescue:${level.number}:$_failId' : null;

  LevelStatus get status => _status;
  bool get isFailed => _status == LevelStatus.failed;
  bool get isCompleted => _status == LevelStatus.completed;
  BoardStatus? get failReason => _failReason;

  /// Whether this attempt was restored with progress (moves played).
  bool get hasProgress => engine.moveCount > 0;

  /// Persists the current board (after moves, undo, power-ups).
  void save() {
    if (_abandoned || _blockedByLives) return;
    if (_hasBeenPersisted && progress.runFor(level.number) == null) {
      // The route was abandoned through PlayerProgress while an analyzer or
      // board callback was still in flight.
      _abandoned = true;
      sessionTrace('save_ignored_after_abandon', {
        'level': level.number,
        'session': sessionId,
      });
      return;
    }
    if (isCompleted) return;
    if (engine.moveCount == 0 && engine.extraBottlesAdded == 0 && !isFailed) {
      progress.discardRun(level.number); // nothing worth resuming
      return;
    }
    _hasBeenPersisted = progress.saveRun(
      level.number,
      LevelRun.fromEngine(
        engine,
        _status,
        failReason: _failReason,
        failId: _failId,
        failureLifeCharged: _failureLifeCharged,
        baseLevelSig:
            level.sourceSignature ?? LevelRun.signatureOf(level.layout),
      ),
    );
  }

  /// PLAYING → FAILED (deadlock or proven unsolvable).
  void fail(BoardStatus reason) {
    if (_status != LevelStatus.playing || _blockedByLives) return;
    // Analyzer work can finish after the route was explicitly abandoned.
    // Never charge a life or recreate that abandoned run.
    if (_abandoned ||
        (_hasBeenPersisted && progress.runFor(level.number) == null)) {
      sessionTrace('late_fail_ignored', {
        'level': level.number,
        'session': sessionId,
      });
      return;
    }
    final before = progress.lives;
    _status = LevelStatus.failed;
    engine.setUndoAllowed(false);
    _failReason = reason;
    _failId = '${DateTime.now().microsecondsSinceEpoch}-${engine.moveCount}';
    progress.transaction(() {
      _failureLifeCharged = progress.loseLife();
      save();
    });
    sessionTrace('failed', {
      'level': level.number,
      'session': sessionId,
      'lifeBefore': before,
      'lifeAfter': progress.lives,
      'lifeCharged': _failureLifeCharged,
      'failId': _failId,
    });
  }

  /// Charges a legacy FAILED save once it has been checked by the caller and
  /// confirmed to still be a real dead end. Returns whether a life is charged.
  bool ensureFailedLifeCharged() {
    if (!isFailed || _failureLifeCharged) return _failureLifeCharged;
    progress.transaction(() {
      _failureLifeCharged = progress.loseLife();
      save();
    });
    return _failureLifeCharged;
  }

  /// Paid rescue (e.g. 200 coins → extra bottle) applied atomically: the
  /// coins, the changed board and FAILED → PLAYING are saved in ONE write,
  /// and a repeated request for the same failure is never charged twice.
  ///
  /// [apply] changes the board and returns false if it can't (then nothing
  /// is charged). Only call when the result is known to be playable, or
  /// pass [recoverAfter] = false to keep FAILED until the board is analyzed.
  PurchaseResult paidRescue(
    int cost,
    bool Function() apply, {
    bool recoverAfter = false,
  }) {
    final id = rescueRequestId;
    if (id == null) return PurchaseResult.notApplicable;
    return progress.transaction(() {
      final result = progress.purchase(cost, () {
        if (!apply()) return false;
        save(); // board change, still FAILED, same write as the coins
        return true;
      }, requestId: id);
      if (result == PurchaseResult.success && recoverAfter) recover();
      return result;
    });
  }

  /// Server economy: the coin rescue for this failure was paid on the
  /// server; applies the board change (kept FAILED until analyzed, like
  /// [paidRescue]). Returns false when nothing was applied.
  bool applyPaidRescue(bool Function() apply) {
    if (!isFailed || !apply()) return false;
    save();
    return true;
  }

  /// FAILED → PLAYING after a successful rescue that changed the board.
  void recover() {
    if (!isFailed) return;
    _status = LevelStatus.playing;
    engine.setUndoAllowed(true);
    _failReason = null;
    _failId = null;
    progress.recoverLevel(level.number, LevelRun.fromEngine(engine, _status));
    _failureLifeCharged = false;
  }

  /// Restart request from the UI. Resets the engine on success.
  RestartResult restart() {
    if (_blockedByLives) return RestartResult.noLives;
    if (isFailed) {
      if (_failureLifeCharged) {
        if (!progress.hasLives) return RestartResult.noLives;
        if (!progress.clearChargedFailure(level.number)) {
          return RestartResult.noLives;
        }
        _reset();
        sessionTrace('retry', {
          'level': level.number,
          'session': sessionId,
          'lives': progress.lives,
        });
        return RestartResult.restartedPaidLife;
      }
      if (!progress.payRetry(level.number)) return RestartResult.noLives;
      _reset();
      sessionTrace('retry', {
        'level': level.number,
        'session': sessionId,
        'lives': progress.lives,
      });
      return RestartResult.restartedPaidLife;
    }
    progress.discardRun(level.number);
    _reset();
    return RestartResult.restartedFree;
  }

  void _reset() {
    engine.reset();
    engine.setUndoAllowed(true);
    _status = LevelStatus.playing;
    _failReason = null;
    _failId = null;
    _failureLifeCharged = false;
    _hasBeenPersisted = false;
  }

  /// PLAYING → COMPLETED. Rewards are granted once per attempt.
  /// Returns the coins awarded; repeated calls grant nothing more.
  int complete(int stars) {
    if (isCompleted) return _coinsAwarded;
    _status = LevelStatus.completed;
    engine.setUndoAllowed(false);
    _failReason = null;
    _failId = null;
    _failureLifeCharged = false;
    // The record of how the board was solved goes with the reward claim; the
    // server re-plays it before paying (server economy).
    _coinsAwarded = progress.completeLevel(
      level.number,
      stars,
      proof: engine.proof,
    );
    _hasBeenPersisted = false;
    return _coinsAwarded;
  }

  /// Replay after a win starts a new free attempt.
  void replay() {
    if (_blockedByLives) return;
    _reset();
  }

  /// Undo is an ACTIVE-only transition. FAILED boards must be rescued with
  /// the explicit bottle/ad/coin paths; a stale callback cannot revive them.
  bool undo() {
    if (_blockedByLives ||
        isFailed ||
        isCompleted ||
        !engine.canUndo ||
        progress.undos <= 0) {
      return false;
    }
    if (engine.undo() == null) return false;
    if (!progress.useUndo()) return false;
    save();
    return true;
  }

  /// Explicit menu exit. Background termination intentionally does not call
  /// this, so an unfinished attempt remains resumable.
  bool abandon() {
    _abandoned = true;
    return progress.abandonRun(level.number);
  }
}
