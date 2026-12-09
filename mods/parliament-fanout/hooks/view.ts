import { printable } from './tally'

// What a failed view press tells the person. Pure, so the tests can feed it
// the errors each engine throws.

/** The first Claude Code release with `ui.view`. The check and the toast both read it. */
export const VIEW_SINCE = '2.1.300'

/** A release's major, minor and patch numbers; null when it is not spelled as one. */
function releaseParts(release: string | undefined): [number, number, number] | null {
  const parts = /^(\d+)\.(\d+)\.(\d+)/.exec(release ?? '')
  if (parts === null) return null
  return [Number(parts[1]), Number(parts[2]), Number(parts[3])]
}

const VIEW_SINCE_PARTS = releaseParts(VIEW_SINCE) as [number, number, number]

/** What a press toasts when the engine has no `ui.view` (before VIEW_SINCE). */
export const VIEW_NEEDS_VERSION = `Showing an agent's transcript needs Claude Code ${VIEW_SINCE} or later.`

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
 * (VIEW_SINCE); null when the release is unknown or not spelled as one.
 */
export function predatesView(base: string | undefined): boolean | null {
  const parts = releaseParts(base)
  if (parts === null) return null
  const [major, minor, patch] = parts
  const [needMajor, needMinor, needPatch] = VIEW_SINCE_PARTS
  if (major !== needMajor) return major < needMajor
  if (minor !== needMinor) return minor < needMinor
  return patch < needPatch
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
