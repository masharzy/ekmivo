"use client";
// Pending money (payment automation Phase 6, flag BRIOFOLD_PAYMENT_GATEWAYS_ENABLED). Owner decisions
// 2026-11-26: when everything fits but the amount does not (more, less, above the auto-pending amount)
// or one SMS fits two checkouts, the payment is neither complete nor failed; it waits here. Accepting is
// recorded as "confirmed by the shop" (0271/0274), never as an SMS-verified payment; rejecting frees the
// SMS. Laid out like Receipts.
import {useCallback,useEffect,useMemo,useRef,useState} from "react";
import {DashboardIcon} from "./dashboard-icon";
import "./payment-receipts.css";

type Candidate={intent_id:string;merchant_reference:string|null;amount_minor:number;payer_suffix:string|null};
export type PendingItem={id:string;kind:"underpaid"|"overpaid"|"ambiguous"|"exact"|"above_limit";state:"open"|"approved"|"rejected";
 source?:"sms"|"trx_id";received_amount_minor:number;expected_amount_minor:number|null;difference_minor:number|null;method:string|null;
 received_at:string|null;account_suffix:string|null;suggested_intent_id:string|null;decided_intent_id:string|null;
 decision_reason:string|null;created_at:string;decided_at:string|null;candidates:Candidate[]};
type State="open"|"approved"|"rejected"|"unclaimed"|"balance";
type BalanceWarning={id:string;method:string|null;amount_minor:number;received_at:string;account_suffix:string|null;paid:boolean};
type Unclaimed={id:string;method:string|null;amount_minor:number;received_at:string;account_suffix:string|null;reason:string|null};

export function pendingKindLabel(kind:PendingItem["kind"],bn:boolean){
 const t=(en:string,b:string)=>bn?b:en;
 switch(kind){
  case "underpaid":return t("Less than due","কম এসেছে");
  case "overpaid":return t("More than due","বেশি এসেছে");
  case "ambiguous":return t("Fits two checkouts","দুটো checkout-এ মেলে");
  case "above_limit":return t("Above auto-pending amount","Auto-pending সীমার বেশি");
  default:return t("Amount fits, sender differs","অঙ্ক মেলে, sender আলাদা");
 }
}

export function PaymentPending({workspaceId,bn,environment,canManage}:{workspaceId:string;bn:boolean;environment:string;canManage:boolean}){
 const t=(en:string,b:string)=>bn?b:en;
 const locale=bn?"bn-BD":"en-GB";
 const env=environment==="sandbox"?"sandbox":"live";
 const base=`/api/go/workspaces/${workspaceId}/payment-reviews`;
 const [state,setState]=useState<State>("open");
 const [items,setItems]=useState<PendingItem[]|null>(null),[error,setError]=useState(""),[off,setOff]=useState(false),[loading,setLoading]=useState(true);
 const [busy,setBusy]=useState(""),[confirm,setConfirm]=useState<{id:string;action:"approve"|"reject";intent?:string}|null>(null);
 const [pick,setPick]=useState<Record<string,string>>({});
 const [q,setQ]=useState("");
 const [warnings,setWarnings]=useState<BalanceWarning[]|null>(null);
 const [unclaimed,setUnclaimed]=useState<Unclaimed[]|null>(null),[refs,setRefs]=useState<Record<string,string>>({});
 const lock=useRef(false);
 const money=(m:number)=>"BDT "+new Intl.NumberFormat(locale,{minimumFractionDigits:2,maximumFractionDigits:2}).format(m/100);
 const signed=(m:number)=>(m>0?"+ ":m<0?"− ":"")+money(Math.abs(m));

 const read=useCallback(async(signal?:AbortSignal)=>{
  setLoading(true);
  try{
   if(state==="balance"){
    const u=await fetch(`/api/go/workspaces/${workspaceId}/balance-warnings?environment=${env}`,{cache:"no-store",signal});
    if(u.status===404){setOff(true);return}
    if(!u.ok)throw Error(String(u.status));
    const v=await u.json() as {items?:BalanceWarning[]};
    if(!signal?.aborted){setWarnings(Array.isArray(v.items)?v.items:[]);setError("")}
    return;
   }
   if(state==="unclaimed"){
    const u=await fetch(`/api/go/workspaces/${workspaceId}/unclaimed-payments?environment=${env}`,{cache:"no-store",signal});
    if(u.status===404){setOff(true);return}
    if(!u.ok)throw Error(String(u.status));
    const v=await u.json() as {items?:Unclaimed[]};
    if(!signal?.aborted){setUnclaimed(Array.isArray(v.items)?v.items:[]);setError("")}
    return;
   }
   const r=await fetch(`${base}?environment=${env}&state=${state}`,{cache:"no-store",signal});
   if(r.status===404){setOff(true);return}
   if(!r.ok)throw Error(String(r.status));
   const v=await r.json() as {items?:PendingItem[]};
   if(!signal?.aborted){setItems(Array.isArray(v.items)?v.items:[]);setError("")}
  }catch(e){if(!signal?.aborted)setError(e instanceof Error&&e.message==="403"
   ?t("You do not have access to payments.","পেমেন্ট দেখার অনুমতি নেই।"):t("Unable to load Pending payments.","Pending পেমেন্ট লোড হয়নি।"))}
  finally{if(!signal?.aborted)setLoading(false)}
 // eslint-disable-next-line react-hooks/exhaustive-deps
 },[base,env,state,bn]);
 useEffect(()=>{const c=new AbortController(),timer=setTimeout(()=>void read(c.signal),0);return()=>{clearTimeout(timer);c.abort()}},[read]);

 async function decide(id:string,action:"approve"|"reject",intent?:string){
  if(lock.current)return;lock.current=true;setBusy(id);setError("");
  try{
   const r=await fetch(`${base}/${id}/${action}?environment=${env}`,{method:"POST",headers:{"Content-Type":"application/json"},
    body:JSON.stringify(action==="approve"?(intent?{intent_id:intent}:{}):{reason:"shop_rejected"})});
   if(!r.ok)throw Error(String(r.status));
   setConfirm(null);await read();
  }catch{setError(t("Not saved. It may already be settled; the list was refreshed.","সেভ হয়নি। হয়তো আগেই নিষ্পত্তি হয়েছে; তালিকা নতুন করে আনা হল।"));setConfirm(null);void read()}
  finally{setBusy("");lock.current=false}
 }
 async function attach(id:string){
  const reference=(refs[id]??"").trim();
  if(!reference||lock.current)return;lock.current=true;setBusy(id);setError("");
  try{
   const r=await fetch(`/api/go/workspaces/${workspaceId}/unclaimed-payments/${id}/attach?environment=${env}`,{method:"POST",headers:{"Content-Type":"application/json"},body:JSON.stringify({reference})});
   if(!r.ok){const b=await r.json().catch(()=>null);throw Error(b?.code||b?.error?.code||String(r.status))}
   setConfirm(null);await read();
  }catch(e){const code=(e as Error).message;setError(code==="NOT_FOUND"?t("No order with that reference.","এই রেফারেন্সের কোনো অর্ডার নেই।")
   :code==="INVALID_GATEWAY"?t("Several orders share that reference. Use the full one.","একাধিক অর্ডারের একই রেফারেন্স। পুরো রেফারেন্স দিন।")
   :code==="REVIEW_DECIDED"?t("That order is already paid or cancelled, or this money was already used.","অর্ডারটা আগেই পরিশোধিত বা বাতিল, অথবা এই টাকা আগেই ব্যবহার হয়েছে।")
   :t("Not saved. Please retry.","সেভ হয়নি। আবার চেষ্টা করুন।"));setConfirm(null);void read()}
  finally{setBusy("");lock.current=false}
 }
 const rows=useMemo(()=>(items??[]).filter(r=>{
  const s=q.trim().toLowerCase();
  return !s||(r.account_suffix??"").includes(s)||r.candidates.some(c=>(c.merchant_reference??"").toLowerCase().includes(s));
 }),[items,q]);
 const when=(s:string|null)=>s?new Date(s).toLocaleString(locale,{day:"numeric",month:"short",hour:"numeric",minute:"2-digit"}):"—";
 const target=(r:PendingItem)=>pick[r.id]||r.suggested_intent_id||"";
 const ref=(r:PendingItem,id:string|null)=>r.candidates.find(c=>c.intent_id===id)?.merchant_reference||(id?id.slice(0,8):"—");

 return <div className="opw-workbench rc-page" data-testid="payment-pending">
  <header className="opw-header"><div><h1>{t("Pending","Pending")}</h1>
   <p>{t("Money that came in but did not fit a checkout exactly. Check your account, then accept it for an order or reject it.","যে টাকা এসেছে কিন্তু checkout-এর সাথে হুবহু মেলেনি। অ্যাকাউন্ট দেখে কোনো অর্ডারের জন্য গ্রহণ করুন, নয়তো বাতিল করুন।")}</p></div>
   <div className="opw-heading-actions"><button onClick={()=>void read()} disabled={loading} className="opw-refresh" type="button" aria-label={t("Refresh","রিফ্রেশ")}><DashboardIcon name="refresh" width={16} height={16}/></button></div></header>
  <div className="opw-record-card">
   <div className="ref-table-tools">
    <form onSubmit={e=>e.preventDefault()}><label className="sr-only" htmlFor="pending-search">{t("Search","খুঁজুন")}</label>
     <input id="pending-search" value={q} maxLength={96} onChange={e=>setQ(e.target.value)} placeholder={t("Order reference or number ending…","অর্ডার রেফারেন্স বা নম্বরের শেষ অংশ…")}/></form>
    <label className="sr-only" htmlFor="pending-state">{t("Status","অবস্থা")}</label>
    <select id="pending-state" className="rc-filter" value={state} onChange={e=>{setState(e.target.value as State);setConfirm(null)}}>
     <option value="open">{t("To decide","সিদ্ধান্ত বাকি")}</option><option value="approved">{t("Accepted","গ্রহণ করা")}</option><option value="rejected">{t("Rejected","বাতিল")}</option><option value="unclaimed">{t("Unclaimed money","দাবিহীন টাকা")}</option><option value="balance">{t("Balance warnings","ব্যালেন্স সতর্কতা")}</option></select>
   </div>
   {off&&<div className="opw-empty"><strong>{t("Payment automation is off","পেমেন্ট অটোমেশন চালু নেই")}</strong></div>}
   {error&&<div className="opw-error" role="alert">{error} <button type="button" onClick={()=>void read()}>{t("Retry","আবার চেষ্টা")}</button></div>}
   {!off&&state==="unclaimed"&&<UnclaimedTable rows={unclaimed} loading={loading} bn={bn} canManage={canManage} busy={busy} refs={refs} setRefs={setRefs}
     confirm={confirm?.id??""} onAsk={id=>setConfirm({id,action:"approve"})} onCancel={()=>setConfirm(null)} onAttach={id=>void attach(id)} money={money} when={when}/>}
   {!off&&state==="balance"&&(loading&&!warnings?<div className="opw-empty" role="status"><strong>{t("Loading…","লোড হচ্ছে…")}</strong></div>
    :warnings&&warnings.length===0?<div className="opw-empty"><strong>{t("No balance warnings","কোনো ব্যালেন্স সতর্কতা নেই")}</strong><p>{t("Receipts whose balance does not follow the previous SMS appear here (last 30 days).","যে রসিদের ব্যালেন্স আগের SMS-এর সাথে মেলে না, তা এখানে দেখা যায় (গত ৩০ দিন)।")}</p></div>
    :warnings&&<div className="opw-scroll rc-scroll" data-testid="balance-warnings"><table><thead><tr><th scope="col">{t("Number","নম্বর")}</th><th scope="col">{t("Received","এসেছে")}</th><th scope="col">{t("Status","অবস্থা")}</th><th scope="col" className="opw-num">{t("Amount","পরিমাণ")}</th></tr></thead>
     <tbody>{warnings.map(w=><tr key={w.id}><td><span className="opw-reference">{(w.method??"").toUpperCase()}{w.account_suffix?" · …"+w.account_suffix:""}</span></td><td className="rc-when">{when(w.received_at)}</td>
      <td><span className="opw-status ekv3-status" data-tone={w.paid?"danger":"warning"}>{w.paid?t("Paid — check your account","পরিশোধিত — অ্যাকাউন্ট দেখুন"):t("Not paid","পরিশোধিত নয়")}</span></td><td className="opw-num">{money(w.amount_minor)}</td></tr>)}</tbody></table></div>)}
   {!off&&state!=="unclaimed"&&state!=="balance"&&<div className="opw-list-head"><div><span>{new Intl.NumberFormat(locale).format(rows.length)} {t("payments","টা পেমেন্ট")}</span></div></div>}
   {!off&&state!=="unclaimed"&&state!=="balance"&&(loading&&!items?<div className="opw-empty" role="status"><strong>{t("Loading…","লোড হচ্ছে…")}</strong></div>
   :items&&rows.length===0?<div className="opw-empty"><strong>{q?t("No matching payments","মিল পাওয়া যায়নি"):state==="open"?t("Nothing to decide","সিদ্ধান্তের কিছু নেই"):t("None yet","এখনো নেই")}</strong></div>
   :items&&<div className="opw-scroll rc-scroll"><table>
    <thead><tr><th scope="col">{t("Why","কারণ")}</th><th scope="col">{t("Order","অর্ডার")}</th><th scope="col">{t("Received","এসেছে")}</th>
     <th scope="col" className="opw-num">{t("Came in","এসেছে টাকা")}</th><th scope="col" className="opw-num">{t("Due","প্রাপ্য")}</th><th scope="col" className="opw-num">{t("Difference","পার্থক্য")}</th>
     {canManage&&state==="open"&&<th scope="col" className="rc-actcol"><span className="sr-only">{t("Actions","কাজ")}</span></th>}</tr></thead>
    <tbody>{rows.map(r=><tr key={r.id}>
     <td><span className="opw-status ekv3-status" data-tone={r.state==="approved"?"success":r.state==="rejected"?"danger":"warning"}>{pendingKindLabel(r.kind,bn)}</span>
      <small className="rc-why">{(r.method??"").toUpperCase()}{r.account_suffix?" · …"+r.account_suffix:""}{r.source==="trx_id"?" · TrxID":""}</small></td>
     <td>{state==="open"&&r.candidates.length>1&&canManage
      ?<><label className="sr-only" htmlFor={"pick-"+r.id}>{t("Order","অর্ডার")}</label><select id={"pick-"+r.id} className="rc-filter" value={target(r)} onChange={e=>setPick(p=>({...p,[r.id]:e.target.value}))}>
        <option value="">{t("Choose order…","অর্ডার বাছুন…")}</option>
        {r.candidates.map(c=><option key={c.intent_id} value={c.intent_id}>{(c.merchant_reference||c.intent_id.slice(0,8))+" · "+money(c.amount_minor)+(c.payer_suffix?" · …"+c.payer_suffix:"")}</option>)}</select></>
      :<span className="opw-reference">{ref(r,r.state==="open"?r.suggested_intent_id:r.decided_intent_id)}</span>}</td>
     <td className="rc-when">{when(r.received_at)}</td>
     <td className="opw-num">{money(r.received_amount_minor)}</td>
     <td className="opw-num">{r.expected_amount_minor===null?"—":money(r.expected_amount_minor)}</td>
     <td className="opw-num">{r.difference_minor===null?"—":signed(r.difference_minor)}</td>
     {canManage&&state==="open"&&<td className="rc-act">{confirm?.id===r.id
      ?<><span className="rc-ask">{confirm.action==="approve"?t("Money is in your account?","টাকা অ্যাকাউন্টে এসেছে?"):t("Reject and free the SMS?","বাতিল করে SMS ছেড়ে দেবেন?")}</span>
        <button type="button" className="rc-btn pri" disabled={!!busy} onClick={()=>void decide(r.id,confirm.action,confirm.intent)}>{busy===r.id?t("Saving…","হচ্ছে…"):t("Yes","হ্যাঁ")}</button>
        <button type="button" className="rc-btn" disabled={!!busy} onClick={()=>setConfirm(null)}>{t("No","না")}</button></>
      :<><button type="button" className="rc-btn pri" disabled={!!busy||!target(r)} onClick={()=>setConfirm({id:r.id,action:"approve",intent:target(r)})}>{t("Accept","গ্রহণ")}</button>
        <button type="button" className="rc-btn" disabled={!!busy} onClick={()=>setConfirm({id:r.id,action:"reject"})}>{t("Reject","বাতিল")}</button></>}</td>}
    </tr>)}</tbody></table></div>)}
  </div>
 </div>;
}

// Money that paid nothing in the last 30 days (0280). The shop attaches it to an order by its reference;
// that is recorded as confirmed by the shop, never as an SMS-verified payment.
function UnclaimedTable({rows,loading,bn,canManage,busy,refs,setRefs,confirm,onAsk,onCancel,onAttach,money,when}:{rows:Unclaimed[]|null;loading:boolean;bn:boolean;
 canManage:boolean;busy:string;refs:Record<string,string>;setRefs:(f:(r:Record<string,string>)=>Record<string,string>)=>void;confirm:string;
 onAsk:(id:string)=>void;onCancel:()=>void;onAttach:(id:string)=>void;money:(m:number)=>string;when:(s:string|null)=>string}){
 const t=(en:string,b:string)=>bn?b:en;
 if(loading&&!rows)return <div className="opw-empty" role="status"><strong>{t("Loading…","লোড হচ্ছে…")}</strong></div>;
 if(!rows)return null;
 if(rows.length===0)return <div className="opw-empty"><strong>{t("No unclaimed money","কোনো দাবিহীন টাকা নেই")}</strong><p>{t("Money that fits no order in the last 30 days appears here.","গত ৩০ দিনে যে টাকা কোনো অর্ডারে মেলেনি তা এখানে দেখা যায়।")}</p></div>;
 return <><div className="opw-list-head"><div><span>{rows.length} {t("payments","টা পেমেন্ট")}</span></div></div>
  <div className="opw-scroll rc-scroll" data-testid="unclaimed-money"><table>
  <thead><tr><th scope="col">{t("Number","নম্বর")}</th><th scope="col">{t("Received","এসেছে")}</th><th scope="col" className="opw-num">{t("Amount","পরিমাণ")}</th>
   {canManage&&<th scope="col">{t("Attach to order","অর্ডারে যুক্ত করুন")}</th>}</tr></thead>
  <tbody>{rows.map(r=><tr key={r.id}>
   <td><span className="opw-reference">{(r.method??"").toUpperCase()}{r.account_suffix?" · …"+r.account_suffix:""}</span>
    {r.reason&&<small className="rc-why">{r.reason==="late_funds_refund_required"?t("Came after the checkout expired","checkout-এর মেয়াদের পরে এসেছে"):t("No matching checkout","মেলানো checkout নেই")}</small>}</td>
   <td className="rc-when">{when(r.received_at)}</td>
   <td className="opw-num">{money(r.amount_minor)}</td>
   {canManage&&<td className="rc-act">{confirm===r.id
    ?<><span className="rc-ask">{t("Mark order "+(refs[r.id]??"").trim()+" paid?","অর্ডার "+(refs[r.id]??"").trim()+" পরিশোধিত করবেন?")}</span>
      <button type="button" className="rc-btn pri" disabled={!!busy} onClick={()=>onAttach(r.id)}>{busy===r.id?t("Saving…","হচ্ছে…"):t("Yes","হ্যাঁ")}</button>
      <button type="button" className="rc-btn" disabled={!!busy} onClick={onCancel}>{t("No","না")}</button></>
    :<><label className="sr-only" htmlFor={"ref-"+r.id}>{t("Order reference","অর্ডার রেফারেন্স")}</label>
      <input id={"ref-"+r.id} className="rc-filter" maxLength={128} value={refs[r.id]??""} placeholder={t("Order reference","অর্ডার রেফারেন্স")} onChange={e=>{const v=e.target.value;setRefs(x=>({...x,[r.id]:v}))}}/>
      <button type="button" className="rc-btn pri" disabled={!!busy||!(refs[r.id]??"").trim()} onClick={()=>onAsk(r.id)}>{t("Attach","যুক্ত করুন")}</button></>}</td>}
  </tr>)}</tbody></table></div></>;
}
