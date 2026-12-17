import 'dart:async';

import 'package:flutter/foundation.dart';

import '../data/player_progress.dart';
import 'cloud_backend.dart';
import 'progress_merge.dart';
import 'sync_outbox.dart';

enum SyncStatus {
  /// No Firebase project connected: the game is offline-only. Never shown
  /// as "synced".
  notConfigured,

  /// Firebase is starting / signing in.
  connecting,

  /// Up to date with the cloud (as of [SyncService.lastSyncedAt]).
  idle,
  syncing,

  /// Last attempt failed for a temporary reason; changes are kept locally
  /// and retried later.
  offline,

  /// Last attempt failed for a reason retrying won't fix.
  error,
}

enum SyncResult { synced, notConfigured, deferred, offline, failed }

enum AccountDeletionStatus {
  deleted,
  unavailable,
  blocked,
  failed,
  partiallyDeleted,
}

class AccountDeletionResult {
  const AccountDeletionResult(this.status, this.message);

  final AccountDeletionStatus status;
  final String message;

  bool get succeeded => status == AccountDeletionStatus.deleted;
}

/// Keeps PlayerProgress and the cloud copy in step.
///
/// Offline-first: the game always reads and writes local data; sync runs in
/// the background, never blocks play, and only ever moves progress forward
/// (see [ProgressMerge]). Economy values are never uploaded or downloaded.
class SyncService extends ChangeNotifier {
  SyncService({
    required this.progress,
    required this.outbox,
    DateTime Function()? clock,
    this.autoSync = true,
    this.debounce = const Duration(seconds: 3),
  }) : _now = clock ?? DateTime.now {
    _deletionPaused = outbox.deletionPending;
    progress.addListener(_onLocalChange);
  }

  final PlayerProgress progress;
  final SyncOutbox outbox;
  final DateTime Function() _now;

  /// Sync automatically after local changes (off in tests).
  final bool autoSync;
  final Duration debounce;

  AuthService? _auth;
  CloudRepository? _repo;
  SyncStatus _status = SyncStatus.notConfigured;
  String? _detail = 'Firebase projesi bağlı değil';
  bool _applying = false;
  bool _running = false;
  bool _recovering = false;
  bool _deletionBusy = false;
  late bool _deletionPaused;
  AccountDeletionRepository? _deletionRepository;

  /// Set when the guest account had to be replaced (it was deleted): shown to
  /// the player. Local progress is kept and uploaded to the new account.
  String? accountNotice;
  Timer? _timer;

  String? _firebaseProjectId;
  String? _firebaseAppName;
  String? _firebaseBundleId;

  SyncStatus get status => _status;

  /// Human-readable reason for the current status (Turkish, for the UI).
  String? get detail => _detail;
  CloudUser? get user => _auth?.currentUser;
  String? get firebaseProjectId => _firebaseProjectId;
  String? get firebaseAppName => _firebaseAppName;
  String? get firebaseBundleId => _firebaseBundleId;
  bool get isConfigured => _repo != null;
  bool get hasPendingChanges => outbox.isDirty;
  DateTime? get lastSyncedAt => outbox.lastSyncedAtMs == null
      ? null
      : DateTime.fromMillisecondsSinceEpoch(outbox.lastSyncedAtMs!);

  void _set(SyncStatus s, [String? detail]) {
    _status = s;
    _detail = detail;
    if (kDebugMode) {
      debugPrint('[sync] ${s.name}${detail == null ? '' : ' — $detail'}');
    }
    notifyListeners();
  }

  /// Firebase is unavailable (not configured, init failed, disabled).
  void markNotConfigured(String reason) {
    _auth = null;
    _repo = null;
    _set(SyncStatus.notConfigured, reason);
  }

  /// Records only public Firebase identity metadata for the isolated test
  /// diagnostics. Secrets, tokens and API keys are never retained here.
  void setFirebaseIdentity({
    required String projectId,
    required String appName,
    String? bundleId,
  }) {
    _firebaseProjectId = projectId;
    _firebaseAppName = appName;
    _firebaseBundleId = bundleId;
    notifyListeners();
  }

  void markConnecting() => _set(SyncStatus.connecting, 'Bağlanıyor…');

  /// Connects a working backend and runs a first sync.
  Future<SyncResult> attach({
    required AuthService auth,
    required CloudRepository repo,
    AccountDeletionRepository? deletionRepository,
  }) async {
    _auth = auth;
    _repo = repo;
    _deletionRepository = deletionRepository;
    // If the app was killed after the progress commit but after Auth had
    // already lost the user session, never sign in a replacement account and
    // upload the old local snapshot. The persisted marker proves that cloud
    // progress was acknowledged as deleted, so clearing local data is the
    // only safe recovery.
    if (_deletionPaused &&
        outbox.deletionCloudCleared &&
        auth.currentUser == null) {
      await progress.resetAll();
      await outbox.clearDeletion();
      _auth = null;
      _repo = null;
      _deletionRepository = null;
      _deletionPaused = false;
      _set(
        SyncStatus.notConfigured,
        'Hesap silme sonrası yerel kayıt temizlendi',
      );
      return SyncResult.notConfigured;
    }
    return syncNow(force: true);
  }

  void _onLocalChange() {
    if (_applying || _deletionPaused) return; // cloud apply or account deletion
    outbox.markDirty();
    if (!autoSync || _repo == null) return;
    _timer?.cancel();
    _timer = Timer(debounce, () => syncNow());
  }

  /// Uploads local progress merged with the cloud copy, then applies the
  /// merged result locally. Safe to call any time; never throws.
  Future<SyncResult> syncNow({bool force = false}) async {
    if (_deletionPaused) return SyncResult.deferred;
    final repo = _repo, auth = _auth;
    if (repo == null || auth == null) return SyncResult.notConfigured;
    final now = _now().millisecondsSinceEpoch;
    if (!force && !outbox.canAttempt(now)) return SyncResult.deferred;
    if (_running) return SyncResult.deferred;
    _running = true;
    _set(SyncStatus.syncing, 'Eşitleniyor…');
    try {
      final user = auth.currentUser ?? await auth.signInAnonymously();
      if (kDebugMode) {
        debugPrint(
          '[sync] signed in uid=${user.uid} anonymous=${user.isAnonymous}',
        );
      }
      final merge = ProgressMerge(PlayerProgress.currentLevelSigs);
      final merged = await repo.mergeAndSave(
        user.uid,
        progress.exportCloudProgress(),
        merge.merge,
      );
      _applying = true;
      try {
        progress.applyCloudProgress(merged);
      } finally {
        _applying = false;
      }
      outbox.recordSuccess(_now().millisecondsSinceEpoch);
      _set(SyncStatus.idle, null);
      return SyncResult.synced;
    } on TransientCloudError catch (e) {
      outbox.recordFailure(_now().millisecondsSinceEpoch, e.message);
      _set(
        SyncStatus.offline,
        'Çevrimdışı — ilerleme cihazda saklanıyor, sonra tekrar denenecek',
      );
      _scheduleRetry();
      return SyncResult.offline;
    } catch (e) {
      if (kDebugMode) debugPrint('[sync] failed: $e');
      // A deleted guest account fails every request: replace it once and
      // retry, instead of staying in an error state forever.
      if (!_recovering) {
        CloudUser? replaced;
        try {
          replaced = await auth.replaceIfInvalid();
        } catch (re) {
          if (kDebugMode) debugPrint('[sync] account check failed: $re');
        }
        if (replaced != null) {
          accountNotice =
              'Önceki misafir hesabın artık geçerli değil; yeni bir misafir hesap açıldı. '
              'Bu cihazdaki ilerlemen korundu ve yeni hesaba yüklendi.';
          _running = false;
          _recovering = true;
          try {
            return await syncNow(force: true);
          } finally {
            _recovering = false;
          }
        }
      }
      outbox.recordFailure(_now().millisecondsSinceEpoch, '$e');
      _set(SyncStatus.error, 'Eşitleme hatası — ilerleme cihazda güvende');
      _scheduleRetry();
      return SyncResult.failed;
    } finally {
      _running = false;
    }
  }

  /// Permanently removes the current anonymous account after the client-owned
  /// progress documents receive a server acknowledgement. The intent is
  /// persisted in [SyncOutbox] so an app restart cannot re-upload the old
  /// local snapshot after a partial failure.
  Future<AccountDeletionResult> deleteAccountAndData() async {
    if (_deletionBusy) {
      return const AccountDeletionResult(
        AccountDeletionStatus.failed,
        'Silme işlemi zaten devam ediyor.',
      );
    }
    final auth = _auth;
    final backend = _deletionRepository;
    final user = auth?.currentUser;
    if (auth == null || backend == null || user == null) {
      return const AccountDeletionResult(
        AccountDeletionStatus.unavailable,
        'Bulut hesabı bu derlemede hazır değil; hesap silme destek kanalı gerekir.',
      );
    }

    _deletionBusy = true;
    _deletionPaused = true;
    _timer?.cancel();
    await outbox.beginDeletion();
    final waitDeadline = _now().add(const Duration(seconds: 10));
    while (_running && _now().isBefore(waitDeadline)) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    if (_running) {
      _deletionBusy = false;
      return const AccountDeletionResult(
        AccountDeletionStatus.failed,
        'Devam eden eşitleme zaman aşımına uğradı. Verileriniz silinmiş kabul edilmez; tekrar deneyin.',
      );
    }

    var cloudCleared = outbox.deletionCloudCleared;
    var authDeleted = false;
    try {
      if (!cloudCleared) {
        await backend.deleteOwnedProgress(user.uid);
        await outbox.markDeletionCloudCleared();
        cloudCleared = true;
      }
      await auth.deleteAccount();
      if (auth.currentUser != null) {
        throw const PermanentCloudError('auth/delete-not-confirmed');
      }
      authDeleted = true;
      await progress.resetAll();
      await outbox.clearDeletion();
      _auth = null;
      _repo = null;
      _deletionRepository = null;
      _deletionPaused = false;
      _deletionBusy = false;
      _set(SyncStatus.notConfigured, 'Hesap ve bulut ilerlemesi silindi');
      return const AccountDeletionResult(
        AccountDeletionStatus.deleted,
        'Hesap ve bulut ilerlemesi silindi.',
      );
    } on PermanentCloudError catch (e) {
      _deletionBusy = false;
      final blocked =
          e.message.contains('server-owned-data') ||
          e.message.contains('permission-denied');
      // Keep the persisted pause when cloud data was already removed. Local
      // data must never be uploaded again after a partial/unknown deletion.
      return AccountDeletionResult(
        authDeleted
            ? AccountDeletionStatus.partiallyDeleted
            : blocked
            ? AccountDeletionStatus.blocked
            : AccountDeletionStatus.failed,
        authDeleted
            ? 'Hesap silindi ancak yerel kayıt temizlenemedi; uygulamayı açık tutup tekrar deneyin.'
            : blocked
            ? 'Bulut verilerinin bir bölümü bu istemci tarafından silinemiyor. Verileriniz silinmiş kabul edilmez; Destek üzerinden silme talebi gerekir.'
            : 'Silme tamamlanamadı. Verileriniz silinmiş kabul edilmez; bağlantıyı kontrol edip tekrar deneyin.',
      );
    } on TransientCloudError {
      _deletionBusy = false;
      return const AccountDeletionResult(
        AccountDeletionStatus.failed,
        'Ağ bağlantısı nedeniyle silme tamamlanamadı. Verileriniz silinmiş kabul edilmez.',
      );
    } catch (_) {
      _deletionBusy = false;
      return AccountDeletionResult(
        authDeleted
            ? AccountDeletionStatus.partiallyDeleted
            : AccountDeletionStatus.failed,
        authDeleted
            ? 'Hesap silindi ancak yerel kayıt temizlenemedi; tekrar deneyin.'
            : 'Silme tamamlanamadı. Verileriniz silinmiş kabul edilmez; tekrar deneyin.',
      );
    }
  }

  /// Cancels a pending deletion only before server progress documents were
  /// removed. Once deletion has started on the server, retry is the only safe
  /// option.
  Future<bool> cancelPendingAccountDeletion() async {
    if (!_deletionPaused || outbox.deletionCloudCleared) return false;
    await outbox.clearDeletion();
    _deletionPaused = false;
    return true;
  }

  void _scheduleRetry() {
    if (!autoSync) return;
    _timer?.cancel();
    _timer = Timer(
      SyncOutbox.backoff(outbox.consecutiveFailures),
      () => syncNow(),
    );
  }

  @override
  void dispose() {
    _timer?.cancel();
    progress.removeListener(_onLocalChange);
    super.dispose();
  }
}
