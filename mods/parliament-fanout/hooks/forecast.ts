// The forecast for the five-hour window: the reading at any time, the burn
// rate and the projection to the reset, and the English words every surface
// shows. Pure: every function takes `now`.

import type { UsageLog, UsageSample } from '../types'
import { MINUTE_MS, WINDOW_MS, current, marksForDisplay } from './usagelog'

const HOUR_MS = 60 * MINUTE_MS

/** The burn rate is read over this much of the recent record. */
const LOOKBACK_MS = HOUR_MS

/** A rate needs real readings at least this far apart, unless one sits at or before the lookback start. */
export const MIN_RATE_SPAN_MS = 5 * MINUTE_MS

/** The words shown before the first reading. */
export const NO_READING = 'No 5-hour usage reading yet. It appears after the first API response, and only on a subscription.'

/** The reading at `t`: flat after each sample, a straight climb from 0 at the window's start to the first. */
export function valueAt(log: UsageLog, t: number): number {
  const start = log.resetsAt - WINDOW_MS
  let value: number | null = null
  for (const s of log.samples) {
    if (s.t > t) break
    value = s.pct
  }
  if (value !== null) return value
  const first = log.samples[0]
  if (first === undefined || first.t <= start || t <= start) return 0

  return (first.pct * (t - start)) / (first.t - start)
}

/** The window's state and its burn. Times are ms since the Unix epoch (the `Date.now()` clock). */
export type Burn = {
  /** The latest reading: percent of the window used, 0-100. */
  pct: number
  /** When the window began: `resetsAt` less five hours. */
  windowStart: number
  /** When the window resets. */
  resetsAt: number
  /**
   * Percentage points of the window used per hour, from real readings only:
   * over the last hour from the reading in force at its start or, with no
   * reading that old, between the first reading and now when the first and
   * latest readings are at least `MIN_RATE_SPAN_MS` apart. Never from the
   * inferred climb from 0 at the window's start. Null when the readings cannot
   * show a rate: unknown, which is not 0.
   */
  perHour: number | null
  /** Where the rate puts the window at its reset, capped at 100; null when the rate is unknown. */
  atReset: number | null
  /** When the rate reaches 100% if before the reset (now, when already full); null otherwise, with an unknown rate, or once expired. */
  fullAt: number | null
  /** Whether the reset has passed, so the reading is the old window's. */
  isExpired: boolean
  /** Whether the window is used up (100%). */
  isFull: boolean
}

/** The burn rate in percentage points per ms, from real readings only, or null; the rules are on `Burn.perHour`. */
function rateOf(log: UsageLog, pct: number, now: number, windowStart: number): number | null {
  const since = Math.max(windowStart, now - LOOKBACK_MS)
  const real = log.samples.filter(s => s.t <= now)
  let base: UsageSample | undefined
  for (const s of real) {
    if (s.t > since) break
    base = s
  }
  if (base !== undefined) {
    const span = now - since
    return span < MINUTE_MS ? null : Math.max(0, (pct - base.pct) / span)
  }
  const first = real[0]
  const last = real[real.length - 1]
  if (first === undefined || last === undefined || last.t - first.t < MIN_RATE_SPAN_MS) return null

  return Math.max(0, (pct - first.pct) / (now - first.t))
}

/**
 * The window's burn at `now` (ms since the Unix epoch), or null before the
 * first reading. The rate rules are on `Burn.perHour`; with an unknown rate
 * there is no projection (`atReset` and `fullAt` are null).
 */
export function burn(log: UsageLog, now: number): Burn | null {
  const pct = current(log)
  if (pct === null) return null
  const windowStart = log.resetsAt - WINDOW_MS
  const isExpired = now >= log.resetsAt
  const isFull = pct >= 100
  const perMs = rateOf(log, pct, now, windowStart)
  const left = Math.max(0, log.resetsAt - now)
  let fullAt: number | null = null
  if (isFull) fullAt = now
  else if (perMs !== null && perMs > 0 && (100 - pct) / perMs <= left) fullAt = now + (100 - pct) / perMs

  return {
    pct,
    windowStart,
    resetsAt: log.resetsAt,
    perHour: perMs === null ? null : perMs * HOUR_MS,
    atReset: perMs === null ? null : Math.min(100, pct + perMs * left),
    fullAt: isExpired ? null : fullAt,
    isExpired,
    isFull,
  }
}

/** `2h 05m`, `12m`, `<1m`. */
export function duration(ms: number): string {
  const minutes = Math.round(Math.max(0, ms) / MINUTE_MS)
  if (minutes < 1) return '<1m'
  const h = Math.floor(minutes / 60)
  const m = minutes % 60

  return h === 0 ? `${m}m` : `${h}h ${String(m).padStart(2, '0')}m`
}

function points(n: number): string {
  return `${Math.round(n * 10) / 10}`
}

/**
 * The summary as words: every surface shows these, and they are the whole of
 * it on desktop and in plain mode. With `session`, runs of other sessions are
 * labelled "(other session)".
 */
export function summaryLines(log: UsageLog | null, now: number, runs = 3, session?: string): string[] {
  if (log === null) return [NO_READING]
  const b = burn(log, now)
  if (b === null) return [NO_READING]
  if (b.isExpired) return [`The 5-hour window reset ${duration(now - b.resetsAt)} ago at ${points(b.pct)}% used; waiting for the next reading.`]

  const left = b.resetsAt - now
  const lines: string[] = []
  if (b.isFull) {
    lines.push(`5-hour window: full (100% used) until it resets in ${duration(left)}.`)
  } else {
    lines.push(`5-hour window: ${points(b.pct)}% used, resets in ${duration(left)}.`)
    if (b.perHour === null) {
      lines.push(`Burn rate not known yet: it needs two readings at least ${duration(MIN_RATE_SPAN_MS)} apart, so there is no projection.`)
    } else if (b.perHour === 0) {
      lines.push(`No burn over the last ${duration(Math.min(LOOKBACK_MS, now - b.windowStart))}: holding at ${points(b.pct)}% to the reset.`)
    } else if (b.fullAt !== null) {
      lines.push(`Burning ${points(b.perHour)} points/h (percentage points of the window per hour): 100% in ${duration(b.fullAt - now)}, ${duration(b.resetsAt - b.fullAt)} before the reset.`)
    } else {
      lines.push(`Burning ${points(b.perHour)} points/h (percentage points of the window per hour): about ${Math.round(b.atReset ?? b.pct)}% at the reset in ${duration(left)}.`)
    }
  }

  const latest = current(log)
  for (const m of marksForDisplay(log, now, session).slice(-runs)) {
    const name = `Run ${m.runId} · ${m.label}${m.isForeign ? ' (other session)' : ''}`
    if (m.endedAt === null) {
      const from = m.startPct === null ? '' : ` from ${points(m.startPct)}%`
      const so = m.startPct !== null && latest !== null ? `, +${points(Math.max(0, latest - m.startPct))} so far` : ''
      lines.push(`${name}: running ${duration(now - m.startedAt)}${from}${so}.`)
    } else if (m.isStale) {
      lines.push(`${name}: no word from it for ${duration(now - m.endedAt)}, so shown as ended after ${duration(m.endedAt - m.startedAt)}.`)
    } else if (m.startPct !== null && m.endPct !== null) {
      const verdict = m.verdict === null ? '' : `, ${m.verdict}`
      lines.push(`${name}: ${points(m.startPct)}% → ${points(m.endPct)}% (+${points(Math.max(0, m.endPct - m.startPct))} points) over ${duration(m.endedAt - m.startedAt)}${verdict}.`)
    } else {
      lines.push(`${name}: ${duration(m.endedAt - m.startedAt)}, no usage reading at its start or end.`)
    }
  }

  return lines
}
