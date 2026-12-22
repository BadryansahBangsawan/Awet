// Rebuilds Resources/mascots from the art sources, then checks the result.
//   bun scripts/mascots/export.ts        (needs playwright-cli; the pixels come from its headless Chromium)
//
// <id>.png holds one row per state, cells of 80 x 78. <id>.json describes them. To draw frame i of a state:
//   1. fill jar[state][i] = [x, y, w, h] (cell pixels, top left origin) with "glass"
//   2. fill the bottom level% of that rectangle with "water" ("low" when the quota is low)
//   3. draw the sprite cell on top: the glass below the full line is see-through, the outline covers the corners
// The floor line is row "baseline", the horizontal anchor is column "center". While "jalan" plays (facing right,
// mirror for left) move "stride" cell pixels per full loop, stride / frames per frame, so the feet do not slide.
// "air" is the frame range of "lompat" during which the app moves the mascot. Z's, sparkles, sweat, dust and the
// charging cable are already in the frames.
import {rm} from 'node:fs/promises'
import {join} from 'node:path'
import {run} from './browser.ts'
import {check} from './check.ts'
import {encode} from './png.ts'

const out = join(import.meta.dir, '../../Resources/mascots')
await rm(out, {recursive: true, force: true})

await run('render.js', async (id, request) => {
  const form = await request.formData()
  const {meta, lebar, tinggi, dikecilkan} = JSON.parse(decodeURIComponent(form.get('info') as string))
  const rgba = new Uint8Array(await (form.get('rgba') as Blob).arrayBuffer())
  await Bun.write(join(out, `${id}.png`), encode(lebar, tinggi, rgba))
  const json = JSON.stringify(meta).replace(/,"(states|jar)":/g, ',\n"$1":').replace(/\],"/g, '],\n"')
  await Bun.write(join(out, `${id}.json`), json + '\n')
  if (Object.keys(dikecilkan).length) console.log(`${id}: motion toned down to stay in the cell`, dikecilkan)
})

process.exit(await check(out) ? 0 : 1)
