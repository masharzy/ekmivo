// Phase 12a (flag BRIOFOLD_PAYMENT_GATEWAYS_ENABLED): the "gateways" part of GET /reports, as rows for the
// Gateways tab. Absent while the flag is off; the Reports page then shows exactly what it showed before.
export type GatewayReportRow={key:string;name:string;way:"sms"|"api"|"receipt";payments:number;amount_minor:number;
 currency:string;provider_amount:number|null};

const int=(v:unknown)=>typeof v==="number"&&Number.isSafeInteger(v)&&v>=0;
const str=(v:unknown)=>typeof v==="string"?v:"";

export function gatewayReportRows(raw:unknown,bn:boolean):GatewayReportRow[]|null{
 const o=raw as Record<string,unknown>|null;
 if(!o||typeof o!=="object"||!Array.isArray(o.sms)||!Array.isArray(o.api))return null;
 const rows:GatewayReportRow[]=[];
 const name=(x:Record<string,unknown>)=>str(x.display_name)||str(x.provider_name)||str(x.provider);
 for(const v of o.sms){const x=v as Record<string,unknown>;
  if(!x||!int(x.amount_minor)||!int(x.payment_count))continue;
  rows.push({key:"sms:"+str(x.gateway_id),name:name(x),way:"sms",payments:x.payment_count as number,amount_minor:x.amount_minor as number,currency:"BDT",provider_amount:null})}
 const loose=o.sms_without_gateway as Record<string,unknown>|null;
 if(loose&&int(loose.payment_count)&&(loose.payment_count as number)>0&&int(loose.amount_minor))
  rows.push({key:"sms:none",name:bn?"পুরনো নম্বর (gateway ছাড়া)":"Older numbers (no gateway)",way:"sms",payments:loose.payment_count as number,amount_minor:loose.amount_minor as number,currency:"BDT",provider_amount:null});
 for(const v of o.api){const x=v as Record<string,unknown>;
  if(!x||!int(x.amount_minor)||!int(x.payment_count))continue;
  const cur=/^[A-Z]{3}$/.test(str(x.currency))?str(x.currency):"BDT";
  rows.push({key:"api:"+str(x.gateway_id)+":"+cur,name:name(x),way:"api",payments:x.payment_count as number,amount_minor:x.amount_minor as number,
   currency:cur,provider_amount:cur!=="BDT"&&int(x.provider_amount)?x.provider_amount as number:null})}
 const rc=o.receipts as Record<string,unknown>|null;
 if(rc&&int(rc.payment_count)&&(rc.payment_count as number)>0&&int(rc.amount_minor))
  rows.push({key:"receipts",name:bn?"রসিদ দেখে দোকান নিশ্চিত করেছে":"Confirmed by the shop from a receipt",way:"receipt",payments:rc.payment_count as number,amount_minor:rc.amount_minor as number,currency:"BDT",provider_amount:null});
 return rows.sort((a,b)=>b.amount_minor-a.amount_minor);
}

export function gatewayReportTotal(rows:GatewayReportRow[]):{payments:number;amount_minor:number}{
 return rows.reduce((t,r)=>({payments:t.payments+r.payments,amount_minor:t.amount_minor+r.amount_minor}),{payments:0,amount_minor:0});
}
