// Parliament of Chaos: the join of two sets of CHANGELOG.md entries (#351).
//
// quest_merge.mjs uses it when an update has a conflict only in CHANGELOG.md. Pure: no git, no GitHub
// and no file access.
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
