import test from "node:test";
import assert from "node:assert/strict";
import {readFileSync} from "node:fs";
import {parseTaka,takaText,parsePercent,parseMinutes,toForm,fromForm} from "../src/lib/gateway-form.ts";

const web=(path)=>readFileSync(new URL(`../src/${path}`,import.meta.url),"utf8");
const g={id:"g",provider:"bkash",provider_name:"bKash",logo:null,type:"personal",label:"",display_name:"bKash",min_amount_minor:null,max_amount_minor:0,
 fixed_discount_minor:0,percent_discount_bp:0,fixed_charge_minor:0,percent_charge_bp:200,underpaid_tolerance_minor:0,overpaid_tolerance_minor:1000,
 verify_method:"sender",payment_window_minutes:null,pending_enabled:true,auto_pending_above_minor:null,pause_enabled:false,pause_start:null,pause_end:null,
 paused_now:false,has_qr:false,status:"active",position:0,version:3,account_count:1};

test("money in Taka, empty means no limit and 0 stays 0",()=>{
 for(const [t,m] of [["0",0],["12",1200],["12.5",1250],["12.05",1205],["999999999.99",99999999999]])assert.equal(parseTaka(t),m,t);
 assert.equal(parseTaka(""),null);assert.equal(parseTaka("  "),null);
 for(const t of ["-1","1.001","1,000","abc","1e3"])assert.equal(parseTaka(t),undefined,t);
 assert.equal(takaText(null),"");assert.equal(takaText(0),"0");assert.equal(takaText(1205),"12.05");
 assert.equal(parsePercent("2"),200);assert.equal(parsePercent("100.01"),undefined);
 assert.equal(parseMinutes("15"),15);assert.equal(parseMinutes("0"),undefined);assert.equal(parseMinutes(""),null);
});

test("form round trip keeps NULL vs 0 apart",()=>{
 const f=toForm(g);
 assert.equal(f.min,"");assert.equal(f.max,"0");assert.equal(f.overpaid,"10");
 const out=fromForm(f).body;
 assert.equal(out.min_amount_minor,null);assert.equal(out.max_amount_minor,0);assert.equal(out.overpaid_tolerance_minor,1000);
 assert.equal(out.percent_charge_bp,200);assert.equal(out.payment_window_minutes,null);assert.equal(out.auto_pending_above_minor,null);
 assert.equal(fromForm({...f,overpaid:""}).body.overpaid_tolerance_minor,null,"empty overpaid = no limit");
});

test("invalid inputs name their field",()=>{
 const f=toForm({...g,max_amount_minor:null});
 assert.deepEqual(fromForm({...f,min:"500",max:"100"}),{error:"max"});
 assert.deepEqual(fromForm({...f,pending_enabled:false,auto_pending:"500"}),{error:"auto_pending"});
 assert.deepEqual(fromForm({...f,auto_pending:"0"}),{error:"auto_pending"});
 assert.deepEqual(fromForm({...f,pause_enabled:true,pause_start:"23:00",pause_end:"23:00"}),{error:"pause_end"});
 assert.deepEqual(fromForm({...f,pause_enabled:true,pause_start:"9",pause_end:"10:00"}),{error:"pause_start"});
 assert.ok(fromForm({...f,pause_enabled:true,pause_start:"23:00",pause_end:"07:00"}).body,"may cross midnight");
 assert.deepEqual(fromForm({...f,window:"0"}),{error:"window"});
});

test("dashboard wiring is behind the gateway flag",()=>{
 const route=web("components/unified-merchant-route.tsx"),tabs=web("components/unified-section-tabs.tsx"),proxy=web("app/api/go/[...path]/route.ts");
 assert.match(route,/kind==="payment-pending"&&process\.env\.BRIOFOLD_PAYMENT_GATEWAYS_ENABLED!=="true"\)notFound\(\)/);
 assert.match(tabs,/tab\.href!=="\/payments\/pending"\|\|process\.env\.BRIOFOLD_PAYMENT_GATEWAYS_ENABLED==="true"/);
 assert.match(proxy,/payment-reviews\(\?:\\\/\[0-9a-f-\]\{36\}\\\/\(\?:approve\|reject\)\)\?/);
 assert.match(proxy,/gatewayPath\.test\(path\)&&request\.method==="PATCH"/);
});

test("gateway settings sit on Payment methods behind the flag and edit through the Go API",()=>{
 const route=web("components/unified-merchant-route.tsx"),page=web("components/payment-gateways-settings.tsx");
 assert.match(route,/view\[0\]==="payment-methods"&&view\.length===1&&process\.env\.BRIOFOLD_PAYMENT_GATEWAYS_ENABLED==="true"/);
 for(const tab of ["general","numbers","verification","advanced","availability"])assert.ok(page.includes(`["${tab}",`),tab);
 assert.match(page,/method:"PATCH",body:JSON\.stringify\(\{version:current\.version,gateway:/);
 assert.match(page,/gateway-accounts\/\$\{id\}\/assign/);
 assert.match(page,/gateway-accounts\/\$\{id\}\/limits/);
 assert.doesNotMatch(page,/contact support|সাপোর্টে যোগাযোগ/i);
});

test("unclaimed money is attached by order reference through the Go API",()=>{
 const page=web("components/payment-pending.tsx"),proxy=web("app/api/go/[...path]/route.ts");
 assert.match(page,/unclaimed-payments\/\$\{id\}\/attach/);
 assert.match(page,/JSON\.stringify\(\{reference\}\)/);
 assert.match(proxy,/unclaimed-payments\(\?:\\\/\[0-9a-f-\]\{36\}\\\/attach\)\?/);
 assert.doesNotMatch(page,/payer_hmac|provider_reference/);
});

test("gateway QR: binary proxies, upload in the editor, shown on checkout",()=>{
 const dash=web("app/api/gateway-qr/[workspace]/[gateway]/route.ts"),pub=web("app/api/checkout/[token]/qr/route.ts");
 assert.match(dash,/request\.headers\.get\("origin"\)!==origin\.origin/,"uploads need same origin");
 assert.match(dash,/2\*1024\*1024/,"2 MB limit");
 assert.match(dash,/\/gateway-qr\/\$\{gateway\}\$\{clear\?"\/clear":""\}/);
 assert.match(pub,/\/v1\/public\/checkout\/"\+token\+"\/qr"/);
 assert.match(web("components/payment-gateways-settings.tsx"),/<GatewayQR g=\{g\} src=\{qrSrc\}/);
 assert.match(web("components/checkout-gateway-notes.tsx"),/a\.has_qr&&token&&/);
});

test("bank gateways: account tab, receipt flow on the checkout",()=>{
 const page=web("components/payment-gateways-settings.tsx"),notes=web("components/checkout-gateway-notes.tsx");
 assert.match(page,/\["bank",t\("Bank account"/);
 assert.match(page,/gateways\/\$\{g\.id\}\/bank/);
 assert.match(notes,/export function GatewayBankNotes/);
 assert.match(notes,/\{proof\}/,"receipt upload comes with the bank details");
 assert.match(web("app/api/go/[...path]/route.ts"),/\|delete\|bank(\|api)?(\|foreign)?\)/);
});

test("balance chain: gateway setting and warnings list behind the flags",()=>{
 const page=web("components/payment-gateways-settings.tsx"),pending=web("components/payment-pending.tsx");
 assert.match(page,/<option value="pending">\{t\("Send to Pending"/);
 assert.match(pending,/\/balance-warnings\?environment=/);
 assert.match(web("app/api/go/[...path]/route.ts"),/\|balance-warnings(\||\))/);
});

test("API gateways: write-only credentials, bKash start on the checkout",()=>{
 const page=web("components/payment-gateways-settings.tsx"),notes=web("components/checkout-gateway-notes.tsx");
 assert.match(page,/\["api",t\("API credentials"/);
 assert.match(page,/gateways\/\$\{g\.id\}\/api/);
 assert.match(page,/type=\{x\.secret\?"password":"text"\}/,"secrets are masked");
 assert.match(page,/nagad_api:\[\{key:"merchant_id"/,"Nagad fields");
 assert.match(page,/sslcommerz_api:\[\{key:"store_id"/,"SSLCommerz fields");
 assert.match(page,/paystation_api:\[\{key:"merchant_id"/,"PayStation fields");
 assert.match(page,/stripe_api:\[\{key:"secret_key"/,"Stripe fields");
 assert.match(page,/paypal_api:\[\{key:"client_id"/,"PayPal fields");
 assert.match(page,/cryptomus_api:\[\{key:"merchant_id"/,"Cryptomus fields");
 assert.match(page,/body:JSON\.stringify\(\{rate_minor:rate\}\)/,"USD rate saved separately");
 assert.doesNotMatch(page,/g\.api\??\.(password|app_secret)/,"secrets never read back");
 assert.match(notes,/export function GatewayApiPay/);
 const start=web("app/api/checkout/[token]/api/[gateway]/route.ts");
 assert.match(start,/bka\\\.sh\|mynagad\\\.com\|sslcommerz\\\.com\|paystation\\\.com\\\.bd\|paypal\\\.com\|cryptomus\\\.com\)\$\/\.test\(u\.hostname\)\|\|u\.protocol==="https:"&&u\.hostname==="checkout\.stripe\.com"/,"only bKash, Nagad, SSLCommerz, PayStation, PayPal and Stripe pages are followed");
 assert.match(web("app/api/go/[...path]/route.ts"),/\|bank\|api(\|foreign)?\)/);
});

test("foreign gateways: shop's own rate, exact amount text, receipt on the checkout",async()=>{
 const page=web("components/payment-gateways-settings.tsx"),notes=web("components/checkout-gateway-notes.tsx");
 assert.match(page,/\["foreign",t\("Rate and account"/);
 assert.match(page,/gateways\/\$\{g\.id\}\/foreign/);
 assert.match(notes,/export function GatewayForeignNotes/);
 assert.match(web("app/api/go/[...path]/route.ts"),/\|bank\|api\|foreign\)/);
 const {foreignText}=await import("../src/lib/checkout-gateways.ts");
 assert.equal(foreignText(817,2),"8.17");
 assert.equal(foreignText(8334,8),"0.00008334");
 assert.equal(foreignText(5,2),"0.05");
 assert.equal(foreignText(1200,0),"1200");
});

test("gateway report: rows from SMS, API and receipts, totals, tab only with data",async()=>{
 const {gatewayReportRows,gatewayReportTotal}=await import("../src/lib/gateway-report.ts");
 assert.equal(gatewayReportRows(undefined,false),null,"flag off: no Gateways tab");
 const rows=gatewayReportRows({sms:[{gateway_id:"g1",provider:"bkash",provider_name:"bKash",display_name:"bKash Personal",amount_minor:300000,payment_count:3}],
  sms_without_gateway:{amount_minor:5000,payment_count:1},
  api:[{gateway_id:"g2",provider:"stripe_api",provider_name:"Stripe",display_name:"",currency:"USD",amount_minor:100000,payment_count:1,provider_amount:817},
   {gateway_id:"g3",provider:"bkash_api",provider_name:"bKash API",display_name:"",currency:"BDT",amount_minor:50000,payment_count:1,provider_amount:null}],
  receipts:{amount_minor:20000,payment_count:2}},false);
 assert.deepEqual(rows.map(r=>[r.way,r.name,r.amount_minor,r.provider_amount]),[["sms","bKash Personal",300000,null],["api","Stripe",100000,817],
  ["api","bKash API",50000,null],["receipt","Confirmed by the shop from a receipt",20000,null],["sms","Older numbers (no gateway)",5000,null]]);
 assert.deepEqual(gatewayReportTotal(rows),{payments:8,amount_minor:475000});
 const page=web("components/payment-reports.tsx");
 assert.match(page,/\(gatewayRows\?gatewaySections:sections\)/);
 assert.match(page,/\["gateway",r\.key,r\.name,r\.way,r\.amount_minor/,"gateway rows in the CSV export");
});

test("confirmed webhook: opt-in switch per endpoint, proxied",()=>{
 const page=web("components/payment-gateways-settings.tsx");
 assert.match(page,/gateway-webhooks\/\$\{e\.id\}\/confirmed/);
 assert.match(page,/JSON\.stringify\(\{confirmed_events:on\}\)/);
 assert.match(web("app/api/go/[...path]/route.ts"),/\|gateway-webhooks\(\?:\\\/\[0-9a-f-\]\{36\}\\\/confirmed\)\?\)/);
});

test("checkout FAQ: optional, validated, editor and checkout behind the flag",async()=>{
 const {validCheckoutTheme,validCheckoutFaq,defaultCheckoutTheme}=await import("../src/lib/checkout-theme.ts");
 const base=defaultCheckoutTheme("Shop");
 assert.ok(validCheckoutTheme(base),"older settings without faq stay valid");
 assert.ok(validCheckoutTheme({...base,faq:[{q:"How long?",a:"Usually a minute.\nSometimes five."}]}));
 assert.ok(!validCheckoutFaq([{q:"",a:"x"}]),"empty question");
 assert.ok(!validCheckoutFaq([{q:"a\nb",a:"x"}]),"question is one line");
 assert.ok(!validCheckoutFaq([{q:"q",a:"x",html:"<b>"}]),"no extra keys");
 assert.ok(!validCheckoutFaq(Array.from({length:9},()=>({q:"q",a:"a"}))),"at most 8");
 assert.ok(!validCheckoutFaq([{q:"q".repeat(121),a:"a"}]),"question length");
 assert.match(web("components/dashboard-content.tsx"),/faqEnabled=\{process\.env\.BRIOFOLD_PAYMENT_GATEWAYS_ENABLED==="true"\}/);
 assert.match(web("components/checkout-themes.tsx"),/\{faqEnabled&&<CheckoutFaqEditor/);
 const page=web("components/checkout-experience.tsx");
 assert.equal(page.split("<CheckoutFaq ").length-1,3,"every layout");
 assert.match(web("components/checkout-gateway-notes.tsx"),/if\(!data\|\|!faq\?\.length\)return null/);
});
