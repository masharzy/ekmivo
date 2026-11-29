// Gateway settings form (payment automation Phase 6). Owner rules: an empty field means "no limit"
// (NULL), 0 is a real value; money is typed in Taka and stored in poisha; percentages in basis points.

export type Gateway={id:string;provider:string;provider_name:string;logo:string|null;type:string;label:string;display_name:string;
 min_amount_minor:number|null;max_amount_minor:number|null;fixed_discount_minor:number;percent_discount_bp:number;
 fixed_charge_minor:number;percent_charge_bp:number;underpaid_tolerance_minor:number;overpaid_tolerance_minor:number|null;
 verify_method:"sender"|"trx_id";payment_window_minutes:number|null;pending_enabled:boolean;auto_pending_above_minor:number|null;
 pause_enabled:boolean;pause_start:string|null;pause_end:string|null;paused_now:boolean;has_qr:boolean;status:"active"|"disabled";
 position:number;version:number;account_count:number;kind?:string;bank?:BankAccount|null;api?:{configured:boolean;sandbox:boolean|null;updated_at:string|null;currency?:string|null;rate_minor?:number|null}|null;
 foreign?:{currency:string;decimals:number;rate_minor:number;account_id:string;network:string;note:string}|null;balance_check?:"off"|"warn"|"pending"};
export type BankAccount={bank_name:string;account_name:string;account_number:string;branch:string;routing_number:string;swift:string};
export type Provider={code:string;name:string;kind:string;types:string[];logo:string|null};

// Text in the form: every field is a string so an empty box stays empty.
export type GatewayForm={label:string;display_name:string;min:string;max:string;fixed_discount:string;percent_discount:string;
 fixed_charge:string;percent_charge:string;underpaid:string;overpaid:string;verify_method:"sender"|"trx_id";window:string;
 pending_enabled:boolean;auto_pending:string;pause_enabled:boolean;pause_start:string;pause_end:string;balance_check:"off"|"warn"|"pending"};

export function takaText(minor:number|null|undefined):string{
 if(minor===null||minor===undefined)return "";
 const whole=Math.trunc(minor/100),part=Math.abs(minor%100);
 return part?`${whole}.${String(part).padStart(2,"0")}`:String(whole);
}
// "12", "12.5", "12.50" -> poisha; "" -> null; anything else -> undefined (invalid).
export function parseTaka(text:string):number|null|undefined{
 const v=text.trim();
 if(v==="")return null;
 if(!/^\d{1,9}(\.\d{1,2})?$/.test(v))return undefined;
 const [w,f=""]=v.split(".");
 return Number(w)*100+Number((f+"00").slice(0,2));
}
export function percentText(bp:number):string{return bp?takaText(bp):""}
export function parsePercent(text:string):number|null|undefined{
 const v=parseTaka(text);
 if(v===undefined)return undefined;
 if(v!==null&&v>10000)return undefined;
 return v;
}
export function parseMinutes(text:string):number|null|undefined{
 const v=text.trim();
 if(v==="")return null;
 if(!/^\d{1,5}$/.test(v))return undefined;
 const n=Number(v);
 return n>=1&&n<=10080?n:undefined;
}

export function toForm(g:Gateway):GatewayForm{
 return {label:g.label,display_name:g.display_name,min:takaText(g.min_amount_minor),max:takaText(g.max_amount_minor),
  fixed_discount:g.fixed_discount_minor?takaText(g.fixed_discount_minor):"",percent_discount:percentText(g.percent_discount_bp),
  fixed_charge:g.fixed_charge_minor?takaText(g.fixed_charge_minor):"",percent_charge:percentText(g.percent_charge_bp),
  underpaid:g.underpaid_tolerance_minor?takaText(g.underpaid_tolerance_minor):"",overpaid:takaText(g.overpaid_tolerance_minor),
  verify_method:g.verify_method,window:g.payment_window_minutes===null?"":String(g.payment_window_minutes),
  pending_enabled:g.pending_enabled,auto_pending:takaText(g.auto_pending_above_minor),
  pause_enabled:g.pause_enabled,pause_start:g.pause_start??"",pause_end:g.pause_end??"",balance_check:g.balance_check??"off"};
}

export type FieldError=keyof GatewayForm;
// The body for PATCH .../gateways/{id} ("every field is sent each time"), or the first invalid field.
export function fromForm(f:GatewayForm):{body:Record<string,unknown>}|{error:FieldError}{
 const min=parseTaka(f.min),max=parseTaka(f.max),fd=parseTaka(f.fixed_discount),pd=parsePercent(f.percent_discount);
 const fc=parseTaka(f.fixed_charge),pc=parsePercent(f.percent_charge),under=parseTaka(f.underpaid),over=parseTaka(f.overpaid);
 const win=parseMinutes(f.window),auto=parseTaka(f.auto_pending);
 const checks:[FieldError,unknown][]=[["min",min],["max",max],["fixed_discount",fd],["percent_discount",pd],["fixed_charge",fc],
  ["percent_charge",pc],["underpaid",under],["overpaid",over],["window",win],["auto_pending",auto]];
 for(const [k,v] of checks)if(v===undefined)return {error:k};
 if(min!==null&&max!==null&&min!==undefined&&max!==undefined&&min>max)return {error:"max"};
 if(auto===0)return {error:"auto_pending"};
 if(auto!==null&&!f.pending_enabled)return {error:"auto_pending"};
 const time=/^([01]\d|2[0-3]):[0-5]\d$/;
 if(f.pause_enabled&&(!time.test(f.pause_start)||!time.test(f.pause_end)||f.pause_start===f.pause_end))return {error:f.pause_enabled&&!time.test(f.pause_start)?"pause_start":"pause_end"};
 return {body:{label:f.label.trim(),display_name:f.display_name.trim(),min_amount_minor:min,max_amount_minor:max,
  fixed_discount_minor:fd??0,percent_discount_bp:pd??0,fixed_charge_minor:fc??0,percent_charge_bp:pc??0,
  underpaid_tolerance_minor:under??0,overpaid_tolerance_minor:over,verify_method:f.verify_method,payment_window_minutes:win,
  pending_enabled:f.pending_enabled,auto_pending_above_minor:auto,pause_enabled:f.pause_enabled,
  pause_start:f.pause_enabled||f.pause_start?f.pause_start||null:null,pause_end:f.pause_enabled||f.pause_end?f.pause_end||null:null,balance_check:f.balance_check}};
}

export function typeLabel(type:string,bn:boolean):string{
 const m:Record<string,[string,string]>={personal:["Personal","পার্সোনাল"],agent:["Agent","এজেন্ট"],merchant:["Merchant","মার্চেন্ট"],
  payment:["Payment","পেমেন্ট"],bank:["Bank","ব্যাংক"],api:["API","API"]};
 const v=m[type];return v?(bn?v[1]:v[0]):type;
}
