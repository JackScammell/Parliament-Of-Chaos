// Parliament of Chaos: the loader of the pure part of quest.js (#349).
//
// quest.js is a workflow script, so no module can import it. loadPure reads the quest.js beside
// this file, takes the text above the "quest main" marker line, and returns the names asked for.
// quest_batch.mjs, quest_merge.mjs, charter_check.mjs and scripts/ci/quest_harness.mjs use it, so none
// keeps a copy of a rule. scripts/ci/trial_fixture.sh has its own short copy of the load code: change both.
import { readFileSync } from 'node:fs'

const SCRIPT = new URL('./quest.js', import.meta.url)
const MARKER = '// ---- quest main ----'

// A missing marker throws with code NO_MARKER, so a caller does not match the message text.
// names: identifiers that quest.js declares above the marker. They come from our own code, never from input.
export function loadPure(names) {
  const text = readFileSync(SCRIPT, 'utf8')
  const at = text.indexOf(MARKER)
  if (at < 0) throw Object.assign(new Error('quest.js has no quest main marker'), { code: 'NO_MARKER' })
  const above = text.slice(0, at).replace('export const meta', 'const meta')
  return new Function(`${above}\nreturn { ${names.join(', ')} }`)()
}
