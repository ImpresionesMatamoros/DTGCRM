/* WhatsApp inbox: read-only, separate from internal chat. Never cache message contents in storage. */
(function(){
'use strict';
let config=null,root=null,actor=null,version=0,view=null;
const make=(tag,text,cls)=>{const e=document.createElement(tag);if(text!==undefined)e.textContent=text;if(cls)e.className=cls;return e;};
const btn=(label,fn)=>{const e=make('button',label,'btn btn-ghost');e.type='button';e.onclick=fn;return e;};
const clean=()=>{version++;if(root)root.remove();root=null;view=null;actor=null;};
function mount(h){
 const id=config.actor();
 if(id!==actor)clean();
 if(root){h.append(root);return;}
 actor=id;
 root=make('section',undefined,'dtgwa');
 const title=make('h2','WhatsApp');
 const sub=make('p','Bandeja comercial · Solo lectura','dtgwa-note');
 const controls=make('div',undefined,'dtgwa-controls');
 const line=make('select');line.setAttribute('aria-label','Línea de WhatsApp');
 const mode=make('select');mode.setAttribute('aria-label','Buscar por');for(const [v,t] of [['body','Mensaje'],['peer_id','Teléfono o contacto ID']]){const opt=make('option',t);opt.value=v;mode.append(opt);}
 const q=make('input');q.type='search';q.placeholder='Buscar mensajes';q.setAttribute('aria-label','Búsqueda');q.maxLength=150;
 const note=make('p','Consultando permisos…','dtgwa-note');note.setAttribute('role','status');
 const feed=make('div',undefined,'dtgwa-feed');
 const pager=make('div',undefined,'dtgwa-controls');
 const back=btn('Todos los contactos',()=>{view.peer=null;view.page=0;load();});back.hidden=true;
 view={line,mode,q,note,feed,pager,back,page:0,peer:null};
 const search=()=>{view.page=0;view.peer=null;load();};
 line.onchange=search;mode.onchange=search;q.onkeydown=e=>{if(e.key==='Enter')search();};
 controls.append(line,mode,q,btn('Buscar',search),btn('Actualizar',()=>load()),back);
 root.append(title,sub,controls,note,feed,pager);h.append(root);checkAccess();
}
async function checkAccess(){
 const v=view,request=++version,client=config.client();
 if(!client||!actor){v.note.textContent='Inicia sesión en el CRM.';return;}
 try{
  const {data,error}=await client.from('dtg_wa_inbox_access').select('phone_number_id').order('phone_number_id');
  if(request!==version||view!==v)return;
  if(error)throw error;
  v.line.replaceChildren();
  for(const row of data||[]){const opt=make('option','Línea '+row.phone_number_id.slice(-6));opt.value=row.phone_number_id;v.line.append(opt);}
  if(!v.line.options.length){v.note.textContent='No tienes ninguna línea de WhatsApp habilitada. Solicita acceso al administrador.';return;}
  load();
 }catch{if(request===version&&view===v)v.note.textContent='El módulo todavía no está disponible o no se pudo consultar. No hay mensajes cargados.';}
}
async function load(){
 const v=view;if(!v||!v.line.value)return;
 const request=++version;v.note.textContent='Consultando mensajes…';v.feed.replaceChildren();v.pager.replaceChildren();
 try{
  let query=config.client().from('dtg_wa_messages').select('message_id,peer_id,contact_name,direction,message_type,body,media_id,sent_at').eq('phone_number_id',v.line.value);
  if(v.peer)query=query.eq('peer_id',v.peer);
  const term=v.q.value.trim();if(term)query=query.ilike(v.mode.value,'%'+term.replace(/[\\%_]/g,'\\$&')+'%');
  const start=v.page*100;const {data,error}=await query.order('sent_at',{ascending:false}).order('message_id',{ascending:false}).range(start,start+100);
  if(request!==version||v!==view||actor!==config.actor())return;
  if(error)throw error;
  const rows=(data||[]).slice(0,100);v.back.hidden=!v.peer;
  v.note.textContent=(v.peer?'Conversación · '+v.peer+' · ':'')+(rows.length?'Página '+(v.page+1)+' · '+rows.length+' mensajes':'Sin resultados. Una línea sin mensajes no implica que Meta esté conectada.');
  for(const row of rows){
   const card=make('article',undefined,'dtgwa-message '+(row.direction==='outbound'?'dtgwa-out':''));
   const head=make('div',undefined,'dtgwa-meta');
   head.append(btn((row.contact_name||row.peer_id)+' · '+(row.direction==='outbound'?'Enviado':'Recibido'),()=>{v.peer=row.peer_id;v.q.value='';v.page=0;load();}),make('time',new Date(row.sent_at).toLocaleString()));
   card.append(head,make('p',row.body||'['+row.message_type+']','dtgwa-body'));
   if(row.media_id)card.append(make('small','Archivo registrado; descarga aún no habilitada.','dtgwa-note'));
   v.feed.append(card);
  }
  if(v.page>0)v.pager.append(btn('Anterior',()=>{v.page--;load();}));
  if((data||[]).length>100)v.pager.append(btn('Más antiguos',()=>{v.page++;load();}));
 }catch{if(request===version&&v===view)v.note.textContent='No se pudieron leer los mensajes. Verifica la conexión y los permisos.';}
}
window.DTGWhatsApp={configure:c=>{config=c;},show:h=>{if(config)mount(h);},hide:clean,reset:clean};
})();