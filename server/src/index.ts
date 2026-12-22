import { Hono } from 'hono'
import { secureHeaders } from 'hono/secure-headers'
import { missing, serveObject } from './object'

// Layout of the bucket, written by scripts/release.sh:
//   appcast.xml                          the feed of the current release
//   latest                               its version, as text
//   releases/<version>/Awet-<version>.zip|dmg   never overwritten
const VERSION = /^(0|[1-9]\d{0,3})(\.(0|[1-9]\d{0,3})){2}$/
const TYPES: Record<string, string> = { zip: 'application/zip', dmg: 'application/x-apple-diskimage' }
const SHORT = 'public, max-age=300'
const FOREVER = 'public, max-age=31536000, immutable'

const app = new Hono<{ Bindings: { RELEASES: R2Bucket } }>()

app.use(
  secureHeaders({
    contentSecurityPolicy: { defaultSrc: ["'none'"], frameAncestors: ["'none'"] },
    xFrameOptions: 'DENY',
    referrerPolicy: 'no-referrer',
  }),
)

app.use(async (c, next) => {
  if (c.req.method === 'GET' || c.req.method === 'HEAD') return next()
  return c.text('Method not allowed\n', 405, { Allow: 'GET, HEAD', 'Cache-Control': 'no-store' })
})

app.get('/health', async (c) => {
  c.header('Cache-Control', 'no-store')
  try {
    const feed = await c.env.RELEASES.head('appcast.xml')
    return c.json({ ok: true, published: feed !== null })
  } catch (error) {
    console.error(JSON.stringify({ message: 'bucket unreachable', error: String(error) }))
    return c.json({ ok: false }, 503)
  }
})

app.get('/appcast.xml', (c) =>
  serveObject(c.req.raw, c.env.RELEASES, 'appcast.xml', { type: 'application/xml; charset=utf-8', cache: SHORT }),
)

// Downloads are open. A licence check belongs here, as middleware on /download/*.
app.get('/download/latest', async (c) => {
  const pointer = await c.env.RELEASES.get('latest')
  const version = pointer ? (await pointer.text()).trim() : ''
  if (!VERSION.test(version)) return missing()
  c.header('Cache-Control', SHORT)
  return c.redirect(`/download/${version}/Awet-${version}.dmg`, 302)
})

app.get('/download/:version/:file', (c) => {
  const { version, file } = c.req.param()
  const extension = file.slice(file.lastIndexOf('.') + 1)
  // The key is rebuilt from two checked parts, so no request can name any other object.
  if (!VERSION.test(version) || !Object.hasOwn(TYPES, extension) || file !== `Awet-${version}.${extension}`) {
    return missing()
  }
  return serveObject(c.req.raw, c.env.RELEASES, `releases/${version}/${file}`, {
    type: TYPES[extension],
    cache: FOREVER,
    filename: file,
  })
})

app.notFound(() => missing())

app.onError((error, c) => {
  console.error(JSON.stringify({ message: 'request failed', path: c.req.path, error: String(error) }))
  return c.text('Server error\n', 500, { 'Cache-Control': 'no-store' })
})

export default app
