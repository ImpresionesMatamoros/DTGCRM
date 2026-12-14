import { normalize, validSignature } from './core.mjs';
const MAX=8*1024*1024;
const env=(key:string)=>Deno.env.get(key)||'';
const plain=(status:number,body:string)=>new Response(body,{status,headers:{'Content-Type':'text/plain; charset=utf-8','Cache-Control':'no-store'}});
async function bytes(req:Request){
 const reader=req.body?.getReader();if(!reader)return new Uint8Array();
 const chunks:Uint8Array[]=[];let total=0;
 try{while(true){const x=await reader.read();if(x.done)break;total+=x.value.length;if(total>MAX){await reader.cancel();return null;}chunks.push(x.value);}}finally{reader.releaseLock();}
 const body=new Uint8Array(total);let i=0;for(const x of chunks){body.set(x,i);i+=x.length;}return body;
}
Deno.serve(async(req:Request)=>{
 const secret=env('WA_APP_SECRET'),verify=env('WA_VERIFY_TOKEN'),phoneId=env('WA_PHONE_NUMBER_ID'),wabaId=env('WA_WABA_ID');
 if(!secret||!verify||!phoneId||!wabaId)return plain(503,'Not configured');
 if(req.method==='GET'){
   const q=new URL(req.url).searchParams;
   return q.get('hub.mode')==='subscribe'&&q.get('hub.verify_token')===verify&&q.has('hub.challenge')?plain(200,q.get('hub.challenge')!):plain(403,'Forbidden');
 }
 if(req.method!=='POST')return plain(405,'Method not allowed');
 try{
   const body=await bytes(req);if(!body)return plain(413,'Payload too large');
   if(!await validSignature(body,req.headers.get('x-hub-signature-256'),secret))return plain(401,'Unauthorized');
   let payload;try{payload=JSON.parse(new TextDecoder().decode(body));}catch{return plain(400,'Invalid JSON');}
   const rows=normalize(payload,{phoneId,wabaId,historyEnabled:false});
   if(!rows.length)return plain(200,'OK');
   const url=env('SUPABASE_URL'),key=env('SUPABASE_SERVICE_ROLE_KEY');
   if(!url||!key)return plain(503,'Not configured');
   for(let i=0;i<rows.length;i+=250){
     const r=await fetch(url+'/rest/v1/dtg_wa_messages?on_conflict=phone_number_id,message_id',{method:'POST',
       headers:{apikey:key,Authorization:'Bearer '+key,'Content-Type':'application/json',Prefer:'resolution=ignore-duplicates,return=minimal'},
       body:JSON.stringify(rows.slice(i,i+250))});
     if(!r.ok)return plain(503,'Retry later');
   }
   return plain(200,'OK');
 }catch{return plain(503,'Retry later');}
});
