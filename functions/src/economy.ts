// Pure, deterministic economy rules (no I/O). The callable handlers in
// index.ts load state inside a Firestore transaction, call these functions
// with the SERVER time and write the result back.
//
// Nothing here trusts amounts from the client: prices, rewards and limits
// come from economy.json (shared with the app) and the limits below.
import config from './economy.json';
import { LEVEL_COUNT, verifySolution } from './verify';

export const cfg = config;

export const ITEMS = ['oneLife', 'lifeRefill', 'extraBottle', 'shuffle', 'undoPack', 'rescue'] as const;
export type Item = (typeof ITEMS)[number];

export const CONSUMABLES = ['shuffle', 'extraBottle', 'undo', 'life'] as const;
export type Consumable = (typeof CONSUMABLES)[number];

const MINUTE = 60_000;
const HOUR = 60 * MINUTE;
const DAY = 24 * HOUR;
export const LIFE_REGEN_MS = cfg.lifeRegenMinutes * MINUTE;
export const GIFT_COOLDOWN_MS = cfg.giftCooldownHours * HOUR;

/** Server-only limits (not shared with the client). */
export const LIMITS = {
  /** Inventory ceiling per item; protects against overflow / farming. */
  itemCap: 99,
  coinCap: 1_000_000,

  /** Two daily claims are always at least this far apart. */
  dailyMinGapMs: 20 * HOUR,
  /** Accepted UTC offsets for the player's calendar day (UTC-12 … UTC+14). */
  tzMinMinutes: -720,
  tzMaxMinutes: 840,
  /**
   * One-time import of a pre-server local save. Up to the instant cap is
   * granted at once; the next [migrationEscrowCap] coins are held in escrow
   * and released [escrowReleasePerDaily] per daily reward; anything above is
   * recorded (migration report + ledger) as rejected, never silently dropped.
   * The grace covers roughly two weeks of daily rewards and gifts.
   */
  migrationCoinGrace: 1_000,
  migrationEscrowCap: 5_000,
  escrowReleasePerDaily: 100,
  migrationItemCap: 20,
  /** Requests older than this are refused, so a retry can never outlive its
   * idempotency record (records expire after [requestTtlDays]). */
  requestMaxAgeMs: 30 * DAY,
  requestTtlDays: 90,
  /** Offline ops accepted per sync call. */
  maxOpsPerSync: 50,
  /** Sum of solution proofs in one sync call. */
  maxProofBytesPerSync: 64 * 1024,
} as const;

/**
 * Per-player limits per operation type (fixed windows, counted on success;
 * kept in the wallet document, so they add no Firestore reads or writes).
 * Replays of an already processed requestId never count.
 */
export const RATE_LIMITS = {
  purchase: [
    { windowMs: MINUTE, max: 20 },
    { windowMs: DAY, max: 300 },
  ],
  daily: [{ windowMs: DAY, max: 2 }],
  gift: [{ windowMs: DAY, max: 2 }],
  levelReward: [
    { windowMs: HOUR, max: 30 },
    { windowMs: DAY, max: 60 },
  ],
  consume: [{ windowMs: HOUR, max: 600 }],
} as const;
export type RateKind = keyof typeof RATE_LIMITS;

export interface MigrationReport {
  fromLocalSave: boolean;
  claimed: Record<string, number> | null;
  /** Credited immediately. */
  granted: Record<string, number>;
  /** Coins held in escrow (released by daily rewards). */
  escrowed: number;
  /** Above every cap: recorded here and in the ledger, not credited. */
  rejected: Record<string, number>;
  coinsCap: number;
  atMs: number;
}

export interface EconomyState {
  schema: 1;
  coins: number;
  lives: number;
  /** Server time the next life regenerates; null when lives are full. */
  nextLifeAtMs: number | null;
  shuffles: number;
  extraBottles: number;
  undos: number;
  /** Calendar day (YYYY-MM-DD, player's offset) of the last daily claim. */
  dailyDay: string | null;
  dailyStreak: number;
  dailyAtMs: number | null;
  giftAtMs: number | null;
  giftId: string | null;
  /** Levels whose first-clear reward was paid → stars reported then. */
  rewardedLevels: Record<string, number>;
  /** Rate-limit windows: `${kind}:${windowMs}` → [windowStartMs, count]. */
  rate: Record<string, [number, number]>;
  /** Unverified migrated coins, released gradually by daily rewards. */
  escrowCoins: number;
  /** Incremented on every change; lets clients drop stale snapshots. */
  rev: number;
  createdAtMs: number;
  migration: MigrationReport | null;
  /** Rewarded-ad limits are server-only and reset using UTC server days. */
  adRewardDay: string | null;
  adRewardCounts: Record<string, number>;
  /** Last verified rewarded-ad time, per reward type. */
  adRewardLastAtMs: Record<string, number>;
}

/** Why an operation was refused. [retryable] = keep it queued and try later. */
export class EconomyError extends Error {
  constructor(
    readonly reason:
      | 'insufficient-coins'
      | 'out-of-stock'
      | 'not-applicable'
      | 'cooldown'
      | 'already-claimed'
      | 'rate-limited'
      | 'invalid-solution'
      | 'expired'
      | 'invalid',
    message?: string,
    /** For rate-limited: when the window reopens. */
    readonly retryAfterMs?: number,
  ) {
    super(message ?? reason);
  }

  get retryable(): boolean {
    return this.reason === 'rate-limited';
  }
}

export interface OpOutcome {
  state: EconomyState;
  result: Record<string, unknown>;
  /** Signed balance changes, for the ledger. */
  delta: Partial<Record<'coins' | 'lives' | 'shuffles' | 'extraBottles' | 'undos', number>>;
}

// ------------------------------------------------------------------ helpers

const clone = (s: EconomyState): EconomyState => ({
  ...s,
  rewardedLevels: { ...s.rewardedLevels },
  rate: Object.fromEntries(Object.entries(s.rate).map(([k, v]) => [k, [v[0], v[1]] as [number, number]])),
  adRewardCounts: { ...s.adRewardCounts },
  adRewardLastAtMs: { ...s.adRewardLastAtMs },
});

/**
 * Counts one [kind] operation against the player's limits, or throws
 * 'rate-limited' with the time until the fullest window reopens.
 */
export function rateHit(s: EconomyState, kind: RateKind, now: number): void {
  let retryAfter = 0;
  for (const { windowMs, max } of RATE_LIMITS[kind]) {
    const key = `${kind}:${windowMs}`;
    const [start, count] = s.rate[key] ?? [now, 0];
    const fresh = now - start >= windowMs || now < start;
    if (!fresh && count >= max) retryAfter = Math.max(retryAfter, start + windowMs - now);
  }
  if (retryAfter > 0) throw new EconomyError('rate-limited', `too many ${kind} requests`, retryAfter);
  for (const { windowMs } of RATE_LIMITS[kind]) {
    const key = `${kind}:${windowMs}`;
    const [start, count] = s.rate[key] ?? [now, 0];
    s.rate[key] = now - start >= windowMs || now < start ? [now, 1] : [start, count + 1];
  }
}

/** Refuses requests issued too long ago (see LIMITS.requestMaxAgeMs). */
export function checkIssuedAt(issuedAtMs: number | undefined, now: number): void {
  if (issuedAtMs === undefined) return;
  if (now - issuedAtMs > LIMITS.requestMaxAgeMs) throw new EconomyError('expired', 'request too old');
}

export function levelReward(level: number): number {
  const n = Math.min(LEVEL_COUNT, cfg.levelRewardRampLevels); // Rises, then stays at the max.
  if (n <= 1) return cfg.levelRewardMin;
  const t = Math.min(1, Math.max(0, (level - 1) / (n - 1)));
  // Dart's round() rounds half away from zero; values here are positive.
  return Math.round(cfg.levelRewardMin + (cfg.levelRewardMax - cfg.levelRewardMin) * t);
}

export function refillPrice(lives: number): number {
  const missing = Math.max(0, cfg.maxLives - lives);
  return Math.min(cfg.prices.fullLives, missing * cfg.prices.oneLife);
}

export function dayKey(nowMs: number, tzOffsetMinutes: number): string {
  return new Date(nowMs + tzOffsetMinutes * MINUTE).toISOString().slice(0, 10);
}

const clampInt = (v: unknown, lo: number, hi: number, fallback: number): number =>
  typeof v === 'number' && Number.isFinite(v) ? Math.min(hi, Math.max(lo, Math.floor(v))) : fallback;

// ------------------------------------------------------------------ lives

/** Applies regeneration up to [now]. Same rules as PlayerProgress._regenerate. */
export function regen(s: EconomyState, now: number): EconomyState {
  const out = clone(s);
  if (out.lives >= cfg.maxLives) {
    out.nextLifeAtMs = null;
    return out;
  }
  const next = out.nextLifeAtMs;
  if (next === null || next - now > LIFE_REGEN_MS) {
    out.nextLifeAtMs = now + LIFE_REGEN_MS;
    return out;
  }
  if (now < next) return out;
  const gained = 1 + Math.floor((now - next) / LIFE_REGEN_MS);
  out.lives = Math.min(cfg.maxLives, out.lives + gained);
  out.nextLifeAtMs = out.lives >= cfg.maxLives ? null : next + gained * LIFE_REGEN_MS;
  return out;
}

function addLives(s: EconomyState, amount: number): void {
  s.lives = Math.min(LIMITS.itemCap, s.lives + amount);
  if (s.lives >= cfg.maxLives) s.nextLifeAtMs = null;
}

function charge(s: EconomyState, cost: number): void {
  if (s.coins < cost) throw new EconomyError('insufficient-coins');
  s.coins -= cost;
}

function addItem(s: EconomyState, key: 'shuffles' | 'extraBottles' | 'undos', amount: number): void {
  if (s[key] + amount > LIMITS.itemCap) throw new EconomyError('not-applicable', `${key} at capacity`);
  s[key] += amount;
}

// ------------------------------------------------------------------ operations

export function newState(now: number): EconomyState {
  return {
    schema: 1,
    coins: cfg.startingCoins,
    lives: cfg.maxLives,
    nextLifeAtMs: null,
    shuffles: cfg.startingShuffles,
    extraBottles: cfg.startingExtraBottles,
    undos: cfg.startingUndos,
    dailyDay: null,
    dailyStreak: 0,
    dailyAtMs: null,
    giftAtMs: null,
    giftId: null,
    rewardedLevels: {},
    rate: {},
    escrowCoins: 0,
    rev: 0,
    createdAtMs: now,
    migration: null,
    adRewardDay: null,
    adRewardCounts: {},
    adRewardLastAtMs: {},
  };
}

export const AD_REWARD_TYPES = ['coins50', 'extraLife', 'rescue'] as const;
export type AdRewardType = (typeof AD_REWARD_TYPES)[number];

/** Applies a verified AdMob SSV reward. Never call this from client input. */
export function applyVerifiedAdReward(prev: EconomyState, type: AdRewardType, now: number): OpOutcome {
  const s = regen(prev, now);
  const day = new Date(now).toISOString().slice(0, 10);
  if (s.adRewardDay !== day) {
    s.adRewardDay = day;
    s.adRewardCounts = {};
  }
  const lastAt = s.adRewardLastAtMs[type];
  if (lastAt !== undefined && now - lastAt < 2 * MINUTE) {
    throw new EconomyError('cooldown', 'rewarded ad cooldown');
  }
  const count = s.adRewardCounts[type] ?? 0;
  const limit = type === 'coins50' ? 5 : type === 'extraLife' ? 3 : 3;
  if (count >= limit) throw new EconomyError('already-claimed', 'rewarded-ad daily limit reached');
  const before = { coins: s.coins, lives: s.lives, shuffles: s.shuffles, extraBottles: s.extraBottles, undos: s.undos };
  switch (type) {
    case 'coins50':
      s.coins = Math.min(LIMITS.coinCap, s.coins + 50);
      break;
    case 'extraLife':
      if (s.lives >= cfg.maxLives) throw new EconomyError('not-applicable', 'lives already full');
      s.lives = Math.min(cfg.maxLives, s.lives + 1);
      if (s.lives >= cfg.maxLives) s.nextLifeAtMs = null;
      break;
    case 'rescue':
      addItem(s, 'extraBottles', 1);
      break;
  }
  s.adRewardCounts[type] = count + 1;
  s.adRewardLastAtMs[type] = now;
  return { state: s, result: { rewardType: type }, delta: diff(before, s) };
}

export function purchase(prev: EconomyState, item: Item, now: number): OpOutcome {
  const s = regen(prev, now);
  rateHit(s, 'purchase', now);
  const before = { coins: s.coins, lives: s.lives, shuffles: s.shuffles, extraBottles: s.extraBottles, undos: s.undos };
  let cost: number;
  switch (item) {
    case 'oneLife':
      if (s.lives >= cfg.maxLives) throw new EconomyError('not-applicable', 'lives already full');
      cost = cfg.prices.oneLife;
      charge(s, cost);
      addLives(s, 1);
      break;
    case 'lifeRefill':
      if (s.lives >= cfg.maxLives) throw new EconomyError('not-applicable', 'lives already full');
      cost = refillPrice(s.lives);
      charge(s, cost);
      s.lives = cfg.maxLives;
      s.nextLifeAtMs = null;
      break;
    case 'extraBottle':
      cost = cfg.prices.extraBottle;
      charge(s, cost);
      addItem(s, 'extraBottles', 1);
      break;
    case 'shuffle':
      cost = cfg.prices.shuffle;
      charge(s, cost);
      addItem(s, 'shuffles', 1);
      break;
    case 'undoPack':
      cost = cfg.prices.undoPack;
      charge(s, cost);
      addItem(s, 'undos', cfg.undoPackSize);
      break;
    case 'rescue':
      // Pays for one extra bottle placed directly on the failed board.
      cost = cfg.prices.rescueWithCoins;
      charge(s, cost);
      break;
  }
  return { state: s, result: { item, cost }, delta: diff(before, s) };
}

export function consume(prev: EconomyState, kind: Consumable, now: number): OpOutcome {
  const s = regen(prev, now);
  rateHit(s, 'consume', now);
  const before = { coins: s.coins, lives: s.lives, shuffles: s.shuffles, extraBottles: s.extraBottles, undos: s.undos };
  switch (kind) {
    case 'life':
      if (s.lives <= 0) throw new EconomyError('out-of-stock', 'no lives');
      if (s.lives === cfg.maxLives) s.nextLifeAtMs = now + LIFE_REGEN_MS;
      s.lives--;
      break;
    case 'shuffle':
      if (s.shuffles <= 0) throw new EconomyError('out-of-stock', 'no shuffles');
      s.shuffles--;
      break;
    case 'extraBottle':
      if (s.extraBottles <= 0) throw new EconomyError('out-of-stock', 'no extra bottles');
      s.extraBottles--;
      break;
    case 'undo':
      if (s.undos <= 0) throw new EconomyError('out-of-stock', 'no undos');
      s.undos--;
      break;
  }
  return { state: s, result: { consumed: kind }, delta: diff(before, s) };
}

/**
 * First-clear reward. Paid only for a [proof] the server re-plays from the
 * level's start to a solved board (verify.ts), once per level. Writing the
 * progress document is NOT enough. The amount is computed here.
 */
export function claimLevelReward(
  prev: EconomyState,
  level: number,
  stars: number,
  proof: unknown,
  now: number,
): OpOutcome {
  if (!Number.isInteger(level) || level < 1 || level > LEVEL_COUNT) throw new EconomyError('invalid', 'level');
  if (!Number.isInteger(stars) || stars < 1 || stars > 3) throw new EconomyError('invalid', 'stars');
  const key = String(level);
  if (key in prev.rewardedLevels) throw new EconomyError('already-claimed');
  const check = verifySolution(level, proof);
  if (!check.ok) throw new EconomyError('invalid-solution', check.reason);
  const s = regen(prev, now);
  rateHit(s, 'levelReward', now);
  const reward = levelReward(level);
  s.coins = Math.min(LIMITS.coinCap, s.coins + reward);
  s.rewardedLevels[key] = stars;
  return { state: s, result: { level, reward, moves: check.moves }, delta: { coins: reward } };
}

export function claimDaily(prev: EconomyState, now: number, tzOffsetMinutes: number): OpOutcome {
  const tz = clampInt(tzOffsetMinutes, LIMITS.tzMinMinutes, LIMITS.tzMaxMinutes, 0);
  const today = dayKey(now, tz);
  if (prev.dailyDay === today) throw new EconomyError('already-claimed');
  if (prev.dailyAtMs !== null && now - prev.dailyAtMs < LIMITS.dailyMinGapMs) {
    throw new EconomyError('cooldown', 'daily claimed less than 20 h ago');
  }
  const s = regen(prev, now);
  rateHit(s, 'daily', now);
  const continues = s.dailyDay === dayKey(now - 24 * HOUR, tz);
  s.dailyStreak = continues ? (s.dailyStreak % 7) + 1 : 1;
  s.dailyDay = today;
  s.dailyAtMs = now;
  // Each daily visit also releases part of a migrated balance held in escrow.
  const released = Math.min(s.escrowCoins, LIMITS.escrowReleasePerDaily);
  s.escrowCoins -= released;
  const amount = cfg.dailyLoginReward + released;
  s.coins = Math.min(LIMITS.coinCap, s.coins + amount);
  return {
    state: s,
    result: { amount, base: cfg.dailyLoginReward, escrowReleased: released, streak: s.dailyStreak, day: today },
    delta: { coins: amount },
  };
}

export type Rng = (exclusiveMax: number) => number;

export function openGift(prev: EconomyState, now: number, rng: Rng): OpOutcome {
  if (prev.giftAtMs !== null && now - prev.giftAtMs < GIFT_COOLDOWN_MS) {
    throw new EconomyError('cooldown', 'gift not ready');
  }
  const total = cfg.giftPool.reduce((a, g) => a + g.weight, 0);
  let roll = rng(total);
  let gift = cfg.giftPool[cfg.giftPool.length - 1];
  for (const g of cfg.giftPool) {
    if (roll < g.weight) {
      gift = g;
      break;
    }
    roll -= g.weight;
  }
  const s = regen(prev, now);
  rateHit(s, 'gift', now);
  switch (gift.kind) {
    case 'coins':
      s.coins = Math.min(LIMITS.coinCap, s.coins + gift.amount);
      break;
    case 'lives':
      addLives(s, gift.amount);
      break;
    case 'extraBottles':
      s.extraBottles = Math.min(LIMITS.itemCap, s.extraBottles + gift.amount);
      break;
    case 'shuffles':
      s.shuffles = Math.min(LIMITS.itemCap, s.shuffles + gift.amount);
      break;
  }
  s.giftAtMs = now;
  s.giftId = gift.id;
  return {
    state: s,
    result: { giftId: gift.id, kind: gift.kind, amount: gift.amount },
    delta: diff(regen(prev, now), s),
  };
}

// ------------------------------------------------------------------ migration

export interface LegacyWallet {
  coins?: number;
  lives?: number;
  shuffles?: number;
  extraBottles?: number;
  undos?: number;
  dailyDay?: string;
  dailyStreak?: number;
  giftAtMs?: number;
}

/**
 * Creates the server wallet the first time an account is seen. A pre-server
 * local save may be imported ONCE, but never blindly: coins are capped by
 * what the player could plausibly have earned (starting coins + first-clear
 * rewards of the levels in the synced progress + a small grace for daily
 * rewards and gifts), items and lives by small caps. Levels already cleared
 * are marked as rewarded so they can't be paid again.
 */
export function migrate(
  legacy: LegacyWallet | null,
  cleared: ReadonlyMap<string, number>,
  now: number,
): { state: EconomyState; report: MigrationReport } {
  const s = newState(now);
  let coinsCap = cfg.startingCoins + LIMITS.migrationCoinGrace;
  for (const level of cleared.keys()) coinsCap += levelReward(Number(level));
  coinsCap = Math.min(coinsCap, LIMITS.coinCap);
  for (const [level, stars] of cleared) s.rewardedLevels[level] = stars;
  const rejected: Record<string, number> = {};
  if (legacy) {
    const claimedCoins = clampInt(legacy.coins, 0, LIMITS.coinCap, cfg.startingCoins);
    s.coins = Math.min(claimedCoins, coinsCap);
    s.escrowCoins = Math.min(claimedCoins - s.coins, LIMITS.migrationEscrowCap);
    if (claimedCoins - s.coins - s.escrowCoins > 0) rejected.coins = claimedCoins - s.coins - s.escrowCoins;
    const item = (key: 'shuffles' | 'extraBottles' | 'undos', fallback: number) => {
      const claimed = clampInt(legacy[key], 0, LIMITS.coinCap, fallback);
      s[key] = Math.min(claimed, LIMITS.migrationItemCap);
      if (claimed > s[key]) rejected[key] = claimed - s[key];
    };
    item('shuffles', cfg.startingShuffles);
    item('extraBottles', cfg.startingExtraBottles);
    item('undos', cfg.startingUndos);
    const claimedLives = clampInt(legacy.lives, 0, LIMITS.coinCap, cfg.maxLives);
    s.lives = Math.min(claimedLives, cfg.maxLives); // lives refill on their own
    s.nextLifeAtMs = s.lives < cfg.maxLives ? now + LIFE_REGEN_MS : null;
    if (typeof legacy.dailyDay === 'string' && /^\d{4}-\d{2}-\d{2}$/.test(legacy.dailyDay)) {
      // Blocks a second claim on the same calendar day only.
      s.dailyDay = legacy.dailyDay;
      s.dailyStreak = clampInt(legacy.dailyStreak, 0, 7, 0);
    }
    if (typeof legacy.giftAtMs === 'number' && Number.isFinite(legacy.giftAtMs)) {
      // A recently opened gift keeps its cooldown (never longer than one).
      const at = Math.min(now, Math.max(now - GIFT_COOLDOWN_MS, Math.floor(legacy.giftAtMs)));
      s.giftAtMs = at > now - GIFT_COOLDOWN_MS ? at : null;
    }
  }
  const report: MigrationReport = {
    fromLocalSave: legacy !== null,
    claimed: legacy
      ? Object.fromEntries(
          Object.entries(legacy).filter((e): e is [string, number] => typeof e[1] === 'number'),
        )
      : null,
    granted: { coins: s.coins, lives: s.lives, shuffles: s.shuffles, extraBottles: s.extraBottles, undos: s.undos },
    escrowed: s.escrowCoins,
    rejected,
    coinsCap,
    atMs: now,
  };
  s.migration = report;
  return { state: s, report };
}

// ------------------------------------------------------------------ views

export interface WalletView {
  coins: number;
  lives: number;
  nextLifeAtMs: number | null;
  shuffles: number;
  extraBottles: number;
  undos: number;
  dailyDay: string | null;
  dailyStreak: number;
  dailyAtMs: number | null;
  giftAtMs: number | null;
  giftId: string | null;
  rewardedLevels: number[];
  escrowCoins: number;
  rev: number;
  serverNowMs: number;
}

/** What the client sees: balances with regeneration applied at [now]. */
export function view(stored: EconomyState, now: number): WalletView {
  const s = regen(stored, now);
  return {
    coins: s.coins,
    lives: s.lives,
    nextLifeAtMs: s.nextLifeAtMs,
    shuffles: s.shuffles,
    extraBottles: s.extraBottles,
    undos: s.undos,
    dailyDay: s.dailyDay,
    dailyStreak: s.dailyStreak,
    dailyAtMs: s.dailyAtMs,
    giftAtMs: s.giftAtMs,
    giftId: s.giftId,
    rewardedLevels: Object.keys(s.rewardedLevels).map(Number).sort((a, b) => a - b),
    escrowCoins: s.escrowCoins,
    rev: s.rev,
    serverNowMs: now,
  };
}

/** Reads a stored document defensively (missing fields → safe defaults). */
export function parseState(raw: Record<string, unknown> | undefined, now: number): EconomyState {
  const d = raw ?? {};
  const base = newState(now);
  const int = (k: keyof EconomyState, lo = 0, hi: number = LIMITS.coinCap) => clampInt(d[k], lo, hi, base[k] as number);
  const optInt = (k: string) => (typeof d[k] === 'number' && Number.isFinite(d[k]) ? Math.floor(d[k] as number) : null);
  const optStr = (k: string) => (typeof d[k] === 'string' ? (d[k] as string) : null);
  const rewarded: Record<string, number> = {};
  if (d.rewardedLevels && typeof d.rewardedLevels === 'object') {
    for (const [k, v] of Object.entries(d.rewardedLevels as Record<string, unknown>)) {
      if (/^\d+$/.test(k)) rewarded[k] = clampInt(v, 1, 3, 1);
    }
  }
  const adRewardCounts: Record<string, number> = {};
  if (d.adRewardCounts && typeof d.adRewardCounts === 'object') {
    for (const [k, v] of Object.entries(d.adRewardCounts as Record<string, unknown>)) {
      if ((AD_REWARD_TYPES as readonly string[]).includes(k)) adRewardCounts[k] = clampInt(v, 0, 5, 0);
    }
  }
  const adRewardLastAtMs: Record<string, number> = {};
  if (d.adRewardLastAtMs && typeof d.adRewardLastAtMs === 'object') {
    for (const [k, v] of Object.entries(d.adRewardLastAtMs as Record<string, unknown>)) {
      if ((AD_REWARD_TYPES as readonly string[]).includes(k) && typeof v === 'number' && Number.isFinite(v)) {
        adRewardLastAtMs[k] = Math.floor(v);
      }
    }
  }
  return {
    schema: 1,
    coins: int('coins'),
    lives: int('lives', 0, LIMITS.itemCap),
    nextLifeAtMs: optInt('nextLifeAtMs'),
    shuffles: int('shuffles', 0, LIMITS.itemCap),
    extraBottles: int('extraBottles', 0, LIMITS.itemCap),
    undos: int('undos', 0, LIMITS.itemCap),
    dailyDay: optStr('dailyDay'),
    dailyStreak: int('dailyStreak', 0, 7),
    dailyAtMs: optInt('dailyAtMs'),
    giftAtMs: optInt('giftAtMs'),
    giftId: optStr('giftId'),
    rewardedLevels: rewarded,
    rate: parseRate(d.rate),
    escrowCoins: int('escrowCoins', 0, LIMITS.migrationEscrowCap),
    rev: int('rev', 0, Number.MAX_SAFE_INTEGER),
    createdAtMs: optInt('createdAtMs') ?? now,
    migration: (d.migration as MigrationReport | undefined) ?? null,
    adRewardDay: /^\d{4}-\d{2}-\d{2}$/.test(optStr('adRewardDay') ?? '') ? optStr('adRewardDay') : null,
    adRewardCounts,
    adRewardLastAtMs,
  };
}

function parseRate(v: unknown): Record<string, [number, number]> {
  const out: Record<string, [number, number]> = {};
  if (!v || typeof v !== 'object') return out;
  for (const [k, w] of Object.entries(v as Record<string, unknown>)) {
    if (Array.isArray(w) && w.length === 2 && w.every((x) => typeof x === 'number' && Number.isFinite(x))) {
      out[k] = [w[0] as number, w[1] as number];
    }
  }
  return out;
}

function diff(
  before: Record<'coins' | 'lives' | 'shuffles' | 'extraBottles' | 'undos', number>,
  after: EconomyState,
): OpOutcome['delta'] {
  const out: OpOutcome['delta'] = {};
  for (const k of ['coins', 'lives', 'shuffles', 'extraBottles', 'undos'] as const) {
    if (after[k] !== before[k]) out[k] = after[k] - before[k];
  }
  return out;
}
