// 0272-0276 payment gateways, numbers, Pending money, tolerance and phone number attribution on a fresh database of the disposable CI PostgreSQL only,
// never production or a shared Neon branch. Stand-in financial tables, the real
// migration applied twice (it must be safe to re-run), then the SQL assertions.
import {readFileSync} from "node:fs";
import postgres from "postgres";
const urlText=process.env.PG00_TEST_DATABASE_URL;
if(!urlText)throw Error("Missing isolated CI PostgreSQL URL");
const u=new URL(urlText);
if(!["127.0.0.1","localhost","[::1]"].includes(u.hostname)||u.pathname!=="/ekmivo_pg00")
 throw Error("Refusing non-ephemeral or remote database");
const opts={ssl:false,max:1,prepare:false,connect_timeout:8,onnotice:()=>{}};
const read=p=>readFileSync(new URL("../../../"+p,import.meta.url),"utf8");
const name="ekmivo_gateways_smoke";
const admin=postgres(urlText,opts);
await admin.unsafe(`DROP DATABASE IF EXISTS ${name}`);
await admin.unsafe(`CREATE DATABASE ${name}`);
const db=postgres(new URL("/"+name,u).toString(),opts);
try{
 await db.unsafe(read("tools/testing/sql/payment-gateways-stub.sql"));
 // The production matcher, payment trigger and phone attribution as of 0271 (md5-checked), which 0275 replaces.
 await db.unsafe(read("tools/testing/sql/production-matcher-0271.sql"));
 const files=["0272_payment_gateways.sql","0273_gateway_accounts.sql","0274_payment_review_cases.sql","0275_payment_tolerance.sql","0276_phone_number_attribution.sql","0277_trx_id_match.sql","0278_gateway_verification.sql","0279_checkout_gateway_lines.sql","0280_unclaimed_money.sql","0281_gateway_qr.sql","0282_all_mfs_providers.sql","0283_bank_gateways.sql","0284_balance_chain.sql","0285_api_gateways.sql","0286_nagad_api.sql","0287_sslcommerz_api.sql","0288_paystation_api.sql","0289_foreign_gateways.sql","0290_stripe_paypal.sql","0291_cryptomus_api.sql","0292_gateway_report.sql","0293_confirmed_webhook.sql"];
 for(let run=0;run<2;run++)for(const f of files)await db.unsafe(read("infra/migrations/"+f));
 for(const [test,done] of [["payment-gateways-test.sql","payment gateways 0272: all checks passed"],
  ["gateway-accounts-test.sql","gateway accounts 0273: all checks passed"],
  ["payment-review-test.sql","payment review 0274: all checks passed"],
  ["payment-tolerance-test.sql","payment tolerance 0275: all checks passed"],
  ["phone-attribution-test.sql","phone attribution 0276: all checks passed"],
  ["trx-match-test.sql","trx id match 0277: all checks passed"],
  ["gateway-verification-test.sql","gateway verification 0278: all checks passed"],
  ["checkout-lines-test.sql","checkout lines 0279: all checks passed"],
  ["unclaimed-money-test.sql","unclaimed money 0280: all checks passed"],
  ["gateway-qr-test.sql","gateway qr 0281: all checks passed"],
  ["all-mfs-providers-test.sql","all mfs providers 0282: all checks passed"],
  ["bank-gateway-test.sql","bank gateway 0283: all checks passed"],
  ["balance-chain-test.sql","balance chain 0284: all checks passed"],
  ["api-gateway-test.sql","paystation 0288: all checks passed"],
  ["foreign-gateway-test.sql","foreign gateway 0289: all checks passed"],
  ["stripe-paypal-test.sql","cryptomus 0291: all checks passed"],
  ["gateway-report-test.sql","gateway report 0292: all checks passed"],
  ["confirmed-webhook-test.sql","confirmed webhook 0293: all checks passed"]]){
  const result=await db.unsafe(read("tools/testing/sql/"+test));
  if([].concat(result).flat().at(-1)?.result!==done)throw Error(test+": assertions did not finish");
 }
 const reg=read("backend/cmd/financial-migrate/dashboard_reference.go");
 for(const f of files)if(reg.split('"'+f+'"').length-1!==2)throw Error(f+" must be registered for both financial realms");
 console.log("0272-0293 payment gateways OK: applied twice, all assertions passed");
}finally{
 await db.end();
 await admin.unsafe(`DROP DATABASE IF EXISTS ${name}`);
 await admin.end();
}
