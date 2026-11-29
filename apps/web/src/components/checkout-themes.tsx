"use client";
import {useCallback,useEffect,useRef,useState,type CSSProperties} from "react";
import {defaultCheckoutTheme,validCheckoutTheme,FAQ_MAX,FAQ_Q_MAX,FAQ_A_MAX,type CheckoutTheme,type CheckoutThemeConfig} from "../lib/checkout-theme";
import {checkoutPreviewHTML} from "../lib/checkout-preview";
import type {StoreProfile} from "../lib/store-profile";
import {registerDraft} from "../lib/client/draft-navigation";
import {RefIcon} from "./reference-ui";
import "./checkout-editor-reference.css";
const themes:[CheckoutTheme,string,string,CSSProperties,CSSProperties][]=[['gateway','Official','A cleaner, flatter take — each wallet in its own colour',{background:'#EEF0F3'},{width:'64%',height:'44%',borderRadius:5,border:0,background:'linear-gradient(90deg,#E2136E 0 30%,transparent 30% 35%,#CE1319 35% 65%,transparent 65% 70%,#8C3494 70%)'}],['official','Classic','bKash, Nagad, Rocket each get their own look',{background:'linear-gradient(135deg,#E2136E 34%,#F37021 34% 67%,#8C3494 67%)'},{borderRadius:6}],['receipt','Receipt','Paper slip with a stamp',{}, {width:'32%',borderRadius:0,borderStyle:'dashed'}],['studio','Studio','Bold amount beside the form',{}, {width:'74%',borderRadius:8,background:'linear-gradient(90deg,#14403A 42%,#fff 42%)'}],['sheet','Tiles','Big tiles, built for phones',{}, {width:'40%',borderRadius:12}],['hero','Hero','Colour band with the amount',{}, {width:'44%',borderRadius:8,borderTop:'14px solid #1E2A78'}],['rail','Rail','Progress rail beside the form',{}, {width:'74%',borderRadius:8,background:'linear-gradient(90deg,#F1F4F6 34%,#fff 34%)'}],['journal','Journal','Serif type, no boxes',{background:'#fff'}, {background:'transparent',borderColor:'#17181C',borderWidth:'0 0 2px 0',borderRadius:0,width:'46%'}],['dial','Dial','Dark panel, clock while waiting',{}, {width:'46%',borderRadius:8,background:'linear-gradient(#1F2328 46%,#fff 46%)'}],['night','Night','Dark, flat, one calm column',{background:'#0E1523'}, {background:'transparent',borderColor:'#26324A',borderWidth:'0 0 1px 0',borderRadius:0,width:'40%'}]];
const DESKTOP_W=1280,DESKTOP_H=820;
const fields=[['name','Full name'],['email','Email'],['addr','Address'],['note','Order note']] as const;
const steps=[['pay','Choose method'],['payer','Your number'],['waiting','Send money'],['success','Paid'],['cancelled','Cancelled']] as const;
const checkoutLabels:Record<string,string>={
 "bKash, Nagad, Rocket each get their own look":"বিকাশ, নগদ ও রকেটের আলাদা চেহারা","Paper slip with a stamp":"স্ট্যাম্পসহ কাগজের রসিদ","Bold amount beside the form":"ফর্মের পাশে বড় পরিমাণ","Big tiles, built for phones":"ফোনের জন্য বড় টাইল","Colour band with the amount":"পরিমাণসহ রঙিন ব্যান্ড","Progress rail beside the form":"ফর্মের পাশে অগ্রগতি নির্দেশক","Serif type, no boxes":"সেরিফ ফন্ট, বক্স ছাড়া","Dark panel, clock while waiting":"অপেক্ষার সময় ঘড়িসহ ডার্ক প্যানেল","Dark, flat, one calm column":"সাদামাটা এক কলামের ডার্ক থিম","Checkout settings could not be loaded. Reload before saving.":"চেকআউট সেটিংস লোড হয়নি। সংরক্ষণের আগে রিলোড করুন।","Another admin changed this theme. Reload and review those changes before saving.":"অন্য অ্যাডমিন থিম বদলেছেন। সংরক্ষণের আগে রিলোড করে যাচাই করুন।","Changes could not be saved. Please retry.":"পরিবর্তন সংরক্ষণ হয়নি। আবার চেষ্টা করুন।","Changes could not be saved.":"পরিবর্তন সংরক্ষণ হয়নি।","Invalid settings response.":"সার্ভার ভুল সেটিংস ফিরিয়েছে।","Saved":"সংরক্ষিত","logo placeholder":"লোগোর জায়গায় অস্থায়ী চিহ্ন","Checkout themes":"চেকআউট থিম","Save changes":"পরিবর্তন সংরক্ষণ","Store":"ব্যবসা","Store name":"ব্যবসার নাম","Logo":"লোগো","Upload":"আপলোড","Remove":"সরান","Logo size":"লোগোর আকার","Logo radius":"লোগোর কোণ","Logo position":"লোগোর অবস্থান","Top left":"উপরে বাঁয়ে","Top center":"উপরে মাঝখানে","Top right":"উপরে ডানে","Beside name · left":"নামের বাঁয়ে","Beside name · right":"নামের ডানে","Invert logo":"লোগো ইনভার্ট","Logo uploaded in Store":"ব্যবসা থেকে আপলোড করা লোগো","Retry":"আবার চেষ্টা করুন","Store logo":"ব্যবসার লোগো","Theme":"থিম","Customer details":"গ্রাহকের তথ্য","Ask for details before payment":"পেমেন্টের আগে তথ্য নিন","Full name":"পূর্ণ নাম","Email":"ইমেইল","Address":"ঠিকানা","Order note":"অর্ডার নোট","Desktop":"ডেস্কটপ","Mobile":"মোবাইল","Step":"ধাপ","Choose method":"পদ্ধতি বাছুন","Your number":"আপনার নম্বর","Send money":"টাকা পাঠান","Paid":"পরিশোধিত","Cancelled":"বাতিল","Not chosen":"নির্বাচন হয়নি","Checkout preview":"চেকআউট প্রিভিউ","Preview controls (not saved)":"প্রিভিউ কন্ট্রোল (সংরক্ষিত নয়)","Loading checkout settings…":"চেকআউট সেটিংস লোড হচ্ছে…","Logo must be under 1 MB":"লোগো ১ MB-এর কম হতে হবে","That image could not be read":"ছবিটি পড়া যাচ্ছে না",
 "Pick how your payment page looks. Each theme designs every step, from checkout to success.":"পেমেন্ট পেজের চেহারা বেছে নিন। প্রতিটি থিম চেকআউট থেকে সফল পেমেন্ট পর্যন্ত কাজ করে।",
 "Shown on every checkout page. PNG, JPG, SVG or WebP, up to 1 MB.":"প্রতিটি চেকআউট পেজে দেখা যাবে। PNG, JPG, SVG বা WebP, সর্বোচ্চ ১ MB।",
 "The sender’s phone number is collected on the send-money step, so it isn’t listed here.":"টাকা পাঠানোর ধাপে প্রেরকের ফোন নম্বর নেওয়া হয়, তাই এখানে নেই।",
 "A cleaner, flatter take — each wallet in its own colour":"প্রতিটি ওয়ালেট নিজের রঙে — পরিষ্কার, ফ্ল্যাট রূপ",
 "With the Classic and Official themes, bKash, Nagad and Rocket each get their own look. Other themes look the same for all three. Your business name and logo appear on all of them.":"Classic ও Official থিমে বিকাশ, নগদ ও রকেটের আলাদা রূপ আছে। অন্য থিমগুলো তিন পদ্ধতিতেই একই। সব থিমে ব্যবসার নাম ও লোগো দেখা যায়।"
};
export function CheckoutThemes({workspaceId,storeName,canManage,initialTheme,locale="en",faqEnabled=false}:{workspaceId:string;storeName:string;canManage:boolean;initialTheme?:{body:CheckoutThemeConfig;version:number}|null;locale?:"en"|"bn";faqEnabled?:boolean}){
 const t=(label:string)=>locale==="bn"?(checkoutLabels[label]??label):label;
 const [config,setConfig]=useState(()=>initialTheme?.body??defaultCheckoutTheme(storeName)),[saved,setSaved]=useState(()=>initialTheme?.body??defaultCheckoutTheme(storeName)),[version,setVersion]=useState(initialTheme?.version??0),[loading,setLoading]=useState(!initialTheme),[loaded,setLoaded]=useState(!!initialTheme),[busy,setBusy]=useState(false),[error,setError]=useState(''),[message,setMessage]=useState('');
 const [step,setStep]=useState('pay'),[method,setMethod]=useState(''),[device,setDevice]=useState('d'),[ready,setReady]=useState(false);
 const [merchantContact,setMerchantContact]=useState<Partial<StoreProfile>|null>(null);
 const frame=useRef<HTMLIFrameElement>(null),base=`/api/workspaces/${workspaceId}/checkout-theme`;
 const pvw=useRef<HTMLDivElement>(null);
 const [desktopScale,setDesktopScale]=useState(.6);
 useEffect(()=>{const el=pvw.current;if(!el||typeof ResizeObserver==='undefined')return;const fit=()=>setDesktopScale(Math.min(1,Math.max(.3,el.clientWidth/DESKTOP_W)));fit();const ro=new ResizeObserver(fit);ro.observe(el);return()=>ro.disconnect()},[device]);
 const load=useCallback(async(signal?:AbortSignal)=>{
  setLoading(true);setError('');
  try{
   const r=await fetch(base,{cache:'no-store',credentials:'same-origin',signal});
   if(!r.ok)throw Error('THEME_READ_'+r.status);
   const data=await r.json() as {body:unknown;version:unknown};
   if(!validCheckoutTheme(data.body)||typeof data.version!=='number'||!Number.isSafeInteger(data.version))throw Error('INVALID_THEME_RESPONSE');
   if(signal?.aborted)return;
   setConfig(data.body);setSaved(data.body);setVersion(data.version);setLoaded(true);
  }catch(cause){
   if(!signal?.aborted){console.error('CHECKOUT_THEME_LOAD_FAILED',cause instanceof Error?cause.message:'UNKNOWN');setError(locale==='bn'?checkoutLabels['Checkout settings could not be loaded. Reload before saving.']:'Checkout settings could not be loaded. Reload before saving.')}
  }finally{if(!signal?.aborted)setLoading(false)}
 },[base,locale]);
 useEffect(()=>{if(initialTheme)return;const controller=new AbortController();void Promise.resolve().then(()=>{if(!controller.signal.aborted)return load(controller.signal)});return()=>controller.abort()},[initialTheme,load]);
 useEffect(()=>{const ctrl=new AbortController();void fetch(`/api/workspaces/${workspaceId}/store`,{cache:'no-store',signal:ctrl.signal,credentials:'same-origin'}).then(async r=>r.ok?r.json():null).then(data=>{if(!ctrl.signal.aborted&&data?.body&&typeof data.body==='object')setMerchantContact(data.body as StoreProfile)}).catch(()=>{});return()=>ctrl.abort()},[workspaceId]);
 // Post on every change, not only after onLoad: a server-rendered iframe can finish loading before React hydrates,
 // so its load event is missed and the preview would stay on the first theme. A post before load is simply ignored.
 useEffect(()=>{const body={...config,f:Object.fromEntries(Object.entries(config.f).map(([k,v])=>[k,v?1:0])),store:{...config.store,logo:config.store.logo.startsWith('/')?location.origin+config.store.logo:config.store.logo}};frame.current?.contentWindow?.postMessage({ek:1,cfg:body,merchant:merchantContact,screen:step,method},'*')},[config,ready,step,method,merchantContact]);
 const save=useCallback(async()=>{if(!canManage||loading||busy||!loaded)return false;setBusy(true);setError('');try{const r=await fetch(base,{method:'PUT',headers:{'Content-Type':'application/json'},body:JSON.stringify({body:withoutEmptyFaq(config),version})});const d=await r.json();if(!r.ok)throw Error(d.code==='VERSION_CONFLICT'?t('Another admin changed this theme. Reload and review those changes before saving.'):t('Changes could not be saved. Please retry.'));if(!validCheckoutTheme(d.body))throw Error(t('Invalid settings response.'));setConfig(d.body);setSaved(d.body);setVersion(d.version);setMessage(t('Saved'));return true}catch(e){setError(e instanceof Error?e.message:t('Changes could not be saved.'));return false}finally{setBusy(false)}},[base,config,version,loading,busy,canManage,locale,loaded]);
 const latest=useRef({config,saved,save});useEffect(()=>{latest.current={config,saved,save}},[config,saved,save]);
 useEffect(()=>registerDraft({id:'checkout-theme:'+workspaceId,isDirty:()=>JSON.stringify(latest.current.config)!==JSON.stringify(latest.current.saved),save:()=>latest.current.save(),discard:()=>setConfig(latest.current.saved)}),[workspaceId]);
 useEffect(()=>{if(!message)return;const timer=setTimeout(()=>setMessage(''),1800);return()=>clearTimeout(timer)},[message]);
 const store=(patch:Partial<CheckoutThemeConfig['store']>)=>setConfig(c=>({...c,store:{...c.store,...patch}}));

 return <div className="ref-checkout-editor"><div className="ref-theme-page"><div className="top"><h1>{t("Checkout themes")}</h1><div className="acts"><button className="ib pri" disabled={busy||loading||!loaded||!canManage} onClick={()=>void save()}>{t("Save changes")}</button></div><p>{t("Pick how your payment page looks. Each theme designs every step, from checkout to success.")}</p></div>{error&&<div role="alert" className="logo-load-error"><span>{error}</span><button type="button" className="ib" disabled={loading} onClick={()=>void load()}>{t("Retry")}</button></div>}{loading&&<p role="status" className="hint">{t("Loading checkout settings…")}</p>}
 {loaded&&<div className="cols"><div><div className="card logo-editor">
  <div className="logo-editor-header"><h3>{t("Business logo")}</h3></div>
  <div className="logo-brand">
   <div className="logo-brand-preview">{config.store.logo?<img src={config.store.logo} alt="" style={{borderRadius:config.store.radius,filter:config.store.invert?'invert(1)':undefined}}/>:<span>{config.store.name.trim().charAt(0).toUpperCase()||'S'}</span>}</div>
   <div className="logo-brand-copy"><strong>{config.store.name}</strong><span>{t("Logo uploaded in Business")}</span></div>
  </div>
  <div className="logo-control">
   <label className="logo-slider"><span className="logo-control-title"><strong>{t("Logo size")}</strong><output>{config.store.size}px</output></span><input type="range" min={24} max={96} step={2} value={config.store.size} aria-label={t("Logo size")} style={{"--fill":`${Math.round((config.store.size-24)/72*100)}%`} as CSSProperties} disabled={!canManage||loading} onChange={e=>store({size:Number(e.target.value)})}/></label>
   <label className="logo-slider"><span className="logo-control-title"><strong>{t("Logo radius")}</strong><output>{config.store.radius}px</output></span><input type="range" min={0} max={48} step={2} value={config.store.radius} aria-label={t("Logo radius")} style={{"--fill":`${Math.round(config.store.radius/48*100)}%`} as CSSProperties} disabled={!canManage||loading} onChange={e=>store({radius:Number(e.target.value)})}/></label>
  </div>
  <div className="logo-placement">
   <span className="logo-control-title"><strong>{t("Logo position")}</strong></span>
   <div className="logo-placement-options" role="group" aria-label={t("Logo position")}>
    {([["top-left","Top left"],["top-center","Top center"],["top-right","Top right"],["beside-left","Beside name · left"],["beside-right","Beside name · right"]] as const).map(([id,label])=><button type="button" key={id} className="logo-placement-button" aria-pressed={config.store.position===id} disabled={!canManage||loading} onClick={()=>store({position:id})}>{t(label)}</button>)}
   </div>
  </div>
  {<div className="logo-invert-control"><div><strong>{t("Invert logo")}</strong></div><button type="button" className="tg" role="switch" aria-checked={config.store.invert} aria-label={t("Invert logo")} disabled={!canManage||loading} onClick={()=>store({invert:!config.store.invert})}/></div>}
 </div>
 <div className="card"><h3>{t("Theme")}</h3><div className="themes">{themes.map(([id,name,description,mini,icon])=><button className="th" key={id} title={t(description)} aria-pressed={config.theme===id} disabled={!canManage} onClick={()=>setConfig(c=>({...c,theme:id}))}><div className="mini" style={mini}><i style={icon}/></div><b>{name}</b><small>{t(description)}</small></button>)}</div><p className="hint" style={{marginTop:10}}>{t(themes.find(item=>item[0]===config.theme)?.[2]??"")}</p></div>
 {faqEnabled&&<CheckoutFaqEditor faq={config.faq??[]} bn={locale==="bn"} disabled={!canManage||loading} onChange={faq=>setConfig(c=>withFaq(c,faq))}/>}
 <div className="card"><h3>{t("Customer details")}</h3><div className="row"><span>{t("Ask for details before payment")}</span><button className="tg" role="switch" aria-checked={config.info} aria-label={t("Ask for details before payment")} disabled={!canManage} onClick={()=>{setConfig(c=>({...c,info:!c.info}));setStep('pay')}}/></div>{fields.map(([key,label])=><div className="row" key={key}><span style={{color:config.info?'inherit':'var(--mut)'}}>{t(label)}</span><button className="tg" role="switch" aria-label={t(label)} aria-checked={config.f[key]} disabled={!canManage||!config.info} onClick={()=>{setConfig(c=>({...c,f:{...c.f,[key]:!c.f[key]}}));setStep('pay')}}/></div>)}<p className="hint">{t("The sender’s phone number is collected on the send-money step, so it isn’t listed here.")}</p></div></div>
 <div className="stage"><div className="pvdock"><div className={`vp ${device==='m'?'m':''}`}><div className="pvw" ref={pvw} style={device==='d'?{display:'block',height:DESKTOP_H*desktopScale,overflow:'hidden'}:undefined}><iframe id="fr" ref={frame} title={t("Checkout preview")} srcDoc={checkoutPreviewHTML} sandbox="allow-scripts" style={device==='d'
   // Owner 2026-11-23: Desktop shows a real 1280 px page scaled to fit, not a tablet-width page.
   ?{width:DESKTOP_W,height:DESKTOP_H,maxWidth:'none',maxHeight:'none',border:'1px solid var(--line)',borderRadius:12,background:'#fff',transform:`scale(${desktopScale})`,transformOrigin:'top left'}
   :{width:'100%',border:'1px solid var(--line)',borderRadius:12,background:'#fff'}} onLoad={()=>setReady(true)}/></div></div><div className="dock" role="toolbar" aria-label={t("Preview controls (not saved)")}><div className="dg">{steps.map(([value,label],i)=><button key={value} aria-pressed={step===value} title={`${t("Step")} ${i+1}: ${t(label)}`} aria-label={`${t("Step")} ${i+1}: ${t(label)}`} onClick={()=>{setStep(value);if(value!=='pay'&&!method)setMethod('bkash')}}>{i+1}</button>)}</div><span className="stl">{t("Step")} {steps.findIndex(s=>s[0]===step)+1} · {t(steps.find(s=>s[0]===step)?.[1]??"")}</span>{(config.theme==='official'||config.theme==='gateway')&&<><i className="dv"/><div className="dg"><button className="wl no" style={{'--c':'#9a9ca6'} as CSSProperties} aria-label={t("Not chosen")} title={t("Not chosen")} aria-pressed={method===''} onClick={()=>setMethod('')}><b/></button><button className="wl" style={{'--c':'#E2136E'} as CSSProperties} aria-label="bKash" title="bKash" aria-pressed={method==='bkash'} onClick={()=>setMethod('bkash')}><img src="/payment-assets/bkash-icon.png" alt=""/></button>{[['nagad','#F37021'],['rocket','#8C3494']].map(([value,color])=><button className="wl" key={value} style={{'--c':color} as CSSProperties} aria-label={value} title={value} aria-pressed={method===value} onClick={()=>setMethod(value)}>{/* eslint-disable-next-line @next/next/no-img-element */}<img src={`/payment-assets/${value}-icon.png`} alt=""/></button>)}</div></>}<i className="dv"/><div className="dg"><button aria-label={t("Desktop")} title={t("Desktop")} aria-pressed={device==='d'} onClick={()=>setDevice('d')}><RefIcon name="monitor"/></button><button aria-label={t("Mobile")} title={t("Mobile")} aria-pressed={device==='m'} onClick={()=>setDevice('m')}><RefIcon name="phone"/></button></div></div></div><p className="hint">{t("With the Classic and Official themes, bKash, Nagad and Rocket each get their own look. Other themes look the same for all three. Your business name and logo appear on all of them.")}</p></div></div>}</div><div id="toast" className={message?'on':''} role="status">{message}</div></div>;
}

// Phase 12d (flag BRIOFOLD_PAYMENT_GATEWAYS_ENABLED): the shop's own questions and answers, shown on the checkout.
function CheckoutFaqEditor({faq,bn,disabled,onChange}:{faq:{q:string;a:string}[];bn:boolean;disabled:boolean;onChange:(faq:{q:string;a:string}[])=>void}){
 const t=(en:string,b:string)=>bn?b:en;
 const set=(i:number,patch:Partial<{q:string;a:string}>)=>onChange(faq.map((x,j)=>j===i?{...x,...patch}:x));
 return <div className="card" data-testid="checkout-faq-editor"><h3>{t("Questions customers ask","কাস্টমারের প্রশ্ন")}</h3>
  <p className="hint">{t("Shown under the payment form, for example how long verification takes or what to do if money was sent twice. Up to "+FAQ_MAX+".","পেমেন্ট ফর্মের নিচে দেখাবে, যেমন যাচাইয়ে কত সময় লাগে বা দুবার টাকা গেলে কী করবেন। সর্বোচ্চ "+FAQ_MAX+"টা।")}</p>
  {faq.map((x,i)=><div key={i} className="row" style={{display:"grid",gap:6}}>
   <input aria-label={t("Question","প্রশ্ন")} maxLength={FAQ_Q_MAX} value={x.q} disabled={disabled} placeholder={t("Question","প্রশ্ন")} onChange={e=>set(i,{q:e.target.value.replace(/[\r\n]/g," ")})}/>
   <textarea aria-label={t("Answer","উত্তর")} maxLength={FAQ_A_MAX} rows={3} value={x.a} disabled={disabled} placeholder={t("Answer","উত্তর")} onChange={e=>set(i,{a:e.target.value})}/>
   <button type="button" className="ib" disabled={disabled} onClick={()=>onChange(faq.filter((_,j)=>j!==i))}>{t("Remove","মুছুন")}</button></div>)}
  {faq.length<FAQ_MAX&&<button type="button" className="ib" disabled={disabled||faq.some(x=>!x.q.trim()||!x.a.trim())} onClick={()=>onChange([...faq,{q:"",a:""}])}>{t("Add a question","প্রশ্ন যোগ করুন")}</button>}
 </div>;
}

// Rows left empty in the editor are not saved (the server accepts only complete questions).
function withoutEmptyFaq(c:CheckoutThemeConfig):CheckoutThemeConfig{
 if(!c.faq)return c;
 return withFaq(c,c.faq.map(x=>({q:x.q.trim(),a:x.a.trim()})).filter(x=>x.q&&x.a));
}
// Sets the FAQ; an empty list removes the key, so settings without questions look as before.
function withFaq(c:CheckoutThemeConfig,faq:{q:string;a:string}[]):CheckoutThemeConfig{
 const {faq:_old,...rest}=c;void _old;
 return faq.length?{...rest,faq}:rest;
}
