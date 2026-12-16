// Ball Sort Party — server-authoritative economy (callable Cloud Functions).
//
// Every operation:
//   1. requires Firebase Auth (and App Check once ENFORCE_APP_CHECK=true),
//   2. validates the payload strictly (unknown fields are rejected; amounts
//      and prices never come from the client),
//   3. runs in ONE Firestore transaction that reads the wallet and the
//      request record, applies the rules from economy.ts with SERVER time,
//      and writes wallet + request record + ledger entry together,
//   4. is idempotent: a repeated requestId returns the stored result and is
//      never charged or rewarded twice (also across devices and concurrent
//      retries; a requestId reused for a different operation is refused).
//
//   5. is rate limited per player and operation type (economy.ts RATE_LIMITS);
//      replays of a processed requestId are answered before any limit.
//
// Retention: idempotency records and ledger entries carry `expireAt`
// (TTL policy, 90 days). Requests older than 30 days are refused, so a retry
// never outlives its record; level rewards, daily claims and gifts are also
// deduplicated by permanent wallet fields (rewardedLevels, dailyDay, giftAtMs).
// Purchases/entitlements (users/{uid}/purchases) never get `expireAt`.
//
// Data (server-only writes, see firestore.rules):
//   users/{uid}/economy/state              wallet
//   users/{uid}/economyRequests/{reqId}    idempotency records
//   users/{uid}/ledger/{autoId}            audit log of every balance change
import { createPublicKey, createVerify, randomInt, randomUUID } from 'node:crypto';
import { initializeApp } from 'firebase-admin/app';
import { FieldValue, getFirestore, Timestamp, type DocumentSnapshot, type Transaction } from 'firebase-admin/firestore';
import { defineBoolean, defineString } from 'firebase-functions/params';
import { logger, setGlobalOptions } from 'firebase-functions/v2';
import { HttpsError, onCall, onRequest, type CallableRequest } from 'firebase-functions/v2/https';

import * as eco from './economy';
import { PROOF_LIMITS } from './verify';

initializeApp();
// Low-cost DEV limits, all explicit (no reliance on defaults):
// - same region as the Firestore database (europe-west1) for every function;
// - smallest memory/CPU tier; with a fractional CPU each instance serves one
//   request at a time (concurrency 1);
// - minInstances 0: nothing runs (or bills) while idle — cold starts accepted;
// - maxInstances 5 caps compute spend even under abuse (callers get
//   'unavailable'/429 and the app retries later);
// - 30 s timeout (the app gives up after 20 s; a transaction is < 1 s).
setGlobalOptions({
  region: 'europe-west1',
  memory: '256MiB',
  cpu: 'gcf_gen1',
  concurrency: 1,
  timeoutSeconds: 30,
  minInstances: 0,
  maxInstances: 5,
});

/** Turn on after the app's App Check tokens are verified in the console. */
const ENFORCE_APP_CHECK = defineBoolean('ENFORCE_APP_CHECK', {
  default: false,
  description: 'Reject calls without a valid App Check token',
});

/** Off by default: no server wallet changes before live AdMob SSV setup. */
const AD_SSV_REWARDS_ENABLED = defineBoolean('AD_SSV_REWARDS_ENABLED', {
  default: false,
  description: 'Accept verified AdMob rewarded-ad SSV callbacks and credit wallets',
});

// A second, explicit environment gate keeps a mistakenly enabled DEV
// parameter from ever becoming real currency. Both values must be set for a
// production project after its App Check/SSV setup is verified.
const ECONOMY_ENV = defineString('ECONOMY_ENV', {
  default: 'dev',
  description: 'Economy environment; only prod may credit AdMob SSV rewards',
});

const ssvRewardsEnabled = () =>
  ECONOMY_ENV.value() === 'prod' && AD_SSV_REWARDS_ENABLED.value();

const db = () => getFirestore();
const userDoc = (uid: string) => db().collection('users').doc(uid);
const walletRef = (uid: string) => userDoc(uid).collection('economy').doc('state');
const progressRef = (uid: string) => userDoc(uid).collection('progress').doc('main');
const requestRef = (uid: string, id: string) => userDoc(uid).collection('economyRequests').doc(id);
const ledgerRef = (uid: string) => userDoc(uid).collection('ledger').doc();
const adSessionRef = (uid: string, id: string) => userDoc(uid).collection('adRewardSessions').doc(id);
const adTransactionRef = (id: string) => db().collection('adRewardTransactions').doc(id);

// ------------------------------------------------------------------ validation

type Data = Record<string, unknown>;
const bad = (msg: string) => new HttpsError('invalid-argument', msg, { reason: 'invalid' });

function payload(data: unknown, allowed: readonly string[]): Data {
  if (data === null || typeof data !== 'object' || Array.isArray(data)) throw bad('payload must be an object');
  for (const k of Object.keys(data)) {
    if (!allowed.includes(k)) throw bad(`unexpected field "${k}"`);
  }
  return data as Data;
}

const REQUEST_ID = /^(?!__)[A-Za-z0-9_.:-]{8,128}$/;

function requestId(v: unknown): string {
  if (typeof v !== 'string' || !REQUEST_ID.test(v)) throw bad('requestId must be 8-128 chars of [A-Za-z0-9_.:-]');
  return v;
}

function int(v: unknown, name: string, lo: number, hi: number): number {
  if (typeof v !== 'number' || !Number.isInteger(v) || v < lo || v > hi) throw bad(`${name} must be an integer ${lo}..${hi}`);
  return v;
}

function oneOf<T extends string>(v: unknown, list: readonly T[], name: string): T {
  if (typeof v !== 'string' || !(list as readonly string[]).includes(v)) throw bad(`${name} must be one of ${list.join(', ')}`);
  return v as T;
}

function caller(req: CallableRequest): string {
  const uid = req.auth?.uid;
  if (typeof uid !== 'string' || uid.length === 0 || uid.includes('/')) {
    throw new HttpsError('unauthenticated', 'Sign-in required', { reason: 'unauthenticated' });
  }
  if (!req.app && ENFORCE_APP_CHECK.value()) {
    throw new HttpsError('unauthenticated', 'App Check token required', { reason: 'app-check' });
  }
  return uid;
}

const expireAt = (now: number) => Timestamp.fromMillis(now + eco.LIMITS.requestTtlDays * 86_400_000);

/** Optional client time the request was created (not part of the fingerprint). */
function issuedAt(v: unknown): number | undefined {
  if (v === undefined || v === null) return undefined;
  if (typeof v !== 'number' || !Number.isInteger(v) || v < 0 || v > Date.now() + 86_400_000) {
    throw bad('issuedAtMs must be a past timestamp in ms');
  }
  return v;
}

const fingerprint = (kind: string, params: Data) =>
  `${kind}:${JSON.stringify(Object.keys(params).sort().map((k) => [k, params[k]]))}`;

/** Level ids (with stars) the player's synced progress says are cleared. */
function clearedLevels(snap: DocumentSnapshot | undefined): Map<string, number> {
  const out = new Map<string, number>();
  const levels = snap?.exists ? (snap.get('levels') as unknown) : null;
  if (!levels || typeof levels !== 'object') return out;
  for (const [k, v] of Object.entries(levels as Record<string, unknown>)) {
    const n = Number(k);
    if (!Number.isInteger(n) || n < 1 || n > eco.cfg.levelCount) continue;
    const stars = (v as { stars?: unknown } | null)?.stars;
    out.set(k, typeof stars === 'number' ? Math.min(3, Math.max(1, Math.floor(stars))) : 1);
  }
  return out;
}

// ------------------------------------------------------------------ transaction core

function record(tx: Transaction, uid: string, id: string, kind: string, fp: string, o: eco.OpOutcome, now: number) {
  tx.set(requestRef(uid, id), {
    kind,
    fp,
    outcome: 'ok',
    result: o.result,
    atMs: now,
    at: FieldValue.serverTimestamp(),
    expireAt: expireAt(now),
  });
  tx.set(ledgerRef(uid), {
    kind,
    requestId: id,
    delta: o.delta,
    result: o.result,
    rev: o.state.rev,
    balance: {
      coins: o.state.coins,
      lives: o.state.lives,
      shuffles: o.state.shuffles,
      extraBottles: o.state.extraBottles,
      undos: o.state.undos,
    },
    atMs: now,
    at: FieldValue.serverTimestamp(),
    expireAt: expireAt(now),
  });
}

const saveWallet = (tx: Transaction, uid: string, s: eco.EconomyState) =>
  tx.set(walletRef(uid), { ...s, updatedAt: FieldValue.serverTimestamp() });

const notInitialized = () =>
  new HttpsError('failed-precondition', 'Economy not initialized; call getEconomy first', { reason: 'not-initialized' });

type Single = (s: eco.EconomyState, now: number) => eco.OpOutcome;

/** One idempotent operation in one transaction. */
async function runSingle(
  fn: string,
  uid: string,
  id: string,
  params: Data,
  apply: Single,
  issued?: number,
): Promise<{ replayed: boolean; result: unknown; wallet: eco.WalletView }> {
  const fp = fingerprint(fn, params);
  const out = await db().runTransaction(async (tx) => {
    const [walletSnap, reqSnap] = await tx.getAll(walletRef(uid), requestRef(uid, id));
    const now = Date.now();
    if (!walletSnap.exists) throw notInitialized();
    const state = eco.parseState(walletSnap.data(), now);
    if (reqSnap.exists) {
      if (reqSnap.get('fp') !== fp) {
        throw new HttpsError('already-exists', 'requestId was used for a different operation', {
          reason: 'request-conflict',
        });
      }
      return { ok: true as const, replayed: true, result: reqSnap.get('result') as unknown, wallet: eco.view(state, now) };
    }
    try {
      eco.checkIssuedAt(issued, now);
      const o = apply(state, now);
      o.state.rev = state.rev + 1;
      saveWallet(tx, uid, o.state);
      record(tx, uid, id, fn, fp, o, now);
      return { ok: true as const, replayed: false, result: o.result as unknown, delta: o.delta, wallet: eco.view(o.state, now) };
    } catch (e) {
      // Refusals are not stored: the same request may succeed later
      // (e.g. after earning coins). Nothing was written.
      if (e instanceof eco.EconomyError) {
        return {
          ok: false as const,
          reason: e.reason,
          message: e.message,
          retryAfterMs: e.retryAfterMs,
          wallet: eco.view(state, now),
        };
      }
      throw e;
    }
  });
  if (!out.ok) {
    logger.info('economy.refused', { fn, uid, requestId: id, reason: out.reason });
    if (out.reason === 'rate-limited') {
      throw new HttpsError('resource-exhausted', 'Too many requests, retry later', {
        reason: out.reason,
        retryAfterMs: out.retryAfterMs,
        wallet: out.wallet,
      });
    }
    throw new HttpsError('failed-precondition', out.message, { reason: out.reason, wallet: out.wallet });
  }
  logger.info('economy.op', {
    fn,
    uid,
    requestId: id,
    replayed: out.replayed,
    delta: 'delta' in out ? out.delta : undefined,
    rev: out.wallet.rev,
  });
  return { replayed: out.replayed, result: out.result, wallet: out.wallet };
}

/** Wraps a handler: unexpected failures are logged and never leak internals. */
function callable<T>(fn: string, handler: (req: CallableRequest) => Promise<T>) {
  return onCall(async (req) => {
    try {
      return await handler(req);
    } catch (e) {
      if (e instanceof HttpsError) throw e;
      const code = (e as { code?: unknown }).code;
      // Firestore ABORTED (10): too much contention even after retries.
      if (code === 10 || code === 'aborted') {
        logger.warn('economy.contention', { fn, uid: req.auth?.uid });
        throw new HttpsError('aborted', 'Busy, please retry', { reason: 'busy' });
      }
      logger.error('economy.unexpected', { fn, uid: req.auth?.uid, error: String(e), stack: (e as Error).stack });
      throw new HttpsError('internal', 'Unexpected error', { reason: 'internal' });
    }
  });
}

// ------------------------------------------------------------------ endpoints

const LEGACY_KEYS = ['coins', 'lives', 'shuffles', 'extraBottles', 'undos', 'dailyDay', 'dailyStreak', 'giftAtMs'] as const;

function legacyWallet(v: unknown): eco.LegacyWallet | null {
  if (v === undefined || v === null) return null;
  const d = payload(v, LEGACY_KEYS);
  const out: eco.LegacyWallet = {};
  for (const k of ['coins', 'lives', 'shuffles', 'extraBottles', 'undos', 'dailyStreak', 'giftAtMs'] as const) {
    if (d[k] === undefined || d[k] === null) continue;
    if (typeof d[k] !== 'number' || !Number.isFinite(d[k])) throw bad(`legacy.${k} must be a number`);
    out[k] = d[k] as number;
  }
  if (d.dailyDay !== undefined && d.dailyDay !== null) {
    if (typeof d.dailyDay !== 'string' || d.dailyDay.length > 10) throw bad('legacy.dailyDay must be YYYY-MM-DD');
    out.dailyDay = d.dailyDay;
  }
  return out;
}

/**
 * Returns the wallet, creating it on first use. The first call may carry the
 * device's pre-server local save (`legacy`), imported once with caps.
 */
export const getEconomy = callable('getEconomy', async (req) => {
  const uid = caller(req);
  const legacy = legacyWallet(payload(req.data ?? {}, ['legacy']).legacy);
  const out = await db().runTransaction(async (tx) => {
    const [walletSnap, progSnap] = await tx.getAll(walletRef(uid), progressRef(uid));
    const now = Date.now();
    if (walletSnap.exists) {
      return { created: false, wallet: eco.view(eco.parseState(walletSnap.data(), now), now), migration: null };
    }
    const { state, report } = eco.migrate(legacy, clearedLevels(progSnap), now);
    state.rev = 1;
    tx.create(walletRef(uid), { ...state, updatedAt: FieldValue.serverTimestamp() });
    tx.set(ledgerRef(uid), {
      kind: 'migration',
      requestId: null,
      delta: report.granted,
      result: { ...report },
      rev: state.rev,
      balance: report.granted,
      atMs: now,
      at: FieldValue.serverTimestamp(),
    });
    return { created: true, wallet: eco.view(state, now), migration: report };
  });
  if (out.created) logger.info('economy.created', { uid, migration: out.migration });
  return out;
});

const SHOP_ITEMS = ['oneLife', 'lifeRefill', 'extraBottle', 'shuffle', 'undoPack'] as const;

/** Spends coins on a shop item. Price is decided here. */
export const purchaseWithCoins = callable('purchaseWithCoins', async (req) => {
  const uid = caller(req);
  const d = payload(req.data, ['requestId', 'item', 'issuedAtMs']);
  const id = requestId(d.requestId);
  const item = oneOf(d.item, SHOP_ITEMS, 'item');
  return runSingle('purchaseWithCoins', uid, id, { item }, (s, now) => eco.purchase(s, item, now), issuedAt(d.issuedAtMs));
});

/** Pays the coin rescue (one extra bottle on a failed board). */
export const rescueWithCoins = callable('rescueWithCoins', async (req) => {
  const uid = caller(req);
  const d = payload(req.data, ['requestId', 'level', 'issuedAtMs']);
  const id = requestId(d.requestId);
  const level = int(d.level, 'level', 1, eco.cfg.levelCount);
  return runSingle('rescueWithCoins', uid, id, { level }, (s, now) => eco.purchase(s, 'rescue', now), issuedAt(d.issuedAtMs));
});

/** Daily login reward, once per calendar day of the player's UTC offset. */
export const claimDailyReward = callable('claimDailyReward', async (req) => {
  const uid = caller(req);
  const d = payload(req.data, ['requestId', 'tzOffsetMinutes', 'issuedAtMs']);
  const id = requestId(d.requestId);
  const tz = int(d.tzOffsetMinutes ?? 0, 'tzOffsetMinutes', eco.LIMITS.tzMinMinutes, eco.LIMITS.tzMaxMinutes);
  return runSingle('claimDailyReward', uid, id, { tz }, (s, now) => eco.claimDaily(s, now, tz), issuedAt(d.issuedAtMs));
});

/** Surprise gift: server time cooldown, server-side random pick. */
export const openGift = callable('openGift', async (req) => {
  const uid = caller(req);
  const d = payload(req.data, ['requestId', 'issuedAtMs']);
  const id = requestId(d.requestId);
  return runSingle('openGift', uid, id, {}, (s, now) => eco.openGift(s, now, (max) => randomInt(max)), issuedAt(d.issuedAtMs));
});

// ----------------------------------------------------------- rewarded ads/SSV

const AD_SESSION_TTL_MS = 30 * 60_000;
const ADMOB_VERIFIER_KEYS_URL = 'https://www.gstatic.com/admob/reward/verifier-keys.json';
let verifierKeys: Promise<Map<string, string>> | null = null;

/** Fetches Google's rotating SSV public keys once per warm function instance. */
async function googleVerifierKeys(): Promise<Map<string, string>> {
  verifierKeys ??= (async () => {
    const response = await fetch(ADMOB_VERIFIER_KEYS_URL);
    if (!response.ok) throw new Error(`AdMob verifier keys: HTTP ${response.status}`);
    const body: unknown = await response.json();
    const entries = body && typeof body === 'object' && Array.isArray((body as { keys?: unknown }).keys)
      ? (body as { keys: unknown[] }).keys
      : [];
    const out = new Map<string, string>();
    for (const entry of entries) {
      if (!entry || typeof entry !== 'object') continue;
      const e = entry as Record<string, unknown>;
      const id = e.keyId ?? e.key_id;
      // Google currently returns PEM public keys. Accept `publicKey` too so a
      // documented key-shape change fails closed rather than skipping verify.
      const key = e.pem ?? e.publicKey;
      if ((typeof id === 'string' || typeof id === 'number') && typeof key === 'string' && key.length > 0) {
        out.set(String(id), key);
      }
    }
    if (out.size === 0) throw new Error('AdMob verifier key response had no usable keys');
    return out;
  })();
  try {
    return await verifierKeys;
  } catch (e) {
    verifierKeys = null; // network/key rotation failures may recover later
    throw e;
  }
}

/** Verifies Google's raw-query signature before reading reward fields. */
async function verifyAdMobSsv(originalUrl: string, keyId: string, signature: string): Promise<boolean> {
  const query = originalUrl.indexOf('?');
  if (query < 0) return false;
  const signed = originalUrl
    .slice(query + 1)
    .split('&')
    .filter((part) => !part.startsWith('signature='))
    .join('&');
  const key = (await googleVerifierKeys()).get(keyId);
  if (!key) return false;
  try {
    // Parse with Node's key parser before verification so malformed remote data
    // cannot be silently treated as a valid signature.
    // AdMob's published verifier keys are EC P-256 keys. Node's SHA256
    // verifier selects the ECDSA algorithm from the PEM key.
    const verifier = createVerify('SHA256');
    createPublicKey(key);
    verifier.update(signed, 'utf8');
    verifier.end();
    const normalized = signature.replace(/-/g, '+').replace(/_/g, '/');
    const padded = normalized + '='.repeat((4 - normalized.length % 4) % 4);
    return verifier.verify(key, Buffer.from(padded, 'base64'));
  } catch (_) {
    return false;
  }
}

const queryString = (value: unknown) => (typeof value === 'string' ? value : null);

/** Creates a one-use server binding before the SDK loads a rewarded ad. */
export const createAdRewardSession = callable('createAdRewardSession', async (req) => {
  const uid = caller(req);
  const d = payload(req.data, ['rewardType']);
  const rewardType = oneOf(d.rewardType, eco.AD_REWARD_TYPES, 'rewardType');
  // Test and pre-launch environments must not create a path to real currency.
  if (!ssvRewardsEnabled()) return { enabled: false };
  const id = randomUUID();
  const now = Date.now();
  const wallet = await walletRef(uid).get();
  if (!wallet.exists) throw notInitialized();
  await adSessionRef(uid, id).create({
    uid,
    rewardType,
    status: 'issued',
    createdAtMs: now,
    expiresAtMs: now + AD_SESSION_TTL_MS,
    expireAt: Timestamp.fromMillis(now + AD_SESSION_TTL_MS),
  });
  // The random session id is opaque and is only useful after a Google-signed
  // callback; it contains no balance, amount, or client-selected reward data.
  return { enabled: true, sessionId: id, customData: id, userId: uid };
});

/** Lets the client wait for a verdict; it never grants the reward itself. */
export const getAdRewardSession = callable('getAdRewardSession', async (req) => {
  const uid = caller(req);
  const id = requestId(payload(req.data, ['sessionId']).sessionId);
  const session = await adSessionRef(uid, id).get();
  return { credited: session.exists && session.get('status') === 'credited' };
});

/**
 * AdMob's server-to-server callback. Do not expose this as a callable: it is
 * authenticated by Google's signature and its transaction id, not by a
 * Firebase user token. A duplicate transaction is a successful no-op.
 */
export const admobRewardSsv = onRequest({ cors: false }, async (req, res) => {
  if (req.method !== 'GET') {
    res.status(405).send('GET required');
    return;
  }
  if (!ssvRewardsEnabled()) {
    res.status(503).send('SSV rewards disabled');
    return;
  }
  const keyId = queryString(req.query.key_id);
  const signature = queryString(req.query.signature);
  const transactionId = queryString(req.query.transaction_id);
  const uid = queryString(req.query.user_id);
  const sessionId = queryString(req.query.custom_data);
  if (
    !keyId ||
    !signature ||
    !transactionId ||
    !uid ||
    !sessionId ||
    transactionId.length > 200 ||
    transactionId.includes('/') ||
    transactionId === '.' ||
    transactionId === '..' ||
    uid.length > 128 ||
    uid.includes('/') ||
    !REQUEST_ID.test(sessionId)
  ) {
    res.status(400).send('invalid callback');
    return;
  }
  let verified = false;
  try {
    verified = await verifyAdMobSsv(req.originalUrl, keyId, signature);
  } catch (e) {
    logger.error('admob.ssv.key-fetch-failed', { error: String(e) });
    res.status(503).send('verification unavailable');
    return;
  }
  if (!verified) {
    logger.warn('admob.ssv.bad-signature', { keyId });
    res.status(401).send('invalid signature');
    return;
  }
  try {
    const out = await db().runTransaction(async (tx) => {
      const [previousTx, sessionSnap, walletSnap] = await tx.getAll(
        adTransactionRef(transactionId),
        adSessionRef(uid, sessionId),
        walletRef(uid),
      );
      if (previousTx.exists) {
        if (previousTx.get('uid') !== uid || previousTx.get('sessionId') !== sessionId) {
          throw new Error('transaction id conflict');
        }
        return { duplicate: true, credited: previousTx.get('status') === 'credited' };
      }
      const now = Date.now();
      if (!sessionSnap.exists || !walletSnap.exists || sessionSnap.get('uid') !== uid || sessionSnap.get('status') !== 'issued') {
        throw new Error('unknown ad session');
      }
      if (sessionSnap.get('expiresAtMs') !== undefined && Number(sessionSnap.get('expiresAtMs')) < now) {
        throw new Error('expired ad session');
      }
      const rewardType = sessionSnap.get('rewardType');
      if (!(eco.AD_REWARD_TYPES as readonly string[]).includes(String(rewardType))) throw new Error('invalid reward type');
      let credited = false;
      let refusal: string | null = null;
      let state = eco.parseState(walletSnap.data(), now);
      try {
        const reward = eco.applyVerifiedAdReward(state, rewardType as eco.AdRewardType, now);
        state = reward.state;
        state.rev += 1;
        saveWallet(tx, uid, state);
        tx.set(ledgerRef(uid), {
          kind: 'admob-ssv', requestId: transactionId, delta: reward.delta, result: reward.result,
          rev: state.rev, atMs: now, at: FieldValue.serverTimestamp(), expireAt: expireAt(now),
        });
        credited = true;
      } catch (e) {
        if (!(e instanceof eco.EconomyError)) throw e;
        refusal = e.reason;
      }
      tx.create(adTransactionRef(transactionId), {
        uid, sessionId, status: credited ? 'credited' : 'refused', refusal, atMs: now,
        expireAt: expireAt(now),
      });
      tx.update(adSessionRef(uid, sessionId), { status: credited ? 'credited' : 'refused', transactionId, completedAtMs: now });
      return { duplicate: false, credited };
    });
    logger.info('admob.ssv', { transactionId, uid, duplicate: out.duplicate, credited: out.credited });
    res.status(200).send('ok');
  } catch (e) {
    logger.warn('admob.ssv.rejected', { transactionId, uid, error: String(e) });
    res.status(400).send('rejected');
  }
});

interface OpIn {
  requestId: string;
  type: 'consume' | 'levelReward';
  params: Data;
  issued?: number;
}

function parseOps(v: unknown): OpIn[] {
  if (!Array.isArray(v) || v.length === 0 || v.length > eco.LIMITS.maxOpsPerSync) {
    throw bad(`ops must be a list of 1..${eco.LIMITS.maxOpsPerSync}`);
  }
  const seen = new Set<string>();
  let proofBytes = 0;
  return v.map((raw) => {
    const base = payload(raw, ['requestId', 'type', 'kind', 'level', 'stars', 'proof', 'issuedAtMs']);
    const id = requestId(base.requestId);
    if (seen.has(id)) throw bad(`duplicate requestId ${id}`);
    seen.add(id);
    const type = oneOf(base.type, ['consume', 'levelReward'] as const, 'type');
    const issued = issuedAt(base.issuedAtMs);
    if (type === 'consume') {
      payload(raw, ['requestId', 'type', 'kind', 'issuedAtMs']);
      return { requestId: id, type, issued, params: { kind: oneOf(base.kind, eco.CONSUMABLES, 'kind') } };
    }
    payload(raw, ['requestId', 'type', 'level', 'stars', 'proof', 'issuedAtMs']);
    if (typeof base.proof !== 'string' || base.proof.length > PROOF_LIMITS.maxLength) {
      throw bad(`proof must be a string of at most ${PROOF_LIMITS.maxLength} chars`);
    }
    proofBytes += base.proof.length;
    if (proofBytes > eco.LIMITS.maxProofBytesPerSync) throw bad('proofs too large for one call');
    return {
      requestId: id,
      type,
      issued,
      params: {
        level: int(base.level, 'level', 1, eco.cfg.levelCount),
        stars: int(base.stars, 'stars', 1, 3),
        proof: base.proof,
      },
    };
  });
}

/**
 * Applies operations recorded while offline, in order, in ONE transaction:
 *   consume      a shuffle / extra bottle / undo / life used during play
 *                (refused when the server balance is empty)
 *   levelReward  first-clear reward; the solution proof is re-played here
 * Per-op status: ok | rejected (final; stored) | retry (keep queued) | conflict.
 */
export const syncEconomyOps = callable('syncEconomyOps', async (req) => {
  const uid = caller(req);
  const ops = parseOps(payload(req.data, ['ops']).ops);
  const out = await db().runTransaction(async (tx) => {
    const snaps = await tx.getAll(walletRef(uid), ...ops.map((o) => requestRef(uid, o.requestId)));
    const now = Date.now();
    if (!snaps[0].exists) throw notInitialized();
    let state = eco.parseState(snaps[0].data(), now);
    const startRev = state.rev;
    const results: Data[] = [];
    ops.forEach((op, i) => {
      const fp = fingerprint(op.type, op.params);
      const prior = snaps[i + 1];
      if (prior.exists) {
        if (prior.get('fp') !== fp) {
          results.push({ requestId: op.requestId, status: 'conflict' });
        } else {
          const ok = prior.get('outcome') === 'ok';
          results.push({
            requestId: op.requestId,
            status: ok ? 'ok' : 'rejected',
            reason: ok ? null : (prior.get('reason') as unknown),
            result: (prior.get('result') as unknown) ?? null,
            replayed: true,
          });
        }
        return;
      }
      try {
        eco.checkIssuedAt(op.issued, now);
        const o =
          op.type === 'consume'
            ? eco.consume(state, op.params.kind as eco.Consumable, now)
            : eco.claimLevelReward(state, op.params.level as number, op.params.stars as number, op.params.proof, now);
        o.state.rev = state.rev + 1;
        state = o.state;
        record(tx, uid, op.requestId, op.type, fp, o, now);
        results.push({ requestId: op.requestId, status: 'ok', result: o.result, replayed: false });
      } catch (e) {
        if (!(e instanceof eco.EconomyError)) throw e;
        if (e.retryable) {
          results.push({ requestId: op.requestId, status: 'retry', reason: e.reason, retryAfterMs: e.retryAfterMs });
        } else {
          // Final refusal is stored so a retry gets the same answer.
          tx.set(requestRef(uid, op.requestId), {
            kind: op.type,
            fp,
            outcome: 'rejected',
            reason: e.reason,
            result: { detail: e.message },
            atMs: now,
            at: FieldValue.serverTimestamp(),
            expireAt: expireAt(now),
          });
          results.push({ requestId: op.requestId, status: 'rejected', reason: e.reason });
        }
      }
    });
    if (state.rev !== startRev) saveWallet(tx, uid, state);
    return { results, wallet: eco.view(state, now) };
  });
  logger.info('economy.sync', {
    uid,
    ops: out.results.map((r) => `${r.requestId}=${r.status}${r.reason ? `(${String(r.reason)})` : ''}`),
    rev: out.wallet.rev,
  });
  return out;
});
