import test from "node:test";
import assert from "node:assert/strict";
import {readFileSync} from "node:fs";
import {parseCheckoutGateways,lineRows,sendInstruction,unavailableNote,secondsLeft,trxResultNote} from "../src/lib/checkout-gateways.ts";

const web=(path)=>readFileSync(new URL(`../src/${path}`,import.meta.url),"utf8");
const lines=(a,c,d,p)=>({amount_minor:a,charge_minor:c,discount_minor:d,payable_minor:p});

test("gateway data is parsed strictly and lines must add up",()=>{
 assert.equal(parseCheckoutGateways(null),null);
 assert.equal(parseCheckoutGateways({error:{code:"NOT_FOUND"}}),null);
 const d=parseCheckoutGateways({gateways:[
  {account_id:"a",method:"bkash",type:"agent",display_name:"bKash",verify_method:"trx_id",has_qr:true,reason:null,lines:lines(100000,2000,0,102000)},
  {account_id:"b",method:"nagad",lines:lines(100000,2000,0,999)},
  {method:"rocket",lines:lines(1,0,0,1)}],
  attempt:{...lines(100000,0,5000,95000),account_id:"a",method:"bkash",type:"agent",verify_method:"sender",window_end:"2026-11-29T10:00:00Z",pending_enabled:false}});
 assert.equal(d.gateways.length,1,"lines that do not add up and items without an account are dropped");
 assert.equal(d.gateways[0].verify_method,"trx_id");
 assert.equal(d.attempt.payable_minor,95000);
 assert.equal(d.attempt.pending_enabled,false);
 assert.equal(parseCheckoutGateways({gateways:[],attempt:{...lines(1,0,0,2),account_id:"a",method:"bkash"}}).attempt,null);
});

test("charge and discount are separate lines; nothing extra without them",()=>{
 assert.deepEqual(lineRows(lines(100000,0,0,100000),false),[]);
 assert.deepEqual(lineRows(lines(100000,2000,0,102000),false).map(r=>r.value),["৳1,000","+ ৳20","৳1,020"]);
 assert.deepEqual(lineRows(lines(100000,0,5050,94950),true).map(r=>r.label),["অর্ডার","গেটওয়ে ছাড়","পাঠাবেন"]);
});

test("instructions, unavailable reasons, window and TrxID results",()=>{
 assert.match(sendInstruction("agent",false),/Cash Out/);
 assert.match(sendInstruction("personal",true),/সেন্ড মানি/);
 assert.match(sendInstruction("merchant",false),/Payment/);
 assert.equal(sendInstruction(null,false),null);
 const g={account_id:"a",method:"bkash",type:"personal",display_name:"",verify_method:"sender",has_qr:false,pause_end:"08:00",lines:lines(1,0,0,1)};
 assert.equal(unavailableNote({...g,reason:null},false),null);
 assert.match(unavailableNote({...g,reason:"PAUSED"},true),/08:00/);
 assert.ok(unavailableNote({...g,reason:"SOMETHING_NEW"},false));
 const now=Date.parse("2026-11-29T10:00:00Z");
 assert.equal(secondsLeft("2026-11-29T11:00:00Z","2026-11-29T10:05:00Z",now),300,"the shorter window wins");
 assert.equal(secondsLeft("2026-11-29T10:01:00Z",null,now),60);
 assert.equal(secondsLeft("2026-11-29T09:00:00Z",undefined,now),0);
 assert.equal(trxResultNote("matched",false).tone,"ok");
 assert.equal(trxResultNote("mismatch",false).tone,"warn");
 assert.equal(trxResultNote(undefined,false),null);
 for(const r of ["matched","pending_review","mismatch","waiting"])assert.doesNotMatch(trxResultNote(r,true).text+trxResultNote(r,false).text,/support|সাপোর্ট|যোগাযোগ/i,"never sends the customer elsewhere");
});

test("the proxy hides the feature unless Go answers",()=>{
 const route=web("app/api/checkout/[token]/gateways/route.ts");
 assert.match(route,/\/v1\/public\/checkout\/"\+token\+"\/gateways/);
 assert.match(route,/\[A-Za-z0-9_-\]\{43\}/);
});

test("every checkout layout shows the gateway parts and the amount to send",()=>{
 const page=web("components/checkout-experience.tsx"),gw=web("components/gateway-checkout.tsx"),proof=web("components/payment-proof-panel.tsx"),css=web("components/checkout-gateway-notes.module.css");
 for(const skin of ["themed","gateway","classic"]){
  assert.match(page,new RegExp(`GatewayPickNotes gateway=\\{pickedGateway\\} bn=\\{bn\\} look="${skin}"`),skin+" pick notes");
  assert.match(page,new RegExp(`GatewaySendNotes data=\\{gw\\} bn=\\{bn\\} token=\\{token\\} look=(\\\\)?"${skin}`),skin+" send notes");
  assert.match(css,new RegExp(`data-skin=${skin}`),skin+" styles");
 }
 assert.match(page,/'Send ৳'\+sendAmount\+'/,"themed heading says what to send");
 assert.match(page,/৳"\+sendAmount\+"/,"classic step says what to send");
 assert.match(page,/amountMinor=\{themeStep==='waiting'\?sendMinor:info\.amount_minor\}/,"Official theme sends the payable");
 assert.match(page,/!pickingAccount&&!gatewayClosed/,"a closed gateway cannot be paid");
 assert.match(page,/secondsLeft\(info\.expires_at,gw\?\.attempt\?\.window_end,serverClock\)/,"the shorter payment window is shown");
 assert.match(gw,/p\.action==="cashout"/,"Official theme says Cash Out for agent numbers");
 assert.match(proof,/trxResultNote\(status\.trx_result,bn\)/,"TrxID result shown after the proof");
});

test("every MFS wallet can be shown; only the original three have brand colours",()=>{
 const mark=web("components/provider-mark.tsx"),themed=web("components/themed-checkout.tsx"),gw=web("components/gateway-checkout.tsx");
 for(const m of ["bkash","nagad","rocket","upay","tap","okwallet","cellfin","mcash","ipay","pathaopay","telecash","tallypay","dgepay"]){
  assert.match(mark,new RegExp(`"${m}"`),m+" in the wallet list");
  assert.match(themed,new RegExp(`${m}:`),m+" has colours");
 }
 assert.match(themed,/upay:neutralPair/,"no invented brand colour for new wallets");
 assert.match(gw,/brand\[m\]\?\?\{c:"#2B2D3A"/);
 assert.match(web("components/checkout-experience.tsx"),/\(selectedMethod==="bkash"\|\|selectedMethod==="nagad"\)&&<div className="provider-instruction-graphic/,"send-money animation only where we have it");
});
