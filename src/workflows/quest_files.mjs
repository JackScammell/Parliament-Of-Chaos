// Parliament of Chaos: the private-file checks and writes that the quest helpers share (#346).
// commands/quest.md step 5 item 3 uses the same check: change them together.
import { lstatSync, renameSync, rmSync, writeFileSync } from 'node:fs'
import { basename, dirname, join } from 'node:path'

// A folder or a file that only this user can change. A symlink never passes.
export function checkOwn(path, what, kind) {
  let s
  try { s = lstatSync(path) } catch (e) { throw new Error(`${what} is missing: ${path}`) }
  const right = kind === 'dir' ? s.isDirectory() : s.isFile()
  if (!right || (process.getuid && s.uid !== process.getuid()) || (s.mode & 0o022) !== 0) throw new Error(`${what} is not private: ${path}`)
}

// Write through a temporary file in the same folder, so a stopped call never leaves half a file.
export function writeAtomic(file, text) {
  const tmp = join(dirname(file), `.${basename(file)}.${process.pid}.tmp`)
  rmSync(tmp, { force: true })
  try {
    writeFileSync(tmp, text, { flag: 'wx', mode: 0o600 })
    renameSync(tmp, file)
  } finally { rmSync(tmp, { force: true }) }
}
