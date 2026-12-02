import type { Timer } from 'claude-code'

import type { Member } from '../types'
import { deathKey, ghostFrame, isAnimated, lookOf } from './ghosts'

// Death timing and the animation clock. Other modules reach this state only
// through the functions below, never through its variables. Nothing here takes
// `$`: the loader follows `$` only into functions declared in the hooks module
// itself, so the frame timer is started, and each frame blitted, in register.tsx.

export const FRAME_MS = 150

// Module state, rebuilt on every reload (when the engine also drops this
// module's timers): the ghost grid's width as the terminal pane last measured
// it, the terminal's width, and the animation.
let ghostColumns: number | null = null
let terminalColumns: number | null = null
let tick = 0
let frames: Timer | null = null
// The tick each member of the newest run was first seen failed or silent (by
// `deathKey`), so its death sequence plays once from there. Deaths already on
// screen when the module loads, or met while the ghosts are stilled, hidden or
// not drawn (the pane closed), are noted as long settled and never replay.
const endedAt = new Map<string, number>()
let isDeathSeeded = false
// Whether a frame is between its start and its blit, so a slow blit never
// lets the timer pile up frames (which would also speed deaths along).
let isFrameBusy = false

/**
 * The one rule for deaths. `isHeld` is whether the viewer has stilled or
 * hidden the ghosts (`isStill || isPlain`); every caller passes exactly that,
 * so the outcome never depends on which call sees a death first. A death
 * first seen while held, or while the ghosts are not drawn (pane closed),
 * settles at once and never replays. Turning `still` or `plain` on settles any
 * death sequence still playing, so nothing resumes mid-flash afterwards.
 */
export function noteEnded(members: readonly Member[], isHeld: boolean): void {
  const isQuiet = isHeld || ghostColumns === null
  const keys = new Set<string>()
  for (const member of members) {
    const look = lookOf(member)
    if (look !== 'failed' && look !== 'non-reporting') continue
    const key = deathKey(member)
    keys.add(key)
    if (!endedAt.has(key)) endedAt.set(key, isDeathSeeded && !isQuiet ? tick : Number.NEGATIVE_INFINITY)
  }
  for (const key of endedAt.keys()) {
    if (!keys.has(key)) endedAt.delete(key)
    else if (isHeld) endedAt.set(key, Number.NEGATIVE_INFINITY)
  }
  isDeathSeeded = true
}

/** Whether `members` still need frames at the current tick: one live, or a death sequence still playing. */
export function isMoving(members: readonly Member[]): boolean {
  return isAnimated(members, tick, endedAt)
}

export function stopFrames(): void {
  frames?.cancel()
  frames = null
}

/** Whether the frame timer is running. */
export function hasFrames(): boolean {
  return frames !== null
}

/** Keeps the frame timer just started, so `stopFrames` can cancel it. */
export function keepFrames(timer: Timer): void {
  frames = timer
}

/** Whether the pane has drawn its ghosts (and not been closed or resized since). */
export function isDrawn(): boolean {
  return ghostColumns !== null
}

/** The terminal's width as the pane last measured it, or null before it has. */
export function lastTerminalColumns(): number | null {
  return terminalColumns
}

/** Records the terminal's width when the viewport reports one; keeps the last otherwise. */
export function noteTerminalColumns(columns: number | undefined): void {
  terminalColumns = columns ?? terminalColumns
}

/**
 * Records the ghost grid's width (null when the pane draws no ghosts), notes
 * deaths under the one rule, and, when it draws ghosts, answers the frame at
 * the current tick.
 */
export function ghostsFor(
  members: readonly Member[],
  columns: number | null,
  prefs: { isStill: boolean; isPlain: boolean },
): ReturnType<typeof ghostFrame> | null {
  ghostColumns = columns
  noteEnded(members, prefs.isStill || prefs.isPlain)
  if (columns === null) return null
  return ghostFrame(members, columns, tick, { endedAt, isStill: prefs.isStill })
}

/**
 * Advances the clock one tick and answers the next frame for the timer to
 * blit; null, without a tick, when the pane stopped drawing ghosts during the
 * caller's awaits (closed, resized or hidden), so there is nothing to blit.
 */
export function nextFrame(
  members: readonly Member[],
  prefs: { isStill: boolean; isPlain: boolean },
): ReturnType<typeof ghostFrame> | null {
  const columns = ghostColumns
  if (columns === null) return null
  tick += 1
  noteEnded(members, prefs.isStill || prefs.isPlain)
  return ghostFrame(members, columns, tick, { endedAt, isStill: prefs.isStill })
}

/** Starts a frame unless one is still in flight; answers whether this one may run. */
export function beginFrame(): boolean {
  if (isFrameBusy) return false
  isFrameBusy = true
  return true
}

/** Ends the frame `beginFrame` let run. */
export function endFrame(): void {
  isFrameBusy = false
}

/** The pane refused a frame (closed, or resized since the last draw): stop until it draws again. */
export function noteFrameDenied(): void {
  ghostColumns = null
  stopFrames()
}
