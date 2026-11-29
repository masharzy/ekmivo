// Phase 5b (flag BRIOFOLD_PAYMENT_GATEWAYS_ENABLED): gateway details for the public checkout page, from
// GET /api/checkout/{token}/gateways. Go answers 404 while the flag is off; the page then shows exactly
// what it showed before (parseCheckoutGateways returns null).
// Owner decision 2026-11-29: charge/discount are separate lines; the order is paid at its own amount.

export type CheckoutLines={amount_minor:number;charge_minor:number;discount_minor:number;payable_minor:number};
export type CheckoutGateway={account_id:string;method:string;type:string;display_name:string;verify_method:"sender"|"trx_id";
 has_qr:boolean;reason:string|null;pause_end:string|null;lines:CheckoutLines};
export type CheckoutAttempt=CheckoutLines&{account_id:string;method:string;type:string|null;verify_method:"sender"|"trx_id";
 window_end:string|null;pending_enabled:boolean;display_name:string|null;has_qr:boolean};
export type CheckoutBank={gateway_id:string;display_name:string;lines:CheckoutLines;
 bank:{bank_name:string;account_name:string;account_number:string;branch:string;routing_number:string;swift:string}};
// Phase 11a API gateways (bKash Tokenized Checkout): the customer pays on the provider's page.
export type CheckoutApi={gateway_id:string;provider:string;display_name:string;lines:CheckoutLines;
 // Phase 11f: Stripe/PayPal charge in USD at the shop's rate; Taka providers have BDT and the payable.
 currency:string;provider_amount:number};
// Phase 11e foreign-currency / crypto gateways paid by hand (the shop's own rate; receipt, the shop confirms).
export type CheckoutForeign={gateway_id:string;provider:string;display_name:string;has_qr:boolean;currency:string;decimals:number;
 foreign_minor:number;account:{account_id:string;network:string;note:string};lines:CheckoutLines};
export type CheckoutGateways={gateways:CheckoutGateway[];attempt:CheckoutAttempt|null;banks:CheckoutBank[];apis:CheckoutApi[];foreign:CheckoutForeign[]};

const int=(v:unknown)=>typeof v==="number"&&Number.isSafeInteger(v)&&v>=0;
function lines(v:unknown):CheckoutLines|null{
 const o=v as Record<string,unknown>|null;
 if(!o||!int(o.amount_minor)||!int(o.charge_minor)||!int(o.discount_minor)||!int(o.payable_minor))return null;
 const l={amount_minor:o.amount_minor as number,charge_minor:o.charge_minor as number,discount_minor:o.discount_minor as number,payable_minor:o.payable_minor as number};
 // Never show lines that do not add up; the page then falls back to the order amount.
 return l.amount_minor+l.charge_minor-l.discount_minor===l.payable_minor?l:null;
}
const method=(v:unknown)=>v==="trx_id"?"trx_id":"sender";
const text=(v:unknown)=>typeof v==="string"?v:null;

export function parseCheckoutGateways(json:unknown):CheckoutGateways|null{
 const o=json as Record<string,unknown>|null;
 if(!o||!Array.isArray(o.gateways))return null;
 const gateways:CheckoutGateway[]=[];
 for(const raw of o.gateways){
  const g=raw as Record<string,unknown>,l=lines(g?.lines);
  if(!l||typeof g.account_id!=="string"||typeof g.method!=="string")continue;
  gateways.push({account_id:g.account_id,method:g.method,type:text(g.type)||"personal",display_name:text(g.display_name)||"",
   verify_method:method(g.verify_method),has_qr:g.has_qr===true,reason:text(g.reason),pause_end:text(g.pause_end),lines:l});
 }
 let attempt:CheckoutAttempt|null=null;
 const a=o.attempt as Record<string,unknown>|null;
 const al=a?lines(a):null;
 if(a&&al&&typeof a.account_id==="string"&&typeof a.method==="string")attempt={...al,account_id:a.account_id,method:a.method,
  type:text(a.type),verify_method:method(a.verify_method),window_end:text(a.window_end),pending_enabled:a.pending_enabled!==false,
  display_name:text(a.display_name),has_qr:a.has_qr===true};
 // Phase 8a bank transfer gateways (receipt upload, the shop confirms).
 const banks:CheckoutBank[]=[];
 for(const raw of Array.isArray(o.banks)?o.banks:[]){
  const b=raw as Record<string,unknown>,l=lines(b?.lines),d=b?.bank as Record<string,unknown>|null;
  if(!l||typeof b.gateway_id!=="string"||!d||typeof d.account_number!=="string"||typeof d.account_name!=="string")continue;
  banks.push({gateway_id:b.gateway_id,display_name:text(b.display_name)||"",lines:l,bank:{bank_name:text(d.bank_name)||"",account_name:d.account_name,
   account_number:d.account_number,branch:text(d.branch)||"",routing_number:text(d.routing_number)||"",swift:text(d.swift)||""}});
 }
 const apis:CheckoutApi[]=[];
 for(const raw of Array.isArray(o.apis)?o.apis:[]){
  const x=raw as Record<string,unknown>,l=lines(x?.lines);
  if(!l||typeof x.gateway_id!=="string"||!["bkash_api","nagad_api","sslcommerz_api","paystation_api","stripe_api","paypal_api","cryptomus_api"].includes(x.provider as string))continue;
  const currency=typeof x.currency==="string"&&/^[A-Z]{3}$/.test(x.currency)?x.currency:"BDT";
  const amount=int(x.provider_amount)?x.provider_amount as number:l.payable_minor;
  if(currency!=="BDT"&&amount<1)continue;
  apis.push({gateway_id:x.gateway_id,provider:x.provider as string,display_name:text(x.display_name)||"",lines:l,currency,provider_amount:currency==="BDT"?l.payable_minor:amount});
 }
 const foreign:CheckoutForeign[]=[];
 for(const raw of Array.isArray(o.foreign)?o.foreign:[]){
  const x=raw as Record<string,unknown>,l=lines(x?.lines),acc=x?.account as Record<string,unknown>|null;
  if(!l||typeof x.gateway_id!=="string"||typeof x.provider!=="string"||typeof x.currency!=="string"||!/^[A-Z]{3}$/.test(x.currency)
   ||!int(x.foreign_minor)||(x.foreign_minor as number)<1||!int(x.decimals)||(x.decimals as number)>8||!acc||typeof acc.account_id!=="string")continue;
  foreign.push({gateway_id:x.gateway_id,provider:x.provider,display_name:text(x.display_name)||"",has_qr:x.has_qr===true,currency:x.currency,
   decimals:x.decimals as number,foreign_minor:x.foreign_minor as number,account:{account_id:acc.account_id,network:text(acc.network)||"",note:text(acc.note)||""},lines:l});
 }
 return {gateways,attempt,banks,apis,foreign};
}

const taka=(minor:number)=>new Intl.NumberFormat("en-BD",{minimumFractionDigits:0,maximumFractionDigits:2}).format(minor/100);

// The lines to print under the amount (empty when there is nothing besides the order amount).
export function lineRows(l:CheckoutLines,bn:boolean):{key:string;label:string;value:string}[]{
 if(!l.charge_minor&&!l.discount_minor)return [];
 const rows=[{key:"amount",label:bn?"অর্ডার":"Order",value:"৳"+taka(l.amount_minor)}];
 if(l.charge_minor)rows.push({key:"charge",label:bn?"গেটওয়ে চার্জ":"Gateway charge",value:"+ ৳"+taka(l.charge_minor)});
 if(l.discount_minor)rows.push({key:"discount",label:bn?"গেটওয়ে ছাড়":"Gateway discount",value:"− ৳"+taka(l.discount_minor)});
 rows.push({key:"payable",label:bn?"পাঠাবেন":"You send",value:"৳"+taka(l.payable_minor)});
 return rows;
}

// Which option to use in the wallet app for this kind of number.
export function sendInstruction(type:string|null,bn:boolean):string|null{
 if(type==="agent")return bn?"অ্যাপে \"ক্যাশ আউট\" বেছে নিন। এটা এজেন্ট নম্বর।":"Use \"Cash Out\" in your app. This is an agent number.";
 if(type==="merchant")return bn?"অ্যাপে \"পেমেন্ট\" বেছে নিন। এটা মার্চেন্ট নম্বর।":"Use \"Payment\" in your app. This is a merchant number.";
 if(type==="personal")return bn?"অ্যাপে \"সেন্ড মানি\" বেছে নিন।":"Use \"Send Money\" in your app.";
 return null;
}

// Why a number cannot be used right now (null when it can).
export function unavailableNote(g:CheckoutGateway,bn:boolean):string|null{
 switch(g.reason){
  case null:return null;
  case "PAUSED":return g.pause_end?(bn?`এখন বন্ধ। ${g.pause_end} থেকে আবার চালু।`:`Closed now. Open again from ${g.pause_end}.`):(bn?"এখন বন্ধ।":"Closed now.");
  case "BELOW_MINIMUM":return bn?"এই অঙ্কের জন্য এই মাধ্যম নয়।":"Not available for this amount.";
  case "ABOVE_MAXIMUM":return bn?"এই অঙ্কের জন্য এই মাধ্যম নয়।":"Not available for this amount.";
  case "LIMIT_REACHED":return bn?"এই নম্বর আজ আর টাকা নিতে পারবে না।":"This number cannot take more today.";
  default:return bn?"এখন পাওয়া যাচ্ছে না।":"Not available now.";
 }
}

// Seconds left: the shorter of the checkout expiry and the picked number's payment window.
export function secondsLeft(expiresAt:string,windowEnd:string|null|undefined,now:number):number{
 const ends=[Date.parse(expiresAt),windowEnd?Date.parse(windowEnd):NaN].filter(Number.isFinite);
 if(!ends.length)return 0;
 return Math.max(0,Math.ceil((Math.min(...ends)-now)/1000));
}

// The TrxID message after the customer gave one (0277/0278 result).
export function trxResultNote(result:string|undefined,bn:boolean):{tone:"ok"|"wait"|"warn";text:string}|null{
 if(result==="matched")return {tone:"ok",text:bn?"TrxID মিলেছে। পেমেন্ট নিশ্চিত হচ্ছে।":"TrxID found. Your payment is being confirmed."};
 if(result==="pending_review"||result==="ambiguous")return {tone:"wait",text:bn?"পেমেন্ট Pending: দোকান যাচাই করে নিশ্চিত করবে। আবার টাকা পাঠাবেন না।":"Payment pending: the shop will check and confirm it. Do not pay again."};
 if(result==="mismatch")return {tone:"warn",text:bn?"এই TrxID-এর টাকা অর্ডারের সাথে মেলেনি। দোকান আপনার রসিদ দেখে সিদ্ধান্ত নেবে। আবার টাকা পাঠাবেন না।":"The amount for this TrxID does not match the order. The shop will review your receipt. Do not pay again."};
 if(result==="waiting")return {tone:"wait",text:bn?"এই TrxID-এর SMS এখনো আসেনি। এলে নিজে থেকেই মিলিয়ে নেওয়া হবে।":"The SMS for this TrxID has not arrived yet. It will be matched automatically when it does."};
 return null;
}

// Foreign amount as text, exact (integer arithmetic, no floating point): 817 with 2 decimals -> "8.17".
export function foreignText(minor:number,decimals:number):string{
 const s=String(minor).padStart(decimals+1,"0");
 if(!decimals)return s;
 return s.slice(0,-decimals)+"."+s.slice(-decimals);
}
