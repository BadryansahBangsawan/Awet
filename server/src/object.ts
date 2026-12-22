/** One R2 object as an HTTP response: ETag revalidation, a single byte range, HEAD without reading the body. */
export interface Served {
  type: string
  cache: string
  /** Sent as an attachment with this name. */
  filename?: string
}

type Range = { offset: number; length: number }

/** null means "send everything": no header, or one we do not serve (other units, several ranges). */
export function parseRange(header: string | null, size: number): Range | 'unsatisfiable' | null {
  const match = header?.match(/^bytes=(\d*)-(\d*)$/)
  if (!match) return null
  const [, first, last] = match
  if (first === '') {
    if (last === '') return null
    const length = Math.min(Number(last), size)
    return length === 0 ? 'unsatisfiable' : { offset: size - length, length }
  }
  const offset = Number(first)
  if (last !== '' && Number(last) < offset) return null
  if (offset >= size) return 'unsatisfiable'
  const end = last === '' ? size - 1 : Math.min(Number(last), size - 1)
  return { offset, length: end - offset + 1 }
}

function matches(header: string | null, etag: string): boolean {
  if (!header) return false
  return header.split(',').some((tag) => {
    const value = tag.trim()
    return value === '*' || value.replace(/^W\//, '') === etag
  })
}

function headersFor(object: R2Object, served: Served): Headers {
  const headers = new Headers({
    'Content-Type': served.type,
    'Cache-Control': served.cache,
    'Accept-Ranges': 'bytes',
    ETag: object.httpEtag,
    'Last-Modified': object.uploaded.toUTCString(),
  })
  if (served.filename) headers.set('Content-Disposition', `attachment; filename="${served.filename}"`)
  return headers
}

const hasBody = (object: R2Object): object is R2ObjectBody => 'body' in object

export function missing(): Response {
  // Never cached: a version that is uploaded a minute later must not stay "not found".
  return new Response('Not found\n', { status: 404, headers: { 'Cache-Control': 'no-store' } })
}

export async function serveObject(request: Request, bucket: R2Bucket, key: string, served: Served): Promise<Response> {
  const head = await bucket.head(key)
  if (!head) return missing()

  if (matches(request.headers.get('If-None-Match'), head.httpEtag)) {
    return new Response(null, { status: 304, headers: headersFor(head, served) })
  }
  if (request.method === 'HEAD') {
    const headers = headersFor(head, served)
    headers.set('Content-Length', String(head.size))
    return new Response(null, { headers })
  }

  const ifRange = request.headers.get('If-Range')
  const range = !ifRange || ifRange === head.httpEtag ? parseRange(request.headers.get('Range'), head.size) : null
  if (range === 'unsatisfiable') {
    const headers = headersFor(head, served)
    headers.set('Content-Range', `bytes */${head.size}`)
    headers.set('Cache-Control', 'no-store')
    return new Response(null, { status: 416, headers })
  }

  // A range must come from the same object the size was read from.
  const object = range
    ? await bucket.get(key, { range, onlyIf: { etagMatches: head.etag } })
    : await bucket.get(key)
  if (!object) return missing()
  if (!hasBody(object)) {
    return new Response('Changed, try again\n', { status: 503, headers: { 'Retry-After': '1', 'Cache-Control': 'no-store' } })
  }

  const headers = headersFor(object, served)
  if (!range) {
    headers.set('Content-Length', String(object.size))
    return new Response(object.body, { headers })
  }
  headers.set('Content-Length', String(range.length))
  headers.set('Content-Range', `bytes ${range.offset}-${range.offset + range.length - 1}/${object.size}`)
  return new Response(object.body, { status: 206, headers })
}
