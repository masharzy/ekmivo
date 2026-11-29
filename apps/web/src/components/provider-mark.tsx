import type {SVGProps} from "react";

// Payment automation Phase 7b: every MFS wallet of the 0272 registry. The server only sends the
// other ten while BRIOFOLD_PAYMENT_GATEWAYS_ENABLED is on, so without it nothing new appears.
export type PayMethod="bkash"|"nagad"|"rocket"|"upay"|"tap"|"okwallet"|"cellfin"|"mcash"|"ipay"|"pathaopay"|"telecash"|"tallypay"|"dgepay";
export const payNames:Record<PayMethod,string>={bkash:"bKash",nagad:"Nagad",rocket:"Rocket",upay:"Upay",tap:"Tap",okwallet:"OK Wallet",
 cellfin:"CellFin",mcash:"mCash",ipay:"iPay",pathaopay:"Pathao Pay",telecash:"TeleCash",tallypay:"TallyPay",dgepay:"DGEPay"};
export const payNamesBn:Record<PayMethod,string>={bkash:"বিকাশ",nagad:"নগদ",rocket:"রকেট",upay:"উপায়",tap:"ট্যাপ",okwallet:"ওকে ওয়ালেট",
 cellfin:"সেলফিন",mcash:"এমক্যাশ",ipay:"আইপে",pathaopay:"পাঠাও পে",telecash:"টেলিক্যাশ",tallypay:"ট্যালিপে",dgepay:"ডিজিইপে"};
export const payMethods:PayMethod[]=["bkash","nagad","rocket","upay","tap","okwallet","cellfin","mcash","ipay","pathaopay","telecash","tallypay","dgepay"];
const logos=new Set<PayMethod>(["bkash","nagad","rocket","upay","tap","okwallet","cellfin","mcash","ipay","pathaopay","telecash"]);
/** Small square icon for a wallet, or null when there is no logo file yet (TallyPay, DGEPay). */
export function walletIcon(m:PayMethod):string|null{return m==="bkash"||m==="nagad"||m==="rocket"?`/payment-assets/${m}-icon.png`:logos.has(m)?`/payment-assets/${m}.png`:null}
/** Wallet logo file, or null. */
export function walletLogo(m:PayMethod):string|null{return logos.has(m)?`/payment-assets/${m}.png`:null}
export function isPayMethod(value:string):value is PayMethod{return payMethods.some(method=>method===value)}

/** Reusable merchant-provided provider logos, stored as local PNG assets. */
export function ProviderMark({method,bn=false,...props}:{method:PayMethod;bn?:boolean}&Omit<SVGProps<SVGSVGElement>,"children">){
 const src=walletLogo(method);
 return <svg viewBox="0 0 240 120" role="img" aria-label={bn?payNamesBn[method]:payNames[method]} {...props}>
   {src?<image href={src} x="0" y="0" width="240" height="120" preserveAspectRatio="xMidYMid meet"/>
    :<text x="120" y="72" textAnchor="middle" fontSize="40" fontWeight="700" fill="currentColor">{payNames[method]}</text>}
  </svg>;
}
