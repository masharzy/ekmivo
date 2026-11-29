import {goOrigin} from "../../../../../lib/server/go-origin";
export const dynamic="force-dynamic";
// QR of the gateway the customer is paying (Phase 6c). Go answers 404 while
// BRIOFOLD_PAYMENT_GATEWAYS_ENABLED is off or there is no QR; the page then shows none.
export async function GET(_request:Request,{params}:{params:Promise<{token:string}>}){
 const token=(await params).token;
 if(!/^[A-Za-z0-9_-]{43}$/.test(token))return new Response(null,{status:404});
 const go=goOrigin();
 if(!go)return new Response(null,{status:503});
 try{
  const up=await fetch(new URL("/v1/public/checkout/"+token+"/qr",go),{headers:{Origin:process.env.GO_WEB_ORIGIN||"https://briofold.tech"},cache:"no-store",redirect:"error",signal:AbortSignal.timeout(12000)});
  if(!up.ok||up.headers.get("Content-Type")!=="image/png")return new Response(null,{status:up.ok?502:up.status});
  return new Response(await up.arrayBuffer(),{status:200,headers:{"Content-Type":"image/png","Cache-Control":"private, no-store","X-Content-Type-Options":"nosniff"}});
 }catch{return new Response(null,{status:503})}
}
