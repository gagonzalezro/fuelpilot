import {fuelLabels,validSettings,isFresh,shortlist,ranking,mapsURL} from './domain.js';
const $=s=>document.querySelector(s);
const escape=s=>String(s).replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
const read=(key,fallback)=>{try{return JSON.parse(localStorage.getItem(key))??fallback;}catch{return fallback;}};
const write=(key,value)=>{try{localStorage.setItem(key,JSON.stringify(value));}catch{notify('No se pudo guardar en este dispositivo.');}};
let settings=validSettings(read('fuelpilot-settings',{}));
let saved=read('fuelpilot-saved',[]);if(!Array.isArray(saved))saved=[];
saved=saved.filter(s=>s&&typeof s.id==='string'&&typeof s.name==='string'&&Number.isFinite(s.latitude)&&Number.isFinite(s.longitude));
let origin={latitude:-35.2809,longitude:149.13,name:'Canberra Civic'}, destination=null, mode='nearby', tab='search';
let snapshot=null, selected=null, routes={}, baseline=null, ranked=[], progress='', requestID=0, calculationID=0, choosing=null;
let map,markers,routeLayer,originMarker,destinationMarker,toastTimer;
const money=n=>new Intl.NumberFormat('en-AU',{style:'currency',currency:'AUD'}).format(n);
const price=s=>`$${(s.priceCents/100).toFixed(3)}`;
function notify(message){$('#toast').textContent=message;$('#toast').hidden=false;clearTimeout(toastTimer);toastTimer=setTimeout(()=>$('#toast').hidden=true,3500);}
function status(message,error=false){$('#status').textContent=message;$('#status').classList.toggle('error',error);}
function eligible(){return (snapshot?.stations??[]).filter(s=>!s.membersOnly||settings.costco);}
function savedID(id){return saved.some(s=>s.id===id);}
async function api(path,params){const r=await fetch(`${path}?${new URLSearchParams(params)}`,{signal:AbortSignal.timeout(25000),cache:'no-store'});let data;try{data=await r.json();}catch{throw new Error('El servicio de precios no respondió. Comprueba tu conexión o usa FuelPilot en iPhone.');}if(!r.ok)throw new Error(data.error??'Servicio no disponible.');return data;}
function routePoints(station){const start=[origin.longitude,origin.latitude];return [start,[station.longitude,station.latitude],destination&&mode==='route'?[destination.longitude,destination.latitude]:start];}
async function getRoute(points){return api('/api/route',{points:JSON.stringify(points)});}
async function load(){
  const id=++requestID;++calculationID;routes={};ranked=[];baseline=null;progress='';snapshot=null;selected=null;render();status('Consultando precios oficiales…');$('#refresh').disabled=true;
  const params={lat:origin.latitude,lon:origin.longitude,radius:mode==='route'?50:settings.radius,fuel:settings.fuel};
  try{
    const data=await api('/api/stations',params);if(id!==requestID)return;
    if(!Array.isArray(data.stations)||!data.fetchedAt)throw new Error('Respuesta de precios inválida.');
    snapshot=data;write('fuelpilot-last',{params,data});
    status(`${data.stations.length} estaciones con ${fuelLabels[settings.fuel]}. ${data.accessMode==='public-trial'?'Acceso de prueba oficial.':''}${data.warning?' '+data.warning:''}`,data.stale);
    render();drawMap();await calculate();
  }catch(error){
    if(id!==requestID)return;
    const cached=read('fuelpilot-last',null);
    if(cached&&JSON.stringify(cached.params)===JSON.stringify(params)){snapshot={...cached.data,stale:true};}
    status(`${error.message}${snapshot?' Mostrando la última consulta, sin recomendar con precios antiguos.':''}`,true);render();drawMap();
  }finally{if(id===requestID)$('#refresh').disabled=false;}
}
async function calculate(){
  const id=++calculationID;routes={};ranked=[];baseline=null;
  if(!isFresh(snapshot)){progress='Actualiza los precios para comparar el coste del viaje.';render();return;}
  if(mode==='route'&&!destination){progress='Elige un destino en el mapa.';render();return;}
  const candidates=shortlist(eligible(),settings);let failures=0;
  try{
    if(mode==='route'){progress='Calculando la ruta directa…';render();const b=await getRoute([[origin.longitude,origin.latitude],[destination.longitude,destination.latitude]]);if(id!==calculationID)return;baseline=b;}
    for(let i=0;i<candidates.length;i++){
      if(id!==calculationID)return;
      progress=`Comparando desplazamientos ${i+1}/${candidates.length}…`;render();
      try{const result=await getRoute(routePoints(candidates[i]));if(id!==calculationID)return;routes[candidates[i].id]=result;}catch{failures++;}
    }
    if(id!==calculationID)return;
    ranked=ranking(candidates,routes,settings,mode,baseline);
    progress=ranked.length?`Comparadas ${ranked.length} opciones${failures?` · ${failures} rutas no disponibles`:''}.`:'No hay rutas comparables con estos límites. Puedes navegar a una estación de la lista.';
    if(!selected&&ranked[0])selected=ranked[0].station.id;
    render();drawMap();
  }catch(error){if(id!==calculationID)return;progress=error.message;render();}
}
function stationHTML(s,cached=false){
  const fresh=!cached&&isFresh(snapshot)&&s.fuel===settings.fuel;
  return `<article class="station ${selected===s.id?'active':''}"><div class="station-main"><div><h3>${escape(s.name)}</h3><p>${escape(s.address??'')}${s.membersOnly?' · Requiere membresía':''}</p></div><span class="station-price">${fresh?price(s):'—'}<small>/L</small></span></div><p>${fresh?`${fuelLabels[s.fuel]} · ${s.distanceKm.toFixed(1)} km en línea recta · Último cambio reportado: ${escape(s.reportedAt)}`:'Precio pendiente de actualizar'}</p><div class="station-actions"><button data-select="${escape(s.id)}">${cached?'Buscar en esta zona':'Ver y comparar'} ↗</button><button class="save" data-save="${escape(s.id)}" aria-label="${savedID(s.id)?'Quitar de':'Añadir a'} guardadas" aria-pressed="${savedID(s.id)}">${savedID(s.id)?'♥':'♡'}</button><a href="${escape(mapsURL(s))}">Navegar ↗</a></div></article>`;
}
function render(){
  $('.fuel-tabs').innerHTML=['U91','P95','P98','DL'].map(f=>`<button data-fuel="${f}" aria-pressed="${settings.fuel===f}">${fuelLabels[f]}</button>`).join('');
  document.querySelectorAll('[data-mode]').forEach(b=>b.setAttribute('aria-pressed',String(b.dataset.mode===mode)));
  $('#route-controls').hidden=mode!=='route';
  $('#destination-label').textContent=destination?`Destino: ${destination.name}. Estaciones a hasta 50 km de la salida; máximo ${settings.maxDetour} min de desvío.`:'Elige tu destino en el mapa para comparar el desvío.';
  let stations=[...eligible()];if($('#sort').value==='distance')stations.sort((a,b)=>a.distanceKm-b.distanceKm);
  $('#station-count').textContent=`${stations.length} estaciones`;
  $('#stations').innerHTML=stations.length?stations.map(s=>stationHTML(s)).join(''):'<p class="empty">No hay estaciones para mostrar. Prueba otra zona, un radio mayor o actualiza la consulta.</p>';
  const station=stations.find(s=>s.id===selected)??ranked[0]?.station;
  const comparison=ranked.find(r=>r.station.id===station?.id);
  const reference=[...ranked].sort((a,b)=>a.cost.minutes-b.cost.minutes)[0];
  const saving=comparison&&reference?reference.cost.total-comparison.cost.total:0;
  const fresh=isFresh(snapshot);
  if(station){
    $('#recommendation').innerHTML=`<article class="hero-card"><div class="hero-top"><div><div class="kicker">${comparison&&fresh?(ranked[0]?.station.id===station.id?'MENOR COSTE ENTRE LAS EVALUADAS':'ESTACIÓN SELECCIONADA'):'ESTACIÓN SELECCIONADA'}</div><h2>${escape(station.name)}</h2><p class="address">${escape(station.address)}</p></div><button class="save" data-save="${escape(station.id)}" aria-label="Guardar estación" aria-pressed="${savedID(station.id)}">${savedID(station.id)?'♥':'♡'}</button></div><div class="price-line"><div class="big-price">${fresh?price(station):'—'}<small>/L</small></div><div class="saving"><small>AHORRO ESTIMADO</small><strong>${comparison&&fresh?money(saving):'—'}</strong><small>para ${settings.litres} litros</small></div></div><div class="hero-actions"><span>${comparison?`${Math.ceil(comparison.cost.minutes)} min ${mode==='route'?'extra':'ida y vuelta'}`:escape(progress||'Ruta pendiente')}</span><a class="primary" href="${escape(mapsURL(station))}">Navegar ↗</a></div><details><summary>¿Cómo se compara?</summary><p>${comparison&&fresh?`Carga: ${money(comparison.cost.fill)}. Combustible del desplazamiento: ${money(comparison.cost.travel)}. Total: ${money(comparison.cost.total)}. Comparado con ${escape(reference.station.name)}, la opción con menos tiempo de desplazamiento entre las evaluadas.`:'Necesitamos precios actuales y una ruta calculada para estimar ahorro.'}</p><p>${escape(progress)} ${mode==='nearby'?'Supone ida y vuelta al punto de salida.':'Desvío respecto a la ruta directa.'} Sin tráfico, peajes ni valor de tu tiempo. Consumo: ${settings.consumption} L/100 km.</p></details></article>`;
  }else $('#recommendation').innerHTML=progress?`<p class="empty">${escape(progress)}</p>`:'';
  $('#saved-list').innerHTML=saved.length?saved.map(s=>stationHTML(snapshot?.stations.find(x=>x.id===s.id)??s,!snapshot?.stations.some(x=>x.id===s.id))).join(''):'<p class="empty">Toca el corazón de una estación para guardarla aquí.</p>';
  $('#source-time').textContent=snapshot?`Consulta: ${new Date(snapshot.fetchedAt).toLocaleString('es-AU')}${fresh?'':' · SIN ACTUALIZAR'}`:'Sin consulta disponible';
}
function drawMap(){if(!map)return;markers.clearLayers();routeLayer.clearLayers();
  for(const s of eligible()){const m=L.marker([s.latitude,s.longitude],{icon:L.divIcon({className:'',html:`<div class="price-pin ${s.id===selected?'selected':''}">${isFresh(snapshot)?price(s):'—'}</div>`,iconSize:[65,30],iconAnchor:[32,15]})}).addTo(markers);m.on('click',()=>{selected=s.id;render();drawMap();$('#recommendation').scrollIntoView({behavior:'smooth',block:'start'});});}
  if(originMarker)originMarker.remove();originMarker=L.circleMarker([origin.latitude,origin.longitude],{radius:8,color:'#101719',fillColor:'#3a9dff',fillOpacity:1,weight:3}).addTo(map);
  if(destinationMarker)destinationMarker.remove();if(destination)destinationMarker=L.circleMarker([destination.latitude,destination.longitude],{radius:9,color:'#101719',fillColor:'#ff795d',fillOpacity:1,weight:3}).addTo(map);
  const r=routes[selected]??baseline;if(r?.geometry)L.geoJSON(r.geometry,{style:{color:'#ff795d',weight:4}}).addTo(routeLayer);
}
function showTab(value){tab=value;const screen=value==='route'?'search':value;document.querySelectorAll('.panel').forEach(p=>p.hidden=p.id!==`${screen}-panel`);document.querySelectorAll('[data-tab]').forEach(b=>{if(b.dataset.tab===value)b.setAttribute('aria-current','page');else b.removeAttribute('aria-current');});if(value==='route'&&mode!=='route'){mode='route';load();}if(value==='profile'){for(const [k,v]of Object.entries(settings)){const field=$('#settings').elements[k];if(field){if(field.type==='checkbox')field.checked=v;else field.value=v;}}}render();if(screen==='search')setTimeout(()=>map?.invalidateSize(),0);window.scrollTo({top:0});}
function choose(kind){choosing=kind;$('#map-hint').hidden=false;$('#map-hint').textContent=kind==='origin'?'Toca el mapa para elegir la zona de búsqueda.':'Toca el mapa para elegir tu destino.';$('#map').scrollIntoView({behavior:'smooth',block:'center'});}
document.addEventListener('click',event=>{
  const b=event.target.closest('button');if(!b)return;
  if(b.dataset.fuel){settings.fuel=b.dataset.fuel;write('fuelpilot-settings',settings);load();}
  if(b.dataset.mode){mode=b.dataset.mode;load();}
  if(b.dataset.tab)showTab(b.dataset.tab);
  if(b.dataset.save){const station=snapshot?.stations.find(s=>s.id===b.dataset.save)??saved.find(s=>s.id===b.dataset.save);if(!station)return;saved=savedID(station.id)?saved.filter(s=>s.id!==station.id):[...saved,station];write('fuelpilot-saved',saved);render();}
  if(b.dataset.select){const s=snapshot?.stations.find(s=>s.id===b.dataset.select)??saved.find(s=>s.id===b.dataset.select);if(!s)return;if(tab==='saved'){origin={...s,name:s.name};showTab('search');map.setView([origin.latitude,origin.longitude],12);$('#location-status').textContent=`ZONA · ${origin.name}`;load();}else{selected=s.id;render();drawMap();$('#recommendation').scrollIntoView({behavior:'smooth'});}}
});
$('#refresh').onclick=load;$('#sort').onchange=render;$('#choose-origin').onclick=()=>choose('origin');$('#choose-destination').onclick=()=>choose('destination');
$('#locate').onclick=()=>{if(!navigator.geolocation){notify('El navegador no ofrece ubicación. Elige una zona en el mapa.');return;}status('Buscando tu ubicación…');navigator.geolocation.getCurrentPosition(p=>{if(p.coords.latitude < -44 || p.coords.latitude > -10 || p.coords.longitude<112 || p.coords.longitude>154){status('La cobertura actual es NSW/ACT. Elige una zona en Australia.',true);return;}origin={latitude:p.coords.latitude,longitude:p.coords.longitude,name:'Ubicación actual'};$('#location-status').textContent='GPS · UBICACIÓN ACTUAL';map.setView([origin.latitude,origin.longitude],12);load();},()=>status('No pudimos obtener tu ubicación. Activa el permiso en Safari o elige una zona en el mapa.',true),{enableHighAccuracy:true,timeout:12000,maximumAge:30000});};
$('#settings').onsubmit=e=>{e.preventDefault();const data=Object.fromEntries(new FormData(e.currentTarget));settings=validSettings({...settings,...data,costco:data.costco==='on'});write('fuelpilot-settings',settings);notify('Preferencias guardadas');showTab('search');load();};
window.addEventListener('offline',()=>{if(snapshot)snapshot={...snapshot,stale:true};++calculationID;ranked=[];status('Sin conexión. Los precios guardados no se usan para recomendar.',true);render();drawMap();});
window.addEventListener('online',load);setInterval(()=>{render();},30000);
function init(){if(!window.L){status('No se pudo cargar el mapa. Puedes usar la lista y Apple Maps.',true);load();return;}map=L.map('map').setView([origin.latitude,origin.longitude],12);L.tileLayer('https://tile.openstreetmap.org/{z}/{x}/{y}.png',{maxZoom:18,attribution:'© <a href="https://www.openstreetmap.org/copyright">OpenStreetMap</a>'}).addTo(map);markers=L.layerGroup().addTo(map);routeLayer=L.layerGroup().addTo(map);map.on('click',e=>{if(!choosing)return;const{lat,lng}=e.latlng;if(lat < -44 || lat > -10 || lng <112 || lng>154){notify('Elige un punto dentro de Australia.');return;}const p={latitude:lat,longitude:lng,name:`${lat.toFixed(4)}, ${lng.toFixed(4)}`};if(choosing==='origin'){origin=p;$('#location-status').textContent=`ZONA · ${p.name}`;}else destination=p;choosing=null;$('#map-hint').hidden=true;load();});load();}
init();
if('serviceWorker'in navigator)navigator.serviceWorker.register('/sw.js').catch(()=>{});
