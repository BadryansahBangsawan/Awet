// Page entry for preview.ts. Draws the exported sheets the way the app has to:
// glass colour in the jar rectangle, water from its bottom up, then the sprite cell on top.
'use strict'
;(async () => {
  const S = 3, BG = '#EAD3A9'
  const PICK = {santai: 0, kedip: 1, lirik: 0, jalan: 2, duduk: 2, tidur: 3, ngomong: 0, kerja: 2, selesai: 3, butuh: 2, tipis: 4, habis: 3, ngecas: 1, bersih: 1, lompat: 4, seret: 2}
  const load = async id => {
    const meta = await (await fetch(`/files/${id}.json`)).json()
    const image = new Image()
    image.src = `/files/${id}.png`
    await image.decode()
    return {meta, image}
  }
  const canvas = (w, h) => {
    const c = document.createElement('canvas')
    c.width = w
    c.height = h
    const x = c.getContext('2d', {willReadFrequently: true})
    x.imageSmoothingEnabled = false
    x.fillStyle = BG
    x.fillRect(0, 0, w, h)
    x.font = '600 22px sans-serif'
    return x
  }
  const draw = (x, {meta, image}, name, i, dx, dy) => {
    const state = meta.states[name], [cw, ch] = meta.cell, [jx, jy, jw, jh] = meta.jar[name][i]
    const level = name === 'habis' ? 0 : state.low ? 18 : 62, wet = Math.round(jh * level / 100)
    x.fillStyle = meta.glass
    x.fillRect(dx + jx * S, dy + jy * S, jw * S, jh * S)
    x.fillStyle = state.low ? meta.low : meta.water
    x.fillRect(dx + jx * S, dy + (jy + jh - wet) * S, jw * S, wet * S)
    x.drawImage(image, i * cw, state.row * ch, cw, ch, dx, dy, cw * S, ch * S)
  }
  const text = (x, s, a, b) => { x.fillStyle = '#141512'; x.fillText(s, a, b) }
  const send = async (name, x) => fetch(`/out/${name}`, {method: 'POST', body: await new Promise(ok => x.canvas.toBlob(ok, 'image/png'))})
  try {
    const all = await Promise.all(AWET.IDS.map(load))
    const names = Object.keys(all[0].meta.states), w = 80 * S, h = 78 * S, left = 150, top = 40
    const contact = canvas(left + names.length * w, top + all.length * h)
    names.forEach((n, c) => text(contact, n, left + c * w + 90, 28))
    all.forEach((m, r) => {
      text(contact, m.meta.name, 12, top + r * h + h / 2)
      names.forEach((n, c) => draw(contact, m, n, PICK[n], left + c * w, top + r * h))
    })
    await send('contact.png', contact)
    for (const m of all) {
      const frames = canvas(left + 10 * w, names.length * h)
      names.forEach((n, r) => {
        text(frames, n, 12, r * h + h / 2)
        for (let i = 0; i < m.meta.states[n].frames; i++) {
          draw(frames, m, n, i, left + i * w, r * h)
          frames.fillStyle = '#14151255'
          frames.fillRect(left + i * w, r * h + m.meta.baseline * S + S, w, 1)
        }
      })
      await send(`frames-${m.meta.id}.png`, frames)
    }
    const oyen = all[0]
    for (const n of names) {
      const state = oyen.meta.states[n]
      for (let i = 0; i < state.frames; i++) {
        const x = canvas(w, h)
        draw(x, oyen, n, i, 0, 0)
        await send(`gif-${n}-${String(i).padStart(2, '0')}-${state.fps}.png`, x)
      }
    }
    await fetch('/done')
  } catch (error) {
    await fetch('/error', {method: 'POST', body: String(error.stack || error)})
  }
})()
