// ============================================================================
// Parliament of Chaos — saved trial steps (#374)
//
// Called only by trial.sh (commands keep, parts and replay). It reads the scroll,
// checks and hashes the saved parts in <trial-dir>/script/, and runs them in one
// new browser context. It never downloads a library or a browser.
//
//   node replay.mjs check <trial-dir> <id>             prints ok, or a refusal code
//   node replay.mjs add <trial-dir> <id>               writes the row of <id> in script/index.tsv
//   node replay.mjs drop <trial-dir> <id>              removes the row of <id>
//   node replay.mjs parts <trial-dir> <run-dir>        prints "<id> <sha> <verified|unverified>"
//   node replay.mjs run <trial-dir> <run-dir> <replay|verify> <url> <allow-hosts> <workdir> <id[:sha]>...
//
// Results: <run-dir>/replay.tsv (id, result) or <run-dir>/verify.tsv (id, sha, result).
// A pass in replay mode also writes shots/<id>.png and shots/<id>.txt.
// Exit: 0, or 2 with the code on the last line (no-playwright, no-browser, no-url, bad-args).
// Reference: docs/trial.md, "Saved parts".
// ============================================================================
import fs from 'node:fs'
import path from 'node:path'
import crypto from 'node:crypto'
import os from 'node:os'
import { createRequire } from 'node:module'
import { pathToFileURL, fileURLToPath } from 'node:url'
import { spawnSync } from 'node:child_process'

export const ID_RE = /^S[A-Za-z0-9_-]+$/
export const SHA_RE = /^[0-9a-f]{64}$/
const STEP_SECONDS = 45
const TEXT_CAP = 200000 // characters (UTF-16 units) of page text, and of the snapshot, kept for each step
const cut = x => (x.length > TEXT_CAP ? `${x.slice(0, TEXT_CAP)}\n[cut]` : x)
const CHECK_MS = 10000

const sha = b => crypto.createHash('sha256').update(b).digest('hex')
export function stepHash(step, scroll) {
  return sha(JSON.stringify([String(step.action || ''), String(step.expect || ''), Array.isArray(step.needs) ? step.needs : [], String(scroll.surface || ''), Array.isArray(scroll.preconditions) ? scroll.preconditions : []]))
}
function readScroll(td) {
  const f = path.join(td, 'scroll.json')
  try { if (fs.lstatSync(f).isSymbolicLink()) return null; const s = JSON.parse(fs.readFileSync(f, 'utf8')); return s && Array.isArray(s.steps) ? s : null } catch { return null }
}
const plain = f => { try { const st = fs.lstatSync(f); return st.isFile() && !st.isSymbolicLink() } catch { return false } }
const symlink = f => { try { return fs.lstatSync(f).isSymbolicLink() } catch { return false } }
const indexFile = td => path.join(td, 'script', 'index.tsv')
function readIndex(td) {
  const m = new Map()
  const f = indexFile(td)
  if (!plain(f)) return m
  for (const l of fs.readFileSync(f, 'utf8').split('\n')) { const [id, st, pt] = l.split('\t'); if (ID_RE.test(id || '') && SHA_RE.test(st || '') && SHA_RE.test(pt || '')) m.set(id, { step: st, part: pt }) }
  return m
}
function writeIndex(td, m) {
  const f = indexFile(td)
  fs.mkdirSync(path.dirname(f), { recursive: true })
  fs.writeFileSync(f, [...m].map(([id, r]) => `${id}\t${r.step}\t${r.part}`).join('\n') + (m.size ? '\n' : ''))
}

// The words that a part may not hold. A false hit only means that the step stays by hand. This is not a sandbox.
// Also refused: a backslash escape (\u0070rocess reads as process), a bracket (a computed member such as x['constr'+'uctor']), this and Reflect.
const WORDS = /\b(import|require|process|global|globalThis|getOwnPropertyDescriptors?|getPrototypeOf|defineProperty|getBuiltinModule|eval|Function|constructor|__proto__|fetch|XMLHttpRequest|WebSocket|this|Reflect)\b|\.request|\.context\(|\.evaluate|\.route|\\[ux]|\[/
export function checkPart(td, id) {
  if (!ID_RE.test(id)) return 'bad-id'
  const sc = readScroll(td)
  const step = sc && sc.steps.find(s => s.id === id)
  if (!sc || sc.surface !== 'web' || !step) return 'bad-id'
  const f = path.join(td, 'script', `${id}.mjs`)
  if (symlink(f)) return 'symlink'
  if (!plain(f)) return 'no-file'
  const src = fs.readFileSync(f, 'utf8')
  const r = spawnSync(process.execPath, ['--check', f], { encoding: 'utf8' })
  if (r.status !== 0) return 'syntax'
  if (!/\bt\.(see|notSee|count|value|path)\(/.test(src)) return 'no-check'
  if (src.includes('://') || /(['"`])\/\//.test(src)) return 'not-local'
  if (WORDS.test(src)) return 'not-allowed'
  return 'ok'
}
function addPart(td, id) {
  const sc = readScroll(td)
  const step = sc.steps.find(s => s.id === id)
  const m = readIndex(td)
  m.set(id, { step: stepHash(step, sc), part: sha(fs.readFileSync(path.join(td, 'script', `${id}.mjs`))) })
  writeIndex(td, m)
}
function dropPart(td, id) { const m = readIndex(td); if (m.delete(id)) writeIndex(td, m) }

function verified(run) {
  const set = new Set()
  const f = path.join(run, 'verify.tsv')
  if (plain(f)) for (const l of fs.readFileSync(f, 'utf8').split('\n')) { const [id, h, res] = l.split('\t'); if (res === 'pass') set.add(`${id} ${h}`) }
  return set
}
function listParts(td, run) {
  const ok = verified(run)
  const m = readIndex(td)
  const out = []
  for (const id of [...m.keys()].sort()) {
    const f = path.join(td, 'script', `${id}.mjs`)
    if (!plain(f)) continue
    const h = sha(fs.readFileSync(f))
    out.push(`${id} ${h} ${ok.has(`${id} ${h}`) ? 'verified' : 'unverified'}`)
  }
  return out
}

// ---------- the library and the browser ----------
const LIBS = ['playwright', '@playwright/test', 'playwright-core']
// One library folder: <nm>/<name> with a package.json whose name is the name that was asked for. Never a search in the parent folders.
function fromNodeModules(nm, name) {
  try {
    const dir = path.join(nm, name)
    const pkg = JSON.parse(fs.readFileSync(path.join(dir, 'package.json'), 'utf8'))
    if (!pkg || pkg.name !== name) return null
    return createRequire(path.join(dir, 'package.json')).resolve(dir)
  } catch { return null }
}
function candidates(workdir) {
  const found = []
  const add = (nm) => { for (const n of LIBS) { const f = fromNodeModules(nm, n); if (f) found.push(f) } }
  add(path.join(workdir, 'node_modules'))
  const g = spawnSync('npm', ['root', '-g'], { encoding: 'utf8' })
  if (g.status === 0 && g.stdout.trim()) add(g.stdout.trim())
  const npx = path.join(os.homedir(), '.npm', '_npx')
  if (fs.existsSync(npx)) {
    const dirs = fs.readdirSync(npx).map(d => path.join(npx, d, 'node_modules')).filter(d => fs.existsSync(d))
      .sort((x, y) => fs.statSync(y).mtimeMs - fs.statSync(x).mtimeMs)
    for (const d of dirs) add(d)
  }
  return found
}
async function loadChromium(workdir) {
  for (const f of candidates(workdir)) {
    try { const m = await import(pathToFileURL(f).href); const c = (m.chromium || (m.default && m.default.chromium)); if (c) { process.stderr.write(`replay library: ${f}\n`); return c } } catch { /* next */ }
  }
  return null
}
async function launch(chromium) {
  try { return await chromium.launch({ headless: true }) } catch { /* try the installed Chrome */ }
  try { return await chromium.launch({ headless: true, channel: 'chrome' }) } catch { return null }
}

// ---------- the small interface of a part ----------
const delay = ms => new Promise(r => setTimeout(r, ms))
async function poll(fn, what) {
  const end = Date.now() + CHECK_MS
  let last = ''
  for (;;) {
    try { const v = await fn(); if (v === true) return; last = String(v) } catch (e) { last = String(e && e.message || e).slice(0, 100) }
    if (Date.now() >= end) throw new Error(`${what} not met${last ? ': ' + last : ''}`)
    await delay(100)
  }
}
function locator(page, tg) {
  if (!tg || typeof tg !== 'object') throw new Error('bad target')
  if (tg.role) return page.getByRole(String(tg.role), tg.name === undefined ? {} : { name: String(tg.name) })
  if (tg.label !== undefined) return page.getByLabel(String(tg.label))
  if (tg.text !== undefined) return page.getByText(String(tg.text))
  if (tg.css !== undefined) return page.locator(String(tg.css))
  throw new Error('bad target')
}
function makeApi(page, origin) {
  let checks = 0
  // Every call of a part is kept, so that a call with no await cannot pass the step before its check ran: run() waits for all of them.
  const pending = []
  const track = o => Object.fromEntries(Object.entries(o).map(([k, fn]) => [k, (...a) => { const p = Promise.resolve(fn(...a)); p.catch(() => {}); pending.push(p); return p }]))
  const rawUi = {
    async goto(p) {
      if (typeof p !== 'string' || !/^\/(?![\/\\])[^\u0000-\u0020\\]*$/.test(p)) throw new Error('goto takes a path that starts with one /')
      await page.goto(origin + p)
    },
    click: tg => locator(page, tg).first().click({ timeout: CHECK_MS }),
    fill: (tg, text) => locator(page, tg).first().fill(String(text), { timeout: CHECK_MS }),
    select: (tg, v) => locator(page, tg).first().selectOption(String(v), { timeout: CHECK_MS }),
    check: (tg, on) => locator(page, tg).first().setChecked(on !== false, { timeout: CHECK_MS }),
    press: (tg, key) => locator(page, tg).first().press(String(key), { timeout: CHECK_MS }),
  }
  const rawT = {
    async see(text) { checks++; await poll(async () => (await page.getByText(String(text)).count()) > 0, `see "${String(text).slice(0, 40)}"`) },
    async notSee(text) { checks++; await poll(async () => (await page.getByText(String(text)).count()) === 0, `notSee "${String(text).slice(0, 40)}"`) },
    async count(tg, n) { checks++; await poll(async () => (await locator(page, tg).count()) === Number(n), `count ${n}`) },
    async value(tg, text) { checks++; await poll(async () => (await locator(page, tg).first().inputValue()) === String(text), 'value') },
    async path(p) { checks++; await poll(async () => new URL(page.url()).pathname === String(p), `path ${p}`) },
  }
  return { ui: track(rawUi), t: track(rawT), checks: () => checks, pending: () => pending.length, settle: from => Promise.allSettled(pending.slice(from)) }
}

// ---------- the commands ----------
function out(l) { process.stdout.write(l + '\n') }
function fail2(code) { out(code); process.exit(2) }

async function run(td, rd, mode, url, allowCsv, workdir, asked) {
  const sc = readScroll(td)
  if (!sc) fail2('bad-args')
  let origin
  try { origin = new URL(url).origin; if (!/^https?:/.test(origin)) throw new Error('x') } catch { fail2('no-url') }
  const askMap = new Map()
  for (const a of asked) { const [id, h] = a.split(':'); if (ID_RE.test(id || '') && (mode === 'verify' ? h === undefined : SHA_RE.test(h || ''))) askMap.set(id, h) }
  const order = sc.steps.map(s => s.id).filter(id => askMap.has(id))
  const chromium = await loadChromium(workdir)
  if (!chromium) fail2('no-playwright')
  const browser = await launch(chromium)
  if (!browser) fail2('no-browser')
  const allowed = new Set(['localhost', '127.0.0.1', '::1', '[::1]', ...allowCsv.split(',').map(s => s.trim().toLowerCase()).filter(Boolean)])
  const hostOk = u => { if (u === 'about:blank') return true; try { const x = new URL(u); return /^https?:$/.test(x.protocol) && allowed.has(x.hostname.toLowerCase()) } catch { return false } }
  const idx = readIndex(td)
  const resFile = path.join(rd, mode === 'verify' ? 'verify.tsv' : 'replay.tsv')
  fs.mkdirSync(rd, { recursive: true })
  fs.appendFileSync(resFile, '')
  const results = new Map()
  const record = (id, r, h) => { results.set(id, r); fs.appendFileSync(resFile, mode === 'verify' ? `${id}\t${h || ''}\t${r}\n` : `${id}\t${r}\n`) }
  let ext = false
  let dead = false
  const context = await browser.newContext()
  const guardPage = p => {
    const trip = () => { if (!ext) { ext = true; context.close().catch(() => {}) } }
    p.on('request', r => { try { if (r.isNavigationRequest() && !hostOk(r.url())) trip() } catch { /* ignore */ } })
    p.on('framenavigated', f => { try { if (f === p.mainFrame() && !hostOk(f.url())) trip() } catch { /* ignore */ } })
  }
  await context.route('**/*', route => {
    const r = route.request()
    let nav = false
    try { nav = r.isNavigationRequest() } catch { /* ignore */ }
    if (nav && !hostOk(r.url())) { ext = true; return route.abort() }
    return route.continue()
  })
  context.on('page', guardPage)
  const page = await context.newPage()
  guardPage(page)
  const api = makeApi(page, origin)
  for (const id of order) {
    if (ext || dead) { record(id, 'not-run'); continue }
    const step = sc.steps.find(s => s.id === id)
    if ((Array.isArray(step.needs) ? step.needs : []).some(n => results.get(n) !== 'pass')) { record(id, 'need-failed'); continue }
    const f = path.join(td, 'script', `${id}.mjs`)
    const row = idx.get(id)
    if (!plain(f) || !row) { record(id, 'stale'); continue }
    const bytes = fs.readFileSync(f)
    const h = sha(bytes)
    if (row.part !== h || row.step !== stepHash(step, sc) || (mode !== 'verify' && askMap.get(id) !== h)) { record(id, 'stale', h); continue }
    let result = 'pass'
    const before = api.checks(), from = api.pending()
    let timedOut = false
    try {
      const mod = await import('data:text/javascript;base64,' + bytes.toString('base64'))
      let timer
      const work = (async () => {
        await mod.default({ ui: api.ui, t: api.t })
        // A call with no await still counts: wait for every call, and fail the step when one failed.
        if ((await api.settle(from)).some(x => x.status === 'rejected')) throw new Error('a call failed')
      })()
      await Promise.race([work, new Promise((_, rej) => { timer = setTimeout(() => { timedOut = true; rej(new Error('step time')) }, STEP_SECONDS * 1000) })]).finally(() => clearTimeout(timer))
      if (api.checks() === before) result = 'no-check'
    } catch { result = ext ? 'external-redirect' : 'fail' }
    // A step that ran out of time may still act on the page: close the context, so that it cannot touch the next step. The steps after it did not run.
    if (timedOut) { dead = true; await context.close().catch(() => {}) }
    if (ext) result = 'external-redirect'
    if (result === 'pass' && mode !== 'verify') {
      try {
        if (!hostOk(page.url())) { ext = true; result = 'external-redirect' } else {
          const shots = path.join(rd, 'shots')
          fs.mkdirSync(shots, { recursive: true })
          await page.screenshot({ path: path.join(shots, `${id}.png`) })
          let text = ''
          try { text = await page.innerText('body') } catch { /* no text */ }
          let aria = ''
          try { aria = await page.locator('body').ariaSnapshot() } catch { /* an older library */ }
          fs.writeFileSync(path.join(shots, `${id}.txt`), `url: ${page.url()}\n${cut(text)}\n${aria ? `${cut(aria)}\n` : ''}`)
        }
      } catch { result = 'fail' }
    } else if (result === 'fail' && !ext) {
      try { fs.mkdirSync(path.join(rd, 'replay'), { recursive: true }); await page.screenshot({ path: path.join(rd, 'replay', `${id}.png`) }) } catch { /* no picture */ }
    }
    record(id, result, h)
  }
  await context.close().catch(() => {})
  await browser.close().catch(() => {})
}

if (process.argv[1] && fs.realpathSync(process.argv[1]) === fs.realpathSync(fileURLToPath(import.meta.url))) {
  const [cmd, td, a3, ...rest] = process.argv.slice(2)
  if (!td) fail2('bad-args')
  if (cmd === 'check') out(checkPart(td, a3 || ''))
  else if (cmd === 'add') { if (!ID_RE.test(a3 || '')) fail2('bad-args'); addPart(td, a3) }
  else if (cmd === 'drop') { if (!ID_RE.test(a3 || '')) fail2('bad-args'); dropPart(td, a3) }
  else if (cmd === 'parts') for (const l of listParts(td, a3 || '')) out(l)
  else if (cmd === 'run') {
    const [mode, url, allow, workdir, ...asked] = rest
    if (!['replay', 'verify'].includes(mode)) fail2('bad-args')
    await run(td, a3, mode, url || '', allow || '', workdir || '.', asked)
  } else fail2('bad-args')
}
