// Page entry for export.ts: one POST per mascot.
'use strict'
;(async () => {
  try {
    for (const id of AWET.IDS) {
      const {rgba, meta, lebar, tinggi, dikecilkan} = AWET.maskot(id)
      const info = encodeURIComponent(JSON.stringify({meta, lebar, tinggi, dikecilkan}))
      const form = new FormData()
      form.set('info', info)
      form.set('rgba', new Blob([rgba]))
      await fetch(`/out/${id}`, {method: 'POST', body: form})
    }
    await fetch('/done')
  } catch (error) {
    await fetch('/error', {method: 'POST', body: String(error.stack || error)})
  }
})()
