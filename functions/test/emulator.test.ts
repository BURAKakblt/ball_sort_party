// End-to-end tests against the Emulator Suite (auth + firestore + functions).
// Run from the repo root:
//   firebase emulators:exec --only auth,firestore,functions --project demo-ball-sort-party \
//     "npm --prefix functions run test:emulator"
import assert from 'node:assert/strict';
import { before, test } from 'node:test';
import { initializeApp } from 'firebase-admin/app';
import { getFirestore } from 'firebase-admin/firestore';

import solutionsFile from './solutions.json';

const SOLUTIONS = solutionsFile.solutions as Record<string, string>;
const reward = (level: number, extra: Record<string, unknown> = {}) => ({
  requestId: rid(`lvl${level}`),
  type: 'levelReward',
  level,
  stars: 3,
  proof: SOLUTIONS[String(level)],
  ...extra,
});

const PROJECT = 'demo-ball-sort-party';
const REGION = 'europe-west1';
const FUNCTIONS = `http://127.0.0.1:5001/${PROJECT}/${REGION}`;
const AUTH = 'http://127.0.0.1:9099/identitytoolkit.googleapis.com/v1/accounts:signUp?key=demo-key';

initializeApp({ projectId: PROJECT });
const db = getFirestore();

interface Reply {
  status: number;
  result?: any;
  error?: { status: string; message: string; details?: any };
}

async function call(name: string, data: unknown, token?: string): Promise<Reply> {
  const res = await fetch(`${FUNCTIONS}/${name}`, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json', ...(token ? { Authorization: `Bearer ${token}` } : {}) },
    body: JSON.stringify({ data }),
  });
  const body = (await res.json()) as { result?: unknown; error?: Reply['error'] };
  return { status: res.status, result: body.result, error: body.error };
}

async function player(): Promise<{ uid: string; token: string }> {
  const res = await fetch(AUTH, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({ returnSecureToken: true }),
  });
  const body = (await res.json()) as { localId: string; idToken: string };
  assert.ok(body.idToken, `auth emulator sign-up failed: ${JSON.stringify(body)}`);
  return { uid: body.localId, token: body.idToken };
}

async function readyPlayer(legacy?: Record<string, unknown>) {
  const p = await player();
  const r = await call('getEconomy', legacy ? { legacy } : {}, p.token);
  assert.equal(r.status, 200, JSON.stringify(r.error));
  return { ...p, wallet: r.result.wallet };
}

const wallet = async (uid: string) => (await db.doc(`users/${uid}/economy/state`).get()).data()!;
const ledger = async (uid: string) => (await db.collection(`users/${uid}/ledger`).get()).docs.map((d) => d.data());
const setProgress = (uid: string, levels: number[]) =>
  db.doc(`users/${uid}/progress/main`).set({
    schema: 1,
    unlockedLevel: Math.max(1, ...levels) + 1,
    levels: Object.fromEntries(levels.map((l) => [String(l), { stars: 3, sig: 'x' }])),
    runs: {},
  });
let n = 0;
const rid = (tag = 'req') => `${tag}-${Date.now()}-${++n}`;

before(async () => {
  // Wait for the functions emulator to finish loading.
  for (let i = 0; i < 30; i++) {
    try {
      if ((await call('getEconomy', {})).error?.status === 'UNAUTHENTICATED') return;
    } catch {
      /* not up yet */
    }
    await new Promise((r) => setTimeout(r, 500));
  }
});

// ------------------------------------------------------------------ auth & input

test('every endpoint requires sign-in', async () => {
  for (const [name, data] of [
    ['getEconomy', {}],
    ['purchaseWithCoins', { requestId: rid(), item: 'shuffle' }],
    ['rescueWithCoins', { requestId: rid(), level: 1 }],
    ['claimDailyReward', { requestId: rid(), tzOffsetMinutes: 0 }],
    ['openGift', { requestId: rid() }],
    ['syncEconomyOps', { ops: [{ requestId: rid(), type: 'consume', kind: 'undo' }] }],
  ] as const) {
    const r = await call(name, data);
    assert.equal(r.error?.status, 'UNAUTHENTICATED', name);
  }
  const forged = await call('getEconomy', {}, 'not-a-real-token');
  assert.equal(forged.error?.status, 'UNAUTHENTICATED');
});

test('client-sent amounts, prices and foreign uids are rejected, not trusted', async () => {
  const p = await readyPlayer();
  for (const data of [
    { requestId: rid(), item: 'shuffle', price: 0 },
    { requestId: rid(), item: 'shuffle', coins: 999_999 },
    { requestId: rid(), item: 'shuffle', uid: 'someone-else' },
    { requestId: rid(), item: 'coins' },
    { requestId: 'a/b/c/d/e', item: 'shuffle' },
    { requestId: 'short', item: 'shuffle' },
  ]) {
    const r = await call('purchaseWithCoins', data, p.token);
    assert.equal(r.error?.status, 'INVALID_ARGUMENT', JSON.stringify(data));
  }
  const r = await call('syncEconomyOps', { ops: [{ requestId: rid(), type: 'levelReward', level: 1, stars: 3, reward: 5000 }] }, p.token);
  assert.equal(r.error?.status, 'INVALID_ARGUMENT');
  assert.equal((await wallet(p.uid)).coins, 200, 'nothing changed');
});

test('operations before the wallet exists are refused (no implicit grants)', async () => {
  const p = await player();
  const r = await call('purchaseWithCoins', { requestId: rid(), item: 'shuffle' }, p.token);
  assert.equal(r.error?.status, 'FAILED_PRECONDITION');
  assert.equal(r.error?.details?.reason, 'not-initialized');
});

// ------------------------------------------------------------------ migration

test('legacy local save is imported once, with caps', async () => {
  const p = await player();
  await setProgress(p.uid, [1, 2]);
  const first = await call('getEconomy', { legacy: { coins: 1_000_000, lives: 3, shuffles: 400, undos: 2 } }, p.token);
  assert.equal(first.result.created, true);
  const cap = 200 + 1000 + 20 + 21;
  assert.equal(first.result.wallet.coins, cap);
  assert.equal(first.result.wallet.escrowCoins, 5000);
  assert.equal(first.result.wallet.shuffles, 20);
  assert.equal(first.result.wallet.lives, 3);
  assert.deepEqual(first.result.wallet.rewardedLevels, [1, 2]);
  // A second device (or a replay) can't import again.
  const second = await call('getEconomy', { legacy: { coins: 5000 } }, p.token);
  assert.equal(second.result.created, false);
  assert.equal(second.result.wallet.coins, cap);
  const unknown = await call('getEconomy', { legacy: { gold: 1 } }, p.token);
  assert.equal(unknown.error?.status, 'INVALID_ARGUMENT');
});

test('two devices initializing at once create ONE wallet and ONE migration', async () => {
  const p = await player();
  const replies = await Promise.all(
    [100, 300, 250, 50].map((coins) => call('getEconomy', { legacy: { coins } }, p.token)),
  );
  assert.equal(replies.filter((r) => r.result?.created).length, 1);
  const coins = new Set(replies.map((r) => r.result.wallet.coins));
  assert.equal(coins.size, 1, 'every device sees the same balance');
  assert.equal((await ledger(p.uid)).filter((l) => l.kind === 'migration').length, 1);
});

// ------------------------------------------------------------------ idempotency & races

test('a repeated request is charged once', async () => {
  const p = await readyPlayer();
  const id = rid('buy');
  const a = await call('purchaseWithCoins', { requestId: id, item: 'shuffle' }, p.token);
  const b = await call('purchaseWithCoins', { requestId: id, item: 'shuffle' }, p.token);
  assert.equal(a.result.replayed, false);
  assert.equal(b.result.replayed, true);
  assert.equal(b.result.wallet.coins, 50);
  assert.equal(b.result.wallet.shuffles, 4);
  assert.equal((await ledger(p.uid)).length, 2, 'migration + one purchase');
});

test('the same request sent 6 times concurrently is charged once', async () => {
  const p = await readyPlayer();
  const id = rid('race');
  const replies = await Promise.all(Array.from({ length: 6 }, () => call('purchaseWithCoins', { requestId: id, item: 'undoPack' }, p.token)));
  assert.ok(replies.every((r) => r.status === 200), JSON.stringify(replies.map((r) => r.error)));
  const w = await wallet(p.uid);
  assert.equal(w.coins, 100);
  assert.equal(w.undos, 10);
  assert.equal(replies.filter((r) => !r.result.replayed).length, 1);
});

test('two devices spending the same coins: only what the balance allows', async () => {
  const p = await readyPlayer(); // 200 coins
  const replies = await Promise.all(
    Array.from({ length: 4 }, (_, i) => call('purchaseWithCoins', { requestId: rid(`dev${i}`), item: 'shuffle' }, p.token)),
  );
  assert.equal(replies.filter((r) => r.status === 200).length, 1);
  for (const r of replies.filter((x) => x.status !== 200)) {
    assert.equal(r.error?.details?.reason, 'insufficient-coins');
  }
  assert.equal((await wallet(p.uid)).coins, 50);
});

test('a requestId reused for a different operation is refused', async () => {
  const p = await readyPlayer();
  const id = rid('reuse');
  await call('purchaseWithCoins', { requestId: id, item: 'shuffle' }, p.token);
  const r = await call('purchaseWithCoins', { requestId: id, item: 'extraBottle' }, p.token);
  assert.equal(r.error?.status, 'ALREADY_EXISTS');
  assert.equal((await wallet(p.uid)).extraBottles, 2);
});

test('refused purchase changes nothing and reports the real wallet', async () => {
  const p = await readyPlayer({ coins: 10 });
  const r = await call('purchaseWithCoins', { requestId: rid(), item: 'oneLife' }, p.token);
  assert.equal(r.error?.details?.reason, 'not-applicable', 'lives are full');
  const r2 = await call('rescueWithCoins', { requestId: rid(), level: 4 }, p.token);
  assert.equal(r2.error?.details?.reason, 'insufficient-coins');
  assert.equal(r2.error?.details?.wallet?.coins, 10);
  assert.equal((await ledger(p.uid)).length, 1);
});

test('coin rescue: charged once per failure id', async () => {
  const p = await readyPlayer({ coins: 500 });
  const id = rid('rescue:7');
  await call('rescueWithCoins', { requestId: id, level: 7 }, p.token);
  const again = await call('rescueWithCoins', { requestId: id, level: 7 }, p.token);
  assert.equal(again.result.replayed, true);
  assert.equal((await wallet(p.uid)).coins, 300);
});

// ------------------------------------------------------------------ time-based rewards

test('daily reward: once per day even with new request ids', async () => {
  const p = await readyPlayer();
  const ok = await call('claimDailyReward', { requestId: rid(), tzOffsetMinutes: 180 }, p.token);
  assert.equal(ok.result.result.amount, 50);
  const again = await call('claimDailyReward', { requestId: rid(), tzOffsetMinutes: 180 }, p.token);
  assert.equal(again.error?.details?.reason, 'already-claimed');
  const tzTrick = await call('claimDailyReward', { requestId: rid(), tzOffsetMinutes: -720 }, p.token);
  // Same or a different calendar day depending on the hour; refused either way.
  assert.ok(['already-claimed', 'cooldown'].includes(tzTrick.error?.details?.reason), tzTrick.error?.message);
  assert.equal((await wallet(p.uid)).coins, 250);
});

test('gift: server cooldown; a wallet rewound in time is not trusted from the client', async () => {
  const p = await readyPlayer();
  const g = await call('openGift', { requestId: rid() }, p.token);
  assert.equal(g.status, 200);
  const again = await call('openGift', { requestId: rid() }, p.token);
  assert.equal(again.error?.details?.reason, 'cooldown');
  // Simulate 48 h passing on the SERVER: the gift becomes available again.
  await db.doc(`users/${p.uid}/economy/state`).update({ giftAtMs: Date.now() - 48 * 3_600_000 - 1 });
  assert.equal((await call('openGift', { requestId: rid() }, p.token)).status, 200);
});

// ------------------------------------------------------------------ offline ops

test('offline consumption never drives the server balance below zero', async () => {
  const p = await readyPlayer(); // 3 shuffles
  const ops = Array.from({ length: 4 }, () => ({ requestId: rid('use'), type: 'consume', kind: 'shuffle' }));
  const r = await call('syncEconomyOps', { ops }, p.token);
  assert.deepEqual(r.result.results.map((x: any) => x.status), ['ok', 'ok', 'ok', 'rejected']);
  assert.equal(r.result.wallet.shuffles, 0);
  // The refusal is stored: a retry gets the same answer.
  const retry = await call('syncEconomyOps', { ops: [ops[3]] }, p.token);
  assert.equal(retry.result.results[0].status, 'rejected');
});

test('one batch cannot repeat a request id', async () => {
  const p = await readyPlayer();
  const op = { requestId: rid(), type: 'consume', kind: 'undo' };
  const r = await call('syncEconomyOps', { ops: [op, op] }, p.token);
  assert.equal(r.error?.status, 'INVALID_ARGUMENT');
});

test('players are isolated: each call only touches the caller wallet', async () => {
  const a = await readyPlayer();
  const b = await readyPlayer();
  await call('purchaseWithCoins', { requestId: rid(), item: 'shuffle' }, a.token);
  assert.equal((await wallet(a.uid)).coins, 50);
  assert.equal((await wallet(b.uid)).coins, 200);
});

test('every balance change is in the ledger with the resulting balance', async () => {
  const p = await readyPlayer();
  await call('purchaseWithCoins', { requestId: rid(), item: 'undoPack' }, p.token);
  await call('claimDailyReward', { requestId: rid(), tzOffsetMinutes: 0 }, p.token);
  const entries = (await ledger(p.uid)).sort((x, y) => x.rev - y.rev);
  assert.deepEqual(entries.map((e) => e.kind), ['migration', 'purchaseWithCoins', 'claimDailyReward']);
  assert.equal(entries[1].delta.coins, -100);
  assert.equal(entries[2].balance.coins, 150);
});

test('the same offline queue sent 5 times concurrently is applied once', async () => {
  const p = await readyPlayer(); // 5 undos
  const ops = Array.from({ length: 3 }, () => ({ requestId: rid('q'), type: 'consume', kind: 'undo' }));
  const replies = await Promise.all(Array.from({ length: 5 }, () => call('syncEconomyOps', { ops }, p.token)));
  assert.ok(replies.every((r) => r.status === 200), JSON.stringify(replies.map((r) => r.error)));
  assert.equal((await wallet(p.uid)).undos, 2);
  assert.equal((await ledger(p.uid)).filter((l) => l.kind === 'consume').length, 3);
});

test('a purchase id replayed as a queued op is reported as a conflict, nothing applied', async () => {
  const p = await readyPlayer();
  const id = rid('mix');
  await call('purchaseWithCoins', { requestId: id, item: 'shuffle' }, p.token);
  const r = await call('syncEconomyOps', { ops: [{ requestId: id, type: 'consume', kind: 'shuffle' }] }, p.token);
  assert.equal(r.result.results[0].status, 'conflict');
  assert.equal((await wallet(p.uid)).shuffles, 4);
});

// ------------------------------------------------------------------ solution verification

test('fake level completion: progress says cleared, but no valid solution → no coins', async () => {
  const p = await readyPlayer();
  await setProgress(p.uid, [1, 2, 3, 4, 5, 6, 7, 8, 9, 10]);
  const fakes = [
    reward(5, { proof: '' }),
    reward(6, { proof: SOLUTIONS['5'] }), // another level's solution
    reward(7, { proof: SOLUTIONS['7'].slice(0, -2) }), // unfinished board
    reward(8, { proof: '0000' }), // illegal moves
  ];
  const r = await call('syncEconomyOps', { ops: fakes }, p.token);
  assert.deepEqual(r.result.results.map((x: any) => `${x.status}/${x.reason}`), Array(4).fill('rejected/invalid-solution'));
  assert.equal((await wallet(p.uid)).coins, 200);
  const noProof = await call('syncEconomyOps', { ops: [{ requestId: rid(), type: 'levelReward', level: 9, stars: 3 }] }, p.token);
  assert.equal(noProof.error?.status, 'INVALID_ARGUMENT');
});

test('a correct solution is paid once; replays and other devices get nothing more', async () => {
  const p = await readyPlayer(); // no progress document needed: the proof is the evidence
  const op = reward(5);
  const paid = await call('syncEconomyOps', { ops: [op] }, p.token);
  assert.equal(paid.result.results[0].status, 'ok');
  assert.equal(paid.result.wallet.coins, 200 + 22);
  const replay = await call('syncEconomyOps', { ops: [op] }, p.token);
  assert.equal(replay.result.results[0].replayed, true);
  const otherDevice = await call('syncEconomyOps', { ops: [reward(5)] }, p.token);
  assert.equal(otherDevice.result.results[0].reason, 'already-claimed');
  const concurrent = await Promise.all([1, 2, 3].map(() => call('syncEconomyOps', { ops: [reward(6)] }, p.token)));
  assert.equal(concurrent.filter((r) => r.result.results[0].status === 'ok').length, 1);
  assert.equal((await wallet(p.uid)).coins, 200 + 22 + 23);
});

test('offline solutions synced in one batch: valid ones paid, invalid ones refused', async () => {
  const p = await readyPlayer();
  const ops = [reward(1), reward(2), reward(3, { proof: SOLUTIONS['1'] }), { requestId: rid(), type: 'consume', kind: 'undo' }];
  const r = await call('syncEconomyOps', { ops }, p.token);
  assert.deepEqual(r.result.results.map((x: any) => x.status), ['ok', 'ok', 'rejected', 'ok']);
  assert.equal(r.result.wallet.coins, 200 + 20 + 21);
  assert.equal(r.result.wallet.undos, 4);
});

test('oversized proofs are refused before any work', async () => {
  const p = await readyPlayer();
  const huge = await call('syncEconomyOps', { ops: [reward(1, { proof: '01'.repeat(5000) })] }, p.token);
  assert.equal(huge.error?.status, 'INVALID_ARGUMENT');
  const many = Array.from({ length: 9 }, (_, k) => reward(k + 1, { proof: '0'.repeat(8000) }));
  const total = await call('syncEconomyOps', { ops: many }, p.token);
  assert.equal(total.error?.status, 'INVALID_ARGUMENT', 'over 64 KB in one call');
});

// ------------------------------------------------------------------ rate limits

test('per-player purchase limit: 429 with a retry time; replays are not penalized', async () => {
  const p = await readyPlayer();
  await db.doc(`users/${p.uid}/economy/state`).update({ coins: 10_000 });
  const first = rid('lim');
  await call('purchaseWithCoins', { requestId: first, item: 'shuffle' }, p.token);
  for (let k = 0; k < 19; k++) {
    const r = await call('purchaseWithCoins', { requestId: rid('lim'), item: 'shuffle' }, p.token);
    assert.equal(r.status, 200, JSON.stringify(r.error));
  }
  const limited = await call('purchaseWithCoins', { requestId: rid('lim'), item: 'shuffle' }, p.token);
  assert.equal(limited.error?.status, 'RESOURCE_EXHAUSTED');
  assert.equal(limited.error?.details?.reason, 'rate-limited');
  assert.ok(limited.error?.details?.retryAfterMs > 0 && limited.error?.details?.retryAfterMs <= 60_000);
  const replay = await call('purchaseWithCoins', { requestId: first, item: 'shuffle' }, p.token);
  assert.equal(replay.status, 200, 'a safe retry of a processed request still works');
  assert.equal(replay.result.replayed, true);
  // Another player is not affected.
  const other = await readyPlayer();
  assert.equal((await call('purchaseWithCoins', { requestId: rid(), item: 'undoPack' }, other.token)).status, 200);
});

test('queued rewards over the hourly limit stay queued (retry) with a wait time', async () => {
  const p = await readyPlayer();
  const ops = Array.from({ length: 31 }, (_, k) => reward(k + 1));
  const r = await call('syncEconomyOps', { ops }, p.token);
  const statuses = r.result.results.map((x: any) => x.status);
  assert.equal(statuses.filter((x: string) => x === 'ok').length, 30);
  assert.equal(r.result.results[30].status, 'retry');
  assert.ok(r.result.results[30].retryAfterMs > 0);
});

// ------------------------------------------------------------------ accounts, migration, TTL

test('deleted anonymous account: a new account starts fresh and can not reach the old wallet', async () => {
  const old = await readyPlayer({ coins: 900 });
  await call('purchaseWithCoins', { requestId: rid(), item: 'shuffle' }, old.token);
  const del = await fetch('http://127.0.0.1:9099/identitytoolkit.googleapis.com/v1/accounts:delete?key=demo-key', {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({ idToken: old.token }),
  });
  assert.equal(del.status, 200);
  const fresh = await readyPlayer(); // the app signs in anew (no legacy import, see EconomyService)
  assert.equal(fresh.wallet.coins, 200);
  assert.notEqual(fresh.uid, old.uid);
  const oldWallet = await wallet(old.uid);
  assert.equal(oldWallet.coins, 750, 'old server balance kept for a support/linking recovery');
});

test('migration: verified, escrowed and rejected amounts are recorded in the ledger', async () => {
  const p = await readyPlayer({ coins: 100_000, shuffles: 50 });
  const entry = (await ledger(p.uid)).find((l) => l.kind === 'migration')!;
  assert.equal(entry.result.granted.coins, 1200);
  assert.equal(entry.result.escrowed, 5000);
  assert.equal(entry.result.rejected.coins, 100_000 - 1200 - 5000);
  assert.equal(entry.result.rejected.shuffles, 30);
  assert.equal(entry.result.claimed.coins, 100_000);
});

test('after TTL deletes a request record, a replay can not pay or charge twice', async () => {
  const p = await readyPlayer();
  const lvl = reward(4);
  await call('syncEconomyOps', { ops: [lvl] }, p.token);
  const rec = await db.doc(`users/${p.uid}/economyRequests/${lvl.requestId}`).get();
  const ttl = rec.get('expireAt').toMillis() - Date.now();
  assert.ok(ttl > 89 * 86_400_000 && ttl <= 90 * 86_400_000, 'expireAt ≈ 90 days');
  const led = (await ledger(p.uid)).find((l) => l.requestId === lvl.requestId)!;
  assert.ok(led.expireAt);

  // Simulate the TTL deletion of every request record.
  for (const d of (await db.collection(`users/${p.uid}/economyRequests`).get()).docs) await d.ref.delete();

  // Level reward: deduplicated by the permanent rewardedLevels.
  const again = await call('syncEconomyOps', { ops: [lvl] }, p.token);
  assert.equal(again.result.results[0].reason, 'already-claimed');
  // Purchases / uses: a request issued > 30 days ago is refused as expired.
  const old = Date.now() - 31 * 86_400_000;
  const buy = await call('purchaseWithCoins', { requestId: rid(), item: 'shuffle', issuedAtMs: old }, p.token);
  assert.equal(buy.error?.details?.reason, 'expired');
  const use = await call('syncEconomyOps', { ops: [{ requestId: rid(), type: 'consume', kind: 'undo', issuedAtMs: old }] }, p.token);
  assert.equal(use.result.results[0].reason, 'expired');
  assert.equal((await wallet(p.uid)).coins, 200 + 22);
  const future = await call('purchaseWithCoins', { requestId: rid(), item: 'shuffle', issuedAtMs: Date.now() + 7 * 86_400_000 }, p.token);
  assert.equal(future.error?.status, 'INVALID_ARGUMENT');
});
