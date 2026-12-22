#!/usr/bin/env node
// Parliament of Chaos: check a charter file with the rules of a quest (#349).
//
// Usage: node charter_check.mjs <file> [--all]
// Prints one "warning: <text>" line for each warning of resolveCharter (the real one, from quest.js),
// then "settings: <set> of <total> set". With --all, one "missing: <key>" line for each key that is
// not set. The last line and the exit code:
//   CHARTER ok                               0
//   CHARTER warnings=<w> missing=<m>         1
//   CHARTER error <usage|no-file|yaml|no-yaml-reader|no-marker|load>   2
// The YAML readers and their order are those of commands/quest.md step 2: python3 with PyYAML, then
// ruby. Safe loaders only: the file can be any local file.
import { spawnSync } from 'node:child_process'
import { readFileSync } from 'node:fs'
import { loadPure } from './quest_pure.mjs'

// A reader exits with this code when the fault is in the file. Another failure means "try the next".
const BAD_FILE = 4
const PYTHON = `
import sys
sys.path = [p for p in sys.path if p != '']
import json, yaml
try:
    print(json.dumps(yaml.safe_load(sys.stdin.buffer.read()) or {}, default=str, allow_nan=False))
except Exception:
    sys.exit(${BAD_FILE})
`
const RUBY = `
begin
  puts JSON.generate(YAML.safe_load(STDIN.read.force_encoding('UTF-8')) || {})
rescue StandardError, SystemStackError
  exit ${BAD_FILE}
end
`
const READERS = [['python3', ['-c', PYTHON]], ['ruby', ['-ryaml', '-rjson', '-e', RUBY]]]

const clean = s => String(s).replace(/[\x00-\x1f\x7f-\x9f]/g, '')

function end(line, code) {
  console.log(line)
  process.exitCode = code
}

function parse(input) {
  for (const [cmd, args] of READERS) {
    const r = spawnSync(cmd, args, { input, encoding: 'utf8', maxBuffer: 16 * 1024 * 1024 })
    if (r.status === 0) {
      // Output that is not JSON means a broken reader (for example a wrapper that prints): try the next.
      try { return { raw: JSON.parse(r.stdout) } } catch { continue }
    }
    if (r.status === BAD_FILE) return { error: 'yaml' }
  }
  return { error: 'no-yaml-reader' }
}

function main(argv) {
  const all = argv.includes('--all')
  const rest = argv.filter(a => a !== '--all')
  if (rest.length !== 1 || rest[0].startsWith('--')) return end('CHARTER error usage', 2)
  let input
  try { input = readFileSync(rest[0]) } catch { return end('CHARTER error no-file', 2) }
  let pure
  try { pure = loadPure(['resolveCharter', 'CHARTER_KEYS']) } catch (e) {
    console.error(`charter_check: ${clean(e.message)}`)
    return end(`CHARTER error ${e.message.includes('quest main marker') ? 'no-marker' : 'load'}`, 2)
  }
  const { raw, error } = parse(input)
  if (error) return end(`CHARTER error ${error}`, 2)

  const { warnings } = pure.resolveCharter(raw)
  const isMap = v => v !== null && typeof v === 'object' && !Array.isArray(v)
  const isSet = key => {
    const [top, sub] = key.split('.')
    if (!isMap(raw) || !Object.hasOwn(raw, top)) return false
    return sub === undefined || (isMap(raw[top]) && Object.hasOwn(raw[top], sub))
  }
  const unset = pure.CHARTER_KEYS.filter(k => !isSet(k))
  const missing = all ? unset : []
  for (const w of warnings) console.log(`warning: ${clean(w)}`)
  console.log(`settings: ${pure.CHARTER_KEYS.length - unset.length} of ${pure.CHARTER_KEYS.length} set`)
  for (const k of missing) console.log(`missing: ${clean(k)}`)
  if (!warnings.length && !missing.length) return end('CHARTER ok', 0)
  end(`CHARTER warnings=${warnings.length} missing=${missing.length}`, 1)
}

main(process.argv.slice(2))
