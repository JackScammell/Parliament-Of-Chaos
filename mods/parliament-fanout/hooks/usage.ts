import type { Timer } from 'claude-code'

// The burn-up sync's own state: the once-a-minute timer, the queue that runs
// one sync at a time, and this session's key. The sync itself reads `$`, which
// the loader follows only into functions declared in the hooks module, so it
// stays in register.tsx.

/** The usage figures are free to read; once a minute keeps the chart's "now" moving between readings. */
export const USAGE_MS = 60 * 1000
/** A sync not settled by then is given up on, so a hung store or usage read cannot hold up the syncs after it. */
export const SYNC_TIMEOUT_MS = 10 * 1000

type Job = { sync: (job: number) => Promise<void>; timeout: () => Promise<void> }

// Module state, rebuilt on every reload (when the engine also drops this module's timers).
let usageTimer: Timer | null = null
let isSyncing = false
let pending: Job | null = null
let session: string | undefined
// The number of the last job started, and of the one still entitled to write
// (null once it has settled or lost its race): see `isCurrentSync`.
let jobs = 0
let current: number | null = null

/**
 * Queues `sync`: at most one runs and one waits, and a request made while one
 * waits replaces it (the later reads the fresher figures). One at a time, so
 * two syncs never write over each other; raced against `timeout`, so a sync
 * that hangs frees the queue; and never awaited, so a slow store or usage read
 * cannot hold up the spawn, the turn or the poll that asked for it.
 */
export function queueSync(sync: (job: number) => Promise<void>, timeout: () => Promise<void>): void {
  pending = { sync, timeout }
  if (!isSyncing) void drain()
}

async function drain(): Promise<void> {
  isSyncing = true
  try {
    while (pending !== null) {
      const job = pending
      pending = null
      const id = ++jobs
      current = id
      // Each side settles quietly: the loser of the race must not reject unheard.
      await Promise.race([job.sync(id).catch(() => {}), job.timeout().catch(() => {})])
      // Whichever side won, this job is over: a sync still running past its
      // timeout is stale from here on and must not write (it would put an old
      // reading over what the syncs after it wrote).
      if (current === id) current = null
    }
  } catch {
    // A job that threw before its promise existed; the next request restarts the queue.
  } finally {
    isSyncing = false
  }
}

/**
 * Whether job `id` may still write: it is the one running and has not timed
 * out. A sync checks this right before each write, and gives up when it is not.
 */
export function isCurrentSync(id: number): boolean {
  return current === id
}

/** Cancels the previous once-a-minute timer, if any (a reload or a second session start). */
export function cancelUsageTimer(): void {
  usageTimer?.cancel()
}

/** Keeps the once-a-minute timer just started, so the next start can cancel it. */
export function keepUsageTimer(timer: Timer): void {
  usageTimer = timer
}

/**
 * This session's key for the burn-up's marks (`String(startedAt)` of the
 * session's usage), or undefined until the first sync of this session (or of
 * this module, after a reload) has read it.
 */
export function sessionKey(): string | undefined {
  return session
}

/**
 * Keeps the session's key from its usage's `startedAt`, only when that is a
 * finite number: anything else leaves the key unread, so the next sync (on any
 * path) reads it again rather than tagging marks with "undefined".
 */
export function keepSessionStart(startedAt: unknown): void {
  if (typeof startedAt === 'number' && Number.isFinite(startedAt)) session = String(startedAt)
}

/** Keeps the session's key; undefined forgets it, so the next sync reads it afresh. */
export function keepSessionKey(key: string | undefined): void {
  session = key
}
