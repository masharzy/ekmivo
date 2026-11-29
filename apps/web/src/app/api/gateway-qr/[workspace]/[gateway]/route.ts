import {cookies} from "next/headers";
import {goOrigin} from "../../../../../lib/server/go-origin";

// Gateway QR code for the dashboard (payment automation Phase 6c). Binary, so it
// cannot go through the JSON proxy. Go checks the session, payments:read for GET
// and payments:manage for changes, and re-encodes the picture as PNG.
export const dynamic="force-dynamic";
const id=/^[0-9a-f-]{36}$/i;
async function forward(request:Request,context:{params:Promise<{workspace:string;gateway:string}>},method:"GET"|"POST"){
 const {workspace,gateway}=await context.params;
 const url=new URL(request.url),env=url.searchParams.get("environment"),clear=url.searchParams.get("clear")==="1";
 if(!id.test(workspace)||!id.test(gateway)||(env!=="live"&&env!=="sandbox"))return Response.json({code:"NOT_FOUND"},{status:404});
 if(method==="POST"){
  const origin=new URL(request.url);origin.host=request.headers.get("host")||origin.host;
  if(request.headers.get("origin")!==origin.origin)return Response.json({code:"ORIGIN_DENIED"},{status:403});
 }
 const token=(await cookies()).get("briofold-session")?.value;
 if(!token)return Response.json({code:"UNAUTHENTICATED"},{status:401});
 const base=goOrigin(false);
 if(!base)return Response.json({code:"PROXY_CONFIG_INVALID"},{status:503});
 const target=new URL(`/v1/workspaces/${workspace}/gateway-qr/${gateway}${clear?"/clear":""}`,base);
 target.searchParams.set("environment",env);
 let body:ArrayBuffer|undefined;
 if(method==="POST"&&!clear){
  const length=Number(request.headers.get("content-length")||"0");
  if(length>2*1024*1024)return Response.json({code:"QR_TOO_LARGE"},{status:413});
  body=await request.arrayBuffer();
  if(body.byteLength===0||body.byteLength>2*1024*1024)return Response.json({code:"QR_TOO_LARGE"},{status:413});
 }
 try{
  const up=await fetch(target,{method,body,cache:"no-store",redirect:"error",signal:AbortSignal.timeout(20000),
   headers:{Cookie:"briofold-session="+token,Origin:process.env.GO_WEB_ORIGIN||"https://briofold.tech",...(body?{"Content-Type":"application/octet-stream"}:{})}});
  if(method==="GET"){
   if(!up.ok||up.headers.get("Content-Type")!=="image/png")return new Response(await up.text(),{status:up.ok?502:up.status,headers:{"Content-Type":"application/json","Cache-Control":"private, no-store"}});
   return new Response(await up.arrayBuffer(),{status:200,headers:{"Content-Type":"image/png","Cache-Control":"private, no-store","X-Content-Type-Options":"nosniff"}});
  }
  return new Response(await up.text(),{status:up.status,headers:{"Content-Type":"application/json","Cache-Control":"private, no-store"}});
 }catch{return Response.json({code:"SOURCE_UNAVAILABLE"},{status:503})}
}
export async function GET(request:Request,context:{params:Promise<{workspace:string;gateway:string}>}){return forward(request,context,"GET")}
export async function POST(request:Request,context:{params:Promise<{workspace:string;gateway:string}>}){return forward(request,context,"POST")}
