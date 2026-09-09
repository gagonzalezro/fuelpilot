import {mkdir,copyFile,cp} from 'node:fs/promises';
import {build} from 'esbuild';
await mkdir('public',{recursive:true});
for(const f of ['index.html','styles.css','app.js','domain.js','sw.js','manifest.webmanifest','icon.svg','icon-192.png','icon-512.png'])await copyFile(f,`public/${f}`);
await cp('node_modules/leaflet/dist','public/leaflet',{recursive:true});
await mkdir('dist/server',{recursive:true});await mkdir('dist/client',{recursive:true});
await cp('public','dist/client',{recursive:true});
await build({entryPoints:['backend/worker.ts'],outfile:'dist/server/index.js',bundle:true,format:'esm',platform:'browser',target:'es2022',minify:true});
console.log('Built web assets and API worker.');
