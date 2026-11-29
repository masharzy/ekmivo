"use client";
import {useCallback,useEffect,useState} from "react";
import {parseCheckoutGateways,lineRows,sendInstruction,unavailableNote,type CheckoutGateways,type CheckoutGateway,type CheckoutLines} from "../lib/checkout-gateways";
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
