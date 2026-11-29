import {goOrigin} from "../../../../../../lib/server/go-origin";
export const dynamic="force-dynamic";
// Start an API gateway payment (Phase 11a, bKash Tokenized Checkout). Go creates the payment and
// answers where to send the customer; only a bKash, Nagad, SSLCommerz, PayStation, PayPal, Cryptomus or Stripe page is passed on.
export async function POST(_request:Request,{params}:{params:Promise<{token:string;gateway:string}>}){
 const {token,gateway}=await params;
 if(!/^[A-Za-z0-9_-]{43}$/.test(token)||!/^[0-9a-f-]{36}$/.test(gateway))return Response.json({error:"NOT_FOUND"},{status:404});
 const go=goOrigin();
 if(!go)return Response.json({error:"UNAVAILABLE"},{status:503});
 try{
  const up=await fetch(new URL("/v1/public/checkout/"+token+"/api/"+gateway,go),{method:"POST",headers:{Origin:process.env.GO_WEB_ORIGIN||"https://briofold.tech"},cache:"no-store",redirect:"error",signal:AbortSignal.timeout(35000)});
  const body=await up.json().catch(()=>null) as {redirect_url?:unknown;error?:unknown}|null;
  if(!up.ok)return Response.json({error:typeof body?.error==="string"?body.error:"UNAVAILABLE"},{status:up.status});
  const url=typeof body?.redirect_url==="string"?body.redirect_url:"";
  // bKash (*.bka.sh), SSLCommerz (*.sslcommerz.com), PayStation (*.paystation.com.bd), PayPal (*.paypal.com), Cryptomus (*.cryptomus.com), Stripe (checkout.stripe.com) and Nagad (*.mynagad.com; its sandbox page is plain http).
  let ok=false;try{const u=new URL(url);ok=u.protocol==="https:"&&/(^|\.)(bka\.sh|mynagad\.com|sslcommerz\.com|paystation\.com\.bd|paypal\.com|cryptomus\.com)$/.test(u.hostname)||u.protocol==="https:"&&u.hostname==="checkout.stripe.com"||u.protocol==="http:"&&u.hostname==="sandbox.mynagad.com"}catch{}
  if(!ok)return Response.json({error:"UNAVAILABLE"},{status:502});
  return Response.json({redirect_url:url},{headers:{"Cache-Control":"no-store"}});
 }catch{return Response.json({error:"UNAVAILABLE"},{status:503})}
}
