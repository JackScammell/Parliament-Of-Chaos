// A stub of the playwright package for scripts/ci/trial_fixture.sh (#374): CI has no browser.
// It fetches the page with http and keeps the page text, so a part can run and fail for real.
// The file "mode" beside it holds: nobrowser, or bundled-missing (only channel chrome works).
'use strict'
const http = require('http'), fs = require('fs'), path = require('path')
let mode = ''
try { mode = fs.readFileSync(path.join(__dirname, 'mode'), 'utf8').trim() } catch (e) { /* no mode */ }
const get = u => new Promise((res, rej) => http.get(u, r => { let b = ''; r.on('data', d => { b += d }); r.on('end', () => res({ status: r.statusCode, headers: r.headers, body: b })) }).on('error', rej))
const PNG = Buffer.from('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==', 'base64')
class Page {
  constructor(ctx) { this.ctx = ctx; this.u = 'about:blank'; this.html = ''; this.h = {}; this.fr = { url: () => this.u } }
  on(e, f) { (this.h[e] = this.h[e] || []).push(f) }
  emit(e, a) { (this.h[e] || []).forEach(f => f(a)) }
  mainFrame() { return this.fr }
  url() { return this.u }
  text() { return this.html.replace(/<[^>]*>/g, ' ').replace(/\s+/g, ' ').trim() }
  async goto(u) {
    let cur = u
    for (let i = 0; i < 6; i++) {
      const rq = { url: () => cur, isNavigationRequest: () => true }
      let aborted = false
      if (i === 0) for (const r of this.ctx.routes) await r({ request: () => rq, abort: () => { aborted = true }, continue: () => {} })
      if (aborted) throw new Error('aborted')
      this.emit('request', rq)
      if (this.ctx.closed) throw new Error('closed')
      const host = new URL(cur).hostname
      if (host !== '127.0.0.1' && host !== 'localhost') throw new Error('unreachable')
      const r = await get(cur)
      if (r.status >= 300 && r.status < 400) { cur = new URL(r.headers.location, cur).href; continue }
      this.u = cur; this.html = r.body
      this.emit('framenavigated', this.fr)
      return
    }
  }
  loc(kind, arg, opt) { return new Loc(this, kind, arg, opt) }
  getByText(t) { return this.loc('text', t) }
  getByLabel(t) { return this.loc('text', t) }
  getByRole(r, o) { return this.loc('text', (o && o.name) || r) }
  locator(c) { return this.loc('css', c) }
  async screenshot(o) { fs.writeFileSync(o.path, PNG) }
  async innerText() { return fs.existsSync(path.join(__dirname, 'long')) ? this.text() + ' ' + 'x'.repeat(250000) : this.text() }
}
class Loc {
  constructor(p, kind, arg) { this.p = p; this.kind = kind; this.arg = arg }
  first() { return this }
  async count() {
    if (this.kind === 'text') return this.p.text().split(this.arg).length - 1
    if (this.kind === 'css' && this.arg === 'body') return 1
    return this.p.html.split(`class="${String(this.arg).replace(/^\./, '')}"`).length - 1
  }
  async click() {
    const m = this.p.html.match(new RegExp(`<a href="([^"]*)">[^<]*${this.arg}`))
    if (!m) throw new Error('no such link')
    await this.p.goto(new URL(m[1], this.p.u).href)
  }
  async fill() {}
  async selectOption() {}
  async setChecked() {}
  async press() {}
  async inputValue() { const m = this.p.html.match(/value="([^"]*)"/); return m ? m[1] : '' }
}
class Context {
  constructor() { this.routes = []; this.pages = []; this.closed = false; this.h = {} }
  async route(pat, f) { this.routes.push(f) }
  on(e, f) { this.h[e] = f }
  async newPage() { const p = new Page(this); this.pages.push(p); return p }
  async close() { this.closed = true }
}
exports.chromium = {
  async launch(o) {
    if (mode === 'nobrowser' || (mode === 'bundled-missing' && !(o && o.channel === 'chrome'))) throw new Error('no browser')
    return { async newContext() { return new Context() }, async close() {} }
  },
}
