import { describe, expect, test } from 'claude-code/testing'

import type { Attempt, Member } from '../types'
import { CYCLE, DEFAULT, EMBLEM_INK, SETTLE_TICKS, SLOT_COLUMNS, SLOT_ROWS, VERDICT_RGB, contrast, deathKey, flashStarts, ghostFrame, isAnimated, lookOf } from '../hooks/ghosts'

function member(type: string, attempt: Partial<Attempt> = {}): Member {
  return {
    type,
    isFloor: type === 'grumpy-security-nag' || type === 'grumpy-code-reviewer',
    attempts: [{ agentId: type, kind: 'first', status: 'working', verdict: null, durationMs: null, ...attempt }],
    isDoubleDispatched: false,
  }
}

/** The frame's cells as rows of characters, to read its text back. */
function text(frame: { columns: number; rows: number; cells: string }): string[] {
  const bytes = Uint8Array.from(atob(frame.cells), c => c.charCodeAt(0))
  const view = new DataView(bytes.buffer)
  const rows: string[] = []
  for (let r = 0; r < frame.rows; r++) {
    let row = ''
    for (let c = 0; c < frame.columns; c++) row += String.fromCodePoint(view.getUint32(((r * frame.columns + c) * 3) * 4, true))
    rows.push(row)
  }

  return rows
}

describe('ghostFrame', () => {
  test('one slot per member, as many to a row as the pane holds', () => {
    const three = [member('grumpy-security-nag'), member('grumpy-code-reviewer'), member('grumpy-testing-tyrant')]
    expect(ghostFrame(three, 100, 0)).toMatchObject({ columns: 3 * SLOT_COLUMNS, rows: SLOT_ROWS })
    expect(ghostFrame(three, 30, 0)).toMatchObject({ columns: 2 * SLOT_COLUMNS, rows: 2 * SLOT_ROWS })
    expect(ghostFrame(three, 5, 0)).toMatchObject({ columns: SLOT_COLUMNS, rows: 3 * SLOT_ROWS })
  })

  test('the cells hold exactly the grid, three words to a cell', () => {
    const frame = ghostFrame([member('grumpy-security-nag')], 80, 0)
    expect(atob(frame.cells).length).toBe(frame.columns * frame.rows * 12)
  })

  test('each ghost is named and shows its state, a verdict once it has one', () => {
    const rows = text(ghostFrame([member('grumpy-security-nag'), member('grumpy-code-reviewer', { status: 'done', verdict: 'APPROVE-WITH-NOTES' })], 80, 0))
    expect(rows[7]).toContain('security')
    expect(rows[7]).toContain('code')
    expect(rows[8]).toContain('working')
    expect(rows[8]).toContain('NOTES')
  })

  test('a working ghost moves between frames; a finished one holds still', () => {
    const working = [member('grumpy-security-nag')]
    expect(ghostFrame(working, 80, 0).cells).not.toBe(ghostFrame(working, 80, 3).cells)
    const done = [member('grumpy-security-nag', { status: 'done', verdict: 'APPROVE' })]
    expect(isAnimated(done)).toBe(false)
    expect(isAnimated(working)).toBe(true)
  })

  test('a queued ghost snores', () => {
    const rows = text(ghostFrame([member('grumpy-budget-hawk', { status: 'queued' })], 80, 8))
    expect(rows.slice(0, 2).join('')).toMatch(/[zZ]/)
    expect(rows[8]).toContain('queued')
  })

  test('every look is a well-formed frame: whole cells, drawable characters, labels inside the slot', () => {
    const looks: Member[] = [
      member('grumpy-security-nag'),
      member('grumpy-code-reviewer', { status: 'queued' }),
      member('grumpy-testing-tyrant', { status: 'done', verdict: 'REJECT' }),
      member('grumpy-documentation-pedant', { status: 'non-reporting' }),
      member('grumpy-budget-hawk', { status: 'failed' }),
      { ...member('grumpy-architecture-skeptic'), isDoubleDispatched: true },
      member('some-very-long-specialist-name-indeed'),
    ]
    for (const tick of [0, 1, 7, 40]) {
      const frame = ghostFrame(looks, 60, tick)
      expect(atob(frame.cells).length).toBe(frame.columns * frame.rows * 12)
      for (const row of text(frame)) {
        expect(row.length).toBe(frame.columns)
        expect(row).toMatch(/^[\x20-\x7e\u2580\u2584]*$/)
      }
    }
  })

  test('a full 32-member run stays inside the pane', () => {
    const many = Array.from({ length: 32 }, (_, i) => member(`member-${i}`))
    const frame = ghostFrame(many, 100, 0)
    expect(frame.columns).toBeLessThanOrEqual(100)
    expect(frame.rows).toBe(Math.ceil(32 / Math.floor(100 / SLOT_COLUMNS)) * SLOT_ROWS)
  })

  test('the look follows the detection table', () => {
    expect(lookOf(member('x', { status: 'non-reporting' }))).toBe('non-reporting')
    expect(lookOf(member('x', { status: 'failed' }))).toBe('failed')
    expect(lookOf(member('x', { status: 'done', verdict: 'REJECT' }))).toBe('done')
  })
})

type Frame = { columns: number; rows: number; cells: string }

/** The frame's raw u32 words, row-major, three to a cell. */
function words(frame: Frame): number[] {
  const bytes = Uint8Array.from(atob(frame.cells), c => c.charCodeAt(0))
  const view = new DataView(bytes.buffer)
  return Array.from({ length: bytes.length / 4 }, (_, i) => view.getUint32(i * 4, true))
}

/** One slot's words (slots on the grid's first row only). */
function slotWords(frame: Frame, slot: number): number[] {
  const all = words(frame)
  const out: number[] = []
  for (let r = 0; r < SLOT_ROWS; r++) {
    const from = (r * frame.columns + slot * SLOT_COLUMNS) * 3
    out.push(...all.slice(from, from + SLOT_COLUMNS * 3))
  }
  return out
}

const PIXEL_ROWS = 14
const UPPER = 0x2580
const LOWER = 0x2584

/** One slot's pixels unfolded from the half blocks: the colour, or -1 where empty. Glyph cells count as empty. */
function pixels(frame: Frame, slot = 0): number[][] {
  const w = slotWords(frame, slot)
  const px: number[][] = Array.from({ length: PIXEL_ROWS }, () => Array<number>(SLOT_COLUMNS).fill(-1))
  for (let cy = 0; cy < PIXEL_ROWS / 2; cy++) {
    for (let x = 0; x < SLOT_COLUMNS; x++) {
      const i = (cy * SLOT_COLUMNS + x) * 3
      const [ch, fg, bg] = [w[i], w[i + 1], w[i + 2]] as [number, number, number]
      const top = px[cy * 2] as number[]
      const bottom = px[cy * 2 + 1] as number[]
      if (ch === UPPER) {
        top[x] = fg
        if (bg !== DEFAULT) bottom[x] = bg
      } else if (ch === LOWER) {
        bottom[x] = fg
        if (bg !== DEFAULT) top[x] = bg
      }
    }
  }
  return px
}

/** Whether any 3x3 patch is a checkerboard: filled corners and centre, empty edge midpoints. */
function hasChecker(px: number[][]): boolean {
  const on = (x: number, y: number) => (px[y]?.[x] ?? -1) !== -1
  for (let y = 0; y + 2 < px.length; y++) {
    for (let x = 0; x + 2 < SLOT_COLUMNS; x++) {
      const filled = on(x, y) && on(x + 2, y) && on(x + 1, y + 1) && on(x, y + 2) && on(x + 2, y + 2)
      const empty = !on(x + 1, y) && !on(x, y + 1) && !on(x + 2, y + 1) && !on(x + 1, y + 2)
      if (filled && empty) return true
    }
  }
  return false
}

/** The first pixel row with anything drawn, or -1. */
function topRow(px: number[][]): number {
  return px.findIndex(row => row.some(p => p !== -1))
}

describe('the shared rhythm', () => {
  test('identical members in different slots draw identical cells at every tick', () => {
    const a = member('grumpy-testing-tyrant')
    const five = [a, member('grumpy-security-nag'), a, member('grumpy-budget-hawk', { status: 'queued' }), member('grumpy-budget-hawk', { status: 'queued' })]
    for (let tick = 0; tick < 3 * CYCLE; tick++) {
      const frame = ghostFrame(five, 80, tick)
      expect(slotWords(frame, 2)).toEqual(slotWords(frame, 0))
      expect(slotWords(frame, 4)).toEqual(slotWords(frame, 3))
    }
  })

  test('a working ghost bobs a whole cell: its top pixel row is 2 or 4, never between', () => {
    const working = [member('grumpy-testing-tyrant')]
    const tops = new Set<number>()
    for (let tick = 0; tick < 2 * CYCLE; tick++) tops.add(topRow(pixels(ghostFrame(working, 80, tick))))
    expect([...tops].sort()).toEqual([2, 4])
  })
})

describe('deaths', () => {
  const failed = member('grumpy-budget-hawk', { status: 'failed' })
  const silent = member('grumpy-i18n-nitpicker', { status: 'non-reporting' })
  const START = 100
  const endedAt = new Map([[deathKey(failed), START], [deathKey(silent), START]])
  const at = (m: Member, age: number) => ghostFrame([m], 80, START + age, { endedAt })

  test("deathKey is the latest attempt's agent id, else the member type", () => {
    const first = failed.attempts[0] as Attempt
    expect(deathKey(failed)).toBe('grumpy-budget-hawk')
    expect(deathKey({ ...failed, attempts: [{ ...first, agentId: 'a1' }, { ...first, agentId: 'a2' }] })).toBe('a2')
    expect(deathKey({ ...failed, attempts: [] })).toBe('grumpy-budget-hawk')
  })

  test('a failed ghost plays its sequence once, then settles on a tombstone with RIP', () => {
    const [f0, f8, f30, f60] = [at(failed, 0), at(failed, 8), at(failed, 30), at(failed, 60)]
    expect(f0.cells).not.toBe(f8.cells)
    expect(f8.cells).not.toBe(f30.cells)
    expect(f0.cells).not.toBe(f30.cells)
    expect(text(f8).join('')).not.toContain('RIP')
    expect(text(f30).join('')).toContain('RIP')
    expect(f60.cells).toBe(f30.cells)
    expect(at(failed, SETTLE_TICKS.failed).cells).toBe(f30.cells)
    // With no motion given, the death is drawn settled.
    expect(ghostFrame([failed], 80, 0).cells).toBe(f30.cells)
  })

  test('a struck ghost shudders one column either way, and is back in place by age 5', () => {
    const left = (f: Frame) => Math.min(...pixels(f).slice(0, 12).map(r => r.findIndex(p => p !== -1)).filter(i => i >= 0))
    expect(left(at(failed, 0)) - left(at(failed, 1))).toBe(2)
    expect(left(at(failed, 5))).toBe(2)
  })

  test('a silent ghost fades, then settles by age 16, gazing up at a question mark', () => {
    expect(SETTLE_TICKS['non-reporting']).toBe(16)
    const settled = at(silent, 16)
    expect(at(silent, 0).cells).not.toBe(settled.cells)
    expect(at(silent, 40).cells).toBe(settled.cells)
    expect(ghostFrame([silent], 80, 0).cells).toBe(settled.cells)
    // Mid-fade (age 4) the body is gone altogether.
    expect(topRow(pixels(at(silent, 4)))).toBe(-1)

    // A question mark hangs top right, as a queued ghost's z's do.
    expect(text(settled)[0]).toContain('?')
    // A pale outline round a dark fill, with two open eyes (3 by 3 at pixels (3, 5)
    // and (8, 5)) whose pupils sit up and to the right, towards the "?".
    const px = pixels(settled)
    const edge = px[2]?.[5] as number // the dome's top edge
    const fill = px[6]?.[7] as number // between the eyes
    const pupil = px[5]?.[5]
    const face: string[] = []
    for (let y = 5; y < 8; y++) face.push((px[y] as number[]).slice(3, 11).map(p => (p === fill ? '.' : p === pupil ? 'k' : 'w')).join(''))
    expect(face).toEqual(['wwk..wwk', 'wwk..wwk', 'www..www'])
    const marks = px.flat().filter(p => p !== -1 && p !== fill && p !== edge).length
    expect(marks).toBe(18)
  })

  test('the silent ghost stands out on dark, mid-grey and white terminals', () => {
    const px = pixels(at(silent, 16))
    const edge = px[2]?.[5] as number
    const fill = px[6]?.[7] as number
    // The outline carries the shape on dark and mid-grey; on white the dark fill does.
    for (const bg of [0x1e1e1e, 0x5a5a5a, 0x666666]) expect(contrast(edge, bg)).toBeGreaterThanOrEqual(3)
    expect(contrast(fill, 0xffffff)).toBeGreaterThanOrEqual(3)
    expect(contrast(fill, edge)).toBeGreaterThanOrEqual(3)
    // The outline is drawn wherever the body has an edge: the hem's last row is all edge.
    expect((px[11] as number[]).filter(p => p !== -1).every(p => p === edge)).toBe(true)
  })

  test('a burst of failures flashes white at most once per cycle, and every one still shudders with X eyes', () => {
    const starts = [0, 1, 3, 3, 5, 7, 8, 9, 12, 16, 17, 30]
    const burst = starts.map((_, i) => member('grumpy-budget-hawk', { status: 'failed', agentId: `f${i}` }))
    const ended = new Map(burst.map((m, i) => [deathKey(m), starts[i] as number]))
    const isWhite = (f: Frame, slot: number) => pixels(f, slot).flat().filter(p => p === 0xf5f5f5).length > 40
    const flashing: number[] = []
    for (let tick = 0; tick < 40; tick++) {
      // As the pane records them: a death's start is known from its own tick on.
      const known = new Map([...ended].filter(([, start]) => start <= tick))
      const frame = ghostFrame(burst, SLOT_COLUMNS * burst.length, tick, { endedAt: known })
      if (burst.some((_, slot) => isWhite(frame, slot))) flashing.push(tick)
    }
    // Runs of white frames start at least CYCLE ticks apart.
    const runStarts = flashing.filter((t, i) => flashing[i - 1] !== t - 1)
    expect(runStarts.length).toBeGreaterThan(1)
    runStarts.forEach((t, i) => i > 0 && expect(t - (runStarts[i - 1] as number)).toBeGreaterThanOrEqual(CYCLE))
    expect([...flashStarts({ endedAt: ended })]).toEqual([0, 8, 16, 30])
    // Two deaths on one tick share one flash; a death that may not flash still dies loudly.
    const same = ghostFrame(burst, SLOT_COLUMNS * burst.length, 0, { endedAt: ended })
    expect(isWhite(same, 0)).toBe(true)
    const t3 = ghostFrame(burst, SLOT_COLUMNS * burst.length, 3, { endedAt: ended })
    expect(isWhite(t3, 2) || isWhite(t3, 3)).toBe(false)
    const left = (f: Frame, slot: number) => Math.min(...pixels(f, slot).slice(0, 12).map(r => r.findIndex(p => p !== -1)).filter(i => i >= 0))
    const t4 = ghostFrame(burst, SLOT_COLUMNS * burst.length, 4, { endedAt: ended })
    expect(left(t3, 2) - left(t4, 2)).toBe(2)
    expect(pixels(t3, 2).flat().filter(p => p === 0x1a1a1a).length).toBeGreaterThanOrEqual(10) // X eyes
    // Stilled, nothing flashes.
    expect(flashStarts({ endedAt: ended, isStill: true }).size).toBe(0)
  })

  test('each verdict finishes with its own shape, not just its own colour', () => {
    const verdicts = ['APPROVE', 'NO-FINDINGS', 'APPROVE-WITH-NOTES', 'REJECT'] as const
    const shapes = verdicts.map(verdict => {
      const px = pixels(ghostFrame([member('grumpy-accessibility-auditor', { status: 'done', verdict })], 80, 0))
      const counts = new Map<number, number>()
      for (const row of px) for (const p of row) if (p !== -1) counts.set(p, (counts.get(p) ?? 0) + 1)
      const body = [...counts.entries()].sort((a, b) => b[1] - a[1])[0]?.[0]
      // Colour blind: the body, the whites (of the eyes and the belly emblem), and every darker mark alike.
      const white = 0xf5f5f5
      return px.map(row => row.map(p => (p === -1 ? ' ' : p === body ? '.' : p === white ? 'w' : '#')).join('')).join('\n')
    })
    expect(new Set(shapes).size).toBe(verdicts.length)
  })

  test("the tests reviewer's clipboard stays on its head, out of the belly emblem and the skirt", () => {
    const px = pixels(ghostFrame([member('grumpy-testing-tyrant', { status: 'done', verdict: 'APPROVE-WITH-NOTES' })], 80, 0))
    const white = 0xf5f5f5
    expect(px[3]?.[5]).toBe(white) // the clipboard's board, on the forehead
    // The emblem rows (pixels 7-9) hold the NOTES emblem's six marks and nothing of the clipboard's.
    const count = (from: number, to: number, rgb: number) => px.slice(from, to).flat().filter(p => p === rgb).length
    expect(count(7, 10, EMBLEM_INK['APPROVE-WITH-NOTES'])).toBe(6)
    expect(count(7, 14, white)).toBe(0)
  })

  test('every belly emblem reaches 3:1 against its body', () => {
    for (const verdict of ['APPROVE', 'NO-FINDINGS', 'APPROVE-WITH-NOTES', 'REJECT'] as const) {
      expect(contrast(EMBLEM_INK[verdict], VERDICT_RGB[verdict])).toBeGreaterThanOrEqual(3)
      const px = pixels(ghostFrame([member('grumpy-accessibility-auditor', { status: 'done', verdict })], 80, 0))
      expect(px.flat().filter(p => p === EMBLEM_INK[verdict]).length).toBeGreaterThanOrEqual(5)
    }
  })

  test("privacy's shades leave a clear pixel above the APPROVE tick's tip", () => {
    const px = pixels(ghostFrame([member('grumpy-privacy-paranoid', { status: 'done', verdict: 'APPROVE' })], 80, 0))
    // The tick's tip is ghost (7, 5): slot pixel (9, 7). Above it, body colour.
    expect(px[7]?.[9]).toBe(EMBLEM_INK.APPROVE)
    expect(px[6]?.[9]).toBe(VERDICT_RGB.APPROVE)
  })

  test('isAnimated while a death plays, not once it settles', () => {
    expect(isAnimated([failed], START, endedAt)).toBe(true)
    expect(isAnimated([failed], START + 10, endedAt)).toBe(true)
    expect(isAnimated([failed], START + SETTLE_TICKS.failed - 1, endedAt)).toBe(true)
    expect(isAnimated([failed], START + SETTLE_TICKS.failed, endedAt)).toBe(false)
    expect(isAnimated([silent], START + 15, endedAt)).toBe(true)
    expect(isAnimated([silent], START + 16, endedAt)).toBe(false)
    expect(isAnimated([failed, silent], START + 30, endedAt)).toBe(false)
    expect(isAnimated([failed, silent])).toBe(false)
  })

  test('a re-dispatch that also ends is timed by its own agent id', () => {
    const first = failed.attempts[0] as Attempt
    const twice: Member = { ...failed, attempts: [{ ...first, agentId: 'a1' }, { ...first, agentId: 'a2' }] }
    expect(isAnimated([twice], START + 2, new Map([['a1', START]]))).toBe(false)
    expect(isAnimated([twice], START + 2, new Map([['a2', START]]))).toBe(true)
  })

  test('isStill draws the settled pose at every tick', () => {
    const live = [member('grumpy-testing-tyrant'), member('grumpy-budget-hawk', { status: 'queued' }), failed, silent]
    const still = ghostFrame(live, 80, 0, { endedAt, isStill: true })
    expect(text(still).join('')).toContain('RIP')
    for (let tick = START; tick < START + 40; tick++) {
      expect(ghostFrame(live, 80, tick, { endedAt, isStill: true }).cells).toBe(still.cells)
    }
  })
})

describe('no dither', () => {
  test('no look, at any tick or death age, draws a checkerboard', () => {
    const looks: Member[] = [
      member('grumpy-security-nag'),
      member('grumpy-code-reviewer', { status: 'queued' }),
      member('grumpy-testing-tyrant', { status: 'done', verdict: 'REJECT' }),
      member('grumpy-performance-troll', { status: 'done', verdict: 'APPROVE' }),
      member('grumpy-documentation-pedant', { status: 'non-reporting' }),
      member('grumpy-budget-hawk', { status: 'failed' }),
      member('grumpy-privacy-paranoid', { status: 'failed', agentId: 'p' }),
      member('grumpy-architecture-skeptic', { status: 'non-reporting' }),
    ]
    const endedAt = new Map(looks.map(m => [deathKey(m), 0]))
    const motions = [{}, { endedAt }]
    for (let tick = 0; tick < 32; tick++) {
      for (const motion of motions) {
        const frame = ghostFrame(looks, SLOT_COLUMNS * looks.length, tick, motion)
        looks.forEach((_, slot) => expect(hasChecker(pixels(frame, slot))).toBe(false))
      }
    }
  })

  test('the checkerboard detector does catch a checkerboard', () => {
    const px = Array.from({ length: 3 }, (_, y) => Array.from({ length: SLOT_COLUMNS }, (_, x) => ((x + y) % 2 === 0 ? 1 : -1)))
    expect(hasChecker(px)).toBe(true)
  })
})

/**
 * Seams. A renderer that draws half blocks from the font (xterm.js's DOM renderer,
 * VS Code with GPU acceleration off) shows a hairline of the cell's background
 * along the cell's top edge. So an upper half must sit on the terminal's own
 * colour (any other background is a stripe of the wrong colour), and even then
 * never directly under a coloured pixel (the hairline would split two pixels).
 */
function seams(frame: Frame, slot = 0): string[] {
  const w = slotWords(frame, slot)
  const cell = (cy: number, x: number) => {
    const i = (cy * SLOT_COLUMNS + x) * 3
    return [w[i], w[i + 1], w[i + 2]] as [number, number, number]
  }
  /** Whether a cell's lower pixel is coloured: a lower half, an upper half's background, or any glyph's background. */
  const isBottomColoured = ([ch, fg, bg]: [number, number, number]) => (ch === LOWER ? fg !== DEFAULT : bg !== DEFAULT)
  const found: string[] = []
  for (let cy = 0; cy < PIXEL_ROWS / 2; cy++) {
    for (let x = 0; x < SLOT_COLUMNS; x++) {
      const [ch, , bg] = cell(cy, x)
      if (ch !== UPPER) continue
      if (bg !== DEFAULT) found.push(`upper half on a colour at cell (${x}, ${cy})`)
      else if (cy > 0 && isBottomColoured(cell(cy - 1, x))) found.push(`upper half under a coloured pixel at cell (${x}, ${cy})`)
    }
  }
  return found
}

describe('seam-safe cells', () => {
  const verdicts = ['APPROVE', 'NO-FINDINGS', 'APPROVE-WITH-NOTES', 'REJECT'] as const
  // Every accessory, the floor's crown (security and code), and a plain ghost.
  const types = [
    'grumpy-security-nag',
    'grumpy-code-reviewer',
    'grumpy-architecture-skeptic',
    'grumpy-documentation-pedant',
    'grumpy-performance-troll',
    'grumpy-privacy-paranoid',
    'grumpy-testing-tyrant',
    'grumpy-budget-hawk',
  ]
  const looksOf = (type: string): Member[] => [
    member(type),
    member(type, { status: 'queued' }),
    member(type, { status: 'done' }),
    member(type, { status: 'failed' }),
    member(type, { status: 'non-reporting' }),
    ...verdicts.map(verdict => member(type, { status: 'done', verdict })),
  ]

  // This test draws every look at every tick: about 5 s on a CI runner, near bun's 5 s default.
  // Give it 30 s so a slow runner does not fail it.
  test('no look, accessory, crown, tick or death age draws an upper half that can show a seam', { timeoutMs: 30_000 }, () => {
    const START = 100
    for (const type of types) {
      const looks = looksOf(type)
      const endedAt = new Map(looks.map(m => [deathKey(m), START]))
      // Settled (no motion), then every tick of two cycles and every death age.
      const frames: Frame[] = [ghostFrame(looks, SLOT_COLUMNS * looks.length, 0)]
      for (let age = 0; age < SETTLE_TICKS.failed + 2; age++) frames.push(ghostFrame(looks, SLOT_COLUMNS * looks.length, START + age, { endedAt }))
      for (const frame of frames) looks.forEach((m, slot) => expect([m.type, m.attempts[0]?.status, ...seams(frame, slot)]).toEqual([m.type, m.attempts[0]?.status]))
    }
  })

  test('the seam detector catches both kinds of seam', () => {
    const bad = (top: number[], bottom: number[]): Frame => {
      const row = (cell: number[]) => Array.from({ length: SLOT_COLUMNS }, () => cell).flat()
      const blank = row([0x20, DEFAULT, DEFAULT])
      const grid = [row(top), row(bottom), ...Array.from({ length: SLOT_ROWS - 2 }, () => blank)].flat()
      const bytes = new Uint8Array(grid.length * 4)
      grid.forEach((word, i) => new DataView(bytes.buffer).setUint32(i * 4, word >>> 0, true))
      return { columns: SLOT_COLUMNS, rows: SLOT_ROWS, cells: btoa(String.fromCharCode(...bytes)) }
    }
    // An upper half on a colour (the old way to draw two colours in one cell).
    expect(seams(bad([UPPER, 0xd97757, 0xf5f5f5], [0x20, DEFAULT, DEFAULT])).length).toBeGreaterThan(0)
    // A lone upper half on the terminal's colour, under a coloured lower pixel.
    expect(seams(bad([LOWER, 0xf5f5f5, DEFAULT], [UPPER, 0xf5f5f5, DEFAULT])).length).toBeGreaterThan(0)
    // The same lone upper half under an empty cell is fine.
    expect(seams(bad([0x20, DEFAULT, DEFAULT], [UPPER, 0xf5f5f5, DEFAULT]))).toEqual([])
  })
})
