#!/usr/bin/env node
// Parliament of Chaos: the merge run of /chaos:quest-merge (#351).
//
// The command (main session) asks the person; this helper holds the order, the rules and the state,
// merges the pull requests and brings the other ones up to date. The rules of quest.js are the real
// ones (quest_pure.mjs loads them). Updates use git objects only: no checkout and no worktree.
//
// Usage:
//   node quest_merge.mjs read --repo <o/r> --repo-path <p> --base <b> --charter <json file> --issues <n>... --state <file>
//   node quest_merge.mjs approve --state <file> --pr <p> --head <sha> [--named]
//   node quest_merge.mjs step --state <file> [--wait-seconds 420]
// Exit 0 ok, 1 refused, 2 bad command line. Output is JSON lines.
import { execFileSync } from 'node:child_process'
import { mkdtempSync, readFileSync, realpathSync, rmSync } from 'node:fs'
import { dirname, join, resolve } from 'node:path'
import { fileURLToPath } from 'node:url'
import { checkOwn, writeAtomic } from './quest_files.mjs'
import { loadPure } from './quest_pure.mjs'

const R = loadPure(['resolveCharter', 'botClass', 'isProtected', 'safeRef', 'rank', 'ROUND_LIMIT_MARK'])

// Texts that quest.js writes below its main marker. The tests compare them with quest.js.
export const DEF_READ = '<!-- chaos:quest defaults'
export const PROT_NOTE = 'Quest resolved a conflict in protected files'
export const LIMIT_MARK = '<!-- kl id='
export const STACK_RE = /^Stacked on #(\d+)\./m
const TRIAL_OPEN = '<!-- chaos:trial evidence -->'
const TRIAL_CLOSE = '<!-- /chaos:trial evidence -->'

const SHA = /^[0-9a-f]{40}$/
const WALK_MAX = 20
const UPDATES_MAX = 3
const envMs = (name, def) => (/^\d+$/.test(process.env[name] || '') ? Number(process.env[name]) : def)
// Only the fixture sets these.
const POLL_MS = envMs('CHAOS_QM_POLL_MS', 30000)
const MARGIN_MS = envMs('CHAOS_QM_MARGIN_MS', 60000)
const MISSING_MS = envMs('CHAOS_QM_MISSING_MS', 20 * 60000)
const PENDING_MS = envMs('CHAOS_QM_PENDING_MS', 60 * 60000)

class Fail extends Error {
  constructor(code, detail = '') { super(detail || code); this.code = code; this.detail = detail }
}

// ---------- pure rules ----------
const UNSAFE = /[\p{Cc}\p{Cf}\u2028\u2029]/gu
// GitHub text for output: one line, no control or format character, limited length.
export const clean = (s, max = 200) => String(s ?? '').replace(/[\r\n\t]+/g, ' ').replace(UNSAFE, '').slice(0, max)
// A file name that cleaning would change is shown escaped. The rules use the raw value.
export function safeName(s) {
  const raw = String(s)
  if (clean(raw, 500) === raw) return raw
  return raw.replace(UNSAFE, c => `\\u{${c.codePointAt(0).toString(16)}}`).slice(0, 500)
}

// Check rows of a statusCheckRollup, newest run for each workflow and check name, without the bot workflow.
export function checkRows(rollup, botWorkflow) {
  const groups = new Map()
  for (const c of rollup || []) {
    const workflow = c.workflowName || ''
    if (botWorkflow && workflow === botWorkflow) continue
    const key = JSON.stringify([workflow, c.name || c.context || '?'])
    let bucket
    if (c.context !== undefined && c.status === undefined) bucket = c.state === 'SUCCESS' ? 'pass' : ['FAILURE', 'ERROR'].includes(c.state) ? 'fail' : 'pending'
    else if (c.status !== 'COMPLETED') bucket = 'pending'
    else bucket = c.conclusion === 'SUCCESS' ? 'pass' : ['SKIPPED', 'NEUTRAL'].includes(c.conclusion) ? 'skip' : 'fail'
    if (!groups.has(key)) groups.set(key, [])
    groups.get(key).push({ bucket, at: c.startedAt || '' })
  }
  return [...groups].map(([key, runs]) => ({
    key,
    name: clean(JSON.parse(key)[1], 60),
    bucket: runs.some(r => r.bucket === 'pending') ? 'pending' : runs.reduce((a, b) => (b.at >= a.at ? b : a)).bucket,
  }))
}

export function greenCode(rows) {
  if (!rows.length) return { code: 'no-checks', why: 'no check ran on this head' }
  for (const [bucket, code] of [['fail', 'checks-failed'], ['pending', 'checks-pending']]) {
    const bad = rows.filter(r => r.bucket === bucket)
    if (bad.length) return { code, why: bad.slice(0, 5).map(r => r.name).join(', ') }
  }
  return null
}

const verdictOf = (body, re) => (String(body || '').match(new RegExp(re)) || [])[1] || ''
// The newest review of the bot that the round rule matches, or null; and the number of such reviews.
export function botReview(reviews, bot) {
  const re = new RegExp(bot.round_regex)
  const own = (reviews || []).filter(r => r.login === bot.author && r.state !== 'DISMISSED' && re.test(r.body || ''))
  return { review: own[own.length - 1] || null, rounds: own.length }
}

// read item 2. Returns { ok, verdict, commit, rounds }.
export function approval({ reviews, reviewDecision, inline, writers }, bot) {
  if (reviewDecision === 'CHANGES_REQUESTED') return { ok: false, verdict: 'CHANGES_REQUESTED', rounds: 0 }
  if (bot.enabled === false) {
    const r = [...(reviews || [])].reverse().find(x => x.state === 'APPROVED' && writers.includes(x.login))
    return { ok: reviewDecision === 'APPROVED' && !!r, verdict: reviewDecision || '', commit: r && r.commit_id, rounds: 0 }
  }
  const { review, rounds } = botReview(reviews, bot)
  if (!review) return { ok: false, verdict: '', rounds }
  const verdict = verdictOf(review.body, bot.verdict_regex)
  const ok = R.botClass(verdict, bot, new Array(inline || 0).fill(1)) !== 'changes'
  return { ok, verdict, commit: review.commit_id, rounds }
}

// The trial block of a pull request body: { status, head, reasons }.
export function readTrial(body) {
  const text = String(body || '')
  const a = text.indexOf(TRIAL_OPEN)
  const b = text.indexOf(TRIAL_CLOSE, a + 1)
  const none = { status: 'unreadable', head: '', reasons: ['no readable trial block'] }
  if (a < 0 || b < 0) return none
  const lines = text.slice(a, b).split(/\r?\n/)
  if (lines.some(l => l.startsWith('**Trial:** refused'))) return { status: 'refused', head: '', reasons: ['trial refused'] }
  const skip = lines.map(l => l.match(/^\*\*Trial:\*\* skipped \((.*)\)\./)).find(Boolean)
  if (skip) return { status: 'skipped', head: '', reasons: ['no-checks', 'no-user-paths'].includes(skip[1]) ? [] : [`trial skipped (${clean(skip[1], 40)})`] }
  const top = lines.map(l => l.match(/^\*\*Trial\*\* on `([0-9a-f]{7})`(?:, carried to `([0-9a-f]{7})`[^)]*\))?, mode `\w+`: (.*)\.$/)).find(Boolean)
  if (!top) return none
  const reasons = []
  const [, first, carried, summary] = top
  const short = (s, re) => { const m = s.match(re); return !!m && Number(m[1]) < Number(m[2]) }
  if (summary === 'fail' || summary === 'blocked' || /scribe failed|blocked:/.test(summary) || short(summary, /checks (\d+)\/(\d+) pass/) || short(summary, /(\d+) of (\d+) steps pass/)) reasons.push('trial failed')
  let table = ''
  for (const line of lines) {
    if (line === '| Check | Result | Seconds |') table = 'check'
    else if (line === '| Step | Action | Expect | Result |') table = 'step'
    else if (!line.startsWith('|')) table = ''
    else if (table && !line.startsWith('|---')) {
      const cells = line.split(/(?<!\\)\|/).slice(1, -1).map(c => c.trim())
      const id = clean(cells[0].split('.')[0], 20)
      if (table === 'check') {
        if (cells[cells.length - 2] !== 'pass') reasons.push(`trial check ${id} is not a pass`)
        if (cells[cells.length - 1] === '-') reasons.push(`trial check ${id} has no time (checks line unreadable)`)
      } else if (cells[cells.length - 1] !== 'pass') reasons.push(`trial step ${id} is not a pass`)
    }
    if (line.startsWith('Flaky:')) reasons.push('flaky trial check')
  }
  return { status: reasons.length ? 'problem' : 'pass', head: carried || first, reasons }
}

// read item 6: each reason that needs a yes by name. Protected files use the raw old and new names.
export function askReasons({ files, body, comments, trialMode }) {
  const out = []
  const names = (files || []).flatMap(f => [f.filename, f.previous_filename]).filter(Boolean)
  for (const n of new Set(names.filter(R.isProtected))) out.push(`protected file: ${safeName(n)}`)
  if ([body, ...(comments || [])].some(t => String(t || '').includes(PROT_NOTE))) out.push('a merge resolved a conflict in protected files')
  if (String(body || '').includes(DEF_READ)) out.push('built on default answers')
  for (const line of String(body || '').split(/\r?\n/)) {
    if (!line.startsWith(LIMIT_MARK)) continue
    const id = clean(line.slice(LIMIT_MARK.length).split(' ')[0], 20)
    const sev = (line.match(/ sev=(\S*)/) || [])[1]
    if (R.rank(sev) >= R.rank('high')) out.push(`known limit ${id}: ${clean(sev, 10)}`)
    else if (/ block=1\b/.test(line)) out.push(`known limit ${id}: blocks a merge`)
  }
  if (trialMode !== 'off') out.push(...readTrial(body).reasons)
  return out
}

const hasLine = (body, line) => String(body || '').split(/\p{Cc}+/u).some(l => l.trim() === line)

// read items 1, 2, 4, 5 and 6 on the facts of one open pull request. parent.kind: none, list, merged,
// merged-other (merged into another branch), outside (open, not in the list) or closed.
export function judge({ pr, files, reviews, inline, writers, user, issue, botWorkflow, parent, runBase }, charter) {
  const rows = checkRows(pr.statusCheckRollup, botWorkflow)
  const appr = approval({ reviews, reviewDecision: pr.reviewDecision, inline, writers }, charter.bot)
  const names = (files || []).length
  const out = {
    code: '', why: '', verdict: clean(appr.verdict, 40), commit: appr.commit || '', rounds: appr.rounds,
    checks: rows, expected: rows.map(r => r.key),
    asks: askReasons({ files, body: pr.body, comments: (pr.comments || []).map(c => c.body), trialMode: charter.trial.mode }),
  }
  const no = (code, why = '') => Object.assign(out, { code, why })
  const author = (pr.author && pr.author.login) || ''
  if (pr.state !== 'OPEN') return no('closed')
  if (pr.isDraft) return no('draft')
  if (author !== user) return no('other-author', clean(author, 40))
  if (pr.isCrossRepository) return no('fork')
  if (String(pr.body || '').includes(R.ROUND_LIMIT_MARK)) return no('round-limit')
  const closing = charter.pr.closing_line.replace(/\{n\}/g, String(issue))
  if (!hasLine(pr.body, closing)) return no('no-closing-line', `the body has no line "${clean(closing, 80)}"`)
  if (parent.kind === 'merged-other') return no('other-base', 'its parent merged into another branch')
  const baseOk = pr.baseRefName === runBase || (['list', 'merged'].includes(parent.kind) && pr.baseRefName === parent.branch)
  if (parent.kind === 'outside') return no('parent-outside-list', `stacked on #${parent.pr}`)
  if (!baseOk) return no('other-base', `its base is ${clean(pr.baseRefName, 80)}`)
  if (parent.kind === 'closed') return no('parent-stopped', `#${parent.pr} is closed`)
  if (!(pr.changedFiles < 3000) || names < pr.changedFiles) return no('files-unread')
  if (!appr.ok) return no('not-approved', out.verdict)
  const green = greenCode(rows)
  return green ? no(green.code, green.why) : out
}

// read item 7. entries: [{ pr, parent, ready }] in the person's order. Parents come first; a loop, and
// each child of a pull request that is not ready, is not ready. Returns { order, codes: { pr: code } }.
export function orderList(entries) {
  const by = new Map(entries.map(e => [e.pr, e]))
  const codes = {}
  const order = []
  const loops = new Set()
  for (const e of entries) {
    const seen = []
    for (let x = e; x && by.has(x.parent); x = by.get(x.parent)) {
      if (seen.includes(x.pr)) { seen.slice(seen.indexOf(x.pr)).forEach(p => loops.add(p)); break }
      seen.push(x.pr)
    }
  }
  const add = e => {
    if (order.includes(e.pr)) return
    const up = by.get(e.parent)
    if (up && !loops.has(e.pr)) add(up)
    order.push(e.pr)
    if (loops.has(e.pr)) codes[e.pr] = 'stack-loop'
    else if (up && e.ready && !up.merged && (!up.ready || codes[up.pr])) codes[e.pr] = 'parent-stopped'
  }
  entries.forEach(add)
  return { order, codes }
}

export function approveRefusal(entry, { head, named }) {
  if (!entry) return 'the pull request is not in the state file'
  if (!entry.ready) return 'read did not mark the pull request ready'
  if (head !== entry.head) return 'the head differs from the head that read printed'
  if (entry.asks.length && !named) return 'it needs a yes by name (--named)'
  return ''
}

// ---------- changelog join ----------
const isH2 = l => l.startsWith('## ')
const isH3 = l => l.startsWith('### ')
const blank = l => l.trim() === ''
function headingsAt(lines, at) {
  let h2 = null, h3 = null
  for (let i = 0; i <= at; i++) {
    if (isH2(lines[i])) { h2 = lines[i]; h3 = null } else if (isH3(lines[i])) h3 = lines[i]
  }
  return { h2, h3 }
}
const sectionEnd = (lines, from, stop) => { let i = from + 1; while (i < lines.length && !stop(lines[i])) i++; return i }
const lastText = (lines, from, end) => { let i = end - 1; while (i > from && blank(lines[i])) i--; return i }

// The three versions of CHANGELOG.md: fork, pull request, base branch. Returns the joined text, or null
// for a normal conflict. The pull request may only add whole entries.
export function joinChangelog(forkText, prText, baseText) {
  if ([forkText, prText, baseText].some(t => t.includes('\r'))) return null
  const fork = forkText.split('\n'), pr = prText.split('\n'), base = baseText.split('\n')
  const added = []
  let f = 0
  pr.forEach((line, i) => { if (f < fork.length && line === fork[f]) f++; else added.push(i) })
  if (f < fork.length || added.some(i => isH2(pr[i]))) return null
  const groups = []
  for (const i of added) {
    if (groups.length && groups[groups.length - 1].at(-1) === i - 1) groups[groups.length - 1].push(i)
    else groups.push([i])
  }
  const entries = []
  for (const group of groups) {
    let entry = null
    for (const i of group) {
      const line = pr[i]
      if (isH3(line)) entry = null
      else if (blank(line)) { if (entry) entry.lines.push(line) }
      else if (line.startsWith('- ')) entries.push(entry = { at: i, lines: [line] })
      else if (entry && line.startsWith('  ')) entry.lines.push(line)
      else return null
    }
    let after = group.at(-1) + 1
    while (after < pr.length && blank(pr[after])) after++
    if (after < pr.length && pr[after].startsWith('  ')) return null
  }
  const out = [...base]
  const touched = new Set()
  for (const e of entries) {
    while (blank(e.lines.at(-1))) e.lines.pop()
    const { h2, h3 } = headingsAt(pr, e.at)
    if (!h2 || base.filter(l => l === h2).length !== 1) return null
    touched.add(h2)
    const s = out.indexOf(h2)
    const end = sectionEnd(out, s, isH2)
    const subs = out.map((l, i) => (i > s && i < end && l === h3 ? i : -1)).filter(i => i >= 0)
    if (subs.length > 1) return null
    let from = s, to = end
    if (h3 && subs.length) { from = subs[0]; to = sectionEnd(out, from, l => isH2(l) || isH3(l)) }
    else if (!h3) to = sectionEnd(out, s, l => isH2(l) || isH3(l))
    const at = lastText(out, from, to)
    let block = e.lines
    if (h3 && !subs.length) block = ['', h3, '', ...e.lines]
    else if (isH2(out[at]) || isH3(out[at])) block = ['', ...e.lines]
    out.splice(at + 1, 0, ...block)
    const next = at + 1 + block.length
    if (next < out.length && (isH2(out[next]) || isH3(out[next]))) out.splice(next, 0, '')
  }
  return joinIsSound({ fork, pr, base, out, added, touched }) ? out.join('\n') : null
}

function joinIsSound({ fork, pr, base, out, added, touched }) {
  if (out.some(l => /^(<{7}|>{7})( |$)|^={7}$/.test(l))) return false
  let b = 0
  for (const line of out) if (b < base.length && line === base[b]) b++
  if (b < base.length) return false
  const keys = lines => lines.map((l, i) => { const h = headingsAt(lines, i); return JSON.stringify([h.h2, h.h3, l]) })
  const count = (list, k) => list.filter(x => x === k).length
  const forkKeys = keys(fork), prKeys = keys(pr), outKeys = keys(out)
  const addedKeys = added.filter(i => !blank(pr[i]) && !isH3(pr[i])).map(i => prKeys[i])
  if (addedKeys.some(k => count(outKeys, k) < count(forkKeys, k) + count(addedKeys, k))) return false
  for (const h2 of touched) {
    const s = out.indexOf(h2)
    const heads = out.slice(s, sectionEnd(out, s, isH2)).filter(isH3)
    if (new Set(heads).size !== heads.length) return false
  }
  return true
}

// ---------- git and gh: argument lists only, never a shell ----------
let ctx = null // { repo, repoPath, base, tmp }
function run(cmd, args, { input, env } = {}) {
  return execFileSync(cmd, args, {
    encoding: 'utf8', timeout: 60000, maxBuffer: 64 * 1024 * 1024, input,
    env: env ? { ...process.env, ...env } : process.env, stdio: ['pipe', 'pipe', 'pipe'],
  })
}
const git = (args, opts) => run('git', ['-C', ctx.repoPath, ...args], opts).replace(/\n$/, '')
const gitBytes = args => execFileSync('git', ['-C', ctx.repoPath, ...args], { timeout: 60000, maxBuffer: 64 * 1024 * 1024 })
const isAncestor = (a, b) => { try { git(['merge-base', '--is-ancestor', a, b]); return true } catch (e) { if (e.status === 1) return false; throw e } }
const hasCommit = sha => { try { git(['cat-file', '-e', `${sha}^{commit}`]); return true } catch (e) { return false } }
const gh = args => run('gh', args)
const ghJson = args => JSON.parse(gh(args))
const ghLines = (path, jq) => gh(['api', path, '--paginate', '--jq', jq]).split('\n').filter(Boolean).map(l => JSON.parse(l))
const errText = e => clean((e && (e.stderr || e.message)) || '', 200)

function gitVersionOk() {
  const m = run('git', ['--version']).match(/(\d+)\.(\d+)/)
  return !!m && (Number(m[1]) > 2 || (Number(m[1]) === 2 && Number(m[2]) >= 40))
}
const fetchAll = () => git(['fetch', '--quiet', '--no-tags', 'origin'])
const baseHead = () => git(['rev-parse', `refs/remotes/origin/${ctx.base}`])
const remoteHead = branch => (git(['ls-remote', 'origin', `refs/heads/${branch}`]).split(/\s/)[0] || '')
const PR_FIELDS = 'number,state,isDraft,author,baseRefName,headRefName,headRefOid,isCrossRepository,body,comments,reviewDecision,statusCheckRollup,changedFiles,mergeable,mergeCommit,title'
function viewPr(n) {
  const v = ghJson(['pr', 'view', String(n), '--repo', ctx.repo, '--json', PR_FIELDS])
  if (!SHA.test(String(v.headRefOid))) throw new Fail('read-failed', `#${n} has no head`)
  return v
}

// read item 5: same repository, its base was the run base, and its merge commit is on origin/<base>.
function mergedParent(v) {
  const sha = v.mergeCommit && v.mergeCommit.oid
  return v.state === 'MERGED' && !v.isCrossRepository && v.baseRefName === ctx.base && SHA.test(String(sha)) && hasCommit(sha) && isAncestor(sha, baseHead())
}
function ensureHead(pr, sha) {
  if (hasCommit(sha)) return
  git(['fetch', '--quiet', '--no-tags', 'origin', `refs/pull/${pr}/head`])
}

// The parent of a pull request: from the live base branch, else from the "Stacked on" line.
// list: Map of pr number to its view data. Returns { kind, pr, branch, head, merge }.
function parentOf(v, list) {
  const stacked = Number((String(v.body || '').match(STACK_RE) || [])[1]) || 0
  let up = [...list.values()].find(x => x.number !== v.number && !x.isCrossRepository && v.baseRefName !== ctx.base && x.headRefName === v.baseRefName)
  if (!up && stacked && stacked !== v.number) up = list.get(stacked) || viewPr(stacked)
  if (!up && v.baseRefName !== ctx.base) {
    const found = ghJson(['pr', 'list', '--repo', ctx.repo, '--state', 'merged', '--head', v.baseRefName, '--json', 'number'])
    if (found.length) up = viewPr(found[0].number)
  }
  if (!up) return { kind: 'none' }
  const out = { pr: up.number, branch: up.headRefName, head: up.headRefOid, merge: (up.mergeCommit && up.mergeCommit.oid) || '' }
  if (up.state === 'MERGED') {
    ensureHead(up.number, up.headRefOid)
    return { kind: mergedParent(up) ? 'merged' : 'merged-other', ...out }
  }
  if (up.state !== 'OPEN' || up.isCrossRepository) return { kind: 'closed', ...out }
  return { kind: list.has(up.number) ? 'list' : 'outside', ...out }
}

function gather(v, issue, list, st) {
  const bot = st.charter.bot
  const path = `repos/${ctx.repo}/pulls/${v.number}`
  const files = ghLines(`${path}/files`, '.[] | {filename, previous_filename} | @json')
  const reviews = ghLines(`${path}/reviews`, '.[] | {id, login: .user.login, state, commit_id, body} | @json')
  let inline = 0
  const writers = []
  if (bot.enabled === false) {
    for (const r of [...reviews].reverse()) {
      if (r.state !== 'APPROVED' || !/^[A-Za-z0-9-]+$/.test(r.login || '')) continue
      if (['admin', 'write'].includes(gh(['api', `repos/${ctx.repo}/collaborators/${r.login}/permission`, '--jq', '.permission']).trim())) { writers.push(r.login); break }
    }
  } else {
    const { review } = botReview(reviews, bot)
    if (review && verdictOf(review.body, bot.verdict_regex) === 'NO-FINDINGS') inline = ghLines(`${path}/reviews/${Number(review.id)}/comments`, '.[].id').length
  }
  return { pr: v, files, reviews, inline, writers, user: st.user, issue, botWorkflow: st.botWorkflow, parent: parentOf(v, list), runBase: ctx.base }
}

// The tree of an update of head with target, or the files in conflict. The one function for the update
// and for the walk that accepts an update commit later.
function updateTree(head, target, parent) {
  const args = ['merge-tree', '--write-tree', '--no-messages', '-z']
  // After a squash or rebase merge of the parent, the base holds the parent change under a new commit.
  if (parent && parent.kind === 'merged' && isAncestor(parent.merge, target) && !isAncestor(parent.merge, head) && !isAncestor(parent.head, target)) {
    args.push(`--merge-base=${git(['merge-base', head, parent.head])}`)
  }
  let text
  try { return { tree: git([...args, head, target]).split('\0')[0] } } catch (e) {
    if (e.status !== 1) throw e
    text = String(e.stdout)
  }
  const [tree, ...rest] = text.split('\0')
  const files = new Map()
  for (const row of rest.filter(Boolean)) {
    const m = row.match(/^(\d+) ([0-9a-f]+) ([123])\t([\s\S]+)$/)
    if (!m) continue
    if (!files.has(m[4])) files.set(m[4], {})
    files.get(m[4])[m[3]] = { mode: m[1], oid: m[2] }
  }
  const conflict = { files: [...files.keys()].map(safeName) }
  if (!files.size || [...files.keys()].some(p => p.split('/').pop() !== 'CHANGELOG.md')) return conflict
  const joined = []
  for (const [path, stages] of files) {
    if (![1, 2, 3].every(s => stages[s] && stages[s].mode === '100644')) return conflict
    let texts
    try {
      const utf8 = new TextDecoder('utf-8', { fatal: true, ignoreBOM: true })
      texts = [1, 2, 3].map(s => utf8.decode(gitBytes(['cat-file', 'blob', stages[s].oid])))
    } catch (e) { if (e instanceof TypeError) return conflict; throw e }
    const out = joinChangelog(...texts)
    if (out === null) return conflict
    joined.push([path, out])
  }
  const dir = mkdtempSync(join(ctx.tmp, '.quest-merge-index-'))
  try {
    const env = { GIT_INDEX_FILE: join(dir, 'index') }
    git(['read-tree', tree], { env })
    for (const [path, out] of joined) {
      const oid = git(['hash-object', '-w', '--stdin'], { input: out })
      git(['update-index', '--cacheinfo', `100644,${oid},${path}`], { env })
    }
    return { tree: git(['write-tree'], { env }) }
  } finally { rmSync(dir, { recursive: true, force: true }) }
}

// read item 3: the head is the reviewed commit, or only update merges lie between them.
// Returns '' or the SHA of the first commit that the review did not see.
function walkBack(head, reviewed, parent) {
  let c = head
  for (let i = 0; i < WALK_MAX; i++) {
    if (c === reviewed) return ''
    const [, p1, p2, more] = git(['rev-list', '--parents', '-n1', c]).split(' ')
    if (!p2 || more) return c
    const fromParent = ['list', 'merged'].includes(parent.kind) && hasCommit(parent.head) && isAncestor(p2, parent.head)
    if (!fromParent && !isAncestor(p2, baseHead())) return c
    if (updateTree(p1, p2, parent).tree !== git(['rev-parse', `${c}^{tree}`])) return c
    c = p1
  }
  return c === reviewed ? '' : c
}

// read items 1 to 6 for one open pull request. The same call runs again directly before the merge.
function assess(v, issue, list, st) {
  const facts = gather(v, issue, list, st)
  const out = judge(facts, st.charter)
  out.parent = facts.parent
  if (!out.code) {
    const unseen = SHA.test(out.commit) && hasCommit(v.headRefOid) ? walkBack(v.headRefOid, out.commit, facts.parent) : v.headRefOid
    if (unseen) Object.assign(out, { code: 'new-commits', why: `the bot did not review ${unseen.slice(0, 7)}` })
  }
  return out
}

// ---------- read ----------
// The pull request of one issue (the rule of /chaos:quest step 4 items 2 and 3).
function findPr(issue, st, heads) {
  const pattern = st.charter.branch.pattern.split(/(\{n\}|\{slug\})/)
    .map(p => (p === '{n}' ? String(issue) : p === '{slug}' ? '.*' : p.replace(/[.*+?^${}()|[\]\\]/g, '\\$&'))).join('')
  const branches = heads.filter(h => new RegExp(`^${pattern}$`).test(h))
  if (branches.length > 1) return { code: 'ambiguous-branch', why: clean(branches.join(', ')) }
  const found = new Map()
  if (branches.length) for (const p of ghJson(['pr', 'list', '--repo', ctx.repo, '--state', 'all', '--head', branches[0], '--json', 'number,state'])) found.set(p.number, p.state)
  const closing = ghJson(['issue', 'view', String(issue), '--repo', ctx.repo, '--json', 'closedByPullRequestsReferences']).closedByPullRequestsReferences || []
  for (const c of closing) {
    const repo = c.repository && `${c.repository.owner && c.repository.owner.login}/${c.repository.name}`
    if (repo && repo.toLowerCase() !== ctx.repo.toLowerCase()) continue
    if (!found.has(c.number)) found.set(c.number, viewPr(c.number).state)
  }
  for (const state of ['MERGED', 'OPEN', 'CLOSED']) {
    const hit = [...found].find(([, s]) => s === state)
    if (hit) return { pr: hit[0] }
  }
  return { code: 'no-pr', why: 'no pull request for this issue' }
}

function readRun(o) {
  const raw = JSON.parse(readFileSync(o.charter, 'utf8'))
  const { charter } = R.resolveCharter(raw)
  const st = { version: 1, repo: ctx.repo, repoPath: ctx.repoPath, base: ctx.base, charter, order: [], prs: {}, todo: [], reported: [] }
  fetchAll()
  st.user = gh(['api', 'user', '--jq', '.login']).trim()
  st.botWorkflow = ''
  if (charter.bot.enabled !== false) {
    st.botWorkflow = gh(['api', `repos/${ctx.repo}/actions/workflows/${charter.bot.workflow.split('/').pop()}`, '--jq', '.name']).trim()
  }
  const heads = git(['ls-remote', '--heads', 'origin']).split('\n').filter(Boolean).map(l => l.split('\t')[1].replace('refs/heads/', ''))
  const rows = []
  const list = new Map()
  for (const issue of o.issues) {
    let row
    try {
      const found = findPr(issue, st, heads)
      row = { issue, ...found }
      if (found.pr) list.set(found.pr, viewPr(found.pr))
    } catch (e) { row = { issue, code: 'read-failed', why: errText(e) } }
    if (!rows.some(r => r.pr && r.pr === row.pr)) rows.push(row)
  }
  const entries = []
  for (const row of rows) {
    const v = list.get(row.pr)
    if (!v) continue
    const e = {
      pr: row.pr, issue: row.issue, branch: v.headRefName, head: v.headRefOid, title: clean(v.title), ready: false,
      merged: v.state === 'MERGED', stopped: '', yes: null, asks: [], expected: [], parent: 0, updatable: false, updates: 0,
      conflicting: v.mergeable === 'CONFLICTING', code: '', why: '',
    }
    st.prs[row.pr] = e
    entries.push(e)
    if (v.state !== 'OPEN') {
      if (!e.merged) Object.assign(e, { code: 'closed' })
      continue
    }
    try {
      if (!R.safeRef(v.headRefName)) throw new Fail('read-failed', 'the branch name is not safe')
      const a = assess(v, row.issue, list, st)
      Object.assign(e, { code: a.code, why: a.why, ready: !a.code, asks: a.asks, expected: a.expected, verdict: a.verdict, rounds: a.rounds, checks: a.checks, trial: readTrial(v.body) })
      e.parent = ['list', 'merged'].includes(a.parent.kind) ? a.parent.pr : 0
      e.stackedOn = a.parent.pr || 0
      const baseOk = v.baseRefName === ctx.base || (['list', 'merged'].includes(a.parent.kind) && v.baseRefName === a.parent.branch)
      e.updatable = !v.isCrossRepository && !!v.author && v.author.login === st.user && baseOk && a.code !== 'other-base' && a.parent.kind !== 'merged-other'
    } catch (err) {
      Object.assign(e, { code: err.code === 'files-unread' ? err.code : 'read-failed', why: errText(err) })
    }
  }
  const { order, codes } = orderList(entries)
  st.order = order
  for (const e of entries) if (codes[e.pr]) Object.assign(e, { ready: false, code: codes[e.pr], why: e.stackedOn ? `stacked on #${e.stackedOn}` : '' })
  writeAtomic(o.state, `${JSON.stringify(st)}\n`)
  for (const row of rows.filter(r => !r.pr || !st.prs[r.pr])) print({ issue: row.issue, pr: row.pr || null, ready: false, code: row.code, why: row.why })
  for (const pr of order) {
    const e = st.prs[pr]
    const max = charter.merge.max_bot_rounds
    print({
      issue: e.issue, pr, title: e.title, head: e.head, ready: e.ready, code: e.merged ? 'merged' : e.code, why: e.why,
      verdict: e.verdict || '', checks: (e.checks || []).reduce((n, c) => Object.assign(n, { [c.bucket]: (n[c.bucket] || 0) + 1 }), {}),
      trial: e.trial ? { status: e.trial.status, head: e.trial.head } : null, conflict: e.conflicting, stacked_on: e.stackedOn || null,
      ask: e.asks, ...(max !== null && e.rounds > max ? { bot_rounds: e.rounds } : {}),
    })
  }
  print({ summary: true, ready: order.filter(p => st.prs[p].ready) })
}

// ---------- step ----------
const print = o => process.stdout.write(`${JSON.stringify(o)}\n`)
const sleep = ms => { if (ms > 0) Atomics.wait(new Int32Array(new SharedArrayBuffer(4)), 0, 0, ms) }

// A ready pull request with no yes is left out, and so is each child of it.
function leftOut(st, e) {
  for (let x = e, i = 0; x && !x.merged && i <= st.order.length; x = st.prs[x.parent], i++) if (x.ready && !x.yes) return true
  return false
}

function stepRun(o, st) {
  const events = []
  const deadline = Date.now() + o.waitSeconds * 1000
  const save = () => writeAtomic(o.state, `${JSON.stringify(st)}\n`)
  const event = (e, code, detail = '') => events.push({ pr: e.pr, issue: e.issue, code, ...(detail ? { detail: clean(detail, 300) } : {}) })
  // A failure stops that pull request and its children. The rest go on.
  const stop = (e, code, detail) => {
    e.stopped = code
    event(e, code, detail)
    save()
    for (const p of st.order) {
      const c = st.prs[p]
      if (c.parent === e.pr && !c.merged && !c.stopped) stop(c, 'parent-stopped', `#${e.pr}: ${code}`)
    }
  }
  const done = status => { save(); return { events, status } }
  // One pull request that cannot be read must not stop the others.
  const listViews = () => new Map(st.order.flatMap(p => { try { return [[p, viewPr(p)]] } catch (err) { return [] } }))

  for (const pr of st.order) {
    const e = st.prs[pr]
    if (e.ready && !e.merged && leftOut(st, e) && !st.reported.includes(pr)) { st.reported.push(pr); event(e, 'left-out') }
  }

  // Push the head of one branch forward with a merge of its target. Git objects only.
  function update(e) {
    const live = remoteHead(e.branch)
    if (live !== e.head) {
      if (!live || live !== e.pendingHead) return stop(e, 'head-moved')
      Object.assign(e, { head: live, pendingHead: '', pushedAt: Date.now() })
    }
    fetchAll()
    const v = viewPr(e.pr)
    const up = st.prs[e.parent]
    const parent = parentOf(v, new Map(up && !up.merged ? [[up.pr, viewPr(up.pr)]] : []))
    let target = baseHead()
    if (up && !up.merged && parent.kind !== 'merged') {
      target = remoteHead(up.branch)
      if (!target) return stop(e, 'parent-stopped', 'the parent branch is gone')
    }
    if (isAncestor(target, e.head)) return event(e, 'up-to-date')
    const t = updateTree(e.head, target, parent)
    if (!t.tree) return stop(e, 'conflict', t.files.join(', '))
    const from = up && !up.merged ? up.branch : ctx.base
    const sha = git(['commit-tree', t.tree, '-p', e.head, '-p', target, '-m', `Merge ${from} into #${e.pr}`])
    if (git(['rev-parse', `${sha}^1`]) !== e.head) return stop(e, 'push-refused', 'the update commit does not follow the head')
    e.pendingHead = sha
    save()
    try {
      git(['push', `--force-with-lease=refs/heads/${e.branch}:${e.head}`, 'origin', `${sha}:refs/heads/${e.branch}`])
    } catch (err) {
      const now = remoteHead(e.branch)
      if (now !== sha) { e.pendingHead = ''; return stop(e, now === e.head ? 'push-refused' : 'head-moved', errText(err)) }
    }
    Object.assign(e, { head: sha, pendingHead: '', pushedAt: Date.now(), waitStart: 0 })
    return event(e, 'updated')
  }

  function updates() {
    for (let n = 0; st.todo.length; n++) {
      if (n && deadline - Date.now() < MARGIN_MS) break
      const e = st.prs[st.todo[0]]
      try {
        if (!e.stopped && viewPr(e.pr).state === 'OPEN') update(e)
      } catch (err) { stop(e, 'read-failed', errText(err)) }
      st.todo.shift()
      save()
    }
    return done('more')
  }

  // A base that is not the run base is changed, then read back.
  function retarget(e) {
    if (viewPr(e.pr).baseRefName === ctx.base) return true
    try {
      gh(['pr', 'edit', String(e.pr), '--repo', ctx.repo, '--base', ctx.base])
    } catch (err) { stop(e, 'retarget-failed', errText(err)); return false }
    if (viewPr(e.pr).baseRefName !== ctx.base) { stop(e, 'retarget-failed', 'GitHub did not confirm the new base'); return false }
    event(e, 'retargeted')
    return true
  }

  // After a merge (ours, or one that a person made): change the child targets, then list the updates.
  function afterMerge(m) {
    m.merged = true
    event(m, 'merged')
    save()
    fetchAll()
    const good = mergedParent(viewPr(m.pr))
    for (const p of st.order) {
      const c = st.prs[p]
      if (c.parent !== m.pr || c.merged || c.stopped) continue
      if (!good) { stop(c, 'parent-stopped', `#${m.pr} merged into another branch`); continue }
      try {
        if (c.updatable && viewPr(c.pr).state === 'OPEN') retarget(c)
      } catch (err) { stop(c, 'read-failed', errText(err)) }
    }
    st.todo = st.order.filter(p => { const e = st.prs[p]; return e.updatable && !e.merged && !e.stopped && !leftOut(st, e) })
    return done('more')
  }

  function mergeOne(e) {
    const v = viewPr(e.pr)
    const a = assess(v, e.issue, listViews(), st)
    if (a.code === 'checks-pending') return done('more')
    if (a.code) return stop(e, a.code === 'not-approved' ? 'approval-withdrawn' : a.code, a.why)
    if (v.headRefOid !== e.head) return stop(e, 'head-moved')
    const fresh = a.asks.filter(r => !e.yes.reasons.includes(r))
    if (fresh.length) return stop(e, 'new-reason', fresh.join('; '))
    if (v.baseRefName !== ctx.base) return stop(e, 'other-base', `its base is ${v.baseRefName}`)
    let refused = ''
    try {
      gh(['pr', 'merge', String(e.pr), '--repo', ctx.repo, `--${st.charter.merge.method}`, '--match-head-commit', e.head])
    } catch (err) { refused = errText(err) }
    for (let i = 0; i < 5; i++) {
      const now = viewPr(e.pr)
      if (now.state === 'MERGED') return afterMerge(e)
      if (refused) return stop(e, now.headRefOid !== e.head ? 'head-moved' : 'merge-refused', refused)
      if (i < 4) sleep(Math.min(POLL_MS, 3000))
    }
    return stop(e, 'merge-unconfirmed')
  }

  // One pull request: at most one action that changes GitHub, then return.
  function next(e) {
    let waited = false
    for (;;) {
      const v = viewPr(e.pr)
      if (v.state === 'MERGED') return afterMerge(e)
      if (v.state !== 'OPEN') return stop(e, 'closed')
      const late = v.headRefOid !== e.head
      if (late) {
        const live = remoteHead(e.branch)
        if (e.pendingHead && live === e.pendingHead) { Object.assign(e, { head: live, pendingHead: '', pushedAt: Date.now() }); save(); continue }
        // GitHub can show the old head for a moment after a push.
        if (live !== e.head) return stop(e, 'head-moved')
      }
      const up = st.prs[e.parent]
      if (v.baseRefName !== ctx.base) {
        fetchAll()
        const parent = parentOf(v, new Map())
        if (parent.kind !== 'merged' || parent.branch !== v.baseRefName) return stop(e, 'other-base', `its base is ${v.baseRefName}`)
        if (!retarget(e)) return null
        continue
      }
      if (up && !up.merged) {
        const parent = viewPr(up.pr)
        if (parent.state !== 'MERGED') return stop(e, 'parent-stopped', `#${up.pr} is not merged`)
        return afterMerge(up)
      }
      fetchAll()
      if (!isAncestor(baseHead(), e.head)) {
        if (e.updates >= UPDATES_MAX) return stop(e, 'base-moving')
        e.updates++
        update(e)
        return done('more')
      }
      const rows = late ? [] : checkRows(v.statusCheckRollup, st.botWorkflow)
      const failed = rows.filter(r => r.bucket === 'fail')
      if (failed.length) return stop(e, 'checks-failed', failed.map(r => r.name).join(', '))
      const missing = e.expected.filter(k => !rows.some(r => r.key === k)).map(k => clean(JSON.parse(k)[1], 60))
      const pending = rows.filter(r => r.bucket === 'pending').map(r => r.name)
      if (!late && !missing.length && !pending.length) {
        return waited ? done('more') : mergeOne(e)
      }
      if (!e.pushedAt && !e.waitStart) { e.waitStart = Date.now(); save() }
      const age = Date.now() - (e.pushedAt || e.waitStart)
      if (missing.length && age >= MISSING_MS) return stop(e, 'checks-missing', missing.join(', '))
      if (pending.length && age >= PENDING_MS) return stop(e, 'checks-pending', pending.join(', '))
      if (Date.now() + POLL_MS >= deadline) return done('waiting')
      sleep(POLL_MS)
      waited = true
    }
  }

  if (st.todo.length) return updates()
  for (const pr of st.order) {
    const e = st.prs[pr]
    if (e.merged || e.stopped || !e.yes || leftOut(st, e)) continue
    let result
    try { result = next(e) } catch (err) { stop(e, 'read-failed', errText(err)) }
    return result || done('more')
  }
  return done('done')
}

// ---------- command line ----------
class Usage extends Error {}
export function parseArgs(argv) {
  const [cmd, ...rest] = argv
  const allowed = {
    read: ['repo', 'repo-path', 'base', 'charter', 'issues', 'state'],
    approve: ['state', 'pr', 'head', 'named'],
    step: ['state', 'wait-seconds'],
  }[cmd]
  if (!allowed) throw new Usage('use read, approve or step')
  const o = { cmd }
  for (let i = 0; i < rest.length; i++) {
    const key = rest[i].replace(/^--/, '')
    if (!rest[i].startsWith('--') || !allowed.includes(key) || key in o) throw new Usage(`bad option ${clean(rest[i], 40)}`)
    if (key === 'named') o.named = true
    else if (key === 'issues') {
      o.issues = []
      while (i + 1 < rest.length && !rest[i + 1].startsWith('--')) o.issues.push(rest[++i])
    } else if (rest[i + 1] === undefined) throw new Usage(`--${key} needs a value`)
    else o[key] = rest[++i]
  }
  const need = { read: ['repo', 'repo-path', 'base', 'charter', 'issues', 'state'], approve: ['state', 'pr', 'head'], step: ['state'] }[cmd]
  for (const k of need) if (o[k] === undefined) throw new Usage(`--${k} is missing`)
  const num = v => { if (!/^[1-9]\d{0,9}$/.test(v)) throw new Usage(`not a number: ${clean(v, 20)}`); return Number(v) }
  if (o.issues) { if (!o.issues.length) throw new Usage('--issues is empty'); o.issues = [...new Set(o.issues.map(num))] }
  if (o.pr !== undefined) o.pr = num(o.pr)
  if (o.head !== undefined && !SHA.test(o.head)) throw new Usage('--head needs 40 hex characters')
  if (o.repo !== undefined && !/^[A-Za-z0-9_-][A-Za-z0-9_.-]*\/[A-Za-z0-9_.-]+$/.test(o.repo)) throw new Usage('--repo needs owner/name')
  if (o.base !== undefined && !R.safeRef(o.base)) throw new Usage('--base is not a safe branch name')
  o.waitSeconds = o['wait-seconds'] === undefined ? 420 : (/^\d{1,4}$/.test(o['wait-seconds']) ? Number(o['wait-seconds']) : NaN)
  if (Number.isNaN(o.waitSeconds)) throw new Usage('--wait-seconds needs a number')
  o.state = resolve(o.state)
  return o
}

function loadState(path) {
  checkOwn(path, 'the state file', 'file')
  const st = JSON.parse(readFileSync(path, 'utf8'))
  if (st.version !== 1) throw new Fail('read-failed', 'the state file has another version')
  return st
}

function main(argv) {
  const o = parseArgs(argv)
  if (o.cmd === 'approve') {
    const st = loadState(o.state)
    const e = st.prs[o.pr]
    const why = approveRefusal(e, o)
    if (why) { print({ pr: o.pr, approved: false, why }); return 1 }
    e.yes = { head: o.head, named: !!o.named, reasons: o.named ? e.asks : [] }
    writeAtomic(o.state, `${JSON.stringify(st)}\n`)
    print({ pr: o.pr, approved: true })
    return 0
  }
  if (!gitVersionOk()) { process.stderr.write('quest_merge: git 2.40 or later is needed\n'); return 1 }
  if (o.cmd === 'read') {
    ctx = { repo: o.repo, repoPath: resolve(o['repo-path']), base: o.base, tmp: dirname(o.state) }
    readRun(o)
    return 0
  }
  const st = loadState(o.state)
  ctx = { repo: st.repo, repoPath: st.repoPath, base: st.base, tmp: dirname(o.state) }
  print(stepRun(o, st))
  return 0
}

if (process.argv[1] && realpathSync(process.argv[1]) === realpathSync(fileURLToPath(import.meta.url))) {
  try {
    process.exitCode = main(process.argv.slice(2))
  } catch (e) {
    process.stderr.write(`quest_merge: ${errText(e)}\n`)
    process.exitCode = e instanceof Usage ? 2 : 1
  }
}
