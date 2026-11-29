import {NextRequest} from "next/server";
import {goOrigin} from "../../../../../lib/server/go-origin";
export const dynamic="force-dynamic";
// Gateway details for one checkout (Phase 5b). Go answers 404 while
// BRIOFOLD_PAYMENT_GATEWAYS_ENABLED is off, and the page then shows nothing new.
export async function GET(_request:NextRequest,{params}:{params:Promise<{token:string}>}){
 const token=(await params).token;
 if(!/^[A-Za-z0-9_-]{43}$/.test(token))return Response.json({error:{code:"NOT_FOUND"}},{status:404});
 const go=goOrigin();
 if(!go)return Response.json({error:{code:"CHECKOUT_SERVICE_UNAVAILABLE"}},{status:503});
 try{
  const upstream=await fetch(new URL("/v1/public/checkout/"+token+"/gateways",go),{
   headers:{Origin:process.env.GO_WEB_ORIGIN||"https://briofold.tech"},cache:"no-store",redirect:"error",signal:AbortSignal.timeout(12000)
  });
  return new Response(await upstream.text(),{status:upstream.status,headers:{"Content-Type":"application/json; charset=utf-8","Cache-Control":"no-store"}});
 }catch{return Response.json({error:{code:"CHECKOUT_SERVICE_UNAVAILABLE"}},{status:503});}
}
