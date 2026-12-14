// Provider data is untrusted. No raw payloads or media downloads are persisted.
const list = (v) => Array.isArray(v) ? v : [];
const str = (v,max) => typeof v==='string' && v.length>0 && v.length<=max ? v : null;
const phone = v => typeof v==='string' ? v.replace(/[^0-9]/g,'') : '';
export function normalize(payload, config) {
  if(payload?.object!=='whatsapp_business_account') return [];
  const rows=new Map();
  for(const entry of list(payload.entry)) {
    if(entry?.id!==config.wabaId) continue;
    for(const change of list(entry.changes)) {
      const v=change?.value;
      if(v?.metadata?.phone_number_id!==config.phoneId) continue;
      const names=new Map();
      for(const c of list(v.contacts)) if(c?.profile?.name) for(const key of [c.wa_id,c.user_id]) if(key) names.set(key,String(c.profile.name).slice(0,256));
      const own=phone(v.metadata.display_phone_number);
      const add=(m,direction,peer)=>{
        const id=str(m?.id,512), who=str(peer,256), type=str(m?.type,80);
        const stamp=Number(m?.timestamp);
        if(!id||!who||!type||!Number.isFinite(stamp)||stamp<=0||stamp>4102444800) return;
        // Message mutation events and unsupported formats are not treated as normal chat content.
        if(type==='edit'||type==='revoke'||type==='reaction') return;
        const value=m[type]||{};
        const body=type==='text'?value.body:typeof value.caption==='string'?value.caption:null;
        rows.set(id,{phone_number_id:config.phoneId,message_id:id,peer_id:who,
          contact_name:names.get(who)||null,direction,message_type:type,
          body:typeof body==='string'?body.slice(0,16384):null,
          media_id:['image','video','audio','document','sticker'].includes(type)?str(value.id,512):null,
          sent_at:new Date(stamp*1000).toISOString()});
      };
      if(change.field==='messages') for(const m of list(v.messages)) add(m,'inbound',m?.from||m?.from_user_id);
      if(change.field==='smb_message_echoes') for(const m of list(v.message_echoes)) add(m,'outbound',m?.to||m?.to_user_id);
      // Backfill parser is isolated behind explicit opt-in: do not request history
      // before edit/delete handling and retention policy are reviewed.
      if(change.field==='history'&&config.historyEnabled) for(const h of list(v.history)) for(const t of list(h?.threads)) for(const m of list(t?.messages)){
        const outbound=Boolean(m?.to||m?.to_user_id)||(own!==''&&phone(m?.from)===own);
        add(m,outbound?'outbound':'inbound',outbound?(m?.to||m?.to_user_id||t.id):(m?.from||m?.from_user_id||t.id));
      }
    }
  }
  return [...rows.values()];
}
export async function validSignature(body,header,secret) {
  if(!secret||typeof header!=='string'||!/^sha256=[a-f0-9]{64}$/i.test(header)) return false;
  const signature=Uint8Array.from(header.slice(7).match(/../g).map(v=>parseInt(v,16)));
  const key=await crypto.subtle.importKey('raw',new TextEncoder().encode(secret),{name:'HMAC',hash:'SHA-256'},false,['verify']);
  return crypto.subtle.verify('HMAC',key,signature,body);
}
