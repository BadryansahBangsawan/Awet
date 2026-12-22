// Runs a page in headless Chromium (playwright-cli) and collects what it POSTs back.
import {mkdtemp, rm} from 'node:fs/promises'
import {tmpdir} from 'node:os'
import {join} from 'node:path'

const here = import.meta.dir
const SOURCES = ['src/boneka.js', 'src/orisinal.js', 'src/pixel.js', 'anim.js']

export async function run(script: string, receive: (name: string, request: Request) => Promise<void>, files = '') {
  let finish!: () => void, fail!: (error: Error) => void
  const finished = new Promise<void>((ok, no) => { finish = ok; fail = no })
  const scripts = [...SOURCES, script].map(f => `<script src="/${f}"></script>`).join('')
  const server = Bun.serve({
    hostname: '127.0.0.1',
    port: 0,
    async fetch(request) {
      const path = new URL(request.url).pathname.slice(1)
      if (path === '') return new Response(`<!doctype html><meta charset="utf-8"><body>${scripts}`, {headers: {'content-type': 'text/html'}})
      if (path === 'done') finish()
      else if (path === 'error') fail(new Error(await request.text()))
      else if (path.startsWith('out/')) await receive(path.slice(4), request)
      else if (path.startsWith('files/') && files) return new Response(Bun.file(join(files, path.slice(6))))
      else if ([...SOURCES, script].includes(path)) return new Response(Bun.file(join(here, path)))
      else return new Response('', {status: 404})
      return new Response('ok')
    },
  })
  // playwright-cli writes its own logs into the folder it runs in
  const work = await mkdtemp(join(tmpdir(), 'mascots-'))
  const cli = async (...args: string[]) => {
    const child = Bun.spawn(['playwright-cli', '-s=mascots', ...args], {stdout: 'pipe', stderr: 'pipe', cwd: work})
    if (await child.exited) throw new Error(`playwright-cli ${args[0]}: ${await new Response(child.stderr).text()}`)
  }
  const timeout = setTimeout(() => fail(new Error('the page did not finish in 5 minutes')), 300_000)
  try {
    await cli('open', `http://127.0.0.1:${server.port}/`)
    await finished
  } finally {
    clearTimeout(timeout)
    await cli('close')
    server.stop(true)
    await rm(work, {recursive: true, force: true})
  }
}
