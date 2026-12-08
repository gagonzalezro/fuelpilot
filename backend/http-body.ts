import type { IncomingMessage } from 'node:http';

export class BodyReadError extends Error {
  readonly status: 408 | 413;
  constructor(status: 408 | 413) { super(status === 413 ? 'Payload too large' : 'Request timeout'); this.status = status; }
}

export function readBody(req: IncomingMessage, maxBytes = 128 * 1024, timeoutMs = 15_000): Promise<Buffer | undefined> {
  return new Promise((resolve, reject) => {
    const chunks: Buffer[] = [];
    let size = 0;
    const cleanup = () => { clearTimeout(timer); req.off('data', onData); req.off('end', onEnd); req.off('error', onError); req.off('aborted', onAborted); };
    const fail = (error: Error) => { cleanup(); req.pause(); reject(error); };
    const onData = (chunk: Buffer) => {
      size += chunk.length;
      if (size > maxBytes) { fail(new BodyReadError(413)); return; }
      chunks.push(chunk);
    };
    const onEnd = () => { cleanup(); resolve(size ? Buffer.concat(chunks, size) : undefined); };
    const onError = (error: Error) => fail(error);
    const onAborted = () => fail(new Error('Request aborted'));
    const timer = setTimeout(() => fail(new BodyReadError(408)), timeoutMs);
    const length = req.headers['content-length'];
    if (length && Number(length) > maxBytes) { fail(new BodyReadError(413)); return; }
    req.on('data', onData); req.once('end', onEnd); req.once('error', onError); req.once('aborted', onAborted);
  });
}
