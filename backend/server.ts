import { createServer } from 'node:http';
import { readFile } from 'node:fs/promises';
import { resolve, sep } from 'node:path';
import { createAPI } from './handler.ts';
import { createAppAttestAuthorization } from './app-attest.ts';
import { localDevelopmentAuthorization } from './auth.ts';
import { BodyReadError, readBody } from './http-body.ts';
const authorization=process.env.FUELPILOT_DEVELOPMENT_ALLOW_UNATTESTED_LAN==='true'
  ? localDevelopmentAuthorization()
  : createAppAttestAuthorization(process.env);
const api=createAPI(process.env,authorization);
const root=resolve('public');
const types:Record<string,string>={html:'text/html; charset=utf-8',css:'text/css',js:'text/javascript',json:'application/json',webmanifest:'application/manifest+json',svg:'image/svg+xml',png:'image/png'};

async function apiRequest(req: import('node:http').IncomingMessage) {
  const headers=new Headers();
  for (const [key,value] of Object.entries(req.headers)) if (value) headers.set(key,Array.isArray(value)?value.join(', '):value);
  headers.set('x-fuelpilot-client-ip',req.socket.remoteAddress??'unknown');
  const body=await readBody(req);
  return new Request(new URL(req.url??'/',`http://${req.headers.host??'localhost'}`),{method:req.method??'GET',headers,body:body ? new Uint8Array(body) : undefined});
}

createServer(async (req,res)=>{
  try {
    const url=new URL(req.url ?? '/', 'http://localhost');
    if(url.pathname.startsWith('/api/')) {const result=await api(await apiRequest(req));res.writeHead(result.status,Object.fromEntries(result.headers));res.end(await result.text());return;}
    const path=resolve(root,'.'+decodeURIComponent(url.pathname === '/' ? '/index.html':url.pathname));
    if(!path.startsWith(root+sep)){res.writeHead(403);res.end();return;}
    const body=await readFile(path);res.writeHead(200,{'Content-Type':types[path.split('.').pop()!]??'application/octet-stream','Cache-Control':'no-cache'});res.end(body);
  } catch (error) {
    if (error instanceof BodyReadError) { res.writeHead(error.status, {'Connection':'close'}); res.end(error.message); return; }
    res.writeHead(404);res.end('Not found');
  }
}).listen(Number(process.env.PORT??4173),()=>console.log(`FuelPilot listening on port ${process.env.PORT??4173}`));
