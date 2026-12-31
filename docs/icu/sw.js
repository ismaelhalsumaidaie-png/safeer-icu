// Offline shell for Safeer ICU. Patient data itself lives on the team server (or this device in demo mode).
const C='safeer-icu-v120';
self.addEventListener('install',e=>{self.skipWaiting();e.waitUntil(caches.open(C).then(c=>c.addAll(['./','index.html','config.js','manifest.json','icon-192.png','apple-touch-icon.png','supabase.js']).catch(()=>{})))});
self.addEventListener('activate',e=>e.waitUntil(caches.keys().then(k=>Promise.all(k.filter(x=>x!==C).map(x=>caches.delete(x)))).then(()=>self.clients.claim())));
self.addEventListener('fetch',e=>{const u=new URL(e.request.url);
  if(e.request.method!=='GET'||!(u.origin===location.origin||u.host==='www.gstatic.com'))return;
  e.respondWith(fetch(e.request).then(r=>{if(r.ok){const c=r.clone();caches.open(C).then(x=>x.put(e.request,c))}return r}).catch(()=>caches.match(e.request).then(r=>r||caches.match('index.html'))))});
// Notifications (iPhone Home Screen app and browsers). The push itself holds no patient data:
// the worker asks the team server for this phone's new alerts (event type + patient name), and a tap opens that patient.
async function alerts(){
  try{
    const code=await (await (await caches.open('safeer-dev')).match('dev-code')).text();
    const t=await (await fetch('config.js')).text(),c={url:(t.match(/url:\s*"([^"]+)"/)||[])[1],anonKey:(t.match(/anonKey:\s*"([^"]+)"/)||[])[1]};if(!c.url||!c.anonKey||!code)return[];
    const r=await fetch(c.url+'/rest/v1/rpc/poll_device',{method:'POST',headers:{apikey:c.anonKey,Authorization:'Bearer '+c.anonKey,'Content-Type':'application/json'},body:JSON.stringify({code})});
    return r.ok?(await r.json()).slice(0,3):[];
  }catch(e){return[]}
}
self.addEventListener('push',e=>e.waitUntil(alerts().then(L=>L.length
  ?Promise.all(L.map(n=>self.registration.showNotification(n.title||'Safeer ICU',{body:n.body||'',icon:'icon-192.png',badge:'icon-192.png',tag:'safeer-'+n.id,data:{pid:n.patient_id||'',tab:/^Consultation/.test(n.title||'')?'note':/^New medication/.test(n.title||'')?'med':'sum'}})))
  :self.registration.showNotification('Safeer ICU',{body:'Something new for you. Open the app to see it.',icon:'icon-192.png',badge:'icon-192.png',tag:'safeer-news',renotify:true}))));
self.addEventListener('notificationclick',e=>{e.notification.close();const pid=e.notification.data&&e.notification.data.pid,tab=['note','med'].includes(e.notification.data.tab)?e.notification.data.tab:'sum',url=pid?'./#/p/'+encodeURIComponent(pid)+'/'+tab:'./';
  e.waitUntil(clients.matchAll({type:'window',includeUncontrolled:true}).then(l=>{for(const c of l)if('focus' in c){if(pid&&'navigate' in c)c.navigate(url).catch(()=>{});return c.focus()}return clients.openWindow(url)}))});
