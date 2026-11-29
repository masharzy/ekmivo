"use client";
import {useCallback,useEffect,useState,type ReactNode} from "react";
import {parseCheckoutGateways,lineRows,sendInstruction,unavailableNote,foreignText,type CheckoutGateways,type CheckoutGateway,type CheckoutLines} from "../lib/checkout-gateways";
import styles from "./checkout-gateway-notes.module.css";
export type NotesSkin="themed"|"gateway"|"classic";

// Gateway details for this checkout; null while the feature is off (Go 404) or not loaded.
// Re-read whenever the checkout state or picked number changes (the caller passes that as key).
export function useCheckoutGateways(token:string,key:string){
 const [data,setData]=useState<CheckoutGateways|null>(null);
 const load=useCallback(async(signal:AbortSignal)=>{
  try{
   const r=await fetch("/api/checkout/"+token+"/gateways",{cache:"no-store",signal});
   if(signal.aborted)return;
   if(!r.ok){if(r.status===404)setData(null);return}
   const parsed=parseCheckoutGateways(await r.json());
   if(!signal.aborted)setData(parsed);
  }catch{/* keep the last answer; the page works without it */}
 },[token]);
 useEffect(()=>{const c=new AbortController();void Promise.resolve().then(()=>{if(!c.signal.aborted)return load(c.signal)});return()=>c.abort()},[load,key]);
 return data;
}

// Before a number is picked: notes for the picked tile (charge/discount lines, closed, limits).
export function GatewayPickNotes({gateway,bn,look:skin}:{gateway:CheckoutGateway|undefined;bn:boolean;look:NotesSkin}){
 if(!gateway)return null;
 const off=unavailableNote(gateway,bn),rows=lineRows(gateway.lines,bn);
 if(!off&&!rows.length&&gateway.verify_method!=="trx_id")return null;
 return <div className={styles.notes} data-skin={skin} data-testid="checkout-gateway-pick-notes">
  {off&&<p className={styles.warn} role="alert">{off}</p>}
  {!off&&<Lines lines={gateway.lines} bn={bn}/>}
  {!off&&gateway.verify_method==="trx_id"&&<p className={styles.tip}>{bn?"টাকা পাঠানোর পর TrxID দিতে হবে।":"You will give the TrxID after sending the money."}</p>}
 </div>;
}

// After the number is picked: what to send, line by line, which option to use, and the TrxID rule.
export function GatewaySendNotes({data,bn,look:skin,token}:{data:CheckoutGateways|null;bn:boolean;look:NotesSkin;token?:string}){
 const a=data?.attempt;
 if(!a)return null;
 const how=sendInstruction(a.type,bn);
 return <div className={styles.notes} data-skin={skin} data-testid="checkout-gateway-send-notes">
  <Lines lines={a} bn={bn}/>
  {how&&<p className={styles.tip}>{how}</p>}
  {a.has_qr&&token&&<figure className={styles.qr}>{/* eslint-disable-next-line @next/next/no-img-element */}<img src={"/api/checkout/"+token+"/qr"} alt={bn?"পেমেন্টের QR কোড":"Payment QR code"} width={168} height={168} loading="lazy"/>
   <figcaption className={styles.tip}>{bn?"অ্যাপে স্ক্যান করেও পাঠাতে পারেন।":"You can also scan it in your app."}</figcaption></figure>}
  {a.verify_method==="trx_id"&&<p className={styles.warn}>{bn?"এই নম্বরে পেমেন্ট নিশ্চিত হয় শুধু TrxID দিলে। টাকা পাঠিয়ে নিচে TrxID দিন।":"Payments to this number are confirmed only with the TrxID. After sending, enter the TrxID below."}</p>}
 </div>;
}

function Lines({lines,bn}:{lines:CheckoutLines;bn:boolean}){
 const rows=lineRows(lines,bn);
 if(!rows.length)return null;
 return <dl className={styles.lines} aria-label={bn?"টাকার হিসাব":"Amount breakdown"}>{rows.map(r=><div key={r.key} className={`${styles.row}${r.key==="payable"?" "+styles.pay:""}`}><dt>{r.label}</dt><dd>{r.value}</dd></div>)}</dl>;
}

// Phase 8a: bank transfer (owner 2026-11-29: receipt upload, the shop confirms in Receipts). Shown on the
// pick step under the wallets when the shop has an open bank gateway; the receipt panel comes with it.
export function GatewayBankNotes({data,bn,look:skin,proof}:{data:CheckoutGateways|null;bn:boolean;look:NotesSkin;proof:ReactNode}){
 const banks=data?.banks??[];
 const [open,setOpen]=useState(false);
 if(!banks.length)return null;
 const t=(en:string,b:string)=>bn?b:en;
 return <div className={styles.notes} data-skin={skin} data-testid="checkout-bank-notes">
  <button type="button" className={styles.bankToggle} aria-expanded={open} onClick={()=>setOpen(v=>!v)}>{t("Pay by bank transfer","ব্যাংক ট্রান্সফারে পরিশোধ")}</button>
  {open&&<>{banks.map(b=><dl key={b.gateway_id} className={styles.lines} aria-label={b.bank.bank_name}>
   <div className={`${styles.row} ${styles.pay}`}><dt>{b.display_name||b.bank.bank_name}</dt><dd>{b.bank.bank_name}</dd></div>
   <div className={styles.row}><dt>{t("Account name","অ্যাকাউন্টের নাম")}</dt><dd>{b.bank.account_name}</dd></div>
   <div className={styles.row}><dt>{t("Account number","অ্যাকাউন্ট নম্বর")}</dt><dd><CopyValue value={b.bank.account_number} bn={bn}/></dd></div>
   {b.bank.branch&&<div className={styles.row}><dt>{t("Branch","শাখা")}</dt><dd>{b.bank.branch}</dd></div>}
   {b.bank.routing_number&&<div className={styles.row}><dt>{t("Routing number","রাউটিং নম্বর")}</dt><dd>{b.bank.routing_number}</dd></div>}
   {b.bank.swift&&<div className={styles.row}><dt>SWIFT</dt><dd>{b.bank.swift}</dd></div>}
   {lineRows(b.lines,bn).filter(r=>r.key!=="payable").map(r=><div key={r.key} className={styles.row}><dt>{r.label}</dt><dd>{r.value}</dd></div>)}
   <div className={`${styles.row} ${styles.pay}`}><dt>{t("Send exactly","ঠিক এই অঙ্ক পাঠান")}</dt><dd>৳{new Intl.NumberFormat("en-BD",{maximumFractionDigits:2}).format(b.lines.payable_minor/100)}</dd></div>
  </dl>)}
  <p className={styles.tip}>{t("After the transfer, upload the receipt below. The shop checks it and confirms your payment.","ট্রান্সফারের পর নিচে রসিদ আপলোড করুন। দোকান যাচাই করে আপনার পেমেন্ট নিশ্চিত করবে।")}</p>
  {proof}</>}
 </div>;
}

function CopyValue({value,bn}:{value:string;bn:boolean}){
 const [done,setDone]=useState(false);
 return <span className={styles.copy}>{value}<button type="button" onClick={()=>void navigator.clipboard.writeText(value).then(()=>setDone(true)).catch(()=>{})}>{done?(bn?"কপি হয়েছে":"Copied"):(bn?"কপি":"Copy")}</button></span>;
}

const apiName=(provider:string)=>provider==="nagad_api"?"Nagad":provider==="sslcommerz_api"?"SSLCommerz":provider==="paystation_api"?"PayStation":provider==="stripe_api"?"Stripe (card)":provider==="paypal_api"?"PayPal":provider==="cryptomus_api"?"Cryptomus (crypto)":"bKash";

// Phase 11a: API gateways (bKash Tokenized Checkout). The customer pays on bKash's own page and comes back
// here; the checkout shows paid only after the API has executed it and the amount matched.
export function GatewayApiPay({data,bn,look:skin,token}:{data:CheckoutGateways|null;bn:boolean;look:NotesSkin;token:string}){
 const apis=data?.apis??[];
 const [busy,setBusy]=useState<string|null>(null),[error,setError]=useState(false);
 if(!apis.length)return null;
 const start=async(id:string)=>{
  setBusy(id);setError(false);
  try{
   const r=await fetch("/api/checkout/"+token+"/api/"+id,{method:"POST",cache:"no-store"});
   const j=await r.json().catch(()=>null) as {redirect_url?:string}|null;
   if(r.ok&&j?.redirect_url){window.location.assign(j.redirect_url);return}
  }catch{/* shown below */}
  setError(true);setBusy(null);
 };
 return <div className={styles.notes} data-skin={skin} data-testid="checkout-api-pay">
  {apis.map(a=><div key={a.gateway_id}>
   <Lines lines={a.lines} bn={bn}/>
   {a.currency!=="BDT"&&<p className={styles.tip}>{bn?"পরিশোধ হবে "+foreignText(a.provider_amount,2)+" "+a.currency+" (দোকানের রেটে)।":"You pay "+foreignText(a.provider_amount,2)+" "+a.currency+" (the shop's rate)."}</p>}
   <button type="button" className={styles.bankToggle} disabled={busy!==null} onClick={()=>void start(a.gateway_id)}>
    {busy===a.gateway_id?(bn?apiName(a.provider)+" খোলা হচ্ছে…":"Opening "+apiName(a.provider)+"…"):(bn?apiName(a.provider)+" দিয়ে সরাসরি পরিশোধ":"Pay directly with "+apiName(a.provider))}
   </button></div>)}
  {apis.some(a=>a.provider==="sslcommerz_api"||a.provider==="paystation_api")&&<p className={styles.tip}>{bn?"এখানে কার্ড, ব্যাংক বা মোবাইল ওয়ালেট দিয়ে পরিশোধ করা যায়।":"These take cards, bank accounts and mobile wallets."}</p>}
  <p className={styles.tip}>{bn?"যে পেজ খুলবে সেখানে পরিশোধ শেষ করুন। শেষ হলে এই পেজে ফিরে আসবেন।":"Finish paying on the page that opens. You will come back here when it is done."}</p>
  {error&&<p className={styles.warn} role="alert">{bn?"এখন পেমেন্ট পেজ খোলা যাচ্ছে না। একটু পরে আবার চেষ্টা করুন বা অন্য মাধ্যম বেছে নিন।":"The payment page could not be opened right now. Try again shortly or choose another way to pay."}</p>}
 </div>;
}

// Phase 11e: foreign-currency and crypto gateways (owner 2026-11-29: the shop sets its own rate). The customer
// sends the shown amount to the shop's ID/address and uploads the receipt; the shop confirms it in Receipts.
export function GatewayForeignNotes({data,bn,look:skin,proof}:{data:CheckoutGateways|null;bn:boolean;look:NotesSkin;proof:ReactNode}){
 const list=data?.foreign??[];
 const [open,setOpen]=useState(false);
 if(!list.length)return null;
 const t=(en:string,b:string)=>bn?b:en;
 return <div className={styles.notes} data-skin={skin} data-testid="checkout-foreign-notes">
  <button type="button" className={styles.bankToggle} aria-expanded={open} onClick={()=>setOpen(v=>!v)}>{t("Pay in USD or crypto","ডলার বা ক্রিপ্টোতে পরিশোধ")}</button>
  {open&&<>{list.map(f=><dl key={f.gateway_id} className={styles.lines} aria-label={f.display_name}>
   <div className={`${styles.row} ${styles.pay}`}><dt>{f.display_name}</dt><dd>{f.currency}</dd></div>
   <div className={styles.row}><dt>{t("Send to","পাঠাবেন")}</dt><dd><CopyValue value={f.account.account_id} bn={bn}/></dd></div>
   {f.account.network&&<div className={styles.row}><dt>{t("Network","নেটওয়ার্ক")}</dt><dd>{f.account.network}</dd></div>}
   {lineRows(f.lines,bn).filter(r=>r.key!=="payable").map(r=><div key={r.key} className={styles.row}><dt>{r.label}</dt><dd>{r.value}</dd></div>)}
   <div className={styles.row}><dt>{t("In Taka","টাকায়")}</dt><dd>৳{new Intl.NumberFormat("en-BD",{maximumFractionDigits:2}).format(f.lines.payable_minor/100)}</dd></div>
   <div className={`${styles.row} ${styles.pay}`}><dt>{t("Send exactly","ঠিক এই অঙ্ক পাঠান")}</dt><dd><CopyValue value={foreignText(f.foreign_minor,f.decimals)} bn={bn}/> {f.currency}</dd></div>
   {f.account.note&&<div className={styles.row}><dt>{t("Note","নোট")}</dt><dd>{f.account.note}</dd></div>}
  </dl>)}
  <p className={styles.tip}>{t("The amount uses the shop's own rate. After sending, upload the receipt below. The shop checks it and confirms your payment.","অঙ্কটা দোকানের নিজের রেটে। পাঠানোর পর নিচে রসিদ আপলোড করুন। দোকান যাচাই করে আপনার পেমেন্ট নিশ্চিত করবে।")}</p>
  {proof}</>}
 </div>;
}

// Phase 12d: the shop's questions and answers under the payment form. Only while the gateway feature is on
// (data !== null means Go answered the gateways request) and the shop added some.
export function CheckoutFaq({data,faq,bn,look:skin}:{data:CheckoutGateways|null;faq:{q:string;a:string}[]|undefined;bn:boolean;look:NotesSkin}){
 if(!data||!faq?.length)return null;
 return <div className={styles.notes} data-skin={skin} data-testid="checkout-faq">
  <p className={styles.tip}><b>{bn?"সাধারণ প্রশ্ন":"Questions"}</b></p>
  {faq.map((x,i)=><details key={i}><summary>{x.q}</summary><p className={styles.tip} style={{whiteSpace:"pre-line"}}>{x.a}</p></details>)}
 </div>;
}
