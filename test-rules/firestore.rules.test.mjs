// Firestore Security Rules tests (Emulator Suite required).
import { readFileSync } from 'node:fs';
import { after, before, beforeEach, test } from 'node:test';
import {
  assertFails,
  assertSucceeds,
  initializeTestEnvironment,
} from '@firebase/rules-unit-testing';
import { doc, getDoc, serverTimestamp, setDoc, updateDoc, deleteDoc } from 'firebase/firestore';

// The published level count comes from the generated level copy, like the
// rules themselves (tool/export_levels.dart writes both from the catalog).
const MAX = JSON.parse(readFileSync(new URL('../functions/src/levels.json', import.meta.url), 'utf8')).levels.length;

let env;

before(async () => {
  env = await initializeTestEnvironment({
    projectId: 'demo-ball-sort-party',
    firestore: { rules: readFileSync(new URL('../firestore.rules', import.meta.url), 'utf8') },
  });
});
after(() => env.cleanup());
beforeEach(() => env.clearFirestore());

const progress = (over = {}) => ({
  schema: 1,
  unlockedLevel: 3,
  levels: { 1: { stars: 3, sig: 'x' }, 2: { stars: 1, sig: 'x' } },
  runs: {},
  updatedAtMs: 1,
  deviceId: 'abc',
  serverUpdatedAt: serverTimestamp(),
  ...over,
});
const db = (uid) => (uid ? env.authenticatedContext(uid) : env.unauthenticatedContext()).firestore();
const progressDoc = (uid, owner = uid) => doc(db(uid), `users/${owner}/progress/main`);

test('owner can create and read own progress', async () => {
  await assertSucceeds(setDoc(progressDoc('alice'), progress()));
  await assertSucceeds(getDoc(progressDoc('alice')));
});

test('owner can sync a valid abandoned-run tombstone', async () => {
  await assertSucceeds(
    setDoc(progressDoc('alice'), progress({ runDeletes: { 1: 123 } })),
  );
  await assertFails(
    setDoc(progressDoc('alice'), progress({ runDeletes: { [MAX + 1]: 123 } })),
  );
});

test('nobody can read or write someone else\'s progress', async () => {
  await assertSucceeds(setDoc(progressDoc('alice'), progress()));
  await assertFails(getDoc(progressDoc('bob', 'alice')));
  await assertFails(setDoc(progressDoc('bob', 'alice'), progress()));
  await assertFails(getDoc(progressDoc(null, 'alice')));
});

test('progress cannot go backwards', async () => {
  await assertSucceeds(setDoc(progressDoc('alice'), progress({ unlockedLevel: 10 })));
  await assertFails(setDoc(progressDoc('alice'), progress({ unlockedLevel: 4 })));
  await assertFails(setDoc(progressDoc('alice'), progress({ unlockedLevel: 10, levels: { 1: { stars: 3, sig: 'x' } } })));
  await assertSucceeds(setDoc(progressDoc('alice'), progress({ unlockedLevel: 11 })));
});

test('economy fields cannot be smuggled into progress', async () => {
  await assertFails(setDoc(progressDoc('alice'), progress({ coins: 999999 })));
  await assertFails(setDoc(progressDoc('alice'), progress({ lives: 99 })));
});

test('progress can include the last published level and the completion marker', async () => {
  await assertSucceeds(setDoc(progressDoc('alice'), progress({
    unlockedLevel: MAX + 1,
    levels: { 51: { stars: 1 }, [MAX]: { stars: 3 } },
    runDeletes: { [MAX]: 123 },
  })));
});

test('an older app that does not know the newest levels cannot erase them', async () => {
  await assertSucceeds(setDoc(progressDoc('alice'), progress({
    unlockedLevel: MAX + 1,
    levels: { 1: { stars: 3, sig: 'x' }, [MAX]: { stars: 2, sig: 'y' } },
  })));
  // A stale client that dropped the last level and clamped its unlock marker.
  await assertFails(setDoc(progressDoc('alice'), progress({
    unlockedLevel: MAX,
    levels: { 1: { stars: 3, sig: 'x' } },
  })));
  // The same client passing the unknown entries through verbatim succeeds.
  await assertSucceeds(setDoc(progressDoc('alice'), progress({
    unlockedLevel: MAX + 1,
    levels: { 1: { stars: 3, sig: 'x' }, [MAX]: { stars: 2, sig: 'y' } },
  })));
});

test('invalid progress is rejected', async () => {
  // Unreleased levels can neither be pre-unlocked nor stored.
  await assertFails(setDoc(progressDoc('alice'), progress({ unlockedLevel: MAX + 2 })));
  await assertFails(setDoc(progressDoc('alice'), progress({ levels: { [MAX + 1]: { stars: 3, sig: 'x' } } })));
  await assertFails(setDoc(progressDoc('alice'), progress({ runs: { [MAX + 1]: {} } })));
  await assertFails(setDoc(progressDoc('alice'), progress({ schema: 2 })));
  await assertFails(setDoc(progressDoc('alice'), progress({ serverUpdatedAt: 5 })));
  await assertFails(setDoc(doc(db('alice'), 'users/alice/progress/other'), progress()));
});

test('owner can delete own progress, but not another player\'s', async () => {
  await assertSucceeds(setDoc(progressDoc('alice'), progress()));
  await assertSucceeds(deleteDoc(progressDoc('alice')));
  await env.withSecurityRulesDisabled(async (ctx) => {
    await setDoc(doc(ctx.firestore(), 'users/alice/progress/legacy'), progress());
  });
  await assertSucceeds(deleteDoc(doc(db('alice'), 'users/alice/progress/legacy')));
  await env.withSecurityRulesDisabled(async (ctx) => {
    await setDoc(doc(ctx.firestore(), 'users/alice/progress/main'), progress());
  });
  await assertFails(deleteDoc(doc(db('bob'), 'users/alice/progress/main')));
});

test('economy and purchases are read-only for the player', async () => {
  await env.withSecurityRulesDisabled(async (ctx) => {
    await setDoc(doc(ctx.firestore(), 'users/alice/economy/state'), { coins: 200, lives: 5 });
    await setDoc(doc(ctx.firestore(), 'users/alice/purchases/p1'), { sku: 'coins_1000' });
  });
  await assertSucceeds(getDoc(doc(db('alice'), 'users/alice/economy/state')));
  await assertFails(updateDoc(doc(db('alice'), 'users/alice/economy/state'), { coins: 999999 }));
  await assertFails(setDoc(doc(db('alice'), 'users/alice/economy/state'), { coins: 1 }));
  await assertFails(setDoc(doc(db('alice'), 'users/alice/purchases/p2'), { sku: 'free' }));
  await assertFails(getDoc(doc(db('bob'), 'users/alice/economy/state')));
  await assertFails(deleteDoc(doc(db('alice'), 'users/alice/economy/state')));
  await assertFails(deleteDoc(doc(db('alice'), 'users/alice/purchases/p1')));
});

test('profile and unknown collections are closed', async () => {
  await assertFails(setDoc(doc(db('alice'), 'users/alice'), { name: 'x' }));
  await assertFails(setDoc(doc(db('alice'), 'leaderboard/alice'), { score: 1 }));
  await assertFails(getDoc(doc(db('alice'), 'users/alice/secret/x')));
});

test('signed-out clients can neither read nor write progress', async () => {
  await assertFails(setDoc(doc(db(null), 'users/alice/progress/main'), progress()));
  await assertFails(getDoc(doc(db(null), 'users/alice')));
});

test('economy fields cannot be added on update either', async () => {
  await assertSucceeds(setDoc(progressDoc('alice'), progress()));
  await assertFails(updateDoc(progressDoc('alice'), { coins: 999999, serverUpdatedAt: serverTimestamp() }));
  await assertFails(updateDoc(progressDoc('alice'), { lives: 99, serverUpdatedAt: serverTimestamp() }));
  await assertFails(updateDoc(progressDoc('alice'), { items: { extraBottle: 99 }, serverUpdatedAt: serverTimestamp() }));
});

test('another player cannot touch someone else\'s profile, economy or purchases', async () => {
  await env.withSecurityRulesDisabled(async (ctx) => {
    await setDoc(doc(ctx.firestore(), 'users/alice'), { createdAt: 1 });
    await setDoc(doc(ctx.firestore(), 'users/alice/purchases/p1'), { sku: 'coins_1000' });
  });
  await assertFails(getDoc(doc(db('bob'), 'users/alice')));
  await assertFails(getDoc(doc(db('bob'), 'users/alice/purchases/p1')));
  await assertFails(setDoc(doc(db('bob'), 'users/alice/economy/state'), { coins: 0, lives: 0 }));
  await assertFails(updateDoc(progressDoc('bob', 'alice'), { unlockedLevel: 51 }));
  await assertFails(deleteDoc(doc(db('bob'), 'users/alice/purchases/p1')));
});

test('oversized device id is rejected', async () => {
  await assertFails(setDoc(progressDoc('alice'), progress({ deviceId: 'x'.repeat(65) })));
});

test('economy idempotency records and ledger are server-only', async () => {
  await env.withSecurityRulesDisabled(async (ctx) => {
    await setDoc(doc(ctx.firestore(), 'users/alice/economyRequests/r1'), { outcome: 'ok' });
    await setDoc(doc(ctx.firestore(), 'users/alice/ledger/l1'), { kind: 'purchase' });
  });
  await assertFails(getDoc(doc(db('alice'), 'users/alice/economyRequests/r1')));
  await assertFails(getDoc(doc(db('alice'), 'users/alice/ledger/l1')));
  // Pre-seeding a request record would let a client skip a charge later.
  await assertFails(setDoc(doc(db('alice'), 'users/alice/economyRequests/r2'), { outcome: 'ok', fp: 'x' }));
  await assertFails(deleteDoc(doc(db('alice'), 'users/alice/economyRequests/r1')));
  await assertFails(setDoc(doc(db('alice'), 'users/alice/ledger/l2'), { kind: 'gift' }));
  await assertFails(getDoc(doc(db('bob'), 'users/alice/ledger/l1')));
});

test('the wallet document cannot be created, edited or deleted by the player', async () => {
  await assertFails(setDoc(doc(db('alice'), 'users/alice/economy/state'), { coins: 200, lives: 5 }));
  await env.withSecurityRulesDisabled(async (ctx) => {
    await setDoc(doc(ctx.firestore(), 'users/alice/economy/state'), { coins: 200, lives: 5, rev: 1 });
  });
  await assertFails(updateDoc(doc(db('alice'), 'users/alice/economy/state'), { lives: 99 }));
  await assertFails(updateDoc(doc(db('alice'), 'users/alice/economy/state'), { rewardedLevels: {} }));
  await assertFails(deleteDoc(doc(db('alice'), 'users/alice/economy/state')));
});
