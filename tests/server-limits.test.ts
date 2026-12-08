import test from 'node:test';
import assert from 'node:assert/strict';
import { createServer, request } from 'node:http';
import { once } from 'node:events';
import { BodyReadError, readBody } from '../backend/http-body.ts';
import { RateLimit } from '../backend/app-attest.ts';

test('request bodies are bounded for fixed-length and chunked uploads and slow clients', async () => {
  const server = createServer(async (req, res) => {
    try { const body = await readBody(req, 8, 50); res.end(body?.toString() ?? ''); }
    catch (error) { res.writeHead(error instanceof BodyReadError ? error.status : 500, { Connection: 'close' }); res.end(); }
  });
  server.listen(0, '127.0.0.1');
  await once(server, 'listening');
  const address = server.address();
  assert.ok(address && typeof address !== 'string');
  const send = (headers: Record<string, string>, chunks: string[], finish = true) => new Promise<{status: number | undefined; body: string}>((resolve, reject) => {
    const req = request({ host: '127.0.0.1', port: address.port, method: 'POST', headers }, res => {
      let body = ''; res.setEncoding('utf8'); res.on('data', chunk => body += chunk); res.on('end', () => resolve({status: res.statusCode, body}));
    });
    req.on('error', reject);
    for (const chunk of chunks) req.write(chunk);
    if (finish) req.end();
  });
  try {
    assert.deepEqual(await send({}, ['12345678']), {status: 200, body: '12345678'});
    assert.equal((await send({'Content-Length': '9'}, ['123456789'])).status, 413);
    assert.equal((await send({}, ['12345', '6789'])).status, 413);
    assert.equal((await send({}, ['1'], false)).status, 408);
  } finally { server.closeAllConnections(); server.close(); }
});

test('rate limiter bounds keys, preserves active limits and reclaims expired entries', () => {
  let now = 0;
  const limiter = new RateLimit(() => now, 2);
  assert.equal(limiter.allow('a', 1), true);
  assert.equal(limiter.allow('b', 1), true);
  assert.equal(limiter.allow('c', 1), false);
  assert.equal(limiter.allow('a', 1), false);
  now = 60_000;
  assert.equal(limiter.allow('c', 1), true);
  assert.equal(limiter.allow('a', 1), true);
});
