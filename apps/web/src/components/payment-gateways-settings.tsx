"use client";
// Payment gateways (payment automation Phase 6, flag BRIOFOLD_PAYMENT_GATEWAYS_ENABLED). Paymently-style
// settings in Briofold's own dashboard look: a list of gateways (provider + type) with status, order,
// duplicate and delete, and an editor with the tabs General, Numbers, Verification, Advanced and
// Availability. All rules and money arithmetic stay in the database (0272-0279); this page only edits.
// Owner rules: empty = no limit, 0 is a real value; Taka typed, poisha stored.
import {useCallback,useEffect,useMemo,useRef,useState} from "react";
import styles from "./settings-page.module.css";
import {fromForm,toForm,typeLabel,takaText,parseTaka,type Gateway,type GatewayForm,type Provider,type FieldError} from "../lib/gateway-form";

type Account={id:string;method:string;suffix:string;label:string;enabled:boolean;online:boolean;
 limits:{daily_count:number|null;monthly_count:number|null;daily_amount_minor:number|null;monthly_amount_minor:number|null};
 usage:{day_count:number;day_amount_minor:number;month_count:number;month_amount_minor:number}};
type Tab="general"|"numbers"|"bank"|"api"|"foreign"|"verification"|"advanced"|"availability";

export function PaymentGatewaysSettings({workspaceId,bn,environment,canManage}:{workspaceId:string;bn:boolean;environment:string;canManage:boolean}){
 const t=(en:string,b:string)=>bn?b:en;
 const env=environment==="sandbox"?"sandbox":"live";
 const base=`/api/go/workspaces/${workspaceId}`;
 const [items,setItems]=useState<Gateway[]|null>(null),[providers,setProviders]=useState<Provider[]>([]),[off,setOff]=useState(false);
 const [error,setError]=useState(""),[notice,setNotice]=useState(""),[busy,setBusy]=useState(false);
 const [open,setOpen]=useState<string|null>(null),[tab,setTab]=useState<Tab>("general"),[form,setForm]=useState<GatewayForm|null>(null),[bad,setBad]=useState<FieldError|null>(null);
 const [adding,setAdding]=useState(false),[newProvider,setNewProvider]=useState(""),[newType,setNewType]=useState("");
 const [confirmDelete,setConfirmDelete]=useState<string|null>(null);
 const lock=useRef(false);

 const call=useCallback(async(path:string,init?:RequestInit)=>{
  const r=await fetch(`${base}/${path}${path.includes("?")?"&":"?"}environment=${env}`,{cache:"no-store",...init,
   headers:init?.body?{"Content-Type":"application/json"}:undefined});
  const body=await r.json().catch(()=>null);
  if(!r.ok)throw Object.assign(Error(body?.code||body?.error?.code||String(r.status)),{status:r.status});
  return body;
 },[base,env]);
 const read=useCallback(async()=>{
  try{
   const [list,prov]=await Promise.all([call("gateways"),call("payment-providers")]);
   setItems(Array.isArray(list?.items)?list.items:[]);setProviders(Array.isArray(prov?.items)?prov.items:Array.isArray(prov)?prov:[]);setError("");
  }catch(e){
   if((e as {status?:number}).status===404){setOff(true);return}
   setError(t("Gateways could not be loaded.","গেটওয়ে লোড হয়নি।"));
  }
 // eslint-disable-next-line react-hooks/exhaustive-deps
 },[call,bn]);
 useEffect(()=>{const timer=setTimeout(()=>void read(),0);return()=>clearTimeout(timer)},[read]);
 const current=items?.find(g=>g.id===open)??null;

 async function run(job:()=>Promise<unknown>,done:string){
  if(lock.current)return;lock.current=true;setBusy(true);setError("");setNotice("");
  try{await job();setNotice(done);await read()}
  catch(e){const code=(e as Error).message;setError(code==="GATEWAY_VERSION_CONFLICT"?t("Someone else changed this gateway. It was reloaded.","অন্য কেউ গেটওয়েটা বদলেছেন। নতুন করে আনা হল।")
   :code==="GATEWAY_HAS_ACCOUNTS"?t("Move its numbers to another gateway first.","আগে এর নম্বরগুলো অন্য গেটওয়েতে সরান।")
   :code==="INVALID_GATEWAY"?t("Some values are not allowed. Check the fields.","কিছু ঘরের মান চলবে না। ঘরগুলো দেখুন।")
   :t("Not saved. Please retry.","সেভ হয়নি। আবার চেষ্টা করুন।"));await read()}
  finally{setBusy(false);lock.current=false}
 }
 function edit(g:Gateway){setOpen(g.id);setTab("general");setForm(toForm(g));setBad(null);setNotice("")}
 function save(){
  if(!current||!form)return;
  const out=fromForm(form);
  if("error" in out){setBad(out.error);setTab(tabOf(out.error));return}
  setBad(null);
  void run(()=>call(`gateways/${current.id}`,{method:"PATCH",body:JSON.stringify({version:current.version,gateway:{...out.body,status:current.status}})}),t("Saved.","সংরক্ষিত হয়েছে।"));
 }
 const action=(g:Gateway,a:"status"|"duplicate"|"delete",extra:Record<string,unknown>={})=>
  run(()=>call(`gateways/${g.id}/${a}`,{method:"POST",body:JSON.stringify({version:g.version,...extra})}),t("Saved.","সংরক্ষিত হয়েছে।"));
 function move(g:Gateway,dir:-1|1){
  if(!items)return;const i=items.findIndex(x=>x.id===g.id),j=i+dir;if(j<0||j>=items.length)return;
  const ids=items.map(x=>x.id);[ids[i],ids[j]]=[ids[j],ids[i]];
  void run(()=>call("gateways/reorder",{method:"POST",body:JSON.stringify({ids})}),t("Order saved.","ক্রম সংরক্ষিত।"));
 }
 const provider=providers.find(p=>p.code===newProvider);

 if(off)return null;
 return <div className="ref-dashboard"><section className={`ref-page ${styles.page}`} data-testid="payment-gateways">
  <div className="top"><h1>{t("Gateways","গেটওয়ে")}</h1>
   <p>{t("Each gateway is a wallet and number type with its own limits, charges, verification and hours. Numbers are added below and moved into a gateway here.","প্রতিটা গেটওয়ে হল একটা ওয়ালেট আর নম্বরের ধরন, নিজের সীমা, চার্জ, যাচাই আর সময়সহ। নম্বর নিচে যোগ করুন, এখানে গেটওয়েতে সরান।")}</p></div>
  {error&&<div className="notice" role="alert">{error}</div>}
  {notice&&<div className="notice" role="status">{notice}</div>}
  {!items&&!error&&<div className="notice" role="status">{t("Loading…","লোড হচ্ছে…")}</div>}
  {items&&<div className="card"><div className={styles.list}>
   {items.length===0&&<div className={styles.row}><span className={styles.text}><strong>{t("No gateway yet","এখনো কোনো গেটওয়ে নেই")}</strong></span></div>}
   {items.map((g,i)=><div key={g.id} className={styles.row}>
    <span className={styles.mark} aria-hidden="true">{g.logo?/* eslint-disable-next-line @next/next/no-img-element */<img src={g.logo} alt="" width={24} height={24}/>:g.provider_name.charAt(0)}</span>
    <span className={styles.text}><strong>{g.display_name}{g.label?" · "+g.label:""}</strong>
     <small>{g.provider_name} · {typeLabel(g.type,bn)} · {g.kind==="bank"?(g.bank?"…"+g.bank.account_number.slice(-4):t("account not set","অ্যাকাউন্ট দেওয়া হয়নি")):g.account_count+" "+t("numbers","টা নম্বর")}{g.verify_method==="trx_id"?" · TrxID":""}{g.paused_now?" · "+t("closed now","এখন বন্ধ"):""}{g.status!=="active"?" · "+t("off","বন্ধ"):""}</small></span>
    {canManage&&<span className={styles.end}>
     <button type="button" className="ib" disabled={busy||i===0} onClick={()=>move(g,-1)} aria-label={t("Move up","উপরে")}>↑</button>
     <button type="button" className="ib" disabled={busy||i===items.length-1} onClick={()=>move(g,1)} aria-label={t("Move down","নিচে")}>↓</button>
     <label className={styles.toggle}><input type="checkbox" checked={g.status==="active"} disabled={busy} onChange={e=>void action(g,"status",{status:e.target.checked?"active":"disabled"})}/>{t("On","চালু")}</label>
     <button type="button" className="ib" disabled={busy} onClick={()=>open===g.id?setOpen(null):edit(g)} aria-expanded={open===g.id}>{t("Edit","এডিট")}</button>
     <button type="button" className="ib" disabled={busy} onClick={()=>void action(g,"duplicate")}>{t("Duplicate","কপি")}</button>
     {confirmDelete===g.id
      ?<><button type="button" className="ib pri" disabled={busy} onClick={()=>{setConfirmDelete(null);void action(g,"delete")}}>{t("Delete?","মুছবেন?")}</button><button type="button" className="ib" onClick={()=>setConfirmDelete(null)}>{t("No","না")}</button></>
      :<button type="button" className="ib" disabled={busy||g.account_count>0} title={g.account_count>0?t("Move its numbers first","আগে নম্বরগুলো সরান"):undefined} onClick={()=>setConfirmDelete(g.id)}>{t("Delete","মুছুন")}</button>}
    </span>}
   </div>)}
   {canManage&&<div className={styles.row}>{!adding
    ?<button type="button" className="ib pri" disabled={busy} onClick={()=>{setAdding(true);setNewProvider("");setNewType("")}}>{t("Add gateway","গেটওয়ে যোগ করুন")}</button>
    :<span className={styles.grid2} style={{flex:1}}>
     <label className={styles.field}>{t("Provider","প্রোভাইডার")}<select value={newProvider} onChange={e=>{setNewProvider(e.target.value);setNewType("")}}>
      <option value="">{t("Choose…","বাছুন…")}</option>{providers.map(p=><option key={p.code} value={p.code}>{p.name}</option>)}</select></label>
     <label className={styles.field}>{t("Type","ধরন")}<select value={newType} disabled={!provider} onChange={e=>setNewType(e.target.value)}>
      <option value="">{t("Choose…","বাছুন…")}</option>{provider?.types.map(x=><option key={x} value={x}>{typeLabel(x,bn)}</option>)}</select></label>
     <span className={styles.foot}><button type="button" className="ib pri" disabled={busy||!newProvider||!newType}
       onClick={()=>void run(async()=>{await call("gateways",{method:"POST",body:JSON.stringify({gateway:{provider:newProvider,type:newType}})});setAdding(false)},t("Gateway added. Open Edit to set it up.","গেটওয়ে যোগ হয়েছে। এডিট খুলে সেট করুন।"))}>{t("Add","যোগ করুন")}</button>
      <button type="button" className="ib" onClick={()=>setAdding(false)}>{t("Cancel","বাতিল")}</button></span>
    </span>}</div>}
  </div></div>}
  {current&&form&&<GatewayEditor key={current.id} g={current} qrSrc={`/api/gateway-qr/${workspaceId}/${current.id}?environment=${env}`} form={form} setForm={setForm} tab={tab} setTab={setTab} bad={bad} bn={bn}
   canManage={canManage} busy={busy} onSave={save} onClose={()=>setOpen(null)} call={call} run={run} gateways={items??[]}/>}
  {!off&&<GatewayWebhooks bn={bn} canManage={canManage} busy={busy} call={call} run={run}/>}
 </section></div>;
}

// Phase 12b (owner 2026-11-30): webhook endpoints can opt in to 'payment.confirmed' — a checkout paid through a
// provider API or confirmed by the shop from a receipt. Off by default so store plugins that only know
// 'payment.verified' keep working.
type WebhookEndpoint={id:string;host:string|null;active:boolean;confirmed_events:boolean};
function GatewayWebhooks({bn,canManage,busy,call,run}:{bn:boolean;canManage:boolean;busy:boolean;
 call:(p:string,i?:RequestInit)=>Promise<unknown>;run:(job:()=>Promise<unknown>,done:string)=>Promise<void>}){
 const t=(en:string,b:string)=>bn?b:en;
 const [list,setList]=useState<WebhookEndpoint[]|null>(null);
 useEffect(()=>{let live=true;call("gateway-webhooks").then(v=>{if(live&&Array.isArray(v))setList(v as WebhookEndpoint[])}).catch(()=>{});return()=>{live=false}},[call]);
 if(!list||!list.length)return null;
 return <div className="card" data-testid="gateway-webhooks"><div className={styles.body}>
  <h2>{t("Webhooks for API and receipt payments","API ও রসিদের পেমেন্টের webhook")}</h2>
  <p className={styles.hint}>{t("Your endpoints always get 'payment.verified' for SMS matches. Turn this on for an endpoint that also understands 'payment.confirmed' (paid through bKash API, SSLCommerz, Stripe and others, or confirmed by you from a receipt).","আপনার endpoint SMS মিললে সবসময় 'payment.verified' পায়। যে endpoint 'payment.confirmed'-ও বোঝে (bKash API, SSLCommerz, Stripe ইত্যাদিতে পরিশোধ, বা রসিদ দেখে আপনি নিশ্চিত করলে), তার জন্য এটা চালু করুন।")}</p>
  {list.map(e=><label key={e.id} className={styles.field}>
   <span><input type="checkbox" checked={e.confirmed_events} disabled={!canManage||busy||!e.active}
    onChange={ev=>{const on=ev.target.checked;void run(async()=>{const next=await call(`gateway-webhooks/${e.id}/confirmed`,{method:"POST",body:JSON.stringify({confirmed_events:on})});if(Array.isArray(next))setList(next as WebhookEndpoint[])},on?t("Turned on.","চালু হয়েছে।"):t("Turned off.","বন্ধ হয়েছে।"))}}/>
   {" "}{e.host||t("Endpoint","Endpoint")}{!e.active&&" · "+t("inactive","বন্ধ")}</span></label>)}
 </div></div>;
}

function tabOf(f:FieldError):Tab{
 if(["verify_method","window"].includes(f))return "verification";
 if(["underpaid","overpaid","pending_enabled","auto_pending"].includes(f))return "advanced";
 if(["pause_enabled","pause_start","pause_end"].includes(f))return "availability";
 return "general";
}

function GatewayEditor({g,qrSrc,form,setForm,tab,setTab,bad,bn,canManage,busy,onSave,onClose,call,run,gateways}:{g:Gateway;qrSrc:string;form:GatewayForm;
 setForm:(f:GatewayForm)=>void;tab:Tab;setTab:(t:Tab)=>void;bad:FieldError|null;bn:boolean;canManage:boolean;busy:boolean;
 onSave:()=>void;onClose:()=>void;call:(p:string,i?:RequestInit)=>Promise<unknown>;run:(job:()=>Promise<unknown>,done:string)=>Promise<void>;gateways:Gateway[]}){
 const t=(en:string,b:string)=>bn?b:en;
 const set=<K extends keyof GatewayForm>(k:K,v:GatewayForm[K])=>setForm({...form,[k]:v});
 const ro=!canManage||busy;
 const field=(k:keyof GatewayForm,label:string,hint?:string,mode:"decimal"|"numeric"|"text"="decimal")=>
  <label className={styles.field}>{label}<input inputMode={mode} value={String(form[k])} disabled={ro} aria-invalid={bad===k} placeholder={hint}
   onChange={e=>set(k,e.target.value as never)}/>{bad===k&&<span role="alert" className={styles.hint}>{t("Check this value.","এই মানটা দেখুন।")}</span>}</label>;
 const none=t("No limit","সীমা নেই");
 // Bank gateways (Phase 8a) have a bank account instead of numbers and are confirmed from the receipt.
 const bank=g.kind==="bank";
 // API gateways (Phase 11a) have merchant credentials instead of numbers and are confirmed by the provider's API.
 const api=g.kind==="api";
 // Foreign-currency / crypto gateways (Phase 11e) have the shop's rate and an ID/address; confirmed from the receipt.
 const foreign=g.kind==="other";
 const tabs:[Tab,string][]=foreign?[["general",t("General","সাধারণ")],["foreign",t("Rate and account","রেট ও অ্যাকাউন্ট")],["availability",t("Availability","সময়")]]
  :api?[["general",t("General","সাধারণ")],["api",t("API credentials","API তথ্য")],["availability",t("Availability","সময়")]]
  :bank?[["general",t("General","সাধারণ")],["bank",t("Bank account","ব্যাংক অ্যাকাউন্ট")],["availability",t("Availability","সময়")]]
  :[["general",t("General","সাধারণ")],["numbers",t("Numbers","নম্বর")],["verification",t("Verification","যাচাই")],["advanced",t("Advanced","অ্যাডভান্সড")],["availability",t("Availability","সময়")]];
 return <div className="card" data-testid="gateway-editor"><div className={styles.body}>
  <h2>{g.display_name} · {typeLabel(g.type,bn)}</h2>
  <div className={styles.foot} role="tablist">{tabs.map(([k,l])=><button key={k} type="button" role="tab" aria-selected={tab===k} className={tab===k?"ib pri":"ib"} onClick={()=>setTab(k)}>{l}</button>)}</div>
  {tab==="general"&&<>
   <div className={styles.grid2}>{field("display_name",t("Name customers see","কাস্টমার যে নাম দেখবেন"),g.provider_name,"text")}{field("label",t("Your label","আপনার লেবেল"),"",  "text")}</div>
   <div className={styles.grid2}>{field("min",t("Minimum amount (৳)","সর্বনিম্ন অঙ্ক (৳)"),none)}{field("max",t("Maximum amount (৳)","সর্বোচ্চ অঙ্ক (৳)"),none)}</div>
   <div className={styles.grid2}>{field("fixed_discount",t("Fixed discount (৳)","নির্দিষ্ট ছাড় (৳)"),"0")}{field("percent_discount",t("Discount (%)","ছাড় (%)"),"0")}</div>
   <div className={styles.grid2}>{field("fixed_charge",t("Fixed charge (৳)","নির্দিষ্ট চার্জ (৳)"),"0")}{field("percent_charge",t("Charge (%)","চার্জ (%)"),"0")}</div>
   <p className={styles.hint}>{t("Charge and discount are shown to the customer as separate lines. The order is paid at its own amount.","চার্জ আর ছাড় কাস্টমারকে আলাদা লাইনে দেখানো হয়। অর্ডার নিজের অঙ্কেই পরিশোধিত হয়।")}</p>
   <GatewayQR g={g} src={qrSrc} bn={bn} canManage={canManage} busy={busy} run={run}/></>}
  {tab==="bank"&&<GatewayBank g={g} bn={bn} canManage={canManage} busy={busy} call={call} run={run}/>}
  {tab==="api"&&<GatewayApi g={g} bn={bn} canManage={canManage} busy={busy} call={call} run={run}/>}
  {tab==="foreign"&&<GatewayForeign g={g} bn={bn} canManage={canManage} busy={busy} call={call} run={run}/>}
  {tab==="numbers"&&<GatewayNumbers g={g} bn={bn} canManage={canManage} busy={busy} call={call} run={run} gateways={gateways}/>}
  {tab==="verification"&&<>
   <label className={styles.field}>{t("Verification method","যাচাইয়ের পদ্ধতি")}<select value={form.verify_method} disabled={ro} onChange={e=>set("verify_method",e.target.value as GatewayForm["verify_method"])}>
    <option value="sender">{t("Sender number (automatic)","প্রেরকের নম্বর (স্বয়ংক্রিয়)")}</option><option value="trx_id">{t("Transaction ID (customer gives the TrxID)","Transaction ID (কাস্টমার TrxID দেবেন)")}</option></select></label>
   {field("window",t("Payment window (minutes)","পেমেন্টের সময় (মিনিট)"),t("Checkout expiry","checkout-এর মেয়াদ"),"numeric")}
   <p className={styles.hint}>{t("Empty uses the checkout's own expiry. It is never longer than the checkout.","ফাঁকা রাখলে checkout-এর নিজের মেয়াদ। checkout-এর চেয়ে বেশি হয় না।")}</p></>}
  {tab==="advanced"&&<>
   <div className={styles.grid2}>{field("underpaid",t("Underpaid tolerance (৳)","কম পাঠানোর ছাড় (৳)"),"0")}{field("overpaid",t("Overpaid tolerance (৳)","বেশি পাঠানোর সীমা (৳)"),none)}</div>
   <label className={styles.toggle}><input type="checkbox" checked={form.pending_enabled} disabled={ro} onChange={e=>setForm({...form,pending_enabled:e.target.checked,auto_pending:e.target.checked?form.auto_pending:""})}/>{t("Send mismatches to Pending","না মিললে Pending-এ পাঠান")}</label>
   {form.pending_enabled&&field("auto_pending",t("Auto-pending above (৳)","এর বেশি হলে Pending (৳)"),t("Off","বন্ধ"))}
   <p className={styles.hint}>{t("Payments above the auto-pending amount always wait for you in Pending.","Auto-pending অঙ্কের বেশি পেমেন্ট সবসময় Pending-এ আপনার জন্য অপেক্ষা করে।")}</p>
   <label className={styles.field}>{t("Balance check (against fake SMS)","ব্যালেন্স যাচাই (জাল SMS ঠেকাতে)")}<select value={form.balance_check} disabled={ro} onChange={e=>set("balance_check",e.target.value as GatewayForm["balance_check"])}>
    <option value="off">{t("Off","বন্ধ")}</option><option value="warn">{t("Warn only","শুধু সতর্ক করুন")}</option><option value="pending">{t("Send to Pending","Pending-এ পাঠান")}</option></select></label>
   <p className={styles.hint}>{t("Each SMS shows the balance. If a receipt's balance is not the previous balance plus its amount, it may be fake. Needs the phone to forward every SMS from this wallet.","প্রতিটা SMS-এ ব্যালেন্স থাকে। কোনো রসিদের ব্যালেন্স আগের ব্যালেন্স + টাকার সমান না হলে সেটা জাল হতে পারে। এর জন্য ফোনকে এই wallet-এর সব SMS পাঠাতে হবে।")}</p></>}
  {tab==="availability"&&<>
   <label className={styles.toggle}><input type="checkbox" checked={form.pause_enabled} disabled={ro} onChange={e=>set("pause_enabled",e.target.checked)}/>{t("Pause payments during set hours","নির্দিষ্ট সময়ে পেমেন্ট বন্ধ রাখুন")}</label>
   {form.pause_enabled&&<div className={styles.grid2}>
    <label className={styles.field}>{t("From (Dhaka time)","শুরু (ঢাকার সময়)")}<input type="time" value={form.pause_start} disabled={ro} aria-invalid={bad==="pause_start"} onChange={e=>set("pause_start",e.target.value)}/></label>
    <label className={styles.field}>{t("Until","শেষ")}<input type="time" value={form.pause_end} disabled={ro} aria-invalid={bad==="pause_end"} onChange={e=>set("pause_end",e.target.value)}/></label></div>}
   <p className={styles.hint}>{t("The range may cross midnight, for example 23:00 to 07:00.","সময়টা মাঝরাত পার হতে পারে, যেমন ২৩:০০ থেকে ০৭:০০।")}</p></>}
  {tab!=="numbers"&&tab!=="bank"&&tab!=="api"&&tab!=="foreign"&&<div className={styles.foot}>{canManage&&<button type="button" className="ib pri" disabled={busy} onClick={onSave}>{busy?t("Saving…","সেভ হচ্ছে…"):t("Save","সংরক্ষণ")}</button>}
   <button type="button" className="ib" onClick={onClose}>{t("Close","বন্ধ")}</button></div>}
 </div></div>;
}

function GatewayNumbers({g,bn,canManage,busy,call,run,gateways}:{g:Gateway;bn:boolean;canManage:boolean;busy:boolean;
 call:(p:string,i?:RequestInit)=>Promise<unknown>;run:(job:()=>Promise<unknown>,done:string)=>Promise<void>;gateways:Gateway[]}){
 const t=(en:string,b:string)=>bn?b:en;
 const [mine,setMine]=useState<Account[]|null>(null),[others,setOthers]=useState<(Account&{gateway:string})[]>([]),[err,setErr]=useState(false);
 const [limits,setLimits]=useState<Record<string,Record<string,string>>>({});
 const siblings=useMemo(()=>gateways.filter(x=>x.id!==g.id&&x.provider===g.provider),[gateways,g.id,g.provider]);
 const load=useCallback(async()=>{
  try{
   const own=(await call(`gateways/${g.id}/accounts`)) as {items:Account[]};
   const rest=await Promise.all(siblings.map(async s=>((await call(`gateways/${s.id}/accounts`)) as {items:Account[]}).items.map(a=>({...a,gateway:s.display_name+(s.label?" · "+s.label:"")+" ("+typeLabel(s.type,bn)+")"}))));
   setMine(own.items);setOthers(rest.flat());setErr(false);
   setLimits(Object.fromEntries(own.items.map(a=>[a.id,{daily_count:a.limits.daily_count===null?"":String(a.limits.daily_count),monthly_count:a.limits.monthly_count===null?"":String(a.limits.monthly_count),
    daily_amount:takaText(a.limits.daily_amount_minor),monthly_amount:takaText(a.limits.monthly_amount_minor)}])));
  }catch{setErr(true)}
 },[call,g.id,siblings,bn]);
 useEffect(()=>{const timer=setTimeout(()=>void load(),0);return()=>clearTimeout(timer)},[load]);
 const money=(m:number)=>"৳"+takaText(m);
 function saveLimits(id:string){
  const l=limits[id]??{};const count=(v:string)=>v.trim()===""?null:/^\d{1,9}$/.test(v.trim())?Number(v.trim()):undefined;
  const body={daily_count:count(l.daily_count??""),monthly_count:count(l.monthly_count??""),daily_amount_minor:parseTaka(l.daily_amount??""),monthly_amount_minor:parseTaka(l.monthly_amount??"")};
  if(Object.values(body).some(v=>v===undefined))return;
  void run(async()=>{await call(`gateway-accounts/${id}/limits`,{method:"POST",body:JSON.stringify({limits:body})});await load()},t("Limits saved.","সীমা সংরক্ষিত।"));
 }
 if(err)return <p className={styles.hint} role="alert">{t("Numbers could not be loaded.","নম্বর লোড হয়নি।")}</p>;
 if(!mine)return <p className={styles.hint} role="status">{t("Loading…","লোড হচ্ছে…")}</p>;
 return <>
  {mine.length===0&&<p className={styles.hint}>{t("No number in this gateway yet. Move one in below.","এই গেটওয়েতে এখনো নম্বর নেই। নিচ থেকে সরিয়ে আনুন।")}</p>}
  {mine.map(a=><div key={a.id} className={styles.body} style={{border:"1px solid var(--line)",borderRadius:10}}>
   <strong>…{a.suffix}{a.label?" · "+a.label:""} <small className={styles.hint}>{a.online?t("phone online","ফোন অনলাইনে"):t("phone offline","ফোন অফলাইনে")}{a.enabled?"":" · "+t("off","বন্ধ")}</small></strong>
   <p className={styles.hint}>{t("Today","আজ")}: {a.usage.day_count} · {money(a.usage.day_amount_minor)} — {t("This month","এই মাসে")}: {a.usage.month_count} · {money(a.usage.month_amount_minor)}</p>
   <div className={styles.grid2}>{([["daily_count",t("Payments per day","দিনে কয়টা পেমেন্ট"),"numeric"],["daily_amount",t("Amount per day (৳)","দিনে কত টাকা (৳)"),"decimal"],
    ["monthly_count",t("Payments per month","মাসে কয়টা পেমেন্ট"),"numeric"],["monthly_amount",t("Amount per month (৳)","মাসে কত টাকা (৳)"),"decimal"]] as const).map(([k,label,mode])=>
    <label key={k} className={styles.field}>{label}<input inputMode={mode} value={limits[a.id]?.[k]??""} placeholder={t("No limit","সীমা নেই")} disabled={!canManage||busy}
     onChange={e=>setLimits(v=>({...v,[a.id]:{...v[a.id],[k]:e.target.value}}))}/></label>)}</div>
   {canManage&&<span className={styles.foot}><button type="button" className="ib" disabled={busy} onClick={()=>saveLimits(a.id)}>{t("Save limits","সীমা সংরক্ষণ")}</button></span>}
  </div>)}
  {canManage&&others.length>0&&<label className={styles.field}>{t("Move a number into this gateway","একটা নম্বর এই গেটওয়েতে সরান")}
   <select value="" disabled={busy} onChange={e=>{const id=e.target.value;if(id)void run(async()=>{await call(`gateway-accounts/${id}/assign`,{method:"POST",body:JSON.stringify({gateway_id:g.id})});await load()},t("Number moved.","নম্বর সরানো হয়েছে।"))}}>
    <option value="">{t("Choose…","বাছুন…")}</option>{others.map(a=><option key={a.id} value={a.id}>…{a.suffix}{a.label?" · "+a.label:""} — {a.gateway}</option>)}</select></label>}
  <p className={styles.hint}>{t("New numbers are added in the list below. Numbers take turns: the one used longest ago goes next.","নতুন নম্বর নিচের তালিকায় যোগ করুন। নম্বরগুলো পালা করে দেওয়া হয়: যেটা সবচেয়ে আগে ব্যবহার হয়েছে সেটা পরে আসে।")}</p>
 </>;
}

// QR code of the gateway (Phase 6c): shown on the checkout after the customer picks a number of this gateway.
function GatewayQR({g,src,bn,canManage,busy,run}:{g:Gateway;src:string;bn:boolean;canManage:boolean;busy:boolean;run:(job:()=>Promise<unknown>,done:string)=>Promise<void>}){
 const t=(en:string,b:string)=>bn?b:en;
 const file=useRef<HTMLInputElement>(null);
 async function send(body?:File){
  const r=await fetch(src+(body?"":"&clear=1"),{method:"POST",body:body??undefined,headers:body?{"Content-Type":"application/octet-stream"}:undefined});
  if(!r.ok){const b=await r.json().catch(()=>null);throw Error(b?.code||b?.error?.code||"INVALID_GATEWAY")}
 }
 return <div className={styles.field}>{t("QR code","QR কোড")}
  {g.has_qr&&/* eslint-disable-next-line @next/next/no-img-element */<img src={src+"&v="+g.version} alt={t("Gateway QR code","গেটওয়ের QR কোড")} width={120} height={120} style={{background:"#fff",padding:6,borderRadius:8,border:"1px solid var(--line)"}}/>}
  {canManage&&<span className={styles.foot}>
   <input ref={file} type="file" accept="image/png,image/jpeg" hidden onChange={e=>{const f=e.target.files?.[0];e.target.value="";if(f)void run(()=>send(f),t("QR saved.","QR সংরক্ষিত।"))}}/>
   <button type="button" className="ib" disabled={busy} onClick={()=>file.current?.click()}>{g.has_qr?t("Replace QR","QR বদলান"):t("Upload QR","QR আপলোড")}</button>
   {g.has_qr&&<button type="button" className="ib" disabled={busy} onClick={()=>void run(()=>send(),t("QR removed.","QR সরানো হয়েছে।"))}>{t("Remove","সরান")}</button>}</span>}
  <span className={styles.hint}>{t("PNG or JPG, up to 2 MB. Customers see it after choosing a number of this gateway.","PNG বা JPG, সর্বোচ্চ ২ MB। এই গেটওয়ের নম্বর বাছার পর কাস্টমার দেখবেন।")}</span>
 </div>;
}

// Bank account shown to customers on the checkout (Phase 8a). "Other bank" needs the bank's name.
// The shop's own rate (owner 2026-11-29): Tk for one unit of the gateway's currency, and where customers send it.
function GatewayForeign({g,bn,canManage,busy,call,run}:{g:Gateway;bn:boolean;canManage:boolean;busy:boolean;
 call:(p:string,i?:RequestInit)=>Promise<unknown>;run:(job:()=>Promise<unknown>,done:string)=>Promise<void>}){
 const t=(en:string,b:string)=>bn?b:en;
 const cur=g.foreign?.currency??({btc:"BTC",eth:"ETH",vodafone_cash:"EGP"} as Record<string,string>)[g.provider]??"USD";
 const [f,setF]=useState({rate:g.foreign?takaText(g.foreign.rate_minor):"",account_id:g.foreign?.account_id??"",network:g.foreign?.network??"",note:g.foreign?.note??""});
 const ro=!canManage||busy,rate=parseTaka(f.rate);
 const crypto=["usdt","usdc","btc","eth"].includes(g.provider);
 const input=(k:keyof typeof f,label:string,hint="")=><label className={styles.field}>{label}<input value={f[k]} disabled={ro} placeholder={hint} inputMode={k==="rate"?"decimal":"text"} onChange={e=>setF({...f,[k]:e.target.value})}/></label>;
 return <>
  <div className={styles.grid2}>{input("rate",t("Rate: Tk for 1 "+cur,"রেট: ১ "+cur+" = কত টাকা"),cur==="USD"?"122.50":"")}
   {input("account_id",crypto?t("Wallet address","ওয়ালেট ঠিকানা"):g.provider==="paypal_personal"?t("PayPal email","PayPal ইমেইল"):t("Pay ID / account","Pay ID / অ্যাকাউন্ট"))}</div>
  {crypto&&input("network",t("Network (for example TRC20)","নেটওয়ার্ক (যেমন TRC20)"))}
  {input("note",t("Note for customers (optional)","কাস্টমারের জন্য নোট (ঐচ্ছিক)"))}
  {rate===undefined&&<p role="alert" className={styles.hint}>{t("Check the rate.","রেটটা দেখুন।")}</p>}
  <p className={styles.hint}>{t("Customers see the amount in "+cur+" at this rate, always rounded up, send it and upload the receipt. You confirm it in Payments → Receipts; the order is paid at its Taka amount.","কাস্টমার এই রেটে "+cur+"-এ অঙ্ক দেখবেন (সবসময় উপরের দিকে রাউন্ড), পাঠাবেন আর রসিদ আপলোড করবেন। আপনি Payments → রসিদ-এ নিশ্চিত করবেন; অর্ডার তার টাকার অঙ্কেই paid হবে।")}</p>
  {canManage&&<span className={styles.foot}><button type="button" className="ib pri" disabled={busy||!rate||f.account_id.trim().length<3}
   onClick={()=>void run(()=>call(`gateways/${g.id}/foreign`,{method:"POST",body:JSON.stringify({foreign:{rate_minor:rate,account_id:f.account_id,network:f.network,note:f.note}})}),t("Saved.","সংরক্ষিত।"))}>{t("Save","সংরক্ষণ")}</button></span>}
 </>;
}

// Merchant credentials are write-only: the API seals them and never sends them back, only "configured".
const apiFields:Record<string,{key:string;en:string;bn:string;secret?:boolean;long?:boolean}[]>={
 bkash_api:[{key:"username",en:"Username",bn:"Username"},{key:"password",en:"Password",bn:"Password",secret:true},
  {key:"app_key",en:"App key",bn:"App key"},{key:"app_secret",en:"App secret",bn:"App secret",secret:true}],
 stripe_api:[{key:"secret_key",en:"Secret key (sk_test_… or sk_live_…)",bn:"Secret key (sk_test_… বা sk_live_…)",secret:true}],
 paypal_api:[{key:"client_id",en:"Client ID",bn:"Client ID"},{key:"client_secret",en:"Client secret",bn:"Client secret",secret:true}],
 cryptomus_api:[{key:"merchant_id",en:"Merchant UUID",bn:"Merchant UUID"},{key:"api_key",en:"Payment API key",bn:"Payment API key",secret:true}],
 paystation_api:[{key:"merchant_id",en:"Merchant ID",bn:"Merchant ID"},{key:"password",en:"Password",bn:"Password",secret:true}],
 sslcommerz_api:[{key:"store_id",en:"Store ID",bn:"Store ID"},{key:"store_password",en:"Store password",bn:"Store password",secret:true}],
 nagad_api:[{key:"merchant_id",en:"Merchant ID",bn:"Merchant ID"},{key:"merchant_number",en:"Merchant number",bn:"Merchant নম্বর"},
  {key:"private_key",en:"Merchant private key",bn:"Merchant private key",secret:true,long:true},{key:"nagad_public_key",en:"Nagad public key",bn:"Nagad public key",long:true}]};
function GatewayApi({g,bn,canManage,busy,call,run}:{g:Gateway;bn:boolean;canManage:boolean;busy:boolean;
 call:(p:string,i?:RequestInit)=>Promise<unknown>;run:(job:()=>Promise<unknown>,done:string)=>Promise<void>}){
 const t=(en:string,b:string)=>bn?b:en;
 const fields=apiFields[g.provider]??[];
 const name=g.provider==="nagad_api"?"Nagad":g.provider==="sslcommerz_api"?"SSLCommerz":g.provider==="paystation_api"?"PayStation":g.provider==="stripe_api"?"Stripe":g.provider==="paypal_api"?"PayPal":g.provider==="cryptomus_api"?"Cryptomus":"bKash";
 const empty=Object.fromEntries(fields.map(f=>[f.key,""])) as Record<string,string>;
 const [f,setF]=useState(empty),[sandbox,setSandbox]=useState(g.api?.sandbox??true);
 const ro=!canManage||busy;
 const ready=fields.length>0&&fields.every(x=>f[x.key]?.trim());
 // Stripe/PayPal charge in USD at the shop's own rate (owner 2026-11-29).
 const usd=g.provider==="stripe_api"||g.provider==="paypal_api"||g.provider==="cryptomus_api";
 const [rateText,setRateText]=useState(g.api?.rate_minor?takaText(g.api.rate_minor):"");
 const rate=parseTaka(rateText);
 return <>
  <p className={styles.hint}>{g.api?.configured?t("Credentials are saved"+(g.api.sandbox?" (sandbox).":" (live).")+" Enter them again only to replace them.","তথ্য সংরক্ষিত আছে"+(g.api.sandbox?" (sandbox)।":" (live)।")+" বদলাতে চাইলে আবার দিন।"):t("Enter the merchant credentials "+name+" gave you. They are stored encrypted and never shown again.",name+" যে merchant তথ্য দিয়েছে তা দিন। এগুলো এনক্রিপ্ট করে রাখা হয়, আর কখনো দেখানো হয় না।")}</p>
  <div className={styles.grid2}>{fields.map(x=><label key={x.key} className={styles.field}>{t(x.en,x.bn)}{x.long
   ?<textarea autoComplete="off" spellCheck={false} rows={4} value={f[x.key]} disabled={ro} onChange={e=>setF({...f,[x.key]:e.target.value})}/>
   :<input type={x.secret?"password":"text"} autoComplete="off" value={f[x.key]} disabled={ro} onChange={e=>setF({...f,[x.key]:e.target.value})}/>}</label>)}</div>
  {usd&&<><label className={styles.field}>{t("Rate: Tk for 1 USD","রেট: ১ USD = কত টাকা")}<input inputMode="decimal" value={rateText} disabled={ro} placeholder="122.50" onChange={e=>setRateText(e.target.value)}/></label>
   {canManage&&<span className={styles.foot}><button type="button" className="ib" disabled={busy||!rate} onClick={()=>void run(()=>call(`gateways/${g.id}/api`,{method:"POST",body:JSON.stringify({rate_minor:rate})}),t("Rate saved.","রেট সংরক্ষিত।"))}>{t("Save rate","রেট সংরক্ষণ")}</button></span>}
   <p className={styles.hint}>{t("Customers pay the USD amount at this rate, always rounded up. Without a rate this gateway is not shown.","কাস্টমার এই রেটে USD অঙ্ক দেবেন (সবসময় উপরের দিকে রাউন্ড)। রেট না দিলে এই gateway দেখাবে না।")}</p></>}
  <label className={styles.field}>{t("Environment","পরিবেশ")}<select value={sandbox?"sandbox":"live"} disabled={ro} onChange={e=>setSandbox(e.target.value==="sandbox")}>
   <option value="sandbox">{t(name+" sandbox (test)",name+" sandbox (টেস্ট)")}</option><option value="live">{t(name+" live",name+" live")}</option></select></label>
  <p className={styles.hint}>{t("The customer pays on "+name+"'s page. The checkout is confirmed only when "+name+" reports the payment completed for the exact amount.","কাস্টমার "+name+"-এর পেজে পরিশোধ করবেন। "+name+" ঠিক অঙ্কে পেমেন্ট সম্পন্ন বললে তবেই checkout নিশ্চিত হবে।")}</p>
  {canManage&&<span className={styles.foot}>
   <button type="button" className="ib pri" disabled={busy||!ready} onClick={()=>void run(()=>call(`gateways/${g.id}/api`,{method:"POST",body:JSON.stringify({credentials:{...f,sandbox}})}).then(()=>setF(empty)),t("Credentials saved.","তথ্য সংরক্ষিত।"))}>{t("Save credentials","তথ্য সংরক্ষণ")}</button>
   {g.api?.configured&&<button type="button" className="ib" disabled={busy} onClick={()=>void run(()=>call(`gateways/${g.id}/api`,{method:"POST",body:JSON.stringify({credentials:null})}),t("Credentials removed.","তথ্য মুছে ফেলা হয়েছে।"))}>{t("Remove","মুছুন")}</button>}
  </span>}
 </>;
}

function GatewayBank({g,bn,canManage,busy,call,run}:{g:Gateway;bn:boolean;canManage:boolean;busy:boolean;
 call:(p:string,i?:RequestInit)=>Promise<unknown>;run:(job:()=>Promise<unknown>,done:string)=>Promise<void>}){
 const t=(en:string,b:string)=>bn?b:en;
 const empty={bank_name:"",account_name:"",account_number:"",branch:"",routing_number:"",swift:""};
 const [f,setF]=useState(g.bank??empty);
 const other=g.provider==="otherbank";
 const ro=!canManage||busy;
 const input=(k:keyof typeof empty,label:string,hint="")=><label className={styles.field}>{label}<input value={f[k]} disabled={ro} placeholder={hint} onChange={e=>setF({...f,[k]:e.target.value})}/></label>;
 return <>
  {other&&input("bank_name",t("Bank name","ব্যাংকের নাম"))}
  <div className={styles.grid2}>{input("account_name",t("Account name","অ্যাকাউন্টের নাম"))}{input("account_number",t("Account number","অ্যাকাউন্ট নম্বর"))}</div>
  <div className={styles.grid2}>{input("branch",t("Branch (optional)","শাখা (ঐচ্ছিক)"))}{input("routing_number",t("Routing number (optional)","রাউটিং নম্বর (ঐচ্ছিক)"),"060261726")}</div>
  {input("swift",t("SWIFT / BIC (optional)","SWIFT / BIC (ঐচ্ছিক)"))}
  <p className={styles.hint}>{t("Customers see this account on the checkout, send the money and upload the receipt. You confirm it in Payments → Receipts.","কাস্টমার checkout-এ এই অ্যাকাউন্ট দেখে টাকা পাঠাবেন আর রসিদ আপলোড করবেন। আপনি Payments → রসিদ-এ নিশ্চিত করবেন।")}</p>
  {canManage&&<span className={styles.foot}><button type="button" className="ib pri" disabled={busy||!f.account_name.trim()||!f.account_number.trim()||(other&&!f.bank_name.trim())}
   onClick={()=>void run(()=>call(`gateways/${g.id}/bank`,{method:"POST",body:JSON.stringify({bank:other?f:{...f,bank_name:undefined}})}),t("Bank account saved.","ব্যাংক অ্যাকাউন্ট সংরক্ষিত।"))}>{t("Save account","অ্যাকাউন্ট সংরক্ষণ")}</button></span>}
 </>;
}
