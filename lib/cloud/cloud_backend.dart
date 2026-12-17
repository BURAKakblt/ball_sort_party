import 'cloud_models.dart';

/// Signed-in player identity (anonymous until an account is linked).
class CloudUser {
  const CloudUser({required this.uid, required this.isAnonymous, this.providers = const []});

  final String uid;
  final bool isAnonymous;

  /// Linked sign-in providers, e.g. `apple.com`, `google.com`.
  final List<String> providers;
}

enum AccountProvider { apple, google }

enum LinkOutcome {
  linked,

  /// The sign-in plugin for this provider isn't integrated yet.
  notAvailable,
  cancelled,

  /// That Apple/Google account already belongs to another player.
  alreadyInUse,
  failed,
}

/// Player identity. Implementations: Firebase Auth, fakes in tests.
abstract interface class AuthService {
  CloudUser? get currentUser;

  /// Creates (or restores) the anonymous player id for this install.
  /// NOTE: an anonymous id lives on this device only. Without a linked
  /// Apple/Google account, progress can NOT be restored on a new device
  /// or after reinstalling.
  Future<CloudUser> signInAnonymously();

  /// Upgrades the anonymous player to a permanent account (same uid, so
  /// the cloud save is kept).
  Future<LinkOutcome> link(AccountProvider provider);

  /// Permanently deletes the currently authenticated Firebase account.
  /// Implementations must not silently replace it with a new guest account.
  Future<void> deleteAccount();

  /// Checks that the signed-in account still exists on the server. If it was
  /// deleted (or its session can't be refreshed any more), signs in a NEW
  /// guest account and returns it — the old account's cloud data is NOT
  /// carried over. Returns null when the account is fine. Throws
  /// [PermanentCloudError] for a disabled account (never replaced).
  Future<CloudUser?> replaceIfInvalid();
}

/// Error from the backend that is worth retrying later (offline, timeout,
/// service unavailable).
class TransientCloudError implements Exception {
  const TransientCloudError(this.message);
  final String message;
  @override
  String toString() => 'TransientCloudError: $message';
}

/// Error that retrying won't fix (permission denied, invalid data, …).
class PermanentCloudError implements Exception {
  const PermanentCloudError(this.message);
  final String message;
  @override
  String toString() => 'PermanentCloudError: $message';
}

/// Storage for the player's synced progress.
abstract interface class CloudRepository {
  /// Atomically reads the cloud copy, merges it with [local] using [merge]
  /// and writes the result back (a transaction, so two devices syncing at
  /// once can't lose each other's progress). Returns the merged progress.
  ///
  /// Throws [TransientCloudError] / [PermanentCloudError].
  Future<CloudProgress> mergeAndSave(
    String uid,
    CloudProgress local,
    CloudProgress Function(CloudProgress local, CloudProgress remote) merge,
  );
}

/// Client-deletable cloud data. Server-owned collections are deliberately
/// excluded: deleting economy or ledger records from the client would weaken
/// the economy audit trail and is not allowed by Firestore Rules.
abstract interface class AccountDeletionRepository {
  /// Deletes every document in the user's progress collection and verifies
  /// that the server no longer returns one. Throws before account deletion if
  /// protected, server-owned data is present.
  Future<void> deleteOwnedProgress(String uid);
}
