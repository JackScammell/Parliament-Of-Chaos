import { printable } from './tally'

// What a failed view press tells the person. Pure, so the tests can feed it
// the errors each engine throws.

/** What a press toasts when the engine has no `ui.view` (before Claude Code 2.1.300). */
export const VIEW_NEEDS_VERSION = "Showing an agent's transcript needs Claude Code 2.1.300 or later."

/** A thrown value's message, or the value as text. */
function errorText(error: unknown): string {
  if (typeof error === 'object' && error !== null && 'message' in error && typeof error.message === 'string') return error.message
  return String(error)
}

/**
 * Whether a `$.ui.view` call failed because the engine has no `ui.view`: the
 * call is not a function, or nothing answers the event. Other failures are not
 * a version problem, and an upgrade would not help.
 */
export function isMissingView(error: unknown): boolean {
  const text = errorText(error)
  return /ui\.view/.test(text) && /no implementation|not an event|not a function|is undefined/.test(text)
}

/**
 * Whether an engine release (`2.1.290`, `2.1.290-dev`) comes before `ui.view`
 * (2.1.300); null when the release is unknown or not spelled as one.
 */
export function predatesView(base: string | undefined): boolean | null {
  const parts = /^(\d+)\.(\d+)\.(\d+)/.exec(base ?? '')
  if (parts === null) return null
  const major = Number(parts[1])
  const minor = Number(parts[2])
  const patch = Number(parts[3])
  if (major !== 2) return major < 2
  if (minor !== 1) return minor < 1
  return patch < 300
}

/**
 * The toast for a `$.ui.view` call that threw: the version it needs, or the
 * failure as it is. The engine's release (`base`, from `$.session.version`)
 * decides first, so the upgrade note does not hang on how an engine words the
 * error. The error's wording decides only when the release is unknown, or on a
 * newer engine where nothing answers the event.
 */
export function viewFailureMessage(error: unknown, base?: string): string {
  if (predatesView(base) === true || isMissingView(error)) return VIEW_NEEDS_VERSION
  return `Cannot show that agent's transcript: ${printable(errorText(error))}`
}
