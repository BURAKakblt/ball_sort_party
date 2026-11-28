// Pure, deterministic economy rules (no I/O). The callable handlers in
// index.ts load state inside a Firestore transaction, call these functions
// with the SERVER time and write the result back.
//
// Nothing here trusts amounts from the client: prices, rewards and limits
// come from economy.json (shared with the app) and the limits below.
import config from './economy.json';

export const cfg = config;

export const ITEMS = ['oneLife', 'lifeRefill', 'extraBottle', 'shuffle', 'undoPack', 'rescue'] as const;
export type Item = (typeof ITEMS)[number];

export const CONSUMABLES = ['shuffle', 'extraBottle', 'undo', 'life'] as const;
export type Consumable = (typeof CONSUMABLES)[number];

const MINUTE = 60_000;
const HOUR = 60 * MINUTE;
export const LIFE_REGEN_MS = cfg.lifeRegenMinutes * MINUTE;
export const GIFT_COOLDOWN_MS = cfg.giftCooldownHours * HOUR;

/** Server-only limits (not shared with the client). */
export const LIMITS = {
  /** Inventory ceiling per item; protects against overflow / farming. */
  itemCap: 99,
  coinCap: 1_000_000,
  /** At most this many first-clear rewards per rolling hour. */
  levelRewardsPerHour: 30,
  /** Two daily claims are always at least this far apart. */
  dailyMinGapMs: 20 * HOUR,
  /** Accepted UTC offsets for the player's calendar day (UTC-12 … UTC+14). */
  tzMinMinutes: -720,
  tzMaxMinutes: 840,
  /** One-time import of a pre-server local save. */
  migrationCoinGrace: 500,
  migrationItemCap: 10,
  /** Offline ops accepted per sync call. */
  maxOpsPerSync: 50,
} as const;

export interface MigrationReport {
  fromLocalSave: boolean;
  claimed: Record<string, number> | null;
  granted: Record<string, number>;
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
  rewardWindowStartMs: number;
  rewardWindowCount: number;
  /** Incremented on every change; lets clients drop stale snapshots. */
  rev: number;
  createdAtMs: number;
  migration: MigrationReport | null;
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
      | 'not-cleared'
      | 'rate-limited'
      | 'invalid',
    message?: string,
  ) {
    super(message ?? reason);
  }

  get retryable(): boolean {
    return this.reason === 'not-cleared' || this.reason === 'rate-limited';
  }
}

export interface OpOutcome {
  state: EconomyState;
  result: Record<string, unknown>;
  /** Signed balance changes, for the ledger. */
  delta: Partial<Record<'coins' | 'lives' | 'shuffles' | 'extraBottles' | 'undos', number>>;
}

// ------------------------------------------------------------------ helpers

const clone = (s: EconomyState): EconomyState => ({ ...s, rewardedLevels: { ...s.rewardedLevels } });

export function levelReward(level: number): number {
  const n = cfg.levelCount;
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
    rewardWindowStartMs: now,
    rewardWindowCount: 0,
    rev: 0,
    createdAtMs: now,
    migration: null,
  };
}

export function purchase(prev: EconomyState, item: Item, now: number): OpOutcome {
  const s = regen(prev, now);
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
 * First-clear reward. [clearedLevels] are the level ids in the player's
 * synced progress document; the reward amount is computed here, never taken
 * from the request.
 */
export function claimLevelReward(
  prev: EconomyState,
  level: number,
  stars: number,
  clearedLevels: ReadonlySet<string>,
  now: number,
): OpOutcome {
  if (!Number.isInteger(level) || level < 1 || level > cfg.levelCount) throw new EconomyError('invalid', 'level');
  if (!Number.isInteger(stars) || stars < 1 || stars > 3) throw new EconomyError('invalid', 'stars');
  const key = String(level);
  if (key in prev.rewardedLevels) throw new EconomyError('already-claimed');
  // The cleared level must already be in the synced progress (the app
  // uploads progress first); otherwise try again after the next sync.
  if (!clearedLevels.has(key)) throw new EconomyError('not-cleared');
  const s = regen(prev, now);
  if (now - s.rewardWindowStartMs >= HOUR || now < s.rewardWindowStartMs) {
    s.rewardWindowStartMs = now;
    s.rewardWindowCount = 0;
  }
  if (s.rewardWindowCount >= LIMITS.levelRewardsPerHour) throw new EconomyError('rate-limited');
  const reward = levelReward(level);
  s.coins = Math.min(LIMITS.coinCap, s.coins + reward);
  s.rewardedLevels[key] = stars;
  s.rewardWindowCount++;
  return { state: s, result: { level, reward }, delta: { coins: reward } };
}

export function claimDaily(prev: EconomyState, now: number, tzOffsetMinutes: number): OpOutcome {
  const tz = clampInt(tzOffsetMinutes, LIMITS.tzMinMinutes, LIMITS.tzMaxMinutes, 0);
  const today = dayKey(now, tz);
  if (prev.dailyDay === today) throw new EconomyError('already-claimed');
  if (prev.dailyAtMs !== null && now - prev.dailyAtMs < LIMITS.dailyMinGapMs) {
    throw new EconomyError('cooldown', 'daily claimed less than 20 h ago');
  }
  const s = regen(prev, now);
  const continues = s.dailyDay === dayKey(now - 24 * HOUR, tz);
  s.dailyStreak = continues ? (s.dailyStreak % 7) + 1 : 1;
  s.dailyDay = today;
  s.dailyAtMs = now;
  s.coins = Math.min(LIMITS.coinCap, s.coins + cfg.dailyLoginReward);
  return {
    state: s,
    result: { amount: cfg.dailyLoginReward, streak: s.dailyStreak, day: today },
    delta: { coins: cfg.dailyLoginReward },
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
  if (legacy) {
    const cap = LIMITS.migrationItemCap;
    s.coins = clampInt(legacy.coins, 0, coinsCap, cfg.startingCoins);
    s.lives = clampInt(legacy.lives, 0, cfg.maxLives, cfg.maxLives);
    s.nextLifeAtMs = s.lives < cfg.maxLives ? now + LIFE_REGEN_MS : null;
    s.shuffles = clampInt(legacy.shuffles, 0, cap, cfg.startingShuffles);
    s.extraBottles = clampInt(legacy.extraBottles, 0, cap, cfg.startingExtraBottles);
    s.undos = clampInt(legacy.undos, 0, cap, cfg.startingUndos);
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
    rewardWindowStartMs: optInt('rewardWindowStartMs') ?? now,
    rewardWindowCount: int('rewardWindowCount', 0, 1_000),
    rev: int('rev', 0, Number.MAX_SAFE_INTEGER),
    createdAtMs: optInt('createdAtMs') ?? now,
    migration: (d.migration as MigrationReport | undefined) ?? null,
  };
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
