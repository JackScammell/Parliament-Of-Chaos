import { describe, expect, test } from 'claude-code/testing'

import type { Run, UsageLog } from '../types'
import {
  CHART_EXTRA_ROWS,
  GUTTER,
  MIN_PLOT_ROWS,
  PLOT_ROWS,
  plotRowsFor,
  WINDOW_MS,
  burn,
  chartFrame,
  duration,
  fiveHour,
  markRuns,
  marksForDisplay,
  mergeLogs,
  NO_READING,
  parseLog,
  record,
  sparkline,
  summaryLines,
  valueAt,
  CHART_RGB,
  FILL_RGB,
  LINE_RGB,
  QUIET_RGB,
} from '../hooks/burnup'
import { contrast } from '../hooks/ghosts'
import { addSpawn, applyCompletion } from '../hooks/tally'

const H = 60 * 60 * 1000
/** The terminal's default colour in a cell. */
const DEFAULT_RGB = 0x01000000
const M = 60 * 1000
const RESET = Date.parse('2026-10-07T15:00:00Z')
const START = RESET - WINDOW_MS

function log(samples: [number, number][], marks: UsageLog['marks'] = []): UsageLog {
  return { resetsAt: RESET, samples: samples.map(([t, pct]) => ({ t: START + t, pct })), marks }
}

/** Rounded to 3 places, for rates that come out of floating point. */
function round(n: number | null | undefined): number | null | undefined {
  return n === undefined || n === null ? n : Math.round(n * 1000) / 1000
}

/** The frame's glyphs as rows of text. */
function text(frame: { columns: number; rows: number; cells: string }): string[] {
  const bytes = Uint8Array.from(atob(frame.cells), c => c.charCodeAt(0))
  const view = new DataView(bytes.buffer)
  const rows: string[] = []
  for (let r = 0; r < frame.rows; r++) {
    let row = ''
    for (let c = 0; c < frame.columns; c++) row += String.fromCodePoint(view.getUint32((r * frame.columns + c) * 12, true))
    rows.push(row)
  }
  return rows
}

describe('fiveHour', () => {
  test('reads the five_hour window and ignores the others', () => {
    const limits = [
      { kind: 'seven_day', percentUsed: 12, resetsAt: '2026-10-10T00:00:00Z' },
      { kind: 'five_hour', percentUsed: 42.5, resetsAt: '2026-10-07T15:00:00Z' },
    ]
    expect(fiveHour(limits)).toEqual({ pct: 42.5, resetsAt: RESET })
  })

  test('off a subscription, or without a reset time, there is no reading', () => {
    expect(fiveHour([])).toBeNull()
    expect(fiveHour([{ kind: 'five_hour', percentUsed: 3 }])).toBeNull()
    expect(fiveHour([{ kind: 'five_hour', percentUsed: 3, resetsAt: 'soon' }])).toBeNull()
  })
})

describe('record', () => {
  test('keeps a sample only when the reading moves', () => {
    let l = record(null, { pct: 10, resetsAt: RESET }, START + H)
    l = record(l, { pct: 10, resetsAt: RESET }, START + H + M)
    l = record(l, { pct: 11, resetsAt: RESET + 30 * 1000 }, START + H + 2 * M)
    expect(l.samples.map(s => s.pct)).toEqual([10, 11])
  })

  test('a new reset time starts a new window', () => {
    const old = record(null, { pct: 90, resetsAt: RESET }, START + H)
    const fresh = record(old, { pct: 2, resetsAt: RESET + WINDOW_MS }, RESET + M)
    expect(fresh.resetsAt).toBe(RESET + WINDOW_MS)
    expect(fresh.samples).toEqual([{ t: RESET + M, pct: 2 }])
  })
})

describe('burn', () => {
  test('the rate is read over the last hour: 10 points in it puts 100% before the reset', () => {
    const l = log([[H, 30], [2 * H, 40]])
    const b = burn(l, START + 2 * H)
    expect(round(b?.perHour)).toBe(10)
    // 60 points to go at 10/h: 6h, past the reset 3h away.
    expect(b?.fullAt).toBeNull()
    expect(round(b?.atReset)).toBe(70)
  })

  test('a fast burn hits 100% before the reset, and says when', () => {
    const l = log([[H, 20], [2 * H, 60]])
    const b = burn(l, START + 2 * H)
    expect(round(b?.perHour)).toBe(40)
    expect(b?.fullAt).toBe(START + 3 * H)
    expect(summaryLines(l, START + 2 * H)[1]).toBe('Burning 40 points/h (percentage points of the window per hour): 100% in 1h 00m, 2h 00m before the reset.')
  })

  test('one late reading gives no rate: unknown, never inferred from 0 at the window start', () => {
    const l = log([[20 * M, 10]])
    const b = burn(l, START + 30 * M)
    expect(b?.perHour).toBeNull()
    expect(b?.atReset).toBeNull()
    expect(b?.fullAt).toBeNull()
    expect(summaryLines(l, START + 30 * M)[1]).toBe('Burn rate not known yet: it needs two readings at least 5m apart, so there is no projection.')
  })

  test('two real readings a few minutes apart give a rate; too close give none', () => {
    const l = log([[2 * H, 10], [2 * H + 10 * M, 15]])
    // 5 points since the first reading 20m ago: 15 an hour.
    expect(round(burn(l, START + 2 * H + 20 * M)?.perHour)).toBe(15)
    expect(burn(log([[2 * H, 10], [2 * H + 2 * M, 15]]), START + 2 * H + 3 * M)?.perHour).toBeNull()
  })

  test('a full window says so and when it resets, never "100% in <1m"', () => {
    const l = log([[H, 60], [2 * H, 100]])
    const lines = summaryLines(l, START + 2 * H + 5 * M)
    expect(lines[0]).toBe('5-hour window: full (100% used) until it resets in 2h 55m.')
    expect(lines.join(' ')).not.toContain('100% in')
    expect(burn(l, START + 2 * H + 5 * M)?.isFull).toBe(true)
  })

  test('no burn over the last hour is a flat projection', () => {
    const l = log([[H, 30]])
    const b = burn(l, START + 3 * H)
    expect(b?.perHour).toBe(0)
    expect(b?.atReset).toBe(30)
    expect(summaryLines(l, START + 3 * H)[1]).toContain('No burn')
  })

  test('the window reads 0 at its start and climbs to the first reading', () => {
    const l = log([[2 * H, 40]])
    expect(valueAt(l, START)).toBe(0)
    expect(round(valueAt(l, START + H))).toBe(20)
    expect(valueAt(l, START + 4 * H)).toBe(40)
  })

  test('after the reset the summary waits for the next reading', () => {
    expect(summaryLines(log([[H, 30]]), RESET + 5 * M)[0]).toContain('reset 5m ago')
  })
})

describe('runs in the window', () => {
  function liveRun(at: number): Run[] {
    return addSpawn([], { agentId: 'a', type: 'grumpy-security-nag', parentId: null, parentLabel: 'main', at }).runs
  }

  test('a run is marked with the reading at its start and its end, and its share is in words', () => {
    let l = log([[H, 30]])
    let runs = liveRun(START + H + 5 * M)
    l = markRuns(l, runs, START + H + 5 * M)
    expect(l.marks[0]).toMatchObject({ runId: 1, startPct: 30, endedAt: null })

    l = record(l, { pct: 37, resetsAt: RESET }, START + H + 20 * M)
    runs = applyCompletion(runs, { agentId: 'a', reason: 'answer', answer: 'Verdict: APPROVE', durationMs: 1 })
    l = markRuns(l, runs, START + H + 20 * M)
    expect(l.marks[0]).toMatchObject({ endPct: 37, verdict: 'INCOMPLETE' })
    expect(summaryLines(l, START + H + 30 * M)).toContain('Run 1 · main: 30% → 37% (+7 points) over 15m, INCOMPLETE.')
  })

  test('marking twice changes nothing', () => {
    const l = markRuns(log([[H, 30]]), liveRun(START + H), START + H)
    expect(markRuns(l, liveRun(START + H), START + H)).toBe(l)
  })

  test('a run first seen already final is left out: its start reading is gone', () => {
    const runs = applyCompletion(liveRun(START + H), { agentId: 'a', reason: 'answer', answer: 'Verdict: APPROVE', durationMs: 1 })
    expect(markRuns(log([[H, 30]]), runs, START + 2 * H).marks).toEqual([])
  })
})

describe('mergeLogs and parseLog', () => {
  test('sessions sharing a window union their samples and keep each end', () => {
    const mark = { id: 'x:1', runId: 1, label: 'main', startedAt: START + H, startPct: 10, endedAt: null, endPct: null, verdict: null }
    const a = log([[H, 10]], [mark])
    const b = log([[2 * H, 20]], [{ ...mark, endedAt: START + 2 * H, endPct: 20, verdict: 'APPROVE' as const }])
    const merged = mergeLogs(a, b)
    expect(merged?.samples.map(s => s.pct)).toEqual([10, 20])
    expect(merged?.marks).toHaveLength(1)
    expect(merged?.marks[0]?.endPct).toBe(20)
    expect(mergeLogs(b, a)?.marks[0]?.endPct).toBe(20)
  })

  test('a later window wins outright', () => {
    const later = { ...log([[H, 5]]), resetsAt: RESET + WINDOW_MS }
    expect(mergeLogs(log([[H, 90]]), later)).toBe(later)
  })

  test('junk in the store is no log', () => {
    expect(parseLog(undefined)).toBeNull()
    expect(parseLog({ resetsAt: 'x' })).toBeNull()
    expect(parseLog({ resetsAt: 1, samples: [{ t: 1, pct: 2 }, { t: 'x' }], marks: [null] })).toEqual({ resetsAt: 1, samples: [{ t: 1, pct: 2 }], marks: [] })
  })
})

describe('chartFrame', () => {
  const l = log(
    [[H, 20], [2 * H, 45]],
    [{ id: 'x:3', runId: 3, label: 'main', startedAt: START + H, startPct: 20, endedAt: START + 2 * H, endPct: 45, verdict: 'REJECT' }],
  )

  test('a plot, a row of run spans and an hours axis, in the width given', () => {
    const frame = chartFrame(l, START + 2 * H, 60)
    expect(frame).toMatchObject({ columns: 60, rows: PLOT_ROWS + 2 })
    expect(atob(frame.cells).length).toBe(frame.columns * frame.rows * 12)
    const rows = text(frame)
    expect(rows[0]?.startsWith('100%┤')).toBe(true)
    expect(rows[PLOT_ROWS - 1]?.startsWith('  0%┤')).toBe(true)
    expect(rows[PLOT_ROWS]).toMatch(/├─*3─*┤/)
    expect(rows[PLOT_ROWS + 1]).toMatch(/0h.*1h.*2h.*3h.*4h.*5h/)
  })

  test('every cell is a drawable width-1 character, at any width', () => {
    for (const columns of [25, 47, 80, 200, 900]) {
      const frame = chartFrame(l, START + 2 * H, columns)
      expect(frame.columns).toBeLessThanOrEqual(512)
      for (const row of text(frame)) {
        expect(row.length).toBe(frame.columns)
        expect(row).toMatch(/^[\x20-\x7e─│├┤⠀-⣿]*$/)
      }
    }
  })

  test('the plot is drawn: braille dots on the line, the projection beyond now', () => {
    const rows = text(chartFrame(l, START + 2 * H, 60))
    const plot = rows.slice(0, PLOT_ROWS).map(r => r.slice(GUTTER))
    expect(plot.join('')).toMatch(/[⠁-⣿]/)
    // Something is drawn right of now (2h of 5h in): the projection.
    const right = plot.map(r => r.slice(Math.ceil(r.length * 0.45)))
    expect(right.join('')).toMatch(/[⠁-⣿]/)
  })

  test('the default height labels 50% on the middle row', () => {
    const rows = text(chartFrame(l, START + 2 * H, 60))
    expect(rows[Math.floor(PLOT_ROWS / 2)]?.startsWith(' 50%┤')).toBe(true)
  })

  test('three plot rows: 100%, 50% and 0% on rows 0, 1 and 2, then the spans and hours', () => {
    const frame = chartFrame(l, START + 2 * H, 60, 3)
    expect(frame).toMatchObject({ columns: 60, rows: 3 + CHART_EXTRA_ROWS })
    expect(CHART_EXTRA_ROWS).toBe(2)
    expect(atob(frame.cells).length).toBe(frame.columns * frame.rows * 12)
    const rows = text(frame)
    expect(rows[0]?.startsWith('100%┤')).toBe(true)
    expect(rows[1]?.startsWith(' 50%┤')).toBe(true)
    expect(rows[2]?.startsWith('  0%┤')).toBe(true)
    expect(rows[3]).toMatch(/├─*3─*┤/)
    expect(rows[4]).toMatch(/0h.*1h.*2h.*3h.*4h.*5h/)
    for (const row of rows) expect(row).toMatch(/^[\x20-\x7e─│├┤⠀-⣿]*$/)
  })

  test('the plot height is clamped to MIN_PLOT_ROWS..PLOT_ROWS, and 0% stays on its last row', () => {
    expect(MIN_PLOT_ROWS).toBe(3)
    expect(PLOT_ROWS).toBe(8)
    for (const [asked, plot] of [[1, 3], [0, 3], [-5, 3], [5, 5], [20, 8], [Number.NaN, 8], [Number.POSITIVE_INFINITY, 8]] as const) {
      const frame = chartFrame(l, START + 2 * H, 60, asked)
      expect(frame.rows).toBe(plot + CHART_EXTRA_ROWS)
      const rows = text(frame)
      expect(rows[0]?.startsWith('100%┤')).toBe(true)
      expect(rows[plot - 1]?.startsWith('  0%┤')).toBe(true)
    }
  })

  test('plotRowsFor: the plot rows that fit beside the span and hours rows, or null', () => {
    expect(plotRowsFor(4)).toBeNull()
    expect(plotRowsFor(5)).toBe(3)
    expect(plotRowsFor(7)).toBe(5)
    expect(plotRowsFor(10)).toBe(8)
    expect(plotRowsFor(100)).toBe(8)
    expect(plotRowsFor(0)).toBeNull()
    expect(plotRowsFor(Number.NaN)).toBeNull()
    expect(plotRowsFor(Number.NEGATIVE_INFINITY)).toBeNull()
  })

  // A flat line at 50% from 1h on (now at 2.5h, no burn), and a live run started at 2h.
  const flat = log([[H, 50]], [{ id: 'x:4', runId: 4, label: 'main', startedAt: START + 2 * H, startPct: 50, endedAt: null, endPct: null, verdict: null, seenAt: START + 2.5 * H }])
  const NOW = START + 2.5 * H

  /** Plot cells drawn in one plot column (gutter excluded). */
  function drawnIn(rows: string[], col: number, plotRows = PLOT_ROWS): number {
    return rows.slice(0, plotRows).filter(r => (r[GUTTER + col] ?? ' ') !== ' ').length
  }

  test('no vertical rule at a run start: only the data line crosses its column', () => {
    for (const plotRows of [3, 5, PLOT_ROWS]) {
      const rows = text(chartFrame(flat, NOW, 60, plotRows))
      const spans = rows[plotRows] ?? ''
      const startCol = spans.indexOf('├') - GUTTER
      expect(startCol).toBeGreaterThan(0)
      expect(drawnIn(rows, startCol, plotRows)).toBe(1)
    }
  })

  test('no vertical rule at now: a ⠃ tick on the hours row, and only the data line in the plot', () => {
    const rows = text(chartFrame(flat, NOW, 60))
    const hours = rows[PLOT_ROWS + 1] ?? ''
    expect(hours.split('⠃')).toHaveLength(2)
    const nowCol = hours.indexOf('⠃') - GUTTER
    // Now (2.5h of 5h) sits mid-plot.
    expect(Math.abs(nowCol - (60 - GUTTER) / 2)).toBeLessThanOrEqual(1)
    expect(drawnIn(rows, nowCol)).toBe(1)
    // The tick is the only braille outside the plot.
    expect(rows.slice(PLOT_ROWS).join('')).not.toMatch(/[⠀-⠂⠄-⣿]/)
  })

  /** Each cell's [glyph, fg, bg], row by row. */
  function grid(frame: { columns: number; rows: number; cells: string }): [string, number, number][][] {
    const view = new DataView(Uint8Array.from(atob(frame.cells), ch => ch.charCodeAt(0)).buffer)
    return Array.from({ length: frame.rows }, (_, r) =>
      Array.from({ length: frame.columns }, (_, c) => {
        const o = (r * frame.columns + c) * 12
        return [String.fromCodePoint(view.getUint32(o, true)), view.getUint32(o + 4, true), view.getUint32(o + 8, true)] as [string, number, number]
      }),
    )
  }

  test('the area under the recorded line is filled with blank cells in the fill tint, below the line only', () => {
    for (const plotRows of [3, 5, PLOT_ROWS]) {
      const g = grid(chartFrame(flat, NOW, 60, plotRows))
      const plot = g.slice(0, plotRows).map(r => r.slice(GUTTER))
      // Midway between the first reading (1h) and now (2.5h): the line at 50%, filled below it to 0%.
      const col = Math.round((1.75 / 5) * (60 - GUTTER))
      const lineRow = plot.findIndex(r => r[col]?.[0] !== ' ')
      expect(lineRow).toBeGreaterThanOrEqual(0)
      expect(lineRow).toBeLessThan(plotRows - 1)
      expect(plot[lineRow]?.[col]?.[1]).toBe(LINE_RGB)
      for (let r = 0; r < plotRows; r++) expect(plot[r]?.[col]?.[2] === FILL_RGB).toBe(r > lineRow)
      // Fill is only ever a background behind a blank cell: no glyph, line included, sits on it.
      for (const cell of plot.flat()) {
        expect([DEFAULT_RGB, FILL_RGB]).toContain(cell[2])
        if (cell[2] === FILL_RGB) expect(cell[0]).toBe(' ')
      }
    }
  })

  test('no fill under the inferred climb, nor right of now under the projection', () => {
    const g = grid(chartFrame(l, START + 2 * H, 60))
    const plot = g.slice(0, PLOT_ROWS).map(r => r.slice(GUTTER))
    const filledCols = new Set(plot.flatMap(r => r.flatMap((cell, c) => (cell[2] === FILL_RGB ? [c] : []))))
    expect(filledCols.size).toBeGreaterThan(0)
    const w = 60 - GUTTER
    // The first reading is at 1h and now at 2h: every filled column lies between.
    for (const c of filledCols) {
      expect(c).toBeGreaterThanOrEqual(Math.floor(w / 5))
      expect(c).toBeLessThanOrEqual(Math.ceil((2 * w) / 5))
    }
  })

  test('the gutter, the run spans and the hours keep the terminal background', () => {
    const g = grid(chartFrame(l, START + 2 * H, 60))
    for (const row of g.slice(0, PLOT_ROWS)) for (const cell of row.slice(0, GUTTER)) expect(cell[2]).toBe(DEFAULT_RGB)
    for (const row of g.slice(PLOT_ROWS)) for (const cell of row) expect(cell[2]).toBe(DEFAULT_RGB)
  })

  test('no fill under a line at 0%, nor with no reading', () => {
    expect(grid(chartFrame(log([[H, 0]]), NOW, 60)).flat().some(cell => cell[2] === FILL_RGB)).toBe(false)
    expect(grid(chartFrame(log([]), NOW, 60)).flat().some(cell => cell[2] === FILL_RGB)).toBe(false)
  })

  test('the fill is a paler tint of the line, among the chart colours', () => {
    expect(CHART_RGB).toContain(FILL_RGB)
    for (const shift of [16, 8, 0]) expect((FILL_RGB >> shift) & 0xff).toBeGreaterThanOrEqual((LINE_RGB >> shift) & 0xff)
    expect(contrast(FILL_RGB, LINE_RGB)).toBeGreaterThan(1.2)
  })

  test('no now tick once the window has reset, or before it starts', () => {
    expect(text(chartFrame(flat, RESET + H, 60)).join('')).not.toContain('⠃')
    expect(text(chartFrame(flat, START - H, 60)).join('')).not.toContain('⠃')
  })
})

describe('text fallback', () => {
  test('a sparkline of the record, dots for the time to come', () => {
    const line = sparkline(log([[H, 50], [2 * H, 100]]), START + 2.5 * H, 10)
    expect(line).toHaveLength(10)
    expect(line.slice(5)).toBe('·····')
    expect(line[4]).toBe('█')
  })

  test('with no reading the words say why', () => {
    expect(summaryLines(null, 0)).toEqual([NO_READING])
    expect(NO_READING).toBe('No 5-hour usage reading yet. It appears after the first API response, and only on a subscription.')
  })

  test('durations', () => {
    expect(duration(0)).toBe('<1m')
    expect(duration(12 * M)).toBe('12m')
    expect(duration(2 * H + 5 * M)).toBe('2h 05m')
  })
})

describe('stored log validation', () => {
  test('parseLog checks every field, clamps percentages and cleans labels', () => {
    const good = { id: 'x:1', runId: 1, label: 'main', startedAt: 5, startPct: 150, endedAt: null, endPct: null, verdict: null }
    const parsed = parseLog({
      resetsAt: 10,
      samples: [{ t: 3, pct: 120 }, { t: Infinity, pct: 1 }, { t: 1, pct: NaN }, { t: 2, pct: -4 }, null],
      marks: [
        good,
        { ...good, id: 7 },
        { ...good, startedAt: NaN },
        { ...good, runId: -1 },
        { ...good, runId: 1.5 },
        { ...good, runId: 2 ** 60 },
        { ...good, endedAt: 'x' },
        { ...good, endedAt: undefined },
        { ...good, startPct: Infinity },
        { ...good, verdict: 'MAYBE' },
        { ...good, label: 3 },
        { ...good, seenAt: 'x' },
        { ...good, session: 5 },
        { ...good, id: 'x:2', label: 'héllo\n' + 'a'.repeat(80), verdict: 'INCOMPLETE', session: 's1', seenAt: 6 },
      ],
    })
    expect(parsed?.samples).toEqual([{ t: 2, pct: 0 }, { t: 3, pct: 100 }])
    expect(parsed?.marks.map(m => m.id)).toEqual(['x:1', 'x:2'])
    expect(parsed?.marks[0]?.startPct).toBe(100)
    expect(parsed?.marks[1]?.label).toBe('h?llo?' + 'a'.repeat(54))
    expect(parsed?.marks[1]).toMatchObject({ session: 's1', seenAt: 6, verdict: 'INCOMPLETE' })
    expect(parseLog({ resetsAt: Infinity, samples: [], marks: [] })).toBeNull()
    expect(parseLog({ resetsAt: NaN, samples: [], marks: [] })).toBeNull()
  })
})

describe('sessions and stale marks', () => {
  function liveRun(at: number): Run[] {
    return addSpawn([], { agentId: 'a', type: 'grumpy-security-nag', parentId: null, parentLabel: 'main', at }).runs
  }

  test('a session tags its marks, refreshes seenAt, and closes its own marks whose run is gone', () => {
    const runs = liveRun(START + H)
    let l = markRuns(log([[H, 30]]), runs, START + H, 'me')
    expect(l.marks[0]).toMatchObject({ session: 'me', seenAt: START + H, endedAt: null })
    l = markRuns(l, runs, START + H + 2 * M, 'me')
    expect(l.marks[0]?.seenAt).toBe(START + H + 2 * M)
    l = record(l, { pct: 33, resetsAt: RESET }, START + H + 3 * M)
    l = markRuns(l, [], START + H + 4 * M, 'me')
    expect(l.marks[0]).toMatchObject({ endedAt: START + H + 4 * M, endPct: 33, verdict: null })
  })

  test('without a session, marks of runs gone from the list stay open (old behaviour)', () => {
    const l = markRuns(log([[H, 30]]), liveRun(START + H), START + H)
    expect(markRuns(l, [], START + 2 * H)).toBe(l)
  })

  test("another session's marks are never written, are labelled, and are shown ended once stale", () => {
    const foreign = { id: 'y:9', runId: 9, label: 'main', startedAt: START + H, startPct: 30, endedAt: null, endPct: null, verdict: null, session: 'them', seenAt: START + H + 5 * M }
    const l = log([[H, 30]], [foreign])
    expect(markRuns(l, [], START + 2 * H, 'me')).toBe(l)
    expect(summaryLines(l, START + H + 10 * M, 3, 'me')).toContain('Run 9 · main (other session): running 10m from 30%, +0 so far.')
    expect(marksForDisplay(l, START + 2 * H, 'me')[0]).toMatchObject({ endedAt: START + H + 5 * M, isStale: true, isForeign: true })
    expect(summaryLines(l, START + 2 * H, 3, 'me')).toContain('Run 9 · main (other session): no word from it for 55m, so shown as ended after 5m.')
    expect(l.marks[0]?.endedAt).toBeNull()
  })

  test('a span of another session is dashed, says so where it fits, and every span stays in bounds', () => {
    const m = { id: 'y:12', runId: 12, label: 'main', startedAt: START + H, startPct: 20, endedAt: START + 4 * H, endPct: 45, verdict: 'APPROVE' as const, session: 'them' }
    const rows = text(chartFrame(log([[H, 20], [2 * H, 45]], [m]), START + 4 * H, 80, PLOT_ROWS, 'me'))
    expect(rows[PLOT_ROWS]).toContain('12 other session')
    expect(rows[PLOT_ROWS]).toContain('╌')
    const wide = { ...m, id: 'z:123456789', runId: 123456789, startedAt: RESET - M, endedAt: RESET + H }
    for (const columns of [25, 40]) {
      const frame = chartFrame(log([[H, 20]], [m, wide]), START + 4 * H, columns, PLOT_ROWS, 'me')
      expect(atob(frame.cells).length).toBe(frame.columns * frame.rows * 12)
      for (const row of text(frame)) {
        expect(row.length).toBe(frame.columns)
        expect(row).toMatch(/^[\x20-\x7e─│├┤╌⠀-⣿]*$/)
      }
    }
  })

  test('every chart colour reaches 3:1 on the dark and mid-grey backgrounds', () => {
    for (const rgb of CHART_RGB) {
      expect(contrast(rgb, 0x666666)).toBeGreaterThanOrEqual(3)
      expect(contrast(rgb, 0x1e1e1e)).toBeGreaterThanOrEqual(3)
    }
  })

  test('a span with an unknown verdict is the quiet colour', () => {
    const m = { id: 'q:5', runId: 5, label: 'main', startedAt: START + H, startPct: 20, endedAt: START + 2 * H, endPct: 45, verdict: 'MAYBE' as unknown as 'APPROVE' }
    const frame = chartFrame(log([[H, 20]], [m]), START + 2 * H, 60)
    const view = new DataView(Uint8Array.from(atob(frame.cells), c => c.charCodeAt(0)).buffer)
    const col = (text(frame)[PLOT_ROWS] ?? '').indexOf('├')
    expect(col).toBeGreaterThan(0)
    expect(view.getUint32((PLOT_ROWS * frame.columns + col) * 12 + 4, true)).toBe(QUIET_RGB)
  })
})
