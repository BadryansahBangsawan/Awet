import { beforeEach, describe, expect, test } from 'bun:test'
import app from '../src/index'

const BODY = '0123456789'
const UPLOADED = new Date('2026-12-22T10:00:00Z')

function bucket(files: Record<string, string>) {
  const calls: string[] = []
  const meta = (key: string) => ({
    etag: `e-${key}-${files[key].length}`,
    httpEtag: `"e-${key}-${files[key].length}"`,
    size: files[key].length,
    uploaded: UPLOADED,
  })
  return {
    calls,
    async head(key: string) {
      calls.push(`head ${key}`)
      return key in files ? meta(key) : null
    },
    async get(key: string, options?: { range?: { offset: number; length: number } }) {
      calls.push(`get ${key}`)
      if (!(key in files)) return null
      const range = options?.range
      const text = range ? files[key].slice(range.offset, range.offset + range.length) : files[key]
      return { ...meta(key), body: new Response(text).body, text: async () => text }
    },
  }
}

const zip = '/download/1.2.3/Awet-1.2.3.zip'
let releases: ReturnType<typeof bucket>

beforeEach(() => {
  releases = bucket({
    'appcast.xml': '<rss/>',
    latest: '1.2.3\n',
    'releases/1.2.3/Awet-1.2.3.zip': BODY,
    'releases/1.2.3/Awet-1.2.3.dmg': 'dmg-bytes',
    'secret.txt': 'private',
  })
})

const get = (path: string, init?: RequestInit) => app.request(path, init, { RELEASES: releases })

describe('feed', () => {
  test('is XML, cached briefly, with an ETag', async () => {
    const res = await get('/appcast.xml')
    expect(res.status).toBe(200)
    expect(res.headers.get('content-type')).toBe('application/xml; charset=utf-8')
    expect(res.headers.get('cache-control')).toBe('public, max-age=300')
    expect(res.headers.get('etag')).toBe('"e-appcast.xml-6"')
    expect(await res.text()).toBe('<rss/>')
  })

  test('answers 304 for a matching ETag, strong or weak, without reading the body', async () => {
    for (const tag of ['"e-appcast.xml-6"', 'W/"e-appcast.xml-6"', '"other", "e-appcast.xml-6"']) {
      const res = await get('/appcast.xml', { headers: { 'If-None-Match': tag } })
      expect(res.status).toBe(304)
    }
    expect(releases.calls.filter((call) => call.startsWith('get'))).toEqual([])
  })

  test('is 404 and not cached before the first release', async () => {
    releases = bucket({})
    const res = await get('/appcast.xml')
    expect(res.status).toBe(404)
    expect(res.headers.get('cache-control')).toBe('no-store')
  })
})

describe('versioned files', () => {
  test('zip and dmg have their types, a download name and a long cache', async () => {
    const res = await get(zip)
    expect(res.headers.get('content-type')).toBe('application/zip')
    expect(res.headers.get('cache-control')).toBe('public, max-age=31536000, immutable')
    expect(res.headers.get('content-disposition')).toBe('attachment; filename="Awet-1.2.3.zip"')
    expect(res.headers.get('content-length')).toBe('10')
    expect(await res.text()).toBe(BODY)
    const dmg = await get('/download/1.2.3/Awet-1.2.3.dmg')
    expect(dmg.headers.get('content-type')).toBe('application/x-apple-diskimage')
  })

  test.each([
    ['bytes=2-5', 'bytes 2-5/10', '2345'],
    ['bytes=7-', 'bytes 7-9/10', '789'],
    ['bytes=-3', 'bytes 7-9/10', '789'],
    ['bytes=8-100', 'bytes 8-9/10', '89'],
  ])('serves %s', async (range, contentRange, body) => {
    const res = await get(zip, { headers: { Range: range } })
    expect(res.status).toBe(206)
    expect(res.headers.get('content-range')).toBe(contentRange)
    expect(res.headers.get('content-length')).toBe(String(body.length))
    expect(await res.text()).toBe(body)
  })

  test('refuses a range past the end', async () => {
    const res = await get(zip, { headers: { Range: 'bytes=10-' } })
    expect(res.status).toBe(416)
    expect(res.headers.get('content-range')).toBe('bytes */10')
  })

  test('sends everything for several ranges or a stale If-Range', async () => {
    const several = await get(zip, { headers: { Range: 'bytes=0-1,4-5' } })
    expect(several.status).toBe(200)
    const stale = await get(zip, { headers: { Range: 'bytes=2-5', 'If-Range': '"old"' } })
    expect(stale.status).toBe(200)
    expect(await stale.text()).toBe(BODY)
  })

  test('HEAD gives the length without reading the body', async () => {
    const res = await get(zip, { method: 'HEAD' })
    expect(res.status).toBe(200)
    expect(res.headers.get('content-length')).toBe('10')
    expect(await res.text()).toBe('')
    expect(releases.calls.filter((call) => call.startsWith('get'))).toEqual([])
  })

  test('/download/latest points at the current dmg', async () => {
    const res = await get('/download/latest')
    expect(res.status).toBe(302)
    expect(res.headers.get('location')).toBe('/download/1.2.3/Awet-1.2.3.dmg')
    expect(res.headers.get('cache-control')).toBe('public, max-age=300')
  })

  test('/download/latest is 404 when the pointer is not a version', async () => {
    releases = bucket({ latest: '../secret.txt' })
    expect((await get('/download/latest')).status).toBe(404)
  })
})

describe('nothing else is reachable', () => {
  test.each([
    '/',
    '/secret.txt',
    '/latest',
    '/releases/1.2.3/Awet-1.2.3.zip',
    '/download/',
    '/download/1.2.3',
    '/download/1.2.3/',
    '/download/1.2.3/secret.txt',
    '/download/1.2.3/Awet-9.9.9.zip',
    '/download/1.2.3/Awet-1.2.3.pkg',
    '/download/1.2.3/Awet-1.2.3.constructor',
    '/download/01.2.3/Awet-01.2.3.zip',
    '/download/..%2F..%2Fsecret.txt/Awet-1.2.3.zip',
    '/download/1.2.3/..%2F..%2Fsecret.txt',
    '/download/%2e%2e/%2e%2e',
  ])('%s is 404 and never touches the bucket', async (path) => {
    const res = await get(path)
    expect(res.status).toBe(404)
    expect(releases.calls).toEqual([])
  })

  test.each(['POST', 'PUT', 'DELETE', 'PATCH', 'OPTIONS'])('%s is refused', async (method) => {
    const res = await get(zip, { method })
    expect(res.status).toBe(405)
    expect(res.headers.get('allow')).toBe('GET, HEAD')
    expect(releases.calls).toEqual([])
  })

  test('every answer carries the security headers', async () => {
    for (const path of ['/appcast.xml', zip, '/nope']) {
      const res = await get(path)
      expect(res.headers.get('x-content-type-options')).toBe('nosniff')
      expect(res.headers.get('x-frame-options')).toBe('DENY')
      expect(res.headers.get('content-security-policy')).toContain("default-src 'none'")
      expect(res.headers.get('strict-transport-security')).toContain('max-age=')
    }
  })
})

describe('health', () => {
  test('says whether something is published', async () => {
    expect(await (await get('/health')).json()).toEqual({ ok: true, published: true })
  })

  test('is 503 when the bucket cannot be read', async () => {
    const broken = { head: async () => Promise.reject(new Error('down')) }
    const res = await app.request('/health', {}, { RELEASES: broken })
    expect(res.status).toBe(503)
  })
})
