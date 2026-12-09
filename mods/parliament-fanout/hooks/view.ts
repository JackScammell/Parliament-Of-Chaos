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

/** The toast for a `$.ui.view` call that threw: the version it needs, or the failure as it is. */
export function viewFailureMessage(error: unknown): string {
  return isMissingView(error) ? VIEW_NEEDS_VERSION : `Cannot show that agent's transcript: ${printable(errorText(error))}`
}
