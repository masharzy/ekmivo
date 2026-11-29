// Briofold Phase 12c: store plugins share one PHP SDK file. Every plugin's copy must equal
// integrations/php-sdk/Briofold.php, and the PHP checks run where PHP is installed.
import test from "node:test";
import assert from "node:assert/strict";
import {readFileSync,readdirSync,statSync} from "node:fs";
import {join} from "node:path";
import {execFileSync,spawnSync} from "node:child_process";

const root=new URL("../../integrations/",import.meta.url).pathname;
const sdk=readFileSync(join(root,"php-sdk/Briofold.php"),"utf8");
function copies(dir,out=[]){for(const n of readdirSync(dir)){const p=join(dir,n);if(statSync(p).isDirectory())copies(p,out);else if(n==="Briofold.php"&&!p.includes("/php-sdk/")&&readFileSync(p,"utf8").startsWith("<?php\ndeclare(strict_types=1);\n// Briofold PHP SDK"))out.push(p)}return out}

test("every plugin carries the same SDK",()=>{
 const list=copies(root);
 assert.ok(list.length>=1,"at least one plugin copy");
 for(const p of list)assert.equal(readFileSync(p,"utf8"),sdk,p+" differs from integrations/php-sdk/Briofold.php");
});

const php=spawnSync("php",["-v"]).status===0;
test("PHP checks (SDK, WooCommerce verifiers, syntax)",{skip:php?false:"php not installed"},()=>{
 execFileSync("php",[join(root,"php-sdk/sdk-test.php")],{stdio:"pipe"});
 execFileSync("php",[join(root,"woocommerce/verify-test.php")],{stdio:"pipe"});
 const files=[];(function walk(d){for(const n of readdirSync(d)){const p=join(d,n);if(statSync(p).isDirectory())walk(p);else if(n.endsWith(".php"))files.push(p)}})(root);
 for(const f of files)execFileSync("php",["-l",f],{stdio:"pipe"});
});

test("Tutor LMS plugin keeps the original MIT notice and has no UddoktaPay branding left",()=>{
 const dir=join(root,"tutor-lms/tutor-briofold");
 assert.match(readFileSync(join(dir,"LICENSE"),"utf8"),/Copyright \(c\) 2025 UddoktaPay/);
 const files=[];(function walk(d){for(const n of readdirSync(d)){const p=join(d,n);if(statSync(p).isDirectory())walk(p);else files.push(p)}})(dir);
 for(const f of files){if(f.endsWith("LICENSE"))continue;const t=readFileSync(f,"utf8").replace(/RT-UDDOKTAPAY-API-KEY/g,"");
  assert.doesNotMatch(t,/uddoktapay/i,f)}
 assert.match(readFileSync(join(dir,"src/Gateway/Briofold.php"),"utf8"),/data'\]\['payment_intent_id'\]/);
});
