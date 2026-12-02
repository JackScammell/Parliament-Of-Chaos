// The burn-up drawn: the braille chart as one terminal Raster, the one-line
// sparkline for surfaces with no Raster, and the chart's colours. Pure: every
// function takes `now`.

import type { RunMark, UsageLog, Verdict } from '../types'
import { DEFAULT, encodeCells } from './ghosts'
import { burn, valueAt } from './forecast'
import { WINDOW_MS, marksForDisplay } from './usagelog'

/** Cells left of the plot for the percent labels: `100%┤`. */
export const GUTTER = 5
/** The narrowest plot worth drawing, in cells. */
export const MIN_PLOT = 20
/** The plot's rows: the most drawn, and the default. */
export const PLOT_ROWS = 8
/** The fewest plot rows worth drawing (100%, 50% and 0% each get one). */
export const MIN_PLOT_ROWS = 3
/** Rows the chart draws beneath its plot: the run spans and the hours. */
export const CHART_EXTRA_ROWS = 2

const SPACE = 0x20
const BRAILLE = 0x2800
// WCAG contrast against #1e1e1e / #666666 / #ffffff. No colour reaches 3:1 on
// both #666666 and #ffffff: the first needs relative luminance >= 0.499, the
// second <= 0.300. These pick the dark backgrounds (the user's #666666 among
// them); on white each is about 1.3 to 1.9:1, an accepted miss. The chart has
// its own colours: the ghosts' ORANGE, GREY and verdict hues are too dark on
// #666666 (ORANGE 1.84, GREY 1.34).
/** The now tick: #c4c4c4, 9.56 / 3.29 / 1.74. */
const NOW_RGB = 0xc4c4c4
/** `⠃`: the now tick on the hours row, a short braille stroke. */
const NOW_TICK = 0x2803
/** A live run's span: #a3c8ff, 9.74 / 3.35 / 1.71. */
const LIVE_RGB = 0xa3c8ff
/** The dotted lines (the inferred climb and the projection): #c4c4c4, 9.56 / 3.29 / 1.74. */
const DOTTED_RGB = 0xc4c4c4
/** The recorded usage line: a lighter orange, #ffb366, 9.44 / 3.25 / 1.77. */
export const LINE_RGB = 0xffb366
/**
 * The fill under the recorded line, as cell backgrounds: a paler tint of the
 * line, #ffd2a6, 11.92 / 4.11 / 1.40. Backgrounds fill their cell exactly, so
 * the area is seam-free where glyphs (drawn from the font) would not be. No
 * fill can reach 3:1 against the line and 3:1 on #666666 at once (the line is
 * itself only 3.25 there), so the line never sits on the fill: a filled cell
 * is always blank and wholly below the line's lowest cell, and the line keeps
 * the terminal background. Against the line the tint is 1.26:1, told apart by
 * lightness and saturation rather than contrast.
 */
export const FILL_RGB = 0xffd2a6
/** A span with no verdict, INCOMPLETE, or anything unrecognised: a quiet warm stone, #c8bca4, 8.88 / 3.06 / 1.88. */
export const QUIET_RGB = 0xc8bca4
/** Ended spans by verdict: lighter tints of the ghosts' hues. REJECT leans pink to stay apart from the orange line. */
const SPAN_RGB: Record<Verdict, number> = {
  APPROVE: 0x8fe39a, // #8fe39a, 10.81 / 3.72 / 1.54
  'NO-FINDINGS': 0x8fe39a, // as APPROVE
  'APPROVE-WITH-NOTES': 0xffd97a, // #ffd97a, 12.27 / 4.23 / 1.36
  REJECT: 0xffa6b4, // #ffa6b4, 9.02 / 3.11 / 1.85
}
/** Every colour the chart draws with, for the contrast test. */
export const CHART_RGB: readonly number[] = [NOW_RGB, LIVE_RGB, DOTTED_RGB, LINE_RGB, FILL_RGB, QUIET_RGB, ...Object.values(SPAN_RGB)]
/** `─`, and `╌` for a span of another session. */
const BAR = 0x2500
const FOREIGN_BAR = 0x254c

const SPARK = ['▁', '▂', '▃', '▄', '▅', '▆', '▇', '█']

/** A one-line text burn-up for surfaces with no Raster: the record, then `·` for the time still to come. */
export function sparkline(log: UsageLog, now: number, width = 30): string {
  const start = log.resetsAt - WINDOW_MS
  let out = ''
  for (let i = 0; i < width; i++) {
    const t = start + ((i + 1) * WINDOW_MS) / width
    if (t - WINDOW_MS / width >= now) {
      out += '·'
      continue
    }
    const v = valueAt(log, Math.min(t, now))
    out += SPARK[Math.min(SPARK.length - 1, Math.floor((v / 100) * SPARK.length))]
  }

  return out
}

// The plot, in braille dots: each cell is 2 dots across and 4 down.
const DOT = [
  [0x01, 0x08],
  [0x02, 0x10],
  [0x04, 0x20],
  [0x40, 0x80],
] as const

/** Layers, lowest first: a cell takes the colour of the highest layer with a dot in it. */
type Layer = 0 | 1 | 2 | 3

type Canvas = { width: number; height: number; bits: number[]; layer: number[]; rgb: number[] }

function canvas(cells: number, rows: number): Canvas {
  const n = cells * rows
  return { width: cells * 2, height: rows * 4, bits: Array(n).fill(0), layer: Array(n).fill(-1), rgb: Array(n).fill(DEFAULT) }
}

function dot(c: Canvas, x: number, y: number, layer: Layer, rgb: number): void {
  const xi = Math.round(x)
  const yi = Math.round(y)
  if (xi < 0 || yi < 0 || xi >= c.width || yi >= c.height) return
  const cell = Math.floor(yi / 4) * (c.width / 2) + Math.floor(xi / 2)
  c.bits[cell] = (c.bits[cell] ?? 0) | (DOT[yi % 4]?.[xi % 2] ?? 0)
  if (layer >= (c.layer[cell] ?? -1)) {
    c.layer[cell] = layer
    c.rgb[cell] = rgb
  }
}

/** A straight line of dots; `gap` 2 draws every other dot. */
function line(c: Canvas, x0: number, y0: number, x1: number, y1: number, layer: Layer, rgb: number, gap = 1): void {
  const steps = Math.max(1, Math.ceil(Math.max(Math.abs(x1 - x0), Math.abs(y1 - y0))))
  for (let i = 0; i <= steps; i += gap) dot(c, x0 + ((x1 - x0) * i) / steps, y0 + ((y1 - y0) * i) / steps, layer, rgb)
}

function runRgb(mark: RunMark): number {
  if (mark.endedAt === null) return LIVE_RGB
  if (mark.verdict === null || mark.verdict === 'INCOMPLETE') return QUIET_RGB
  // Quiet for anything not a verdict, should one reach here unvalidated.
  return (SPAN_RGB as Record<string, number | undefined>)[mark.verdict as Verdict] ?? QUIET_RGB
}

function cellsOfText(text: string, rgb = DEFAULT): number[] {
  const words: number[] = []
  for (const ch of text) {
    const code = ch.codePointAt(0) ?? SPACE
    words.push(code >= 0x20 && code < 0x7f ? code : 0x3f, rgb, DEFAULT)
  }
  return words
}

/** Whether `columns` holds the gutter and a plot worth drawing. */
export function chartFits(columns: number): boolean {
  return columns >= GUTTER + MIN_PLOT
}

/**
 * The plot rows that fit in `rows` free rows (the chart also takes its span and
 * hours rows): up to `PLOT_ROWS`, or null when not even `MIN_PLOT_ROWS` fit.
 */
export function plotRowsFor(rows: number): number | null {
  const plot = Math.min(PLOT_ROWS, Math.floor(rows) - CHART_EXTRA_ROWS)
  return Number.isFinite(plot) && plot >= MIN_PLOT_ROWS ? plot : null
}

/**
 * The burn-up as one terminal Raster: `plotRows` rows of braille plot (clamped
 * to `MIN_PLOT_ROWS`..`PLOT_ROWS`) with a percent gutter, 0% always on its last
 * row, then a row of run spans (`├─3─┤`), each run's start its `├` tick, then
 * the hours into the window with a `⠃` tick at now. Recorded line solid; the
 * climb inferred from 0 at the window's start and the projection to the reset
 * dotted, with no projection while the rate is unknown or the window is full.
 * The area under the recorded line, first reading to now, is filled with
 * `FILL_RGB` cell backgrounds (see there); the inferred climb is not.
 * No vertical rules cross the plot. With `session`, another session's span is
 * dashed (`╌`) and reads "<id> other session" where it fits; marks gone stale
 * are drawn ended (see `marksForDisplay`).
 */
export function chartFrame(
  log: UsageLog,
  now: number,
  columns: number,
  plotRows: number = PLOT_ROWS,
  session?: string,
): { columns: number; rows: number; cells: string } {
  const width = Math.min(512, Math.max(GUTTER + MIN_PLOT, columns))
  const plot = width - GUTTER
  const rows = Math.min(PLOT_ROWS, Math.max(MIN_PLOT_ROWS, Math.floor(Number.isFinite(plotRows) ? plotRows : PLOT_ROWS)))
  const c = canvas(plot, rows)
  const start = log.resetsAt - WINDOW_MS
  const x = (t: number) => ((Math.min(log.resetsAt, Math.max(start, t)) - start) / WINDOW_MS) * (c.width - 1)
  const y = (pct: number) => (1 - Math.min(100, Math.max(0, pct)) / 100) * (c.height - 1)
  const marks = marksForDisplay(log, now, session)

  // The record: inferred from 0 at the window's start, then flat between readings, out to now.
  const samples = log.samples.filter(s => s.t <= now)
  const first = samples[0]
  if (first !== undefined && first.t > start) line(c, x(start), y(0), x(first.t), y(first.pct), 2, DOTTED_RGB, 2)
  samples.forEach((s, i) => {
    const nextT = samples[i + 1]?.t ?? Math.min(now, log.resetsAt)
    line(c, x(s.t), y(s.pct), x(nextT), y(s.pct), 3, LINE_RGB)
    const after = samples[i + 1]
    if (after !== undefined) line(c, x(after.t), y(s.pct), x(after.t), y(after.pct), 3, LINE_RGB)
  })

  // The projection at the current rate, to the reset or to 100%.
  const b = burn(log, now)
  if (b !== null && !b.isExpired && !b.isFull && b.atReset !== null && now >= start) {
    const endT = b.fullAt ?? log.resetsAt
    line(c, x(now), y(b.pct), x(endT), y(b.fullAt !== null ? 100 : b.atReset), 2, DOTTED_RGB, 2)
  }

  // The fill: solid backgrounds under the record, from the first reading to now.
  // The inferred climb before the first reading is a guess and stays unfilled,
  // as does the projection. In each cell column wholly inside that span, every
  // blank cell below the line's lowest cell is filled.
  const fill: boolean[] = Array(plot * rows).fill(false)
  if (first !== undefined) {
    const from = Math.round(x(first.t))
    const to = Math.round(x(Math.min(now, log.resetsAt)))
    for (let col = 0; col < plot; col++) {
      if (2 * col < from || 2 * col + 1 > to) continue
      let lowest = -1
      for (let r = 0; r < rows; r++) if (c.layer[r * plot + col] === 3) lowest = r
      if (lowest < 0) continue
      for (let r = lowest + 1; r < rows; r++) if ((c.bits[r * plot + col] ?? 0) === 0) fill[r * plot + col] = true
    }
  }

  const words: number[] = []
  for (let r = 0; r < rows; r++) {
    const label = r === 0 ? '100%┤' : r === rows - 1 ? '  0%┤' : r === Math.floor(rows / 2) ? ' 50%┤' : '    │'
    for (const ch of label) words.push(ch.codePointAt(0) ?? SPACE, DEFAULT, DEFAULT)
    for (let col = 0; col < plot; col++) {
      const i = r * plot + col
      const bits = c.bits[i] ?? 0
      if (fill[i] === true) words.push(SPACE, DEFAULT, FILL_RGB)
      else words.push(bits === 0 ? SPACE : BRAILLE + bits, c.rgb[i] ?? DEFAULT, DEFAULT)
    }
  }

  // Run spans: ├─id─┤, open-ended (─>) to now while live.
  const spans: { code: number; rgb: number }[] = Array.from({ length: plot }, () => ({ code: SPACE, rgb: DEFAULT }))
  const cellOf = (t: number) => Math.min(plot - 1, Math.floor(x(t) / 2))
  const put = (col: number, code: number, rgb: number) => {
    if (Number.isInteger(col) && col >= 0 && col < plot) spans[col] = { code, rgb }
  }
  for (const m of marks) {
    const a = cellOf(m.startedAt)
    const z = Math.max(a, cellOf(m.endedAt ?? now))
    const rgb = runRgb(m)
    for (let col = a; col <= z; col++) put(col, m.isForeign ? FOREIGN_BAR : BAR, rgb)
    put(a, a === z && m.endedAt !== null ? 0x2502 : 0x251c, rgb)
    if (z > a) put(z, m.endedAt === null ? 0x3e : 0x2524, rgb)
    const id = String(m.runId)
    const name = (m.isForeign ? [`${id} other session`, `${id} other`] : []).concat(id).find(t => z - a - 1 >= t.length)
    if (name !== undefined) {
      const mid = Math.floor((a + z - name.length + 1) / 2)
      ;[...name].forEach((ch, i) => put(mid + i, ch.codePointAt(0) ?? SPACE, rgb))
    }
  }
  words.push(...cellsOfText(' runs'.padEnd(GUTTER)))
  for (const s of spans) words.push(s.code, s.rgb, DEFAULT)

  // Hours into the window, with a quiet tick at now where no label sits.
  const axis = Array<string>(plot).fill(' ')
  for (let h = 0; h <= 5; h++) {
    const label = `${h}h`
    const at = Math.min(plot - label.length, Math.round(((h / 5) * (c.width - 1)) / 2))
    if (axis.slice(at, at + label.length + 1).every(ch => ch === ' ')) [...label].forEach((ch, i) => (axis[at + i] = ch))
  }
  words.push(...cellsOfText(' '.repeat(GUTTER)))
  const nowCell = now > start && now < log.resetsAt ? cellOf(now) : -1
  axis.forEach((ch, col) => {
    if (col === nowCell && ch === ' ') words.push(NOW_TICK, NOW_RGB, DEFAULT)
    else words.push(...cellsOfText(ch))
  })

  return { columns: width, rows: rows + CHART_EXTRA_ROWS, cells: encodeCells(words) }
}
