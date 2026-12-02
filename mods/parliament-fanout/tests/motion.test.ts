import { describe, expect, test } from 'claude-code/testing'
import type { Timer } from 'claude-code'

import type { AttemptStatus, Member } from '../types'
import { SETTLE_TICKS } from '../hooks/ghosts'
import {
  beginFrame,
  endFrame,
  ghostsFor,
  hasFrames,
  isDrawn,
  isMoving,
  keepFrames,
  lastTerminalColumns,
  nextFrame,
  noteEnded,
  noteFrameDenied,
  noteTerminalColumns,
} from '../hooks/motion'

// motion.ts keeps module state for the whole file. Every test uses its own
// agent ids, sets the grid width itself before relying on it, and leaves no
// frame in flight, so no test depends on another or on their order.

const MOVING = { isStill: false, isPlain: false }
const STILL = { isStill: true, isPlain: false }
const PLAIN = { isStill: false, isPlain: true }

function dead(id: string, status: AttemptStatus = 'failed'): Member {
  return {
    type: `grumpy-${id}`,
    isFloor: false,
    attempts: [{ agentId: `motion-${id}`, kind: 'first', status, verdict: null, durationMs: 1000 }],
    isDoubleDispatched: false,
  }
}

/** Ticks the clock `n` times for `members`, as the frame timer does. */
function tickFor(members: readonly Member[], n: number, prefs = MOVING): void {
  for (let i = 0; i < n; i++) nextFrame(members, prefs)
}

// The seed is observable only on the first `noteEnded` after the module loads,
// so it is taken here, at file load, before any test runs, not inside a test
// whose position in the file would matter.
const seededMembers = [dead('seed-on-screen')]
const seededFrame = ghostsFor(seededMembers, 80, MOVING)
const seededIsMoving = isMoving(seededMembers)

describe('noteEnded: the seed', () => {
  test('deaths already on screen at the first call after load are settled and never play', () => {
    expect(seededFrame).not.toBeNull()
    expect(seededIsMoving).toBe(false)
  })

  test('after the seed, a death first seen while drawn and not held plays its sequence', () => {
    const m = [dead('fresh')]
    ghostsFor(m, 80, MOVING)
    expect(isMoving(m)).toBe(true)
  })
})

describe('noteEnded: a death first seen while quiet never replays', () => {
  test('first seen while still', () => {
    const m = [dead('first-still')]
    ghostsFor(m, 80, STILL)
    expect(isMoving(m)).toBe(false)
    ghostsFor(m, 80, MOVING)
    expect(isMoving(m)).toBe(false)
    tickFor(m, 1)
    expect(isMoving(m)).toBe(false)
  })

  test('first seen while plain', () => {
    const m = [dead('first-plain', 'non-reporting')]
    ghostsFor(m, 80, PLAIN)
    expect(isMoving(m)).toBe(false)
    ghostsFor(m, 80, MOVING)
    expect(isMoving(m)).toBe(false)
  })

  test('first seen while the pane draws no ghosts (null width)', () => {
    const m = [dead('first-undrawn')]
    expect(ghostsFor(m, null, MOVING)).toBeNull()
    expect(isDrawn()).toBe(false)
    expect(isMoving(m)).toBe(false)
    ghostsFor(m, 80, MOVING)
    expect(isDrawn()).toBe(true)
    expect(isMoving(m)).toBe(false)
  })

  test('first seen by a direct noteEnded after the pane was closed', () => {
    ghostsFor([], 80, MOVING)
    noteFrameDenied()
    const m = [dead('first-closed')]
    noteEnded(m, false)
    ghostsFor(m, 80, MOVING)
    expect(isMoving(m)).toBe(false)
  })

  test('first seen by a direct noteEnded with held true, while drawn', () => {
    ghostsFor([], 80, MOVING)
    const m = [dead('first-held')]
    noteEnded(m, true)
    expect(isMoving(m)).toBe(false)
    noteEnded(m, false)
    expect(isMoving(m)).toBe(false)
  })
})

describe('noteEnded: held settles every recorded death', () => {
  test('turning still on mid-death ends it, and turning it off does not resume it', () => {
    const m = [dead('mid-still')]
    ghostsFor(m, 80, MOVING)
    tickFor(m, 2)
    expect(isMoving(m)).toBe(true)
    ghostsFor(m, 80, STILL)
    expect(isMoving(m)).toBe(false)
    ghostsFor(m, 80, MOVING)
    tickFor(m, 1)
    expect(isMoving(m)).toBe(false)
  })

  test('turning plain on mid-death, through nextFrame, ends it for good', () => {
    const m = [dead('mid-plain', 'non-reporting')]
    ghostsFor(m, 80, MOVING)
    expect(isMoving(m)).toBe(true)
    nextFrame(m, PLAIN)
    expect(isMoving(m)).toBe(false)
    tickFor(m, 1)
    expect(isMoving(m)).toBe(false)
  })

  test('held settles every death in the list, not only new ones', () => {
    const a = dead('many-a')
    const b = dead('many-b', 'non-reporting')
    ghostsFor([a, b], 80, MOVING)
    expect(isMoving([a])).toBe(true)
    expect(isMoving([b])).toBe(true)
    noteEnded([a, b], true)
    expect(isMoving([a])).toBe(false)
    expect(isMoving([b])).toBe(false)
  })
})

describe('noteEnded: a death already playing is left alone when the pane closes or resizes', () => {
  test('closing (frame denied) does not settle it', () => {
    const m = [dead('close-mid')]
    ghostsFor(m, 80, MOVING)
    noteFrameDenied()
    noteEnded(m, false)
    expect(isMoving(m)).toBe(true)
    ghostsFor(m, 80, MOVING)
    expect(isMoving(m)).toBe(true)
  })

  test('a resize (null width, then a new one) does not settle it', () => {
    const m = [dead('resize-mid')]
    ghostsFor(m, 80, MOVING)
    tickFor(m, 1)
    expect(ghostsFor(m, null, MOVING)).toBeNull()
    expect(isMoving(m)).toBe(true)
    ghostsFor(m, 60, MOVING)
    expect(isMoving(m)).toBe(true)
  })
})

describe('nextFrame', () => {
  test('a death plays for its settle ticks and then stops', () => {
    const failed = [dead('settle-failed')]
    ghostsFor(failed, 80, MOVING)
    tickFor(failed, SETTLE_TICKS.failed - 1)
    expect(isMoving(failed)).toBe(true)
    tickFor(failed, 1)
    expect(isMoving(failed)).toBe(false)

    const silent = [dead('settle-silent', 'non-reporting')]
    ghostsFor(silent, 80, MOVING)
    tickFor(silent, SETTLE_TICKS['non-reporting'] - 1)
    expect(isMoving(silent)).toBe(true)
    tickFor(silent, 1)
    expect(isMoving(silent)).toBe(false)
  })

  test('answers a frame at the grid width the pane last drew', () => {
    const m = [dead('frame-width')]
    ghostsFor(m, 80, MOVING)
    expect(nextFrame(m, MOVING)).not.toBeNull()
  })

  test('answers null, without advancing the clock, when the grid width is unknown', () => {
    const m = [dead('no-width')]
    ghostsFor(m, 80, MOVING)
    noteFrameDenied()
    for (let i = 0; i < SETTLE_TICKS.failed * 2; i++) expect(nextFrame(m, MOVING)).toBeNull()
    // Had the clock moved, the death would have settled by now.
    ghostsFor(m, 80, MOVING)
    expect(isMoving(m)).toBe(true)
  })

  test('null width through ghostsFor also stops nextFrame', () => {
    const m = [dead('null-via-ghosts')]
    ghostsFor(m, null, MOVING)
    expect(nextFrame(m, MOVING)).toBeNull()
  })
})

describe('the frame guard', () => {
  test('beginFrame refuses while a frame is in flight, until endFrame', () => {
    expect(beginFrame()).toBe(true)
    try {
      expect(beginFrame()).toBe(false)
      expect(beginFrame()).toBe(false)
    } finally {
      endFrame()
    }
    expect(beginFrame()).toBe(true)
    endFrame()
  })

  test('endFrame with no frame in flight leaves the guard open', () => {
    endFrame()
    expect(beginFrame()).toBe(true)
    endFrame()
  })

  test('a denied frame stops the frame timer and forgets the grid width', () => {
    let cancelled = 0
    const timer = { cancel: () => { cancelled += 1 } } as unknown as Timer
    ghostsFor([], 80, MOVING)
    keepFrames(timer)
    expect(hasFrames()).toBe(true)
    noteFrameDenied()
    expect(cancelled).toBe(1)
    expect(hasFrames()).toBe(false)
    expect(isDrawn()).toBe(false)
  })
})

describe('noteTerminalColumns', () => {
  test('records a reported width and keeps the last when none is reported', () => {
    noteTerminalColumns(132)
    expect(lastTerminalColumns()).toBe(132)
    noteTerminalColumns(undefined)
    expect(lastTerminalColumns()).toBe(132)
    noteTerminalColumns(90)
    expect(lastTerminalColumns()).toBe(90)
  })
})
