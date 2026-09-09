import { createServer } from 'node:http';
import { readFile } from 'node:fs/promises';
import { resolve, sep } from 'node:path';
import { createAPI } from './handler.ts';
const api=createAPI(process.env);
const root=resolve('public');
const types:Record<string,string>={html:'text/html; charset=utf-8',css:'text/css',js:'text/javascript',json:'application/json',webmanifest:'application/manifest+json',svg:'image/svg+xml',png:'image/png'};
createServer(async (req,res)=>{
  try {
    const url=new URL(req.url ?? '/', 'http://localhost');
    if(url.pathname.startsWith('/api/')) {const result=await api(new Request(url,{method:req.method}));res.writeHead(result.status,Object.fromEntries(result.headers));res.end(await result.text());return;}
    const path=resolve(root,'.'+decodeURIComponent(url.pathname === '/' ? '/index.html':url.pathname));
    if(!path.startsWith(root+sep)){res.writeHead(403);res.end();return;}
    const body=await readFile(path);res.writeHead(200,{'Content-Type':types[path.split('.').pop()!]??'application/octet-stream','Cache-Control':'no-cache'});res.end(body);
  } catch {res.writeHead(404);res.end('Not found');}
}).listen(Number(process.env.PORT??4173),'0.0.0.0',()=>console.log(`FuelPilot listening on port ${process.env.PORT??4173}`));
