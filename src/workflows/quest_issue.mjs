#!/usr/bin/env node
// Parliament of Chaos: write the trusted issue file of a quest (#346).
//
// Usage:
//   set -o pipefail; gh issue view <n> --json number,title,body,author,comments,url,state | node quest_issue.mjs --association <A> --dir <issue folder>
//
// Reads the issue only from stdin, keeps the comments of OWNER, MEMBER and COLLABORATOR, adds author_association and
// dropped_comments, and writes <issue folder>/issue.json (mode 0600). The text of the other comments never goes to disk
// and is never printed. Exit 0 on success, 2 on bad input (one line on stderr, nothing written).
import { lstatSync, readFileSync, renameSync, rmSync, writeFileSync } from 'node:fs'
import { basename, join, resolve } from 'node:path'

const TRUSTED = ['OWNER', 'MEMBER', 'COLLABORATOR']

function main(argv) {
  const value = name => { const k = argv.indexOf(name); return k >= 0 ? argv[k + 1] : undefined }
  const association = value('--association')
  const folder = value('--dir')
  if (!/^[A-Z_]+$/.test(association || '') || folder === undefined) throw new Error('usage: quest_issue.mjs --association <A> --dir <issue folder> < issue.json')
  let issue
  try { issue = JSON.parse(readFileSync(0, 'utf8')) } catch (e) { throw new Error('stdin is empty or not JSON') }
  if (!issue || !Number.isInteger(issue.number) || issue.number < 1 || !Array.isArray(issue.comments)) throw new Error('stdin is not an issue with a number and comments')
  const dir = resolve(folder)
  if (basename(dir) !== `issue-${issue.number}`) throw new Error(`--dir must be the folder issue-${issue.number}`)
  let s
  try { s = lstatSync(dir) } catch (e) { throw new Error('the issue folder is missing') }
  if (!s.isDirectory() || (process.getuid && s.uid !== process.getuid()) || (s.mode & 0o022) !== 0) throw new Error('the issue folder is not private')
  const file = join(dir, 'issue.json')
  let old = null
  try { old = lstatSync(file) } catch (e) { old = null }
  if (old && !old.isFile()) throw new Error('issue.json is not a regular file')
  const kept = issue.comments.filter(c => c && TRUSTED.includes(c.authorAssociation))
  const out = Object.assign({}, issue, { comments: kept, author_association: association, dropped_comments: issue.comments.length - kept.length })
  const tmp = join(dir, `.issue.json.${process.pid}.tmp`)
  rmSync(tmp, { force: true })
  try {
    writeFileSync(tmp, JSON.stringify(out, null, 1) + '\n', { flag: 'wx', mode: 0o600 })
    renameSync(tmp, file)
  } finally { rmSync(tmp, { force: true }) }
  console.log(`issue.json written: ${kept.length} comments kept, ${out.dropped_comments} dropped`)
}

try { main(process.argv.slice(2)) } catch (e) {
  console.error(e.message)
  process.exit(2)
}
