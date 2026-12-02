// Pixel ghosts, one per member, drawn into a single terminal Raster.
// Each cell holds two pixels (upper and lower half block), so a ghost is real
// pixel art. Pure: a frame is a function of the members, a tick, and when each
// member's death began.

import type { Member, Verdict } from '../types'
import { hasLiveAttempt, memberVerdict } from './tally'

/** Cells each ghost's slot takes: 14 across; 7 rows of pixels, a name row, a state row. */
export const SLOT_COLUMNS = 14
export const SLOT_ROWS = 9
const PX_ROWS = 14
const GHOST_X = 2
/** Even, and every move a whole cell, so each cell's half-block pattern holds from frame to frame. */
const GHOST_Y = 2
/** The pixel row a failed ghost sinks into: the slot's last. */
const GROUND_Y = PX_ROWS - 1
const TOMB_X = 2
const TOMB_TOP = 4

const NONE = -1
/** The terminal's own colour, in a Raster cell. */
export const DEFAULT = 0x01000000
const UPPER = 0x2580
const LOWER = 0x2584
const SPACE = 0x20

export const ORANGE = 0xd97757
export const GREY = 0x7a7a7a
/**
 * The silent ghost: a pale cool outline round a dark fill. No one colour reaches
 * 3:1 against dark, mid-grey and white backgrounds at once, so the two tones
 * share the work: the outline stands out on dark and mid-grey (9.9:1 on #1e1e1e,
 * 4.3:1 on #5a5a5a, 3.5:1 on #666666) and on white the fill draws the shape
 * (13.6:1, and 8.4:1 against its own outline).
 */
const SILENT_EDGE = 0xc4ccd6
const SILENT_FILL = 0x2e2e2e
/** The silent ghost's dimmed eyes: hollow, not bright, so they do not merge into its pale outline. */
const SILENT_EYES = 0x8a8f96
const FAILED = 0x8e2c2c
const WHITE = 0xf5f5f5
const STONE = 0x9ea4aa
const STONE_DARK = 0x6e757c
const EARTH = 0x6b4f3a
const GRASS = 0x3f9a4a
const PETAL = 0xe86a92
const PUPIL = 0x1a1a1a
const GOLD = 0xf2c94c
const STEEL = 0x8a9ba8
const STEEL_DARK = 0x5d6d79
const BLUE = 0x4c8dff
const HARDHAT = 0xffd400
const HARDHAT_BRIM = 0xb07a00
/** A finished agent that is not a Parliament member: it has no verdict to colour it. */
const FINISHED = 0x6e9fd1

export const VERDICT_RGB: Record<Verdict, number> = {
  REJECT: 0xf85149,
  'APPROVE-WITH-NOTES': 0xe3b341,
  APPROVE: 0x3fb950,
  'NO-FINDINGS': 0x3fb950,
}

const SHORT_VERDICT: Record<Verdict, string> = {
  REJECT: 'REJECT',
  'APPROVE-WITH-NOTES': 'NOTES',
  APPROVE: 'APPROVE',
  'NO-FINDINGS': 'NO-FINDINGS',
}

const SHORT_NAME: Record<string, string> = {
  'grumpy-security-nag': 'security',
  'grumpy-code-reviewer': 'code',
  'grumpy-performance-troll': 'perf',
  'grumpy-accessibility-auditor': 'a11y',
  'grumpy-documentation-pedant': 'docs',
  'grumpy-testing-tyrant': 'tests',
  'grumpy-privacy-paranoid': 'privacy',
  'grumpy-i18n-nitpicker': 'i18n',
  'grumpy-budget-hawk': 'budget',
  'grumpy-architecture-skeptic': 'arch',
  'grumpy-maintainability-curmudgeon': 'maint',
  'grumpy-standards-enforcer': 'standards',
  'general-purpose': 'general',
  'chaos:senior-council': 'council',
  'chaos:deliberation-conductor': 'conductor',
}

const BODY = ['...####...', '.########.', '##########', '##########', '##########', '##########', '##########', '##########']
/**
 * The skirt: one whole cell (two identical pixel rows) under the body, mirror
 * symmetric, in two wiggle frames. With GHOST_Y and every move even, each skirt
 * cell is fully filled or fully empty: no half-cell notches above the gap below.
 */
const SKIRTS = ['##..##..##', '#.##..##.#']
const SKIRT_ROWS = 2

export type Look = 'working' | 'queued' | 'done' | 'non-reporting' | 'failed'

/**
 * The shared rhythm. Every ghost reads the same tick with no per-slot phase, so
 * neighbours move together. One cycle is CYCLE ticks (8 x 150 ms = 1.2 s): the
 * hem flutters every 2 ticks, a working ghost bobs one whole cell (2 px) down
 * for the cycle's second half, and its eyes glance once a cycle.
 */
export const CYCLE = 8

/** Ticks each death sequence plays, from the tick the member was first seen terminal, before it settles. */
export const SETTLE_TICKS: Record<'failed' | 'non-reporting', number> = { failed: 24, 'non-reporting': 16 }

/**
 * The key a member's death is timed by in `Motion.endedAt`: the agent id of its
 * latest attempt, so a re-dispatch that also ends plays a sequence of its own.
 */
export function deathKey(member: Member): string {
  return member.attempts[member.attempts.length - 1]?.agentId ?? member.type
}

/** How a frame moves, beyond the tick. */
export type Motion = {
  /** The tick each member (by `deathKey`) was first seen failed or silent. A member missing here is drawn settled. */
  endedAt?: ReadonlyMap<string, number>
  /** Settled poses and no motion at all: `/fanout still`. */
  isStill?: boolean
}

/** What a member's ghost shows: live attempts first, then a verdict (or, for any other agent, its answer), then how it ended. */
export function lookOf(member: Member): Look {
  const live = [...member.attempts].reverse().find(a => a.status === 'queued' || a.status === 'working')
  if (live !== undefined) return live.status === 'queued' ? 'queued' : 'working'
  if (memberVerdict(member) !== null) return 'done'
  const last = member.attempts[member.attempts.length - 1]
  // Done with no verdict is an agent that is not a member: it answered.
  if (last?.status === 'done') return 'done'

  return last?.status === 'failed' ? 'failed' : 'non-reporting'
}

/** Ticks into a dying member's sequence, or Infinity once it has settled (or when its start is unknown, or stilled). */
function deathAge(member: Member, look: Look, tick: number, motion: Motion): number {
  if (look !== 'failed' && look !== 'non-reporting') return Infinity
  const start = motion.endedAt?.get(deathKey(member))
  if (motion.isStill === true || start === undefined) return Infinity
  const age = Math.max(0, tick - start)

  return age >= SETTLE_TICKS[look] ? Infinity : age
}

export function shortName(type: string): string {
  return (SHORT_NAME[type] ?? type.replace(/^[^:]*:/, '').replace(/^grumpy-/, '')).slice(0, SLOT_COLUMNS - 1)
}

/** The ghost grid's size for this many members in this many columns. */
export function gridSize(count: number, columns: number): { columns: number; rows: number; perRow: number } {
  const perRow = Math.max(1, Math.floor(columns / SLOT_COLUMNS))
  const across = Math.max(1, Math.min(count, perRow))

  return { columns: across * SLOT_COLUMNS, rows: Math.max(1, Math.ceil(count / perRow)) * SLOT_ROWS, perRow }
}

type Pixels = number[][]
type At = (x: number, y: number, rgb: number) => void
/** A character laid over the folded cells: slot column, cell row, glyph, foreground, background. */
type Glyph = { x: number; y: number; ch: string; fg: number; bg: number }
/** How the body shows: whole, as an outline (the fade's halfway step), or not at all. */
type Show = 'full' | 'outline' | 'none'
/** The live and dying looks' eyes, 3 by 3 on rows 3-5; then the finished faces, two rows (3-4) to leave the belly free. */
type Eyes = 'look' | 'sleep' | 'x' | 'blank' | 'puzzled' | FinishedFace
type FinishedFace = 'happy' | 'ahead' | 'aside' | 'glare'
/** `emblem`: the verdict a finished member wears on its belly, or null for none. */
/** `edge`: a colour for the body's edge pixels, when it differs from the body's. */
type Pose = { dx: number; dy: number; hem: number; glance: number; body: number; edge?: number; whites?: number; eyes: Eyes; show: Show; isClipped: boolean; emblem: Verdict | null }

function blank(): Pixels {
  return Array.from({ length: PX_ROWS }, () => Array<number>(SLOT_COLUMNS).fill(NONE))
}

function put(px: Pixels, x: number, y: number, rgb: number): void {
  const row = px[y]
  if (row !== undefined && x >= 0 && x < SLOT_COLUMNS) row[x] = rgb
}

function isBodyAt(x: number, y: number, skirt: string): boolean {
  const line = y >= BODY.length && y < BODY.length + SKIRT_ROWS ? skirt : BODY[y]

  return line?.[x] === '#'
}

function drawGhost(px: Pixels, member: Member, pose: Pose): void {
  if (pose.show === 'none') return
  const oy = GHOST_Y + pose.dy
  const at: At = (x, y, rgb) => {
    // A sinking ghost goes into the ground, not through it.
    if (pose.isClipped && oy + y >= GROUND_Y) return
    put(px, GHOST_X + pose.dx + x, oy + y, rgb)
  }
  const hem = SKIRTS[pose.hem % 2] as string

  // A solid body; an outline keeps only its edge pixels.
  for (let y = 0; y < BODY.length + SKIRT_ROWS; y++) {
    for (let x = 0; x < 10; x++) {
      if (!isBodyAt(x, y, hem)) continue
      const isEdge = !isBodyAt(x - 1, y, hem) || !isBodyAt(x + 1, y, hem) || !isBodyAt(x, y - 1, hem) || !isBodyAt(x, y + 1, hem)
      if (pose.show === 'outline' && !isEdge) continue
      at(x, y, isEdge ? pose.edge ?? pose.body : pose.body)
    }
  }
  if (pose.show === 'outline') return

  // Privacy's shades stand in for its eyes, whatever its mood.
  if (member.type !== 'grumpy-privacy-paranoid') drawEyes(at, pose)
  drawAccessory(at, member.type, pose.eyes in FINISHED_FACES)
  if (pose.emblem !== null) drawEmblem(at, pose.emblem, pose.body)

  // The floor wears a crown.
  if (member.isFloor) drawCrown(at, 2)
}

/** A crown six pixels wide, centred over the four-pixel head when `x0` is 2: three points over a band. */
function drawCrown(at: At, x0: number): void {
  for (const x of [x0, x0 + 2, x0 + 3, x0 + 5]) at(x, -2, GOLD)
  for (let x = x0; x <= x0 + 5; x++) at(x, -1, GOLD)
}

/**
 * The outcome emblem, worn on the belly in an ink chosen for its body (EMBLEM_INK): four pixels across (ghost x
 * 3-6, centred on the 10-pixel body) and three rows (5-7), between the two-row
 * finished face and the skirt, so the silhouette and all three feet stay whole.
 * Its top row keeps to the nose columns (4-5) or to a column the face leaves
 * clear, so it never runs into an eye. It tells the verdicts apart by shape:
 * a tick, a short line over a long one (notes), a cross, an empty ring.
 */
const EMBLEM: Record<Verdict, readonly string[]> = {
  APPROVE: ['....#', '#..#.', '.##..'],
  'APPROVE-WITH-NOTES': ['.##.', '....', '####'],
  REJECT: ['#..#', '.##.', '#..#'],
  'NO-FINDINGS': ['.##.', '#..#', '.##.'],
}
const EMBLEM_X = 3
const EMBLEM_Y = 5

/**
 * The emblem's ink on each verdict's body, for at least 3:1 (WCAG 1.4.11): a
 * deep shade of the body's own hue on the light bodies, so it reads as a marking
 * rather than a pupil (green 4.9:1, amber 6.3:1), and pure white on the red (3.4:1).
 */
export const EMBLEM_INK: Record<Verdict, number> = {
  REJECT: 0xffffff,
  'APPROVE-WITH-NOTES': 0x4a3000,
  APPROVE: 0x0b3d17,
  'NO-FINDINGS': 0x0b3d17,
}

function drawEmblem(at: At, verdict: Verdict, body: number): void {
  // A body other than the verdict's own gets the ink with more contrast against it.
  const ink = body === VERDICT_RGB[verdict] ? EMBLEM_INK[verdict] : luminance(body) > 0.18 ? PUPIL : WHITE
  EMBLEM[verdict].forEach((line, j) => {
    for (let i = 0; i < line.length; i++) if (line[i] === '#') at(EMBLEM_X + i, EMBLEM_Y + j, ink)
  })
}

/** WCAG relative luminance of a 0xRRGGBB colour. */
export function luminance(rgb: number): number {
  const lin = (c: number) => {
    const v = c / 255
    return v <= 0.03928 ? v / 12.92 : ((v + 0.055) / 1.055) ** 2.4
  }
  return 0.2126 * lin((rgb >> 16) & 255) + 0.7152 * lin((rgb >> 8) & 255) + 0.0722 * lin(rgb & 255)
}

/** WCAG contrast ratio between two 0xRRGGBB colours, 1 to 21. */
export function contrast(a: number, b: number): number {
  const [hi, lo] = [luminance(a), luminance(b)].sort((x, y) => y - x) as [number, number]
  return (hi + 0.05) / (lo + 0.05)
}

/**
 * The finished faces, rows 2-4 ('k' pupil ink, 'w' white): two-row eyes, so row 5
 * down is the emblem's. APPROVE smiles with a thin ^ per eye; NO-FINDINGS looks
 * calmly ahead; NOTES glances aside at its note; REJECT glares under brows that
 * slant down to the nose, its eyes narrowed to leave columns 3 and 6 clear of the cross.
 */
const FACES: Record<FinishedFace, readonly string[]> = {
  happy: ['..........', '..k....k..', '.k.k..k.k.'],
  ahead: ['..........', '.wkw..wkw.', '.wkw..wkw.'],
  aside: ['..........', '.wwk..wwk.', '.wwk..wwk.'],
  glare: ['.kk....kk.', '.wwk..kww.', '.wk....kw.'],
}
const FINISHED_FACES: Record<FinishedFace, true> = { happy: true, ahead: true, aside: true, glare: true }

/** Eyes, 3 by 3 each at x 1 and 6, rows 3-5. Row 2 stays free for brows, rims and brims. */
function drawEyes(at: At, pose: Pose): void {
  const eyes = [1, 6]
  const whites = (ex: number) => {
    for (let i = 0; i < 3; i++) for (let j = 0; j < 3; j++) at(ex + i, 3 + j, pose.whites ?? WHITE)
  }
  if (pose.eyes in FINISHED_FACES) {
    FACES[pose.eyes as FinishedFace].forEach((line, j) => {
      for (let i = 0; i < line.length; i++) if (line[i] !== '.') at(i, 2 + j, line[i] === 'k' ? PUPIL : WHITE)
    })
    return
  }
  switch (pose.eyes) {
    case 'sleep':
      for (const ex of eyes) for (let i = 0; i < 3; i++) at(ex + i, 4, PUPIL)
      break
    case 'x':
      for (const ex of eyes) {
        whites(ex)
        for (const [i, j] of [[0, 0], [1, 1], [2, 2], [0, 2], [2, 0]] as const) at(ex + i, 3 + j, PUPIL)
      }
      break
    case 'blank':
      for (const ex of eyes) whites(ex)
      break
    case 'puzzled':
      // Looking up and over at the question mark.
      for (const ex of eyes) {
        whites(ex)
        at(ex + 2, 3, PUPIL)
        at(ex + 2, 4, PUPIL)
      }
      break
    case 'look':
      for (const ex of eyes) {
        whites(ex)
        at(ex + pose.glance, 4, PUPIL)
        at(ex + pose.glance, 5, PUPIL)
      }
      break
  }
}

/**
 * Accessories keep to the head and its sides: never the skirt, and with a
 * finished face (`isFinished`) nothing below row 5's sides, which is the emblem's.
 */
function drawAccessory(at: At, type: string, isFinished: boolean): void {
  switch (type) {
    case 'grumpy-security-nag':
      // A domed helmet whose brim stands proud of the body at the brow.
      for (let x = 2; x <= 7; x++) at(x, 0, STEEL)
      for (let x = 1; x <= 8; x++) at(x, 1, STEEL)
      for (let x = -1; x <= 10; x++) at(x, 2, STEEL_DARK)
      break
    case 'grumpy-architecture-skeptic':
      // A hard hat: a dome, and a dark brim wider than the head.
      for (let x = 2; x <= 7; x++) at(x, 0, HARDHAT)
      for (let x = -1; x <= 10; x++) at(x, 1, HARDHAT_BRIM)
      break
    case 'grumpy-code-reviewer':
      // Glasses: rims over each eye, a bridge between, arms to the sides. Over a
      // finished two-row face the arms rise to the rims, so a smile is not boxed in.
      for (const x of [1, 2, 3, 6, 7, 8]) at(x, 2, PUPIL)
      for (const x of [4, 5]) at(x, 3, PUPIL)
      for (const x of [0, 9]) at(x, isFinished ? 2 : 3, PUPIL)
      break
    case 'grumpy-documentation-pedant':
      // A gold monocle ringing the right eye. Round a finished two-row eye it is
      // open at the foot, its chain hanging at the side, clear of the emblem.
      for (const x of [6, 7, 8]) {
        at(x, 2, GOLD)
        if (!isFinished) at(x, 6, GOLD)
      }
      for (const y of isFinished ? [3, 4] : [3, 4, 5]) {
        at(5, y, GOLD)
        at(9, y, GOLD)
      }
      if (isFinished) at(9, 5, GOLD)
      break
    case 'grumpy-performance-troll':
      // A headband, its knot's ribbons flying off to the side.
      for (let x = 1; x <= 8; x++) at(x, 1, BLUE)
      for (const [x, y] of [[9, 1], [10, 1], [11, 2]] as const) at(x, y, BLUE)
      break
    case 'grumpy-privacy-paranoid': {
      // Shades. Over a finished face they ride a row higher (rows 2-3), as the
      // two-row faces do, leaving row 4 clear above the emblem (the tick's tip).
      const top = isFinished ? 2 : 3
      for (const ex of [1, 6]) for (let i = 0; i < 3; i++) for (let j = 0; j < 2; j++) at(ex + i, top + j, PUPIL)
      at(4, top, PUPIL)
      at(5, top, PUPIL)
      break
    }
    case 'grumpy-testing-tyrant':
      // A clipboard on the forehead, rows 0-2: a dark clip over a white board with
      // a line of writing. Not a tick, so it cannot pass for the APPROVE emblem.
      at(4, 0, STEEL_DARK)
      at(5, 0, STEEL_DARK)
      for (let x = 3; x <= 6; x++) at(x, 1, WHITE)
      for (const x of [3, 6]) at(x, 2, WHITE)
      at(4, 2, STEEL_DARK)
      at(5, 2, STEEL_DARK)
      break
  }
}

/** The ground a failed ghost sinks into: a strip of earth on the slot's last pixel row. */
function drawGround(px: Pixels): void {
  for (let x = 1; x <= 12; x++) put(px, x, GROUND_Y, EARTH)
}

/**
 * A tombstone standing on the ground, its top at pixel row `top`, as wide as the
 * ghost it replaces: an arched top and a shaded right side; once fully risen, a
 * cross, RIP, a flower and a tuft of grass at its foot (and the floor's crown).
 */
function drawTomb(px: Pixels, member: Member, top: number, glyphs: Glyph[]): void {
  for (let y = top; y < GROUND_Y; y++) {
    const inset = y === top ? 2 : y === top + 1 ? 1 : 0
    const left = TOMB_X + inset
    const right = TOMB_X + 9 - inset
    for (let x = left; x <= right; x++) put(px, x, y, x === right ? STONE_DARK : STONE)
  }
  if (top !== TOMB_TOP) return
  // An engraved cross over the inscription.
  for (const [x, y] of [[6, 5], [7, 5], [5, 6], [6, 6], [7, 6], [8, 6], [6, 7], [7, 7]] as const) put(px, x, y, STONE_DARK)
  // RIP on a cell row whose two pixel rows are both stone.
  ;['R', 'I', 'P'].forEach((ch, i) => glyphs.push({ x: TOMB_X + 3 + i, y: TOMB_TOP / 2 + 2, ch, fg: PUPIL, bg: STONE }))
  put(px, 1, GROUND_Y - 2, PETAL)
  put(px, 1, GROUND_Y - 1, GRASS)
  put(px, 12, GROUND_Y - 1, GRASS)
  if (member.isFloor) drawCrown((x, y, rgb) => put(px, x, top + y, rgb), TOMB_X + 2)
}

/**
 * The death start ticks that get the struck ghost's white flash. At most one
 * flash per CYCLE ticks (8 x 150 ms = 1.2 s) across the whole frame, so a burst
 * of failures never flashes more than once a second (WCAG 2.3.1, three flashes).
 * Decided from `endedAt` alone, so it is the same for every slot and stable as
 * deaths are added: the start ticks in order, each flashing when it comes at
 * least CYCLE after the last that flashed. Deaths starting on one tick share its
 * flash. A death that does not flash still gets its X eyes and its shudder.
 */
export function flashStarts(motion: Motion): ReadonlySet<number> {
  const out = new Set<number>()
  if (motion.isStill === true || motion.endedAt === undefined) return out
  let last = -Infinity
  for (const start of [...new Set(motion.endedAt.values())].sort((a, b) => a - b)) {
    if (start - last < CYCLE) continue
    out.add(start)
    last = start
  }
  return out
}

/** Draws one member's pixels, and any glyphs over them, for this tick. */
function drawMember(px: Pixels, glyphs: Glyph[], member: Member, look: Look, tick: number, motion: Motion, flashes: ReadonlySet<number> = flashStarts(motion)): void {
  const t = motion.isStill === true ? 0 : tick
  const beat = Math.floor(t / 2) % 4
  const idle: Pose = { dx: 0, dy: 0, hem: 0, glance: 1, body: GREY, eyes: 'look', show: 'full', isClipped: false, emblem: null }

  if (look === 'working') {
    const glance = [1, 0, 1, 2][Math.floor(t / CYCLE) % 4] ?? 1
    drawGhost(px, member, { ...idle, dy: beat >= 2 ? 2 : 0, hem: beat % 2, glance, body: ORANGE })
    return
  }
  if (look === 'queued') {
    drawGhost(px, member, { ...idle, body: GREY, eyes: 'sleep' })
    // Snoring on the same clock, half a cycle a step: quiet, z, then z and a bigger Z.
    const snore = Math.floor(t / (CYCLE / 2)) % 4
    if (snore >= 1) glyphs.push({ x: 12, y: 1, ch: 'z', fg: GREY, bg: DEFAULT })
    if (snore >= 2) glyphs.push({ x: 13, y: 0, ch: 'Z', fg: GREY, bg: DEFAULT })
    return
  }
  if (look === 'done') {
    // The belly emblem and the face say the outcome by shape; the body colour backs them up.
    // APPROVE beams, NO-FINDINGS looks calmly ahead, NOTES glances at its note, REJECT frowns.
    const verdict = memberVerdict(member)
    if (verdict === null) {
      drawGhost(px, member, { ...idle, body: FINISHED, eyes: 'happy' })
      return
    }
    const face: Record<Verdict, Pick<Pose, 'eyes' | 'glance'>> = {
      APPROVE: { eyes: 'happy', glance: 1 },
      'NO-FINDINGS': { eyes: 'ahead', glance: 1 },
      'APPROVE-WITH-NOTES': { eyes: 'aside', glance: 2 },
      REJECT: { eyes: 'glare', glance: 1 },
    }
    drawGhost(px, member, { ...idle, ...face[verdict], body: VERDICT_RGB[verdict], emblem: verdict })
    return
  }

  const age = deathAge(member, look, tick, motion)
  if (look === 'failed') {
    // Struck (a white flash, X eyes, a shudder), sinks into the ground, and a tombstone rises: RIP.
    drawGround(px)
    if (age < 6) {
      const dx = age === 5 ? 0 : age % 2 === 0 ? 1 : -1
      const isFlash = age < 2 && flashes.has(motion.endedAt?.get(deathKey(member)) ?? NaN)
      drawGhost(px, member, { ...idle, dx, body: isFlash ? WHITE : FAILED, eyes: 'x' })
    } else if (age < 16) {
      drawGhost(px, member, { ...idle, dy: 2 + 2 * Math.floor((age - 6) / 2), body: FAILED, eyes: 'x', isClipped: true })
    } else {
      const top = age === Infinity ? TOMB_TOP : Math.max(TOMB_TOP, 12 - 2 * Math.floor((age - 16) / 2))
      drawTomb(px, member, top, glyphs)
    }
    return
  }

  // Silent: the ghost looks about, fades out and back twice, then settles faded,
  // gazing up at a question mark that hangs where a queued ghost's z's would.
  if (age === Infinity) {
    drawGhost(px, member, { ...idle, body: SILENT_FILL, edge: SILENT_EDGE, whites: SILENT_EYES, eyes: 'puzzled' })
    // In the terminal's own colour, so it reads on any theme.
    glyphs.push({ x: 12, y: 0, ch: '?', fg: DEFAULT, bg: DEFAULT })
    return
  }
  const fade: Show[] = ['full', 'outline', 'none', 'outline', 'full', 'outline', 'none', 'outline']
  const step = Math.floor(age / 2)
  drawGhost(px, member, { ...idle, body: SILENT_FILL, edge: SILENT_EDGE, whites: SILENT_EYES, eyes: 'blank', show: fade[step] ?? 'full' })
}

/** One slot's cells: the ghost's pixels folded into half blocks, its glyphs, then its two text rows. */
function slotCells(member: Member, tick: number, motion: Motion, flashes: ReadonlySet<number>): number[][] {
  const look = lookOf(member)
  const px = blank()
  const glyphs: Glyph[] = []
  drawMember(px, glyphs, member, look, tick, motion, flashes)

  const rows: number[][] = []
  for (let cy = 0; cy < PX_ROWS / 2; cy++) {
    const row: number[] = []
    for (let x = 0; x < SLOT_COLUMNS; x++) {
      const top = px[cy * 2]?.[x] ?? NONE
      const bottom = px[cy * 2 + 1]?.[x] ?? NONE
      // Seam-safe: a renderer that draws half blocks from the font (xterm.js's DOM
      // renderer) leaves a hairline of the cell's background along its top edge, so
      // the background is always the colour that belongs at the top. A coloured
      // bottom is a lower half on the top's colour (a same-colour cell is then
      // glyph and background alike: solid however the font fills it). Only a lone
      // top pixel needs an upper half on the terminal's colour, and the sprites
      // never put one directly under a coloured pixel.
      if (bottom !== NONE) row.push(LOWER, bottom, top === NONE ? DEFAULT : top)
      else if (top !== NONE) row.push(UPPER, top, DEFAULT)
      else row.push(SPACE, DEFAULT, DEFAULT)
    }
    rows.push(row)
  }
  for (const g of glyphs) setChar(rows, g)

  const verdict = memberVerdict(member)
  const extra = member.isDoubleDispatched ? ' x' + member.attempts.length : ''
  // Text in the terminal's own colour, readable on light and dark themes alike:
  // colour carries nothing the words do not (the pane rows below say it too).
  rows.push(textRow(shortName(member.type) + extra))
  // Padded to three cells, so the centred word keeps its column as the dots count up.
  const dots = (motion.isStill === true ? '' : '.'.repeat(Math.floor(tick / 2) % 4)).padEnd(3)
  const state =
    look === 'done' && verdict !== null ? SHORT_VERDICT[verdict]
    : look === 'working' ? 'working' + dots
    : look === 'non-reporting' ? 'silent'
    : look
  rows.push(textRow(state))

  return rows
}

function setChar(rows: number[][], glyph: Glyph): void {
  const row = rows[glyph.y]
  if (row === undefined || glyph.x < 0 || glyph.x >= SLOT_COLUMNS) return
  row[glyph.x * 3] = glyph.ch.codePointAt(0) ?? SPACE
  row[glyph.x * 3 + 1] = glyph.fg
  row[glyph.x * 3 + 2] = glyph.bg
}

function textRow(text: string): number[] {
  const clipped = text.slice(0, SLOT_COLUMNS)
  const pad = Math.floor((SLOT_COLUMNS - clipped.length) / 2)
  const row: number[] = []
  for (let x = 0; x < SLOT_COLUMNS; x++) {
    const ch = clipped[x - pad]
    const code = ch === undefined ? SPACE : ch.codePointAt(0) ?? SPACE
    // Raster cells take printable width-1 BMP characters only.
    row.push(code >= 0x20 && code < 0x7f ? code : 0x3f, DEFAULT, DEFAULT)
  }

  return row
}

/**
 * A whole frame for the members, laid out in as many slots per row as `columns`
 * holds. Every ghost moves to the one `tick`; `motion` says when each death began
 * and whether to hold still (omitted: deaths drawn settled).
 */
export function ghostFrame(
  members: readonly Member[],
  columns: number,
  tick: number,
  motion: Motion = {},
): { columns: number; rows: number; cells: string } {
  const size = gridSize(members.length, columns)
  const grid: number[][] = Array.from({ length: size.rows }, () => [])
  const flashes = flashStarts(motion)
  members.forEach((member, i) => {
    const slot = slotCells(member, tick, motion, flashes)
    const top = Math.floor(i / size.perRow) * SLOT_ROWS
    slot.forEach((row, r) => grid[top + r]?.push(...row))
  })
  // Pad short rows (the last row of slots, or no members at all) with blanks.
  for (const row of grid) while (row.length < size.columns * 3) row.push(SPACE, DEFAULT, DEFAULT)

  return { columns: size.columns, rows: size.rows, cells: encodeCells(grid.flat()) }
}

/** Raster `cells` from row-major `[codePoint, foreground, background]` words. */
export function encodeCells(words: readonly number[]): string {
  const bytes = new Uint8Array(words.length * 4)
  const view = new DataView(bytes.buffer)
  words.forEach((word, i) => view.setUint32(i * 4, word >>> 0, true))

  return base64(bytes)
}

/**
 * Whether any member's ghost moves between frames at this tick: a live member,
 * or a death sequence still playing (timed by `endedAt`, as in `Motion`).
 */
export function isAnimated(members: readonly Member[], tick = 0, endedAt?: ReadonlyMap<string, number>): boolean {
  const motion: Motion = endedAt === undefined ? {} : { endedAt }

  return members.some(m => hasLiveAttempt(m) || deathAge(m, lookOf(m), tick, motion) !== Infinity)
}

const ALPHABET = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/'

function base64(bytes: Uint8Array): string {
  let out = ''
  for (let i = 0; i < bytes.length; i += 3) {
    const a = bytes[i] ?? 0
    const b = bytes[i + 1] ?? 0
    const c = bytes[i + 2] ?? 0
    const n = (a << 16) | (b << 8) | c
    out += ALPHABET[(n >> 18) & 63]
    out += ALPHABET[(n >> 12) & 63]
    out += i + 1 < bytes.length ? ALPHABET[(n >> 6) & 63] : '='
    out += i + 2 < bytes.length ? ALPHABET[n & 63] : '='
  }

  return out
}
