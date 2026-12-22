// Checks the exported sheets: frame counts, nothing touching a cell border, feet on the baseline,
// the water rectangle never leaking outside the jar, loops closing without a jump, colours and size.
//   bun scripts/mascots/check.ts
import {join} from 'node:path'
import {decode} from './png.ts'

const IDS = ['oyen', 'tobi', 'luna', 'sekar', 'jamu', 'pelita', 'selam', 'duri', 'mendung', 'bip', 'sengat', 'ki-ombak', 'tala', 'bang-adon']
const STATES: Record<string, number> = {santai: 8, kedip: 4, lirik: 3, jalan: 8, duduk: 8, tidur: 8, ngomong: 6, kerja: 8,
  selesai: 10, butuh: 8, tipis: 8, habis: 8, ngecas: 8, bersih: 8, lompat: 8, seret: 8}
const STANDING = ['santai', 'kedip', 'lirik', 'jalan', 'ngomong', 'kerja', 'selesai', 'butuh', 'tipis', 'ngecas', 'bersih']
const LIMIT = 3 * 1024 * 1024

export async function check(dir: string): Promise<boolean> {
  const failures: string[] = []
  let size = 0, worstLoop = 0
  const colours: string[] = []
  for (const id of IDS) {
    const image = Bun.file(join(dir, `${id}.png`)), text = Bun.file(join(dir, `${id}.json`))
    if (!(await image.exists()) || !(await text.exists())) { failures.push(`${id}: missing files`); continue }
    size += image.size + text.size
    const png = decode(Buffer.from(await image.arrayBuffer())), meta = await text.json()
    const fail = (what: string) => failures.push(`${id}: ${what}`)
    const [W, H] = meta.cell as [number, number]
    if (W !== 80 || H !== 78 || meta.baseline !== 74 || meta.center !== 40 || meta.id !== id) fail('header')
    if (!png.srgb || png.colorType !== 6) fail('not an sRGB RGBA PNG')
    if (png.width !== Math.max(...Object.values(STATES)) * W || png.height !== Object.keys(STATES).length * H) fail('sheet size')
    const pixels = new Uint32Array(png.rgba.buffer), used = new Set(pixels)
    colours.push(`${id} ${used.size - 1}`)
    if (used.size > 800) fail(`${used.size} colours`)
    for (const v of used) if (v !== 0 && v >>> 24 !== 255) { fail('half-transparent pixel'); break }
    // the app swaps between these while the pointer moves or the eyes blink: nothing but the face may differ
    const cell = (name: string, i: number) => Array.from({length: H}, (_, y) => {
      const from = ((meta.states[name]?.row ?? 0) * H + y) * png.width + i * W
      return pixels.subarray(from, from + W).join()
    }).join()
    if (cell('lirik', 1) !== cell('santai', 0)) fail('lirik middle differs from santai frame 0')
    for (const [name, count] of Object.entries(STATES)) {
      const state = meta.states[name]
      if (!state || state.frames !== count || meta.jar[name]?.length !== count) { fail(`${name}: frame count`); continue }
      const frames = Array.from({length: state.frames}, (_, i) => {
        const frame = new Uint32Array(W * H)
        for (let y = 0; y < H; y++) {
          const from = (state.row * H + y) * png.width + i * W
          frame.set(pixels.subarray(from, from + W), y * W)
        }
        return frame
      })
      frames.forEach((frame, i) => {
        const where = `${name} frame ${i}`
        let lowest = -1, edge = false, filled = 0
        for (let q = 0; q < W * H; q++) if (frame[q]) {
          const x = q % W, y = (q / W) | 0
          filled++
          lowest = Math.max(lowest, y)
          if (x === 0 || y === 0 || x === W - 1 || y === H - 1) edge = true
        }
        if (filled < 600) fail(`${where}: almost empty`)
        if (edge) fail(`${where}: touches the cell border`)
        if (STANDING.includes(name) && lowest !== meta.baseline) fail(`${where}: lowest row ${lowest}, baseline ${meta.baseline}`)
        if (!STANDING.includes(name) && lowest > meta.baseline) fail(`${where}: goes below the baseline (${lowest})`)
        // flood the outside; the water rectangle must not reach it
        const outside = new Uint8Array(W * H), queue = [0]
        outside[0] = 1
        while (queue.length) {
          const q = queue.pop()!
          for (const n of [q % W ? q - 1 : -1, q % W < W - 1 ? q + 1 : -1, q - W, q + W])
            if (n >= 0 && n < W * H && !outside[n] && !frame[n]) { outside[n] = 1; queue.push(n) }
        }
        const [x, y, w, h] = meta.jar[name][i] as [number, number, number, number]
        if (w < 4 || h < 4 || w > 16 || h > 16 || x < 1 || y < 1 || x + w > W - 1 || y + h > H - 1) fail(`${where}: water rectangle ${[x, y, w, h]}`)
        for (let j = y; j < y + h; j++) for (let k = x; k < x + w; k++) if (outside[j * W + k]) { fail(`${where}: water leaks`); j = y + h; break }
      })
      if (name === 'jalan') {
        // the planted foot moves back exactly stride / frames pixels, so its sole looks the same, only shifted
        const step = state.stride / state.frames
        frames.forEach((frame, i) => {
          const next = frames[(i + 1) % frames.length]!
          const sole = (f: Uint32Array, x: number) => [-1, 0].flatMap(dy => Array.from({length: 7}, (_, k) => f[(meta.baseline + dy) * W + x + k]))
          const planted = Array.from({length: W - 9}, (_, x) => x + step).some(x =>
            sole(frame, x).slice(7).filter(Boolean).length >= 5 && sole(frame, x).every((v, k) => v === sole(next, x - step)[k]))
          if (!Number.isInteger(step) || !planted) fail(`jalan frame ${i}: planted foot slides`)
        })
      }
      if (state.loop && state.frames > 2) {
        const change = (a: Uint32Array, b: Uint32Array) => a.reduce((n, v, q) => n + (v === b[q] ? 0 : 1), 0)
        const inside = Math.max(...frames.slice(1).map((f, i) => change(f, frames[i]!)))
        const wrap = change(frames.at(-1)!, frames[0]!)
        worstLoop = Math.max(worstLoop, wrap / Math.max(1, inside))
        if (wrap > inside * 1.25) fail(`${name}: loop jumps (${wrap} pixels at the wrap, ${inside} inside)`)
      }
    }
  }
  if (size >= LIMIT) failures.push(`total ${size} bytes, limit ${LIMIT}`)
  console.log(`colours per mascot: ${colours.join(', ')}`)
  console.log(`total ${(size / 1024).toFixed(0)} KB, worst loop wrap ${worstLoop.toFixed(2)} x the largest step inside the loop`)
  console.log(failures.length ? `${failures.length} problems:\n${failures.slice(0, 60).join('\n')}` : `OK: ${IDS.length} mascots x ${Object.keys(STATES).length} states`)
  return failures.length === 0
}

if (import.meta.main) process.exit((await check(join(import.meta.dir, '../../Resources/mascots'))) ? 0 : 1)
