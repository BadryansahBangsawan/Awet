// Review images from the exported sheets: a contact sheet, every frame per mascot, and one GIF per state of Oyen.
//   bun scripts/mascots/preview.ts <folder>      (needs ffmpeg)
import {mkdir, rm} from 'node:fs/promises'
import {join, resolve} from 'node:path'
import {run} from './browser.ts'

const out = resolve(process.argv[2] ?? '.briefs/mascots'), parts = join(out, 'gif-frames')
await mkdir(parts, {recursive: true})
const gifs = new Map<string, number>()

await run('preview.js', async (name, request) => {
  const gif = name.match(/^gif-(\w+)-(\d+)-(\d+)\.png$/)
  if (gif) gifs.set(gif[1]!, Number(gif[3]))
  await Bun.write(gif ? join(parts, `${gif[1]}-${gif[2]}.png`) : join(out, name), await request.arrayBuffer())
}, join(import.meta.dir, '../../Resources/mascots'))

for (const [state, fps] of gifs) {
  const ffmpeg = Bun.spawn(['ffmpeg', '-v', 'error', '-y', '-framerate', String(fps), '-i', join(parts, `${state}-%02d.png`),
    '-filter_complex', 'split[a][b];[a]palettegen=reserve_transparent=0[p];[b][p]paletteuse=dither=none', '-loop', '0',
    join(out, `oyen-${state}.gif`)])
  if (await ffmpeg.exited) process.exit(1)
}
await rm(parts, {recursive: true})
console.log(`${gifs.size} GIFs, contact.png and frames-<id>.png in ${out}`)
