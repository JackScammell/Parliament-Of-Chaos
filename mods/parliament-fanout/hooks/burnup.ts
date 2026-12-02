// The five-hour usage window as a burn-up: the readings this mod recorded
// (no usage history API exists), a projection to the reset at the current
// burn rate, and each fan-out run's span. Pure: every function takes `now`.
//
// A barrel: the work lives in three modules, imported in one direction only
// (chart -> forecast -> usagelog -> tally), and every importer keeps reading
// these names from here.
//   usagelog.ts  the store: format, validation, cross-session merge, run marks
//   forecast.ts  the reading over time, the burn rate and projection, the words
//   chart.ts     the braille chart, the sparkline, and the chart's colours

import type { DisplayMark } from './usagelog'
import {
  LABEL_MAX,
  SEEN_EVERY_MS,
  STALE_MARK_MS,
  WINDOW_MS,
  cleanLabel,
  current,
  fiveHour,
  markRuns,
  marksForDisplay,
  marksInWindow,
  mergeLogs,
  parseLog,
  record,
  upsertMark,
} from './usagelog'
import type { Burn } from './forecast'
import { MIN_RATE_SPAN_MS, NO_READING, burn, duration, summaryLines, valueAt } from './forecast'
import {
  CHART_EXTRA_ROWS,
  CHART_RGB,
  FILL_RGB,
  GUTTER,
  LINE_RGB,
  MIN_PLOT,
  MIN_PLOT_ROWS,
  PLOT_ROWS,
  QUIET_RGB,
  chartFits,
  chartFrame,
  plotRowsFor,
  sparkline,
} from './chart'

export type { Burn, DisplayMark }
export {
  // usagelog.ts
  LABEL_MAX,
  SEEN_EVERY_MS,
  STALE_MARK_MS,
  WINDOW_MS,
  cleanLabel,
  current,
  fiveHour,
  markRuns,
  marksForDisplay,
  marksInWindow,
  mergeLogs,
  parseLog,
  record,
  upsertMark,
  // forecast.ts
  MIN_RATE_SPAN_MS,
  NO_READING,
  burn,
  duration,
  summaryLines,
  valueAt,
  // chart.ts
  CHART_EXTRA_ROWS,
  CHART_RGB,
  FILL_RGB,
  GUTTER,
  LINE_RGB,
  MIN_PLOT,
  MIN_PLOT_ROWS,
  PLOT_ROWS,
  QUIET_RGB,
  chartFits,
  chartFrame,
  plotRowsFor,
  sparkline,
}
