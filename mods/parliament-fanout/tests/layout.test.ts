import { describe, expect, test } from 'claude-code/testing'

import type { Attempt, Member, Run, UsageLog, Verdict } from '../types'
import { CHART_EXTRA_ROWS, PLOT_ROWS, summaryLines } from '../hooks/burnup'
import { SLOT_COLUMNS, gridSize } from '../hooks/ghosts'
import { EMPTY_LINES, FOOTER, burnupWordRows, halfWidth, paneRows, wantedRowsFor, warningsFor, wrappedRows } from '../hooks/layout'
import { sessionKey } from '../hooks/usage'

// Cells the footer's Clear button takes (layout.ts FOOTER_BUTTON) and the inline
// frame's border (FRAME_COLUMNS): private there, restated here on purpose so a
// change to either is a visible test change.
const FOOTER_BUTTON = 8
const FRAME_COLUMNS = 4
const MAX_WANTED_ROWS = 60

function member(type: string, attempts: Partial<Attempt>[], isFloor = type === 'grumpy-security-nag' || type === 'grumpy-code-reviewer'): Member {
  return {
    type,
    isFloor,
    attempts: attempts.map((a, i) => ({ agentId: `${type}-${i}`, kind: i === 0 ? 'first' : 'redispatch', status: 'done', verdict: null, durationMs: 1000, ...a })),
    isDoubleDispatched: false,
  }
}

function done(type: string, verdict: Verdict): Member {
  return member(type, [{ status: 'done', verdict }])
}

function run(members: Member[], id = 1): Run {
  return { id, parentId: 'council', parentLabel: 'senior-council', members }
}

/** Both core floor members reported: a run that warns about nothing. */
function clean(): Run {
  return run([done('grumpy-security-nag', 'APPROVE'), done('grumpy-code-reviewer', 'APPROVE-WITH-NOTES')])
}

/** A run with no floor dispatched at all: it warns. */
function floorless(): Run {
  return run([done('grumpy-testing-tyrant', 'APPROVE')])
}

const WIDE = 400
const base = { members: 3, ghostRows: 0, warnings: [] as string[], earlier: 0, words: null, columns: WIDE }

describe('wrappedRows', () => {
  test('one row for text that fits, and for empty text', () => {
    expect(wrappedRows('abc', 10)).toBe(1)
    expect(wrappedRows('', 10)).toBe(1)
    expect(wrappedRows('a'.repeat(10), 10)).toBe(1)
  })

  test('wraps at the width', () => {
    expect(wrappedRows('a'.repeat(11), 10)).toBe(2)
    expect(wrappedRows('a'.repeat(100), 40)).toBe(3)
  })

  test('a zero or negative width is treated as one column, never a division by zero', () => {
    expect(wrappedRows('abcd', 0)).toBe(4)
    expect(wrappedRows('abcd', -5)).toBe(4)
  })
})

describe('burnupWordRows', () => {
  test('the gap and heading, then each line wrapped', () => {
    expect(burnupWordRows([], 80)).toBe(2)
    expect(burnupWordRows(['short', 'a'.repeat(81)], 80)).toBe(2 + 1 + 2)
  })
})

describe('paneRows', () => {
  test('no run: the empty lines alone, wrapped', () => {
    expect(paneRows({ ...base, members: null })).toBe(EMPTY_LINES.length)
    const narrow = 30
    const expected = EMPTY_LINES.reduce((n, l) => n + Math.ceil(l.length / narrow), 0)
    expect(paneRows({ ...base, members: null, columns: narrow })).toBe(expected)
    expect(expected).toBeGreaterThan(EMPTY_LINES.length)
  })

  test('no run still counts the burn-up words when they are drawn', () => {
    const words = ['one', 'two']
    expect(paneRows({ ...base, members: null, words })).toBe(EMPTY_LINES.length + 2 + 2)
  })

  test('no run ignores the run-only terms', () => {
    const plain = paneRows({ ...base, members: null })
    expect(paneRows({ ...base, members: null, ghostRows: 9, warnings: ['w'], earlier: 4 })).toBe(plain)
  })

  test('a run: header, members, footer margin and footer', () => {
    expect(paneRows(base)).toBe(1 + 3 + 1 + wrappedRows(FOOTER, WIDE - FOOTER_BUTTON))
    expect(paneRows(base)).toBe(1 + 3 + 1 + 1)
  })

  test('each member is one row', () => {
    expect(paneRows({ ...base, members: 7 }) - paneRows(base)).toBe(4)
    expect(paneRows({ ...base, members: 0 })).toBe(paneRows(base) - 3)
  })

  test('ghost rows are added as given', () => {
    expect(paneRows({ ...base, ghostRows: 18 }) - paneRows(base)).toBe(18)
  })

  test('each warning is counted, wrapped', () => {
    expect(paneRows({ ...base, warnings: ['a', 'b'] }) - paneRows(base)).toBe(2)
    expect(paneRows({ ...base, warnings: ['a'.repeat(100)], columns: 40 }) - paneRows({ ...base, columns: 40 })).toBe(3)
  })

  test('earlier runs add their rows plus one margin, and nothing when there are none', () => {
    expect(paneRows({ ...base, earlier: 0 })).toBe(paneRows(base))
    expect(paneRows({ ...base, earlier: 1 }) - paneRows(base)).toBe(2)
    expect(paneRows({ ...base, earlier: 4 }) - paneRows(base)).toBe(5)
  })

  test('the burn-up adds its margin, heading and wrapped words; null words add nothing', () => {
    const words = ['a'.repeat(50), 'b']
    expect(paneRows({ ...base, words, columns: 40 }) - paneRows({ ...base, columns: 40 })).toBe(2 + 2 + 1)
    expect(paneRows({ ...base, words: [] }) - paneRows(base)).toBe(2)
  })

  test('the footer wraps at the width less the Clear button', () => {
    const columns = 40
    const footer = Math.ceil(FOOTER.length / (columns - FOOTER_BUTTON))
    expect(footer).toBeGreaterThan(1)
    expect(paneRows({ ...base, columns })).toBe(1 + 3 + 1 + footer)
  })

  test('every term together is the sum of the terms', () => {
    const columns = 50
    const warnings = ['w'.repeat(120)]
    const words = ['x'.repeat(60)]
    const expected = 1 + 9 + 3 + Math.ceil(120 / columns) + (1 + 2) + (2 + Math.ceil(60 / columns)) + 1 + Math.ceil(FOOTER.length / (columns - FOOTER_BUTTON))
    expect(paneRows({ members: 3, ghostRows: 9, warnings, earlier: 2, words, columns })).toBe(expected)
  })
})

describe('warningsFor', () => {
  test('a clean run with its floor warns about nothing', () => {
    expect(warningsFor(clean())).toEqual([])
  })

  test('a live run warns about nothing yet', () => {
    expect(warningsFor(run([member('grumpy-security-nag', [{ status: 'working' }]), member('grumpy-code-reviewer', [{ status: 'working' }])]))).toEqual([])
  })

  test('a member with no verdict and no re-dispatch is owed one', () => {
    const warnings = warningsFor(run([done('grumpy-security-nag', 'APPROVE'), member('grumpy-code-reviewer', [{ status: 'non-reporting' }])]))
    expect(warnings).toHaveLength(1)
    expect(warnings[0]).toMatch(/^No verdict yet from grumpy-code-reviewer: .*re-dispatch \(B2\)\.$/)
  })

  test('a floor never dispatched is named, with the worst member that did report', () => {
    const warnings = warningsFor(floorless())
    expect(warnings).toContain('Floor not dispatched: grumpy-security-nag, grumpy-code-reviewer.')
    expect(warnings).toContain('The members that did report: worst APPROVE. It cannot stand in for the floor.')
  })

  test('a non-floor member silent after its re-dispatch is listed as dropped', () => {
    const silent = member('grumpy-testing-tyrant', [{ status: 'non-reporting' }, { status: 'failed' }])
    const warnings = warningsFor(run([done('grumpy-security-nag', 'APPROVE'), done('grumpy-code-reviewer', 'APPROVE'), silent]))
    expect(warnings).toEqual(['Dropped after re-dispatch: grumpy-testing-tyrant'])
  })

  test('a floor member silent after its re-dispatch warns, and names the dropped non-floor members', () => {
    const floorSilent = member('grumpy-security-nag', [{ status: 'non-reporting' }, { status: 'non-reporting' }])
    const other = member('grumpy-testing-tyrant', [{ status: 'failed' }, { status: 'failed' }])
    const warnings = warningsFor(run([floorSilent, done('grumpy-code-reviewer', 'REJECT'), other]))
    expect(warnings).toContain('The members that did report: worst REJECT. It cannot stand in for the floor.')
    expect(warnings).toContain('Dropped after re-dispatch: grumpy-testing-tyrant')
  })
})

describe('wantedRowsFor', () => {
  const stores = (list: Run[], extra: Partial<{ isPlain: boolean; log: UsageLog | null; checkedAt: number }> = {}) => ({
    list,
    isPlain: true,
    log: null,
    checkedAt: 0,
    ...extra,
  })
  const columnsAt = (terminal: number | null) => Math.max(SLOT_COLUMNS, (terminal ?? 80) - FRAME_COLUMNS)

  test('no runs: the empty lines and the burn-up words', () => {
    const columns = columnsAt(80)
    expect(wantedRowsFor(stores([]), 80, 5)).toEqual({
      rows: paneRows({ members: null, ghostRows: 0, warnings: [], earlier: 0, words: summaryLines(null, 0, 3, sessionKey()), columns }),
    })
  })

  test('counts the newest run\'s warnings, the same rows paneRows counts', () => {
    const r = floorless()
    const warnings = warningsFor(r)
    expect(warnings.length).toBeGreaterThan(0)
    const columns = columnsAt(80)
    const parts = { members: 5, ghostRows: 0, earlier: 0, words: summaryLines(null, 0, 3, sessionKey()), columns }
    const withWarnings = paneRows({ ...parts, warnings })
    const without = paneRows({ ...parts, warnings: [] })
    expect(withWarnings).toBeGreaterThan(without)
    expect(wantedRowsFor(stores([r]), 80, 5).rows).toBe(withWarnings)
  })

  test('a run that warns asks for more rows than the same-sized run that does not, by the wrapped warnings', () => {
    const terminal = 40
    const columns = columnsAt(terminal)
    const warned = floorless()
    const cleanRun = clean()
    const extra = warningsFor(warned).reduce((n, w) => n + wrappedRows(w, columns), 0)
    // clean() has two members, floorless() one: pin both to the same count with minMembers.
    const a = wantedRowsFor(stores([warned]), terminal, 2).rows
    const b = wantedRowsFor(stores([cleanRun]), terminal, 2).rows
    expect(a - b).toBe(extra)
    expect(extra).toBeGreaterThan(warningsFor(warned).length)
  })

  test('a run still filling counts at least minMembers members; a bigger run counts its own', () => {
    const r = clean()
    expect(wantedRowsFor(stores([r]), 80, 5).rows - wantedRowsFor(stores([r]), 80, 2).rows).toBe(3)
    expect(wantedRowsFor(stores([r]), 80, 0).rows).toBe(wantedRowsFor(stores([r]), 80, 2).rows)
  })

  test('earlier runs are counted, the newest is the one drawn', () => {
    const one = wantedRowsFor(stores([clean()]), 80, 2).rows
    expect(wantedRowsFor(stores([clean(), clean(), clean()]), 80, 2).rows - one).toBe(1 + 2)
  })

  test('ghost rows are counted unless plain', () => {
    const r = clean()
    const columns = columnsAt(80)
    const plain = wantedRowsFor(stores([r], { isPlain: true }), 80, 2).rows
    const ghosts = wantedRowsFor(stores([r], { isPlain: false }), 80, 2).rows
    expect(ghosts - plain).toBe(gridSize(2, columns).rows)
  })

  test('the chart\'s full height is added when there are samples, it fits and the pane is not plain', () => {
    const now = Date.UTC(2026, 9, 7, 12)
    const log: UsageLog = { resetsAt: now + 3_600_000, samples: [{ t: now - 600_000, pct: 10 }, { t: now, pct: 20 }], marks: [] }
    const empty: UsageLog = { ...log, samples: [] }
    const r = clean()
    const terminal = 200
    const columns = columnsAt(terminal)
    const ghosts = gridSize(2, columns).rows
    const withChart = wantedRowsFor(stores([r], { isPlain: false, log, checkedAt: now }), terminal, 2).rows
    const words = summaryLines(log, now, 3, sessionKey())
    const expected = paneRows({ members: 2, ghostRows: ghosts, warnings: [], earlier: 0, words, columns }) + PLOT_ROWS + CHART_EXTRA_ROWS
    expect(withChart).toBe(Math.min(MAX_WANTED_ROWS, expected))
    const plain = wantedRowsFor(stores([r], { isPlain: true, log, checkedAt: now }), terminal, 2).rows
    expect(plain).toBe(paneRows({ members: 2, ghostRows: 0, warnings: [], earlier: 0, words, columns }))
    const noSamples = wantedRowsFor(stores([r], { isPlain: false, log: empty, checkedAt: now }), terminal, 2).rows
    const emptyWords = summaryLines(empty, now, 3, sessionKey())
    expect(noSamples).toBe(paneRows({ members: 2, ghostRows: ghosts, warnings: [], earlier: 0, words: emptyWords, columns }))
  })

  test('the request is capped', () => {
    expect(wantedRowsFor(stores([clean()]), 80, 500)).toEqual({ rows: MAX_WANTED_ROWS })
    expect(wantedRowsFor(stores([clean()]), 80, 2).rows).toBeLessThanOrEqual(MAX_WANTED_ROWS)
  })

  test('an unknown terminal is measured as 80 columns; a tiny one never below one slot', () => {
    const r = floorless()
    expect(wantedRowsFor(stores([r]), null, 2)).toEqual(wantedRowsFor(stores([r]), 80, 2))
    const tiny = wantedRowsFor(stores([r]), 1, 2).rows
    const warnings = warningsFor(r)
    const expected = paneRows({ members: 2, ghostRows: 0, warnings, earlier: 0, words: summaryLines(null, 0, 3, sessionKey()), columns: SLOT_COLUMNS })
    expect(tiny).toBe(Math.min(MAX_WANTED_ROWS, expected))
  })
})

describe('halfWidth', () => {
  test('nothing when the width is unknown', () => {
    expect(halfWidth(null)).toEqual({})
  })

  test('half the terminal, rounded down', () => {
    expect(halfWidth(200)).toEqual({ columns: 100 })
    expect(halfWidth(121)).toEqual({ columns: 60 })
  })

  test('never below the minimum dock of 30', () => {
    expect(halfWidth(61)).toEqual({ columns: 30 })
    expect(halfWidth(40)).toEqual({ columns: 30 })
    expect(halfWidth(0)).toEqual({ columns: 30 })
  })
})
