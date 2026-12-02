import { describe, expect, test } from 'claude-code/testing'

import type { Run } from '../types'
import {
  addSpawn,
  announces,
  classify,
  keepsDescription,
  memberKey,
  applyAgentList,
  applyCompletion,
  memberType,
  missingFloor,
  parseVerdict,
  runState,
  statusLine,
} from '../hooks/tally'
import type { Spawn } from '../hooks/tally'

function spawn(runs: Run[], agentId: string, type: string, parentId: string | null = 'council') {
  return addSpawn(runs, { agentId, type, parentId, parentLabel: 'senior-council' }).runs
}

function first(runs: Run[]): Run {
  const run = runs[0]
  if (run === undefined) throw new Error('no run')
  return run
}

function complete(runs: Run[], agentId: string, answer: string, reason = 'answer') {
  return applyCompletion(runs, { agentId, reason, answer, durationMs: 1000 })
}

/** A run of the two core floor members, both dispatched. */
function floor(): Run[] {
  return spawn(spawn([], 'sec', 'grumpy-security-nag'), 'code', 'grumpy-code-reviewer')
}

describe('parseVerdict', () => {
  test('reads the final verdict line in the shapes reviewers write it', () => {
    expect(parseVerdict('## Summary\nfine\n\n## Verdict\n**APPROVE-WITH-NOTES** — two Lows')).toBe('APPROVE-WITH-NOTES')
    expect(parseVerdict('Verdict: REJECT')).toBe('REJECT')
    expect(parseVerdict('**Verdict**: `NO-FINDINGS`')).toBe('NO-FINDINGS')
    expect(parseVerdict('Final verdict — APPROVE')).toBe('APPROVE')
  })

  test('takes the last verdict line, not an earlier mention', () => {
    expect(parseVerdict('this would have been a REJECT once\n\nVerdict: APPROVE')).toBe('APPROVE')
  })

  test('a trailing note after the verdict line is not read as the verdict', () => {
    expect(parseVerdict('Verdict: APPROVE\nDeferred: nothing here rises to REJECT')).toBe('APPROVE')
  })

  test('a token only in prose is no verdict: the member is non-reporting', () => {
    expect(parseVerdict('## Issues\n1. High: this would warrant REJECT if it shipped')).toBeNull()
  })

  test('a line quoting the vocabulary is no verdict', () => {
    expect(parseVerdict('Verdict: NO-FINDINGS\nTokens: REJECT, APPROVE-WITH-NOTES, APPROVE, NO-FINDINGS')).toBe('NO-FINDINGS')
    expect(parseVerdict('REJECT, APPROVE-WITH-NOTES, APPROVE or NO-FINDINGS')).toBeNull()
  })

  test('never reads APPROVE inside APPROVE-WITH-NOTES, nor REJECT inside REJECTED', () => {
    expect(parseVerdict('`APPROVE-WITH-NOTES`')).toBe('APPROVE-WITH-NOTES')
    expect(parseVerdict('REJECTED upstream, so we rewrote it')).toBeNull()
  })

  test('a labelled verdict wins over a later line that merely starts with a token', () => {
    expect(parseVerdict('Verdict: REJECT\n\nAPPROVE once the fix lands')).toBe('REJECT')
  })

  test('a bullet in a list is never a verdict', () => {
    expect(parseVerdict('## Issues\n- REJECT: n/a')).toBeNull()
    expect(parseVerdict('1. APPROVE — would be wrong here')).toBeNull()
  })

  test('a bare verdict line is the token alone, or the token then a dash-led reason', () => {
    expect(parseVerdict('**REJECT** — two Highs')).toBe('REJECT')
    expect(parseVerdict('APPROVE')).toBe('APPROVE')
    expect(parseVerdict('APPROVE once the fix lands')).toBeNull()
  })

  test('silence is never a pass', () => {
    expect(parseVerdict('Still working on it, ready soon.')).toBeNull()
    expect(parseVerdict('verdict: approve')).toBeNull()
  })

  // B6: only the final verdict line of the member's own output is read.
  const earlyLabelThenBare = 'Verdict: REJECT was raised in round 1 and is now fixed\n\n## Issues\n- Low: a nit\n\nAPPROVE-WITH-NOTES'
  const quotedPolicyOnly = '## Summary\nAs the policy says:\n> Verdict: APPROVE'
  const earlyApproveFinalReject = 'Verdict: APPROVE\n\n## Issues\n1. High: data loss on retry\n\n## Notes\nfound late\n\nREJECT'

  test('an early labelled line never beats the final bare verdict', () => {
    expect(parseVerdict(earlyLabelThenBare)).toBe('APPROVE-WITH-NOTES')
    expect(parseVerdict(earlyApproveFinalReject)).toBe('REJECT')
  })

  test('a blockquoted line is quoted content, never a verdict', () => {
    expect(parseVerdict(quotedPolicyOnly)).toBeNull()
    expect(parseVerdict('> APPROVE')).toBeNull()
    expect(parseVerdict('Verdict: REJECT\n> Verdict: APPROVE')).toBe('REJECT')
  })

  test('CRLF line endings read the same', () => {
    const crlf = (text: string) => text.replace(/\n/g, '\r\n')
    expect(parseVerdict(crlf(earlyLabelThenBare))).toBe('APPROVE-WITH-NOTES')
    expect(parseVerdict(crlf(quotedPolicyOnly))).toBeNull()
    expect(parseVerdict(crlf(earlyApproveFinalReject))).toBe('REJECT')
    expect(parseVerdict('Verdict: REJECT\r\n')).toBe('REJECT')
  })

  test('a line naming two tokens is no verdict', () => {
    expect(parseVerdict('Verdict: APPROVE-WITH-NOTES / REJECT')).toBeNull()
  })

  test('a verdict inside a fenced code block is no verdict', () => {
    expect(parseVerdict('## Summary\nfine\n```\nVerdict: APPROVE\n```')).toBeNull()
    expect(parseVerdict('## Summary\nfine\n~~~text\nREJECT\n~~~')).toBeNull()
    // An unclosed fence runs to the end of the output.
    expect(parseVerdict('## Summary\n```diff\n+Verdict: APPROVE')).toBeNull()
  })

  test('only the last few lines are candidates', () => {
    expect(parseVerdict('Verdict: APPROVE\none\ntwo\nthree')).toBeNull()
    expect(parseVerdict('Verdict: APPROVE\none\ntwo')).toBe('APPROVE')
  })

  test('an over-long line is never matched', () => {
    expect(parseVerdict(`Verdict: APPROVE ${'x'.repeat(600)}`)).toBeNull()
    expect(parseVerdict(`Verdict ${' '.repeat(5000)}x`)).toBeNull()
  })
})

describe('memberType', () => {
  test('tracks chaos members only, never the orchestrators', () => {
    expect(memberType('chaos:grumpy-security-nag')).toBe('grumpy-security-nag')
    expect(memberType('chaos:senior-council')).toBeNull()
    expect(memberType('general-purpose')).toBeNull()
  })
})

describe('runs', () => {
  test('a floor member that never reports, even after its re-dispatch, forces INCOMPLETE', () => {
    let runs = floor()
    runs = complete(runs, 'code', 'Verdict: APPROVE')
    runs = complete(runs, 'sec', 'ran out of turns')
    expect(runState(first(runs))).toEqual({ kind: 'awaiting-redispatch', members: ['grumpy-security-nag'], worstSoFar: 'APPROVE' })

    runs = spawn(runs, 'sec2', 'grumpy-security-nag')
    expect(runs).toHaveLength(1)
    expect(runState(first(runs)).kind).toBe('live')

    runs = complete(runs, 'sec2', '', 'error')
    expect(runState(first(runs))).toEqual({
      kind: 'final',
      verdict: 'INCOMPLETE',
      reason: 'floor-silent',
      worstMember: 'APPROVE',
      dropped: [],
    })
  })

  test('a non-floor member exhausted is dropped and the run still synthesises', () => {
    let runs = spawn(floor(), 'perf', 'grumpy-performance-troll')
    runs = complete(runs, 'sec', 'Verdict: APPROVE-WITH-NOTES')
    runs = complete(runs, 'code', 'Verdict: NO-FINDINGS')
    runs = complete(runs, 'perf', 'no verdict')
    runs = spawn(runs, 'perf2', 'grumpy-performance-troll')
    runs = complete(runs, 'perf2', 'still none')
    expect(runState(first(runs))).toEqual({
      kind: 'final',
      verdict: 'APPROVE-WITH-NOTES',
      reason: null,
      worstMember: 'APPROVE-WITH-NOTES',
      dropped: ['grumpy-performance-troll'],
    })
  })

  test('a late original and its re-dispatch both reporting tally the more severe', () => {
    let runs = complete(floor(), 'code', 'Verdict: APPROVE')
    runs = complete(runs, 'sec', '', 'error')
    runs = spawn(runs, 'sec2', 'grumpy-security-nag')
    runs = complete(runs, 'sec2', 'Verdict: APPROVE')
    runs = complete(runs, 'sec', 'Verdict: REJECT')
    expect(runState(first(runs))).toMatchObject({ kind: 'final', verdict: 'REJECT', reason: null })
  })

  test('a dispatch while the same member is live is flagged as an extra dispatch', () => {
    const runs = spawn(floor(), 'sec2', 'grumpy-security-nag')
    expect(runs).toHaveLength(1)
    expect(first(runs).members[0]?.isDoubleDispatched).toBe(true)
  })

  test('a duplicate of a finished member mid-run stays in the run, flagged, and the worse verdict counts', () => {
    let runs = complete(floor(), 'sec', 'Verdict: APPROVE')
    runs = spawn(runs, 'sec2', 'grumpy-security-nag')
    expect(runs).toHaveLength(1)
    expect(first(runs).members[0]?.isDoubleDispatched).toBe(true)

    runs = complete(runs, 'sec2', 'Verdict: REJECT')
    runs = complete(runs, 'code', 'Verdict: APPROVE')
    expect(runState(first(runs))).toMatchObject({ kind: 'final', verdict: 'REJECT' })
  })

  test('once a run is final, the next dispatch starts the next run (the second pass)', () => {
    let runs = complete(floor(), 'sec', 'Verdict: REJECT')
    runs = complete(runs, 'code', 'Verdict: APPROVE')
    runs = spawn(runs, 'sec2', 'grumpy-security-nag')
    expect(runs.map(r => r.id)).toEqual([1, 2])
  })

  test('a re-dispatch after the run went final starts the next run, not a third attempt', () => {
    let runs = complete(floor(), 'sec', 'Verdict: APPROVE')
    runs = complete(runs, 'code', 'nothing')
    runs = spawn(runs, 'code2', 'grumpy-code-reviewer')
    runs = complete(runs, 'code2', 'still nothing')
    expect(runState(first(runs))).toMatchObject({ kind: 'final', verdict: 'INCOMPLETE' })

    runs = spawn(runs, 'code3', 'grumpy-code-reviewer')
    expect(runs.map(r => r.id)).toEqual([1, 2])
    expect(first(runs).members[1]?.attempts).toHaveLength(2)
  })

  test('an extra dispatch never uses up the one re-dispatch B2 owes', () => {
    let runs = spawn(floor(), 'sec2', 'grumpy-security-nag')
    runs = complete(runs, 'sec', 'nothing')
    runs = complete(runs, 'sec2', 'nothing either')
    runs = complete(runs, 'code', 'Verdict: APPROVE')
    expect(runState(first(runs))).toMatchObject({ kind: 'awaiting-redispatch', members: ['grumpy-security-nag'] })

    runs = spawn(runs, 'sec3', 'grumpy-security-nag')
    expect(first(runs).members[0]?.attempts.map(a => a.kind)).toEqual(['first', 'extra', 'redispatch'])
    runs = complete(runs, 'sec3', 'still nothing')
    expect(runState(first(runs))).toMatchObject({ kind: 'final', verdict: 'INCOMPLETE', reason: 'floor-silent' })
  })

  test('a later wave joins a review run still waiting on its floor (B1 batching)', () => {
    let runs = spawn([], 'perf', 'grumpy-performance-troll')
    runs = complete(runs, 'perf', 'Verdict: APPROVE')
    expect(runState(first(runs))).toMatchObject({ kind: 'final', reason: 'floor-missing' })

    runs = spawn(runs, 'sec', 'grumpy-security-nag')
    runs = spawn(runs, 'code', 'grumpy-code-reviewer')
    expect(runs).toHaveLength(1)
    runs = complete(runs, 'sec', 'Verdict: APPROVE')
    runs = complete(runs, 'code', 'Verdict: APPROVE-WITH-NOTES')
    expect(runState(first(runs))).toMatchObject({ kind: 'final', verdict: 'APPROVE-WITH-NOTES', reason: null })
  })

  test('privacy-paranoid is floor when dispatched', () => {
    let runs = spawn(floor(), 'pii', 'grumpy-privacy-paranoid')
    runs = complete(runs, 'sec', 'Verdict: APPROVE')
    runs = complete(runs, 'code', 'Verdict: APPROVE')
    runs = complete(runs, 'pii', 'nothing')
    runs = spawn(runs, 'pii2', 'grumpy-privacy-paranoid')
    runs = complete(runs, 'pii2', 'nothing')
    expect(runState(first(runs))).toMatchObject({ kind: 'final', verdict: 'INCOMPLETE', reason: 'floor-silent' })
  })

  test('another parent loop is another run', () => {
    let runs = spawn([], 'a1', 'grumpy-security-nag', 'council')
    runs = spawn(runs, 'a2', 'grumpy-security-nag', 'conductor')
    expect(runs).toHaveLength(2)
  })

  test('pending in the agent list is queued, killed or failed is failed, running is working', () => {
    let runs = spawn(floor(), 'perf', 'grumpy-performance-troll')
    runs = applyAgentList(runs, [
      { id: 'sec', status: 'pending' },
      { id: 'code', status: 'killed' },
      { id: 'perf', status: 'failed' },
    ])
    expect(first(runs).members.map(m => m.attempts[0]?.status)).toEqual(['queued', 'failed', 'failed'])
    runs = applyAgentList(runs, [{ id: 'sec', status: 'running' }])
    expect(first(runs).members[0]?.attempts[0]?.status).toBe('working')
  })

  test('the agent list never revives a finished attempt, and answers the same runs when nothing changed', () => {
    const runs = complete(floor(), 'sec', 'Verdict: APPROVE')
    expect(applyAgentList(runs, [{ id: 'sec', status: 'pending' }])).toBe(runs)
    expect(applyAgentList(runs, [{ id: 'code', status: 'running' }])).toBe(runs)
    expect(applyAgentList(runs, [{ id: 'code', status: 'completed' }])).toBe(runs)
  })

  test('an agent the engine dropped without delivering an answer is non-reporting', () => {
    const runs = applyAgentList(floor(), [], new Set(['code']))
    expect(first(runs).members[1]?.attempts[0]?.status).toBe('non-reporting')
  })

  test('the status line says where the run stands', () => {
    let runs = floor()
    expect(statusLine(first(runs))).toBe('fan-out 0/2')
    runs = complete(runs, 'sec', 'Verdict: APPROVE-WITH-NOTES')
    expect(statusLine(first(runs))).toBe('fan-out 1/2 · worst so far APPROVE-WITH-NOTES')
    runs = complete(runs, 'code', 'no verdict')
    expect(statusLine(first(runs))).toBe('fan-out: re-dispatch owed (grumpy-code-reviewer)')
    runs = spawn(runs, 'code2', 'grumpy-code-reviewer')
    runs = complete(runs, 'code2', 'none')
    expect(statusLine(first(runs))).toBe('fan-out: INCOMPLETE (floor never reported)')
    expect(statusLine(undefined)).toBeUndefined()
  })

  test('a review run without the core floor is INCOMPLETE, never green', () => {
    let runs = spawn([], 'perf', 'grumpy-performance-troll')
    expect(missingFloor(first(runs))).toEqual(['grumpy-security-nag', 'grumpy-code-reviewer'])
    runs = complete(runs, 'perf', 'Verdict: APPROVE')
    expect(runState(first(runs))).toEqual({
      kind: 'final',
      verdict: 'INCOMPLETE',
      reason: 'floor-missing',
      worstMember: 'APPROVE',
      dropped: [],
    })
  })

  test('a specialist-only run needs no review floor', () => {
    let runs = spawn([], 'b1', 'backend-goblin')
    expect(missingFloor(first(runs))).toEqual([])
    runs = complete(runs, 'b1', 'Verdict: APPROVE')
    expect(runState(first(runs))).toMatchObject({ kind: 'final', verdict: 'APPROVE', reason: null })
  })

  test('a runaway orchestrator cannot grow a member past three dispatches', () => {
    let runs = floor()
    for (const id of ['s2', 's3', 's4', 's5']) runs = spawn(runs, id, 'grumpy-security-nag')
    expect(first(runs).members[0]?.attempts).toHaveLength(3)
  })
})

/** Any agent that is not a Parliament member, as `classify` places it. */
function other(runs: Run[], agentId: string, type = 'general-purpose', parentId: string | null = 'council') {
  return addSpawn(runs, { agentId, type, role: 'agent', parentId, parentLabel: 'senior-council' }).runs
}

/** What the poll places for a forked loop the engine lists with no spawn. */
function adopted(agentId: string, parentId: string | null = null): Spawn {
  return { agentId, type: 'chaos:grumpy-security-nag', role: 'agent', parentId, parentLabel: 'main', isAdopted: true }
}

describe('agents that are not members', () => {
  test('are never non-reporting, never owed a re-dispatch, and never change the verdict', () => {
    let runs = other(other(other(floor(), 'gp', 'general-purpose'), 'ex', 'Explore'), 'bad', 'chaos:grumpy-security-nag')
    // A verdict line in an agent's answer is not read; an answer without one is done, not non-reporting.
    runs = complete(runs, 'gp', 'Verdict: REJECT')
    runs = complete(runs, 'ex', 'Found three files.')
    runs = complete(runs, 'bad', '', 'error')
    const agents = first(runs).members.slice(2)
    expect(agents.map(m => [m.role, m.isFloor, m.attempts[0]?.status, m.attempts[0]?.verdict])).toEqual([
      ['agent', false, 'done', null],
      ['agent', false, 'done', null],
      ['agent', false, 'failed', null],
    ])

    runs = complete(complete(runs, 'sec', 'Verdict: APPROVE'), 'code', 'Verdict: APPROVE-WITH-NOTES')
    expect(runState(first(runs))).toEqual({
      kind: 'final',
      verdict: 'APPROVE-WITH-NOTES',
      reason: null,
      worstMember: 'APPROVE-WITH-NOTES',
      dropped: [],
    })
  })

  test('a failed agent is never owed, never dropped, and never forces INCOMPLETE', () => {
    let runs = other(floor(), 'gp')
    runs = complete(runs, 'gp', '', 'error')
    runs = complete(complete(runs, 'sec', 'Verdict: APPROVE'), 'code', 'Verdict: APPROVE')
    expect(runState(first(runs))).toEqual({ kind: 'final', verdict: 'APPROVE', reason: null, worstMember: 'APPROVE', dropped: [] })
  })

  test('a live agent is not counted in a review run and does not keep a finished one live', () => {
    let runs = other(floor(), 'gp')
    expect(statusLine(first(runs))).toBe('fan-out 0/2')
    runs = complete(runs, 'sec', 'Verdict: APPROVE')
    expect(statusLine(first(runs))).toBe('fan-out 1/2 · worst so far APPROVE')
    runs = complete(runs, 'code', 'Verdict: REJECT')
    expect(first(runs).members[2]?.attempts[0]?.status).toBe('working')
    expect(runState(first(runs))).toMatchObject({ kind: 'final', verdict: 'REJECT' })
    expect(statusLine(first(runs))).toBe('fan-out: REJECT')
  })

  test('a run of other agents alone is live while any is, then ended: done', () => {
    let runs = other(other([], 'a1', 'general-purpose', 'main'), 'a2', 'Explore', 'main')
    expect(runs).toHaveLength(1)
    expect(runState(first(runs))).toEqual({ kind: 'live', finished: 0, total: 2, worstSoFar: null })
    runs = complete(runs, 'a1', 'done')
    expect(statusLine(first(runs))).toBe('fan-out 1/2')
    runs = complete(runs, 'a2', 'Verdict: REJECT')
    expect(runState(first(runs))).toEqual({ kind: 'ended', total: 2, failed: 0 })
    expect(statusLine(first(runs))).toBe('fan-out: done')
  })

  test('a run of other agents alone that lost some ends done, N failed', () => {
    let runs = other(other(other([], 'a1', 'general-purpose', 'main'), 'a2', 'Explore', 'main'), 'a3', 'Plan', 'main')
    runs = complete(runs, 'a1', 'ok')
    runs = complete(runs, 'a2', '', 'error')
    // Dropped by the engine without an answer: failed, never non-reporting.
    runs = applyAgentList(runs, [], new Set(['a3']))
    expect(first(runs).members[2]?.attempts[0]?.status).toBe('failed')
    expect(runState(first(runs))).toEqual({ kind: 'ended', total: 3, failed: 2 })
    expect(statusLine(first(runs))).toBe('fan-out: done, 2 failed')
  })

  test('an agent listed completed is done; a member listed completed waits for its verdict', () => {
    let runs = other(spawn([], 'sec', 'grumpy-security-nag'), 'gp')
    runs = applyAgentList(runs, [
      { id: 'sec', status: 'completed' },
      { id: 'gp', status: 'completed' },
    ])
    expect(first(runs).members.map(m => m.attempts[0]?.status)).toEqual(['working', 'done'])
  })

  test('a run of agents alone that has ended is never joined: the next dispatch is the next run', () => {
    let runs = other([], 'a1', 'general-purpose', 'main')
    runs = complete(runs, 'a1', 'ok')
    runs = spawn(runs, 'sec', 'grumpy-security-nag', 'main')
    expect(runs.map(r => r.id)).toEqual([1, 2])
  })
})

describe('adoption', () => {
  test('a spawn of an id only the poll adopted replaces it, fresh and working, in a new run', () => {
    const runs = addSpawn([], adopted('L')).runs
    expect(first(runs).members[0]).toMatchObject({ role: 'agent', isAdopted: true, isFloor: false })

    const placed = addSpawn(runs, { agentId: 'L', type: 'grumpy-security-nag', parentId: null, parentLabel: 'main' })
    expect(placed.isNewRun).toBe(true)
    expect(placed.runs).toHaveLength(1)
    const run = first(placed.runs)
    expect(run.id).toBe(2)
    expect(run.members).toHaveLength(1)
    expect(run.members[0]).toMatchObject({ type: 'grumpy-security-nag', role: 'member', isFloor: true })
    expect(run.members[0]?.isAdopted).toBeUndefined()
    expect(run.members[0]?.attempts).toEqual([{ agentId: 'L', kind: 'first', status: 'working', verdict: null, durationMs: null }])
  })

  test('the replaced member leaves its run, which keeps its other agents', () => {
    let runs = addSpawn(addSpawn([], adopted('L')).runs, adopted('M')).runs
    expect(first(runs).members).toHaveLength(2)
    runs = addSpawn(runs, { agentId: 'L', type: 'grumpy-security-nag', parentId: null, parentLabel: 'main' }).runs
    const holding = (id: string) => runs.flatMap(r => r.members.filter(m => m.attempts.some(a => a.agentId === id)))
    expect(holding('L')).toHaveLength(1)
    expect(holding('L')[0]).toMatchObject({ role: 'member', isFloor: true })
    expect(holding('L')[0]?.isAdopted).toBeUndefined()
    expect(holding('M')).toHaveLength(1)
    expect(holding('M')[0]?.isAdopted).toBe(true)
  })

  test('a run id is never reused when the adopted run is dropped', () => {
    let runs = addSpawn([], adopted('L', 'p1')).runs
    runs = other(runs, 'x', 'general-purpose', 'p2')
    expect(runs.map(r => r.id)).toEqual([1, 2])
    runs = addSpawn(runs, { agentId: 'L', type: 'grumpy-code-reviewer', parentId: 'p1', parentLabel: 'p1' }).runs
    expect(runs.map(r => r.id)).toEqual([2, 3])
  })

  test('a second adoption of a tracked id changes nothing', () => {
    const once = addSpawn([], adopted('L')).runs
    const twice = addSpawn(once, adopted('L'))
    expect(twice.isNewRun).toBe(false)
    expect(twice.runs).toEqual(once)
    // Nor does an adoption of an id a real spawn placed.
    const real = floor()
    expect(addSpawn(real, adopted('sec', 'council')).runs).toEqual(real)
  })

  test('an adopted attempt that already ended carries its end over, never shown working forever', () => {
    let runs = complete(addSpawn([], adopted('L')).runs, 'L', '', 'error')
    let placed = addSpawn(runs, { agentId: 'L', type: 'grumpy-security-nag', parentId: null, parentLabel: 'main' })
    expect(first(placed.runs).members[0]?.attempts).toEqual([{ agentId: 'L', kind: 'first', status: 'failed', verdict: null, durationMs: 1000 }])

    // Done as an untallied agent: as a member that is completed with no verdict read, until its answer arrives.
    runs = complete(addSpawn([], adopted('M')).runs, 'M', 'Verdict: APPROVE')
    placed = addSpawn(runs, { agentId: 'M', type: 'grumpy-code-reviewer', parentId: null, parentLabel: 'main' })
    expect(first(placed.runs).members[0]?.attempts[0]).toMatchObject({ status: 'non-reporting', durationMs: 1000 })
    expect(first(complete(placed.runs, 'M', 'Verdict: APPROVE')).members[0]?.attempts[0]).toMatchObject({ status: 'done', verdict: 'APPROVE' })

    // A non-member replacement keeps `done` as it was.
    runs = complete(addSpawn([], adopted('N')).runs, 'N', 'ok')
    placed = addSpawn(runs, { agentId: 'N', type: 'Explore', role: 'agent', parentId: null, parentLabel: 'main' })
    expect(first(placed.runs).members[0]?.attempts[0]).toMatchObject({ status: 'done', durationMs: 1000 })
  })

  test('a spawn for an id a real spawn placed changes nothing', () => {
    const runs = floor()
    const again = addSpawn(runs, { agentId: 'sec', type: 'grumpy-security-nag', parentId: 'council', parentLabel: 'senior-council' })
    expect(again.isNewRun).toBe(false)
    expect(again.runs).toEqual(runs)
    expect(first(again.runs).members[0]?.attempts).toHaveLength(1)
  })
})

describe('floor-review fixes', () => {
  test('a review run counts its members only, not other agents beside them', () => {
    let runs = spawn([], 'sec', 'grumpy-security-nag')
    for (const id of ['g1', 'g2', 'g3']) runs = other(runs, id)
    for (const id of ['g1', 'g2', 'g3']) runs = complete(runs, id, 'ok')
    expect(runState(first(runs))).toEqual({ kind: 'live', finished: 0, total: 1, worstSoFar: null })
  })

  test('run ids never repeat after a clear when the high-water id is passed', () => {
    const before = addSpawn([], { agentId: 'a', type: 'grumpy-security-nag', parentId: null, parentLabel: 'main' })
    expect(before.lastRunId).toBe(1)
    // `/fanout clear` empties the runs; the stored high-water id survives it.
    const after = addSpawn([], { agentId: 'b', type: 'grumpy-security-nag', parentId: null, parentLabel: 'main' }, { lastRunId: before.lastRunId })
    expect(first(after.runs).id).toBe(2)
    expect(after.lastRunId).toBe(2)
    // Joining a run uses no new id; old calls without the option still work.
    const joined = addSpawn(after.runs, { agentId: 'c', type: 'grumpy-code-reviewer', parentId: null, parentLabel: 'main' }, { lastRunId: 2 })
    expect(joined.isNewRun).toBe(false)
    expect(joined.lastRunId).toBe(2)
    expect(first(addSpawn([], { agentId: 'd', type: 'x', parentId: null, parentLabel: 'main' }).runs).id).toBe(1)
  })

  test('member types are cleaned and capped like any other type', () => {
    expect(memberType('chaos:grumpy-\u001b[31mnag\n')).toBe('grumpy- [31mnag')
    expect(memberType(`chaos:${'x'.repeat(200)}`)?.length).toBe(60)
    expect(memberType('chaos:\u0007')).toBeNull()
    expect(classify(`chaos:${'y'.repeat(200)}`)).toMatchObject({ role: 'member' })
  })

  test('a full run refuses a placement and says so; a refused replacement keeps the adopted row', () => {
    let runs: Run[] = []
    for (let i = 0; i < 32; i++) runs = other(runs, `a${i}`, 'general-purpose', 'main')
    const refused = addSpawn(runs, { agentId: 'late', type: 'Explore', role: 'agent', parentId: 'main', parentLabel: 'main' })
    expect(refused.isRefused).toBe(true)
    expect(refused.runs).toEqual(runs)
    expect(addSpawn(runs, adopted('L', 'main')).isRefused).toBe(true)

    // An adopted agent elsewhere, replaced by a spawn into the full run: refused, and the adopted row stays.
    const withAdopted = addSpawn(runs, adopted('Z', 'other')).runs
    const replaced = addSpawn(withAdopted, { agentId: 'Z', type: 'Explore', role: 'agent', parentId: 'main', parentLabel: 'main' })
    expect(replaced.isRefused).toBe(true)
    expect(replaced.runs).toEqual(withAdopted)
    expect(addSpawn([], adopted('Q')).isRefused).toBeUndefined()
  })

  test('a member past its attempt bound is refused', () => {
    let runs = spawn([], 'sec', 'grumpy-security-nag')
    runs = spawn(runs, 'sec2', 'grumpy-security-nag')
    runs = spawn(runs, 'sec3', 'grumpy-security-nag')
    const spawned = { agentId: 'sec4', type: 'grumpy-security-nag', parentId: 'council', parentLabel: 'senior-council' }
    expect(addSpawn(runs, spawned).isRefused).toBe(true)
  })

  test('predicates for the caller: announces, memberKey, keepsDescription', () => {
    expect(announces({ role: 'member' })).toBe(true)
    expect(announces({})).toBe(true)
    expect(announces({ role: 'agent' })).toBe(false)
    expect(announces(first(floor()))).toBe(true)
    const agents = other([], 'g1', 'general-purpose', 'main')
    expect(announces(first(agents))).toBe(false)
    expect(announces(first(other(spawn(agents, 's', 'grumpy-security-nag', 'main'), 'g2', 'Explore', 'main')))).toBe(true)

    const [sec] = first(floor()).members
    const [g1] = first(agents).members
    expect(sec === undefined ? null : memberKey(sec)).toBe('grumpy-security-nag')
    expect(g1 === undefined ? null : memberKey(g1)).toBe('g1')

    expect(keepsDescription('agent', 'look around')).toBe(true)
    expect(keepsDescription('agent', '')).toBe(false)
    expect(keepsDescription('member', 'review')).toBe(false)
    expect(keepsDescription(undefined, 'review')).toBe(false)
  })
})

describe('a member that reports twice (a resume)', () => {
  test('REJECT, then a resume that answers APPROVE, keeps REJECT', () => {
    let runs = complete(floor(), 'code', 'Verdict: APPROVE')
    runs = complete(runs, 'sec', 'Verdict: REJECT')
    runs = complete(runs, 'sec', 'Verdict: APPROVE')
    expect(first(runs).members[0]?.attempts).toHaveLength(1)
    expect(first(runs).members[0]?.attempts[0]).toMatchObject({ status: 'done', verdict: 'REJECT' })
    expect(runState(first(runs))).toMatchObject({ kind: 'final', verdict: 'REJECT' })
    runs = complete(runs, 'sec', 'Verdict: APPROVE')
    expect(first(runs).members[0]?.attempts[0]).toMatchObject({ status: 'done', verdict: 'REJECT' })
  })

  test('APPROVE, then a resume that answers REJECT, shows REJECT', () => {
    let runs = complete(floor(), 'code', 'Verdict: APPROVE')
    runs = complete(runs, 'sec', 'Verdict: APPROVE')
    runs = complete(runs, 'sec', 'Verdict: REJECT')
    expect(first(runs).members[0]?.attempts[0]).toMatchObject({ status: 'done', verdict: 'REJECT' })
    expect(runState(first(runs))).toMatchObject({ kind: 'final', verdict: 'REJECT' })
  })

  test('REJECT, then a resume with no verdict or an error, keeps REJECT and done', () => {
    for (const [answer, reason] of [['no verdict here', 'answer'], ['', 'error']] as const) {
      let runs = complete(floor(), 'code', 'Verdict: APPROVE')
      runs = complete(runs, 'sec', 'Verdict: REJECT')
      runs = complete(runs, 'sec', answer, reason)
      expect(first(runs).members[0]?.attempts[0]).toMatchObject({ status: 'done', verdict: 'REJECT' })
      expect(runState(first(runs))).toMatchObject({ kind: 'final', verdict: 'REJECT' })
    }
  })
})
