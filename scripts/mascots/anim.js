// Runs in the browser next to src/{boneka,orisinal,pixel}.js. Turns each animation state into 80 x 78 RGBA frames.
'use strict'
const AWET = (() => {
const W = 80, H = 78
const IDS = {oyen: 'oyen', tobi: 'tobi', luna: 'luna', sekar: 'sekar', jamu: 'jamu', pelita: 'pelita', selam: 'selam',
  duri: 'duri', mendung: 'mendung', bip: 'bip', sengat: 'sengat', 'ki-ombak': 'ombak', tala: 'bintara', 'bang-adon': 'adon'}
const WARNA = {glass: '#E9F6FA', water: '#58CDEB', low: '#FF5A1F'}
const SKALA = .28, TAU = 6.283185307179586
const at = (list, i) => list[i % list.length]
const gelombang = (u, cycles = 1, shift = 0) => Math.sin(TAU * (u * cycles + shift))

// ---- walk: the planted foot moves back exactly LANGKAH art pixels per frame, so the app advances the same amount
const LANGKAH = 2, JALAN_FRAME = 8, ARAH_JALAN = .8
const KAKI_X = [4, 2, 0, -2, -4, -2.5, .5, 3], KAKI_UP = [0, 0, 0, 0, 0, 2, 3, 2]
const kakiJalan = i => [-1, 1].map(q => {
  const k = (i + (q < 0 ? 4 : 0)) % JALAN_FRAME
  return [KAKI_X[k] / SKALA - q * 20 - ARAH_JALAN * 2, KAKI_UP[k] / SKALA]
})

// ---- poses. i = frame, u = loop phase. Anticipation, squash and stretch and follow-through live in these tables.
const STATES = {
  santai: {frames: 8, fps: 6, loop: true, pose: i => ({
    gep: at([1, 1.008, 1.018, 1.025, 1.018, 1.006, .992, .988], i),
    angguk: at([1.5, 2, 0, -1.5, -2.5, -1.5, 0, 1.5], i),
    telinga: at([0, 0, 0, 0, 0, .16, -.09, .02], i),
    lenganK: at([.22, .22, .25, .29, .31, .28, .23, .2], i), lenganN: at([.22, .22, .25, .29, .31, .28, .23, .2], i)})},
  kedip: {frames: 4, fps: 12, loop: false, pose: i => ({
    u: 0, emosi: i === 0 || i === 3 ? 'fokus' : 'biasa', kedip: i === 1 || i === 2,
    gep: at([.995, .985, .99, 1], i), angguk: at([.5, 1.5, 1, 0], i), lenganK: .22, lenganN: .22})},
  lirik: {frames: 3, fps: 1, loop: false, pose: i => ({
    u: 0, arah: at([-.55, 0, .55], i), lirik: [i - 1, 0], miringK: at([-.03, 0, .03], i),
    gep: 1, angguk: 1.5, lenganK: .22, lenganN: .22})},
  jalan: {frames: JALAN_FRAME, fps: 12, loop: true, stride: LANGKAH * JALAN_FRAME, pose: i => {
    const geser = KAKI_X[i] / 4
    return {arah: ARAH_JALAN, kaki: kakiJalan(i), napas: at([1, 4, -2, -4], i), angguk: at([0, 2, 2, -3], i),
      miringK: .05 + at([0, .02, 0, -.02], i), telinga: at([0, .1, .02, -.08], i),
      lenganK: .26 - geser * .6, lenganN: .26 + geser * .6}}},
  duduk: {frames: 8, fps: 4, loop: true, pose: (i, u) => ({
    duduk: 1, angkat: 1.5, napas: at([0, 0, -1, -2, -2, -2, -1, 0], i), angguk: at([0, -1, 0, 1, 2, 2, 1, 0], i),
    miringK: .06 * gelombang(u), kedip: i === 6, telinga: at([0, 0, 0, .14, -.06, 0, 0, 0], i),
    lenganK: .3 + .08 * gelombang(u), lenganN: .3 - .08 * gelombang(u)})},
  tidur: {frames: 8, fps: 4, loop: true, hias: 'zzz', pose: (i, u) => ({
    duduk: 1, angkat: 1.5, emosi: 'tidur', napas: -1.2 - 1.2 * gelombang(u), gep: 1 + .018 * gelombang(u),
    miringK: .12 + .03 * gelombang(u, 1, -.12), angguk: 2 - 2 * gelombang(u, 1, -.1), lenganK: .2, lenganN: .2})},
  ngomong: {frames: 6, fps: 10, loop: true, pose: i => ({
    mulut: at([.85, 0, .7, .9, 0, .6], i), emosi: at(['biasa', 'biasa', 'biasa', 'senang', 'senang', 'biasa'], i),
    angguk: at([-2, 2, -1, -3, 3, 0], i), gep: at([1.02, .985, 1.01, 1.025, .98, 1], i),
    miringK: at([0, .03, .045, .02, -.03, -.02], i), telinga: at([0, .08, 0, -.07, .05, 0], i),
    lenganK: at([.3, .26, .22, .26, .34, .32], i), lenganN: at([.7, .95, 1.2, 1.15, .85, .65], i)})},
  kerja: {frames: 8, fps: 12, loop: true, pose: (i, u) => ({
    laptop: 1, emosi: 'fokus', kedip: i === 6, arah: .18 * gelombang(u), lenganK: -.35, lenganN: -.35,
    angguk: at([0, 2, 3, 1, 0, 3, 4, 1], i), miringK: .025 * gelombang(u, 1, .1),
    napas: at([0, 1, 0, 0, 0, 1, 0, 0], i), telinga: at([0, 0, .1, -.05, 0, 0, 0, 0], i)})},
  selesai: {frames: 10, fps: 12, loop: true, hias: 'kilau', pose: i => ({
    emosi: 'senang', mulut: at([0, 0, .8, .9, .8, .7, .9, .8, .7, 0], i),
    gep: at([.9, .84, 1.1, 1.12, 1.03, .95, 1.07, .97, 1.03, .94], i),
    lenganK: at([.1, -.15, 1.8, 2.5, 2.25, 1.95, 2.4, 2.05, 2.25, 1.1], i),
    lenganN: at([.1, -.15, 1.8, 2.5, 2.1, 2.3, 2, 2.4, 2.1, 1.1], i),
    angguk: at([3, 6, -2, -5, 0, 4, -3, 2, -1, 3], i), telinga: at([.05, .14, -.1, -.14, .08, .1, -.06, .05, -.03, .04], i),
    miring: at([0, 0, 0, .02, .045, .02, -.03, -.045, -.02, 0], i)})},
  butuh: {frames: 8, fps: 10, loop: true, pose: i => ({
    emosi: 'kaget', lenganN: at([1.75, 2.15, 2.45, 2.15], i), lenganK: at([.3, .36, .42, .36], i),
    gep: at([.955, 1.045, 1.035, .99], i), angguk: at([3, -1, -3, 1], i), miringK: -.06 + at([0, -.01, 0, .01], i),
    telinga: at([.1, -.08, -.1, .04], i)})},
  tipis: {frames: 8, fps: 6, loop: true, hias: 'keringat', low: true, pose: i => ({
    emosi: 'cemas', gep: at([.97, .962, .97, .962, .975, .985, .975, .965], i),
    angguk: at([4, 5, 4, 5, 3, 2, 3, 4], i), miringK: at([.05, .02, .05, .02, .04, -.02, -.04, .01], i),
    arah: at([0, 0, 0, 0, -.15, -.3, -.25, -.1], i), telinga: at([.16, .18, .16, .18, .14, .12, .14, .16], i),
    lenganK: at([.08, .12, .08, .12, .08, .08, .12, .08], i), lenganN: at([.08, .12, .08, .12, .08, .08, .12, .08], i)})},
  habis: {frames: 8, fps: 3, loop: true, hias: 'zzz', low: true, pose: (i, u) => ({
    duduk: 1, angkat: 1.5, emosi: 'tidur', gep: .95 + .02 * gelombang(u), napas: -.8 - .8 * gelombang(u),
    miringK: .19 + .025 * gelombang(u, 1, -.15), angguk: 8 - 2 * gelombang(u, 1, -.12),
    telinga: .24, lenganK: .5, lenganN: .5})},
  ngecas: {frames: 8, fps: 8, loop: true, hias: 'kabel', pose: (i, u) => ({
    emosi: 'senang', gep: at([1.03, 1.012, 1, .99, 1.02, 1.008, .996, .99], i),
    angguk: at([-2.5, -1, 0, 1.5, -1.5, -.5, .5, 1.5], i), miringK: .05 * gelombang(u),
    telinga: at([-.08, .02, .05, 0, -.06, .02, .04, 0], i),
    lenganK: at([.45, .34, .26, .22, .4, .32, .26, .22], i), lenganN: at([.45, .34, .26, .22, .4, .32, .26, .22], i)})},
  bersih: {frames: 8, fps: 12, loop: true, hias: 'debu', pose: (i, u) => ({
    sapu: .42 * gelombang(u), sapuY: -10, lenganN: .75 + .28 * gelombang(u), lenganK: .4 - .2 * gelombang(u),
    miring: .035 * gelombang(u, 1, -.08), miringK: -.04 * gelombang(u, 1, -.15), arah: .3 + .2 * gelombang(u, 1, -.08),
    gep: 1 - .025 * Math.abs(gelombang(u)), angguk: 2 * Math.abs(gelombang(u, 1, -.1)), telinga: .08 * gelombang(u, 1, -.2)})},
  // frames 3..5 are in the air; the app moves the mascot during them
  lompat: {frames: 8, fps: 12, loop: false, air: [3, 5], pose: i => ({
    emosi: i >= 2 && i <= 5 ? 'senang' : 'biasa', gep: at([.9, .81, 1.13, 1.08, 1, 1.09, .81, 1.05], i),
    lenganK: at([.05, -.25, 1.6, 2.3, 2.5, 1.9, .8, .3], i), lenganN: at([.05, -.25, 1.6, 2.3, 2.5, 1.9, .8, .3], i),
    angguk: at([3, 7, -5, -3, 0, -4, 8, -1], i), telinga: at([.05, .18, -.16, -.1, 0, -.14, .22, -.05], i),
    kaki: i >= 3 && i <= 5 ? [[-6, at([11, 14, 6], i - 3)], [6, at([11, 14, 6], i - 3)]] : undefined})},
  seret: {frames: 8, fps: 10, loop: true, pose: (i, u) => ({
    emosi: 'kaget', angkat: 9, gep: 1.05 + .025 * gelombang(u, 2), miring: .05 * gelombang(u),
    miringK: -.07 * gelombang(u, 1, -.18), angguk: 2 * gelombang(u, 2, -.1),
    lenganK: 2.05 + .25 * gelombang(u, 2), lenganN: 2.05 - .25 * gelombang(u, 2), telinga: .14 * gelombang(u, 1, -.25),
    kaki: [[14 * gelombang(u, 1, .1) - 3, 9 + 8 * gelombang(u, 2)], [14 * gelombang(u, 1, -.1) + 3, 9 - 8 * gelombang(u, 2)]]})},
}

// ---- pixels
const hex = h => (0xff000000 | parseInt(h.slice(5, 7), 16) << 16 | parseInt(h.slice(3, 5), 16) << 8 | parseInt(h.slice(1, 3), 16)) >>> 0
const kanvas = document.createElement('canvas'); kanvas.width = W; kanvas.height = H
const ctx = kanvas.getContext('2d', {willReadFrequently: true})
const gambar = (id, p) => { Pixel.bingkai(id, p, kanvas); return ctx.getImageData(0, 0, W, H).data }

const pose = (st, i, fit) => {
  const u = i / st.frames
  const p = {arah: 0, lv: 62, lirik: [0, 0], t: 0, u, lama: st.frames / st.fps, ...st.pose(i, u)}
  // fit < 1 tones down stretch and sway for mascots that would otherwise leave the cell
  const lunak = .4 + .6 * fit
  if (p.gep) p.gep = 1 + (p.gep - 1) * (p.gep > 1 ? fit : lunak)
  if (p.miringK) p.miringK *= lunak
  if (p.angkat > 2) p.angkat = 2 + (p.angkat - 2) * fit
  if (p.angguk < 0) p.angguk *= fit
  if (p.miring) p.miring *= fit
  return p
}

// One frame with the water area cut out, plus the rectangle the app fills behind it.
function bingkai(id, p) {
  const penuh = {...p, lv: 100, riak: 0}
  const a = gambar(id, {...penuh, air: '#FF00FF'}).slice(), b = gambar(id, {...penuh, air: '#00FF00'}).slice()
  const px = new Uint32Array(W * H), lubang = new Uint8Array(W * H), av = new Uint32Array(a.buffer)
  for (let q = 0; q < W * H; q++) {
    const k = q * 4, air = (a[k] - b[k] + b[k + 1] - a[k + 1] + a[k + 2] - b[k + 2]) / 765
    if (air > .5) lubang[q] = 1
    else px[q] = av[q]
  }
  const t = new Uint32Array(gambar(id, {...penuh, air: '#FF00FF', hanyaToples: 1}).buffer), M = hex('#FF00FF')
  let x0 = W, y0 = H, x1 = -1, y1 = -1
  for (let q = 0; q < W * H; q++) if (t[q] === M || lubang[q]) {
    const x = q % W, y = q / W | 0
    x0 = Math.min(x0, x); x1 = Math.max(x1, x); y0 = Math.min(y0, y); y1 = Math.max(y1, y)
  }
  const jar = x1 < 0 ? [0, 0, 0, 0] : [x0, y0, x1 - x0 + 1, y1 - y0 + 1], garis = hex(Boneka.D[id].o)
  // nothing outside the jar may show water: close any see-through corner of the rectangle with the outline colour
  for (let y = jar[1]; y < jar[1] + jar[3]; y++) for (let x = jar[0]; x < jar[0] + jar[2]; x++) {
    const q = y * W + x
    if (!px[q] && !lubang[q]) px[q] = garis
  }
  return {px, lubang, jar, garis}
}

// ---- small effects drawn on top of the frame
const bentuk = {
  z: [['KKK', '.K.', 'KKK'], ['KKKK', '..K.', '.K..', 'KKKK'], ['KKKKK', '...K.', '..K..', '.K...', 'KKKKK']],
  kilau: [['.Y.', 'YWY', '.Y.'], ['..Y..', '..Y..', 'YYWYY', '..Y..', '..Y..']],
  tetes: ['.B.', '.B.', 'BBB', 'BWB', '.B.'],
  debu: [['.DD.', 'DDDD', 'DDDD', '.DD.'], ['.DD.', 'DDDD', '.DD.'], ['DD', 'DD']],
}
const tinta = {K: '#27233A', W: '#FFFFFF', Y: '#FFD23F', B: '#4DA6FF', D: '#FFF6E8'}
function cap(f, rows, x, y, garis, belakang) {
  const lebar = rows[0].length, tinggi = rows.length
  x = Math.max(2, Math.min(W - 2 - lebar, Math.round(x))); y = Math.max(2, Math.min(H - 2 - tinggi, Math.round(y)))
  const isi = (i, j) => rows[j]?.[i] !== undefined && rows[j][i] !== '.'
  const titik = (X, Y, w) => { const q = Y * W + X; if (!f.lubang[q] && !(belakang && f.px[q])) f.px[q] = w }
  for (let j = -1; j <= tinggi; j++) for (let i = -1; i <= lebar; i++) {
    if (isi(i, j)) titik(x + i, y + j, hex(tinta[rows[j][i]]))
    else if (isi(i - 1, j) || isi(i + 1, j) || isi(i, j - 1) || isi(i, j + 1)) titik(x + i, y + j, garis)
  }
}
// silhouette measurements of one frame, so effects sit beside the head of every mascot
function ukur(f) {
  let atas = H, kiri = W, kanan = 0
  for (let q = 0; q < W * H; q++) if (f.px[q]) atas = Math.min(atas, q / W | 0)
  for (let y = atas + 8; y < atas + 30 && y < H; y++) for (let x = 0; x < W; x++) if (f.px[y * W + x]) {
    kiri = Math.min(kiri, x); kanan = Math.max(kanan, x)
  }
  let puncak = H
  for (let y = H - 1; y >= 0; y--) for (let x = Math.max(0, kanan - 7); x <= kanan; x++) if (f.px[y * W + x]) puncak = y
  return {atas, kiri, kanan, puncak}
}
const HIAS = {
  zzz(f, i, u, m) {
    const x = m.puncak < 23 ? Math.min(m.kanan, 66) : Math.min(m.kanan - 4, 64), y = Math.max(18, m.puncak - 5)
    for (let n = 0; n < 2; n++) {
      const v = (u + n / 2) % 1
      cap(f, bentuk.z[v < .3 ? 0 : v < .65 ? 1 : 2], x + 8 * v, y - 15 * v, hex('#FFFFFF'))
    }
  },
  kilau(f, i, u, m) {
    const titik = [[m.kiri - 6, m.atas + 6, 2], [m.kanan + 3, m.atas + 12, 4], [m.kiri - 4, m.atas + 24, 6], [m.kanan + 4, m.atas - 2, 3]]
    for (const [x, y, mulai] of titik) {
      const umur = (i - mulai + 10) % 10
      if (umur < 4) cap(f, bentuk.kilau[umur === 1 || umur === 2 ? 1 : 0], x - (umur === 1 || umur === 2), y - (umur === 1 || umur === 2), f.garis, true)
    }
  },
  keringat(f, i, u, m) {
    if (i < 6) cap(f, bentuk.tetes, Math.min(m.kanan - 3, 70), m.atas + 14 + [0, 0, 1, 3, 6, 10][i], f.garis)
  },
  debu(f, i) {
    for (let n = 0; n < 3; n++) {
      const umur = (i + n * 3) % 8
      if (umur < 6) cap(f, bentuk.debu[umur < 2 ? 0 : umur < 4 ? 1 : 2], 58 + umur * 2 + n * 2, 70 - umur * (1 + n * .5), hex('#B08D5E'), true)
    }
  },
  kabel(f, i) {
    const jalur = []
    const titik = (x, y) => { if (!jalur.length || jalur[jalur.length - 1][0] !== x || jalur[jalur.length - 1][1] !== y) jalur.push([x, y]) }
    for (let s = 0; s <= 1; s += .01) {
      const r = 1 - s
      titik(Math.round(r * r * 36 + 2 * r * s * 28 + s * s * 18), Math.round(r * r * 62 + 2 * r * s * 73 + s * s * 72))
    }
    for (let x = 17; x >= 8; x--) titik(x, 72)
    const titikBelakang = (x, y, w) => { const q = y * W + x; if (!f.lubang[q] && !f.px[q]) f.px[q] = w }
    for (const [x, y] of jalur) { titikBelakang(x, y, hex('#6B7080')); titikBelakang(x, y + 1, hex('#6B7080')) }
    for (const [x, y] of jalur) { titikBelakang(x, y - 1, f.garis); titikBelakang(x, y + 2, f.garis) }
    for (let n = 0; n < 3; n++) {
      const k = jalur.length - 1 - Math.floor(((i / 8 + n) % 3) / 3 * jalur.length)
      const [x, y] = jalur[Math.max(0, k)]
      for (let dy = 0; dy < 2; dy++) for (let dx = 0; dx < 2; dx++) {
        const q = (y + dy) * W + x + dx
        if (f.px[q] === hex('#6B7080')) f.px[q] = hex('#FF5A1F')
      }
    }
    cap(f, ['WWWW', 'WWWW', 'WWWW', 'WWWW', 'WWWW'], 3, 69, f.garis)
    if (i % 4 < 3) cap(f, ['...YY', '..YY.', '.YY..', 'YYYYY', '..YY.', '.YY..', 'YY...'], 2, 59, f.garis, true)
  },
}

const sentuhTepi = f => {
  for (let x = 0; x < W; x++) if (f.px[x] || f.px[(H - 1) * W + x]) return true
  for (let y = 0; y < H; y++) if (f.px[y * W] || f.px[y * W + W - 1]) return true
  return false
}

function keadaan(id, st) {
  let frames, fit
  for (fit of [1, .75, .5, .35, .25, .15, 0]) {
    frames = Array.from({length: st.frames}, (_, i) => bingkai(id, pose(st, i, fit)))
    if (st.hias) { const m = ukur(frames[0]); frames.forEach((f, i) => HIAS[st.hias](f, i, i / st.frames, m)) }
    if (!frames.some(sentuhTepi)) break
  }
  return {frames, fit}
}

// Sprite sheet (RGBA) and its description for one mascot.
function maskot(nama) {
  const id = IDS[nama], daftar = Object.entries(STATES)
  const lebar = Math.max(...daftar.map(([, s]) => s.frames)) * W, tinggi = daftar.length * H
  const sheet = new Uint32Array(lebar * tinggi), states = {}, jar = {}, dikecilkan = {}
  daftar.forEach(([n, st], row) => {
    const {frames, fit} = keadaan(id, st)
    if (fit < 1) dikecilkan[n] = fit
    frames.forEach((f, i) => {
      for (let y = 0; y < H; y++) sheet.set(f.px.subarray(y * W, (y + 1) * W), (row * H + y) * lebar + i * W)
    })
    states[n] = {row, frames: st.frames, fps: st.fps, loop: st.loop,
      ...(st.stride && {stride: st.stride}), ...(st.air && {air: st.air}), ...(st.low && {low: true})}
    jar[n] = frames.map(f => f.jar)
  })
  return {lebar, tinggi, rgba: new Uint8Array(sheet.buffer), dikecilkan,
    meta: {id: nama, name: Boneka.D[id].n, cell: [W, H], baseline: Pixel.Y0, center: Pixel.X0, ...WARNA, states, jar}}
}
return {IDS: Object.keys(IDS), maskot}
})()
