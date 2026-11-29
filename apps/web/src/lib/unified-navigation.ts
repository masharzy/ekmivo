import type {SectionKey} from "./dashboard-sections";
import type {Service} from "./dashboard-navigation";

export type BusinessMode="ai"|"commerce"|"both"|"off";
export type UnifiedRoot="dashboard"|"inbox"|"orders"|"catalog"|"payments"|"sms-data"|"invoices"|"customers"|"reports"|"settings";
export type UnifiedNavGroup="main"|"money"|"manage";
export type UnifiedNavItem={key:UnifiedRoot|"devices"|"products"|"services"|"coupons";en:string;bn:string;icon:SectionKey;href:string;service:"ai"|"payments"|"common"|"fulfilment";group:UnifiedNavGroup};
export const unifiedNavGroupLabels:Record<UnifiedNavGroup,{en:string;bn:string}>={
 main:{en:"Work",bn:"কাজ"},money:{en:"Money",bn:"টাকা-পয়সা"},manage:{en:"Manage",bn:"পরিচালনা"},
};
export const unifiedNavigation:readonly UnifiedNavItem[]=[
 {key:"dashboard",en:"Overview",bn:"ওভারভিউ",icon:"overview",href:"/dashboard",service:"common",group:"main"},
 {key:"inbox",en:"Inbox",bn:"ইনবক্স",icon:"inbox",href:"/inbox",service:"ai",group:"main"},
 {key:"orders",en:"Orders",bn:"অর্ডার",icon:"orders",href:"/orders",service:"fulfilment",group:"main"},
 {key:"products",en:"Products",bn:"পণ্য",icon:"products",href:"/catalog/products",service:"fulfilment",group:"main"},
 {key:"services",en:"Services",bn:"সার্ভিস",icon:"apps",href:"/catalog/services",service:"fulfilment",group:"main"},
 {key:"coupons",en:"Coupons",bn:"কুপন",icon:"coupons",href:"/catalog/coupons",service:"fulfilment",group:"main"},
 {key:"customers",en:"Customers",bn:"গ্রাহক",icon:"customers",href:"/customers",service:"common",group:"main"},
 {key:"payments",en:"Payments",bn:"পেমেন্ট",icon:"transactions",href:"/payments",service:"payments",group:"money"},
 {key:"invoices",en:"Invoices",bn:"ইনভয়েস",icon:"invoices",href:"/invoices",service:"payments",group:"money"},
 {key:"sms-data",en:"SMS Data",bn:"SMS ডাটা",icon:"incoming",href:"/sms-data",service:"payments",group:"money"},
 {key:"devices",en:"Devices",bn:"ডিভাইস",icon:"devices",href:"/settings/devices",service:"common",group:"manage"},
 {key:"reports",en:"Reports",bn:"রিপোর্ট",icon:"reports",href:"/reports",service:"common",group:"manage"},
 {key:"settings",en:"Settings",bn:"সেটিংস",icon:"settings",href:"/settings",service:"common",group:"manage"},
];
/** Longest matching href wins, so /settings/devices highlights Devices, not Settings. */
export function currentUnifiedItem(items:readonly UnifiedNavItem[],pathname:string):UnifiedNavItem|undefined{
 return items.filter(i=>pathname===i.href||pathname.startsWith(i.href+"/")).sort((x,y)=>y.href.length-x.href.length)[0];
}
export type UnifiedSetting={slug:string;en:string;bn:string;section:SectionKey;service:"ai"|"payments"|"common"|"fulfilment";external?:boolean};
export const unifiedSettings:readonly {slug:string;en:string;bn:string;items:readonly UnifiedSetting[]}[]=[
 {slug:"business",en:"Business",bn:"ব্যবসা",items:[
  {slug:"business",en:"Business profile",bn:"ব্যবসার পরিচিতি",section:"store",service:"common"},
  {slug:"preferences",en:"Business preferences",bn:"ব্যবসার পছন্দ",section:"settings",service:"common"},
  {slug:"account",en:"Account & security",bn:"অ্যাকাউন্ট ও নিরাপত্তা",section:"settings",service:"common"},
  {slug:"account/devices",en:"This browser & notifications",bn:"এই ব্রাউজার ও নোটিফিকেশন",section:"settings",service:"common"},
 ]},
 {slug:"payment",en:"Payments",bn:"পেমেন্ট",items:[
  {slug:"payment-methods",en:"Payment methods",bn:"পেমেন্ট মাধ্যম",section:"gateways",service:"payments"},
  {slug:"devices",en:"Devices",bn:"ডিভাইস",section:"devices",service:"common"},
  {slug:"checkout",en:"Checkout appearance",bn:"চেকআউট ডিজাইন",section:"checkout-themes",service:"payments"},
 ]},
 {slug:"ai",en:"AI & channels",bn:"AI ও চ্যানেল",items:[
  {slug:"ai",en:"AI assistant",bn:"AI সহকারী",section:"ai-agent",service:"ai"},
  {slug:"knowledge",en:"Knowledge base",bn:"নলেজ বেস",section:"knowledge",service:"ai"},
  {slug:"channels",en:"Channels",bn:"চ্যানেল",section:"channels",service:"ai"},
  {slug:"website",en:"Website chat",bn:"ওয়েবসাইট চ্যাট",section:"website",service:"ai"},
  {slug:"comment-automation",en:"Comment automation",bn:"কমেন্ট অটোমেশন",section:"comments",service:"ai"},
  {slug:"ai-selling",en:"AI selling",bn:"AI দিয়ে বিক্রি",section:"ai-agent",service:"fulfilment"},
 ]},
 {slug:"team",en:"Team",bn:"টিম",items:[
  {slug:"team",en:"Team management",bn:"টিম পরিচালনা",section:"team",service:"common"},
  {slug:"team/groups",en:"Permission groups",bn:"অনুমতি গ্রুপ",section:"team",service:"common"},
 ]},
 {slug:"developers",en:"Developers",bn:"ডেভেলপার",items:[
  {slug:"api-keys",en:"API keys",bn:"API Keys",section:"developers",service:"payments"},
  {slug:"webhooks",en:"Webhooks & alerts",bn:"ওয়েবহুক ও অ্যালার্ট",section:"webhooks",service:"payments"},
  {slug:"integrations",en:"Integrations",bn:"ইন্টিগ্রেশন",section:"integrations",service:"payments"},
  {slug:"integrations/courier",en:"Courier credentials",bn:"কুরিয়ারের সংযোগ",section:"integrations",service:"fulfilment"},
  {slug:"activity",en:"Activity logs",bn:"কার্যক্রমের ইতিহাস",section:"events",service:"common"},
  {slug:"api-docs",en:"API documentation",bn:"API নির্দেশনা",section:"api-docs",service:"payments",external:true},
 ]},
 {slug:"billing",en:"Billing & help",bn:"বিলিং ও সহায়তা",items:[
  {slug:"billing",en:"Billing & usage",bn:"বিলিং ও ব্যবহার",section:"billing",service:"common"},
  {slug:"help",en:"Help & feedback",bn:"সহায়তা ও মতামত",section:"help",service:"common"},
  {slug:"help/videos",en:"Video tutorials",bn:"ভিডিও টিউটোরিয়াল",section:"help",service:"common"},
  {slug:"help/feedback",en:"Submit feedback",bn:"মতামত পাঠান",section:"help",service:"common"},
 ]},
];
export type UnifiedDestination={section:SectionKey;service:Service;detailId?:string;kind?:"inbox"|"channels"|"devices"|"mixed-devices"|"business-profile"|"settings-index"|"account-devices"|"team-groups"|"member-channel-scopes"|"help-videos"|"channel-settings"|"courier-integrations"|"product-photos"|"ai-selling"|"ai-payment-review"|"payment-receipts"|"payment-pending"};
const financialRecordId=/^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i;
const financialDetailPrefixes={
 payments:"/payments/transactions",incoming:"/sms-data",gateways:"/settings/payment-methods",
 devices:"/settings/devices",webhooks:"/settings/webhooks",events:"/settings/activity",
 deliveries:"/settings/webhooks",customers:"/customers/financial",invoices:"/invoices",
 "payment-links":"/payments/links",refunds:"/payments/refunds",
} as const;
export type UnifiedFinancialResource=keyof typeof financialDetailPrefixes;
export function unifiedFinancialDetailPath(resource:UnifiedFinancialResource,id:string):string|null{
 return financialRecordId.test(id)?`${financialDetailPrefixes[resource]}/${id}`:null;
}
export function isUnifiedFinancialDetailPath(path:string):boolean{
 return Object.values(financialDetailPrefixes).some(prefix=>path.startsWith(prefix+"/")&&financialRecordId.test(path.slice(prefix.length+1)));
}

function financialDetail(root:UnifiedRoot,view:readonly string[]):UnifiedDestination|null{
 const id=view.at(-1);
 if(!id||!financialRecordId.test(id))return null;
 const group=view.length===2?view[0]:"";
 const sections:Partial<Record<UnifiedRoot,Record<string,SectionKey>>>= {
  payments:{"":"transactions",transactions:"transactions",links:"payment-links",refunds:"refunds"},
  "sms-data":{"":"incoming"},invoices:{"":"invoices"},
  customers:{financial:"customers"},
  settings:{"payment-methods":"gateways",devices:"devices",webhooks:"webhooks",activity:"events"},
 };
 const byGroup=sections[root];
 if(!byGroup||!Object.hasOwn(byGroup,group))return null;
 return {section:byGroup[group],service:"payments",detailId:id};
}
export const unifiedSectionPaths:Partial<Record<SectionKey,string>>={
 overview:"/dashboard",inbox:"/inbox",comments:"/inbox/comments","saved-replies":"/inbox/saved-replies",tickets:"/inbox/tickets",
 orders:"/orders",products:"/catalog/products",inventory:"/catalog/products",shipping:"/orders/delivery",returns:"/orders/returns",coupons:"/catalog/coupons",
 transactions:"/payments", "payment-links":"/payments/links",requests:"/payments/links",invoices:"/invoices",refunds:"/payments/refunds",incoming:"/sms-data",reconciliation:"/payments/reconciliation",
 customers:"/customers",contacts:"/customers",leads:"/customers/leads","follow-ups":"/customers/follow-ups",broadcasts:"/customers/broadcasts",bookings:"/customers/bookings",posts:"/customers/campaigns/posts",
 reports:"/reports",settings:"/settings",gateways:"/settings/payment-methods",devices:"/settings/devices",
 store:"/settings/business","checkout-themes":"/settings/checkout",developers:"/settings/api-keys",webhooks:"/settings/webhooks",
 integrations:"/settings/integrations",events:"/settings/activity",team:"/settings/team",billing:"/settings/billing",
 help:"/settings/help",channels:"/settings/channels",website:"/settings/website",
 "ai-agent":"/settings/ai",knowledge:"/settings/knowledge",
};
export function unifiedSectionHref(section:SectionKey,service:Service):string|null{
 if(section==="overview")return "/dashboard";
 if(section==="customers"||section==="contacts")return "/customers";
 if(section==="reports")return "/reports";
 if(section==="settings")return "/settings";
 if(section==="billing")return "/settings/billing";
 if(section==="comments"&&service==="ai")return "/inbox/comments";
 return unifiedSectionPaths[section]??null;
}
export function enabledUnifiedService(mode:BusinessMode,service:"ai"|"payments"|"common"|"fulfilment"){
 // Orders, stock, delivery and courier tools belong to AI/Both businesses; the pure Payment Gateway has none of them.
 if(service==="fulfilment")return mode==="ai"||mode==="both";
 return mode!=="off"&&(service==="common"||mode==="both"||(service==="ai"?mode==="ai":mode==="commerce"));
}
export function unifiedDestination(mode:BusinessMode,root:UnifiedRoot,view:readonly string[]):UnifiedDestination|null{
 if(mode==="off")return null;
 if(mode==="commerce"&&(root==="orders"||root==="catalog"||(root==="settings"&&view.join("/")==="integrations/courier")||(root==="reports"&&view[0]==="orders")))return null;
 // The website channel is part of the canonical Channels tree, not a
 // financial UUID detail or a second Store. Keep the former one-level link
 // working while merchant bookmarks move to /settings/channels/website.
 if(root==="settings"&&view.length===2&&view[0]==="channels"&&view[1]==="website")
  return mode==="commerce"?null:{section:"website",service:"ai"};
 if(root==="settings"&&view.length===2&&view[0]==="channels"&&financialRecordId.test(view[1]))
  return mode==="commerce"?null:{section:"channels",service:"ai",kind:"channel-settings",detailId:view[1]};
 if(root==="settings"&&view.length===2&&view[0]==="integrations"&&view[1]==="courier")
  return {section:"integrations",service:mode==="ai"?"ai":"payments",kind:"courier-integrations"};
 // The dedicated feedback deep link reuses the authenticated, durable help
 // ticket source. It must not be mistaken for a financial record detail.
 if(root==="settings"&&view.length===2&&view[0]==="help"&&view[1]==="feedback")
  return {section:"help",service:mode==="ai"?"ai":"payments"};
 if(root==="settings"&&view.length===2&&view[0]==="account"&&view[1]==="devices")
  return {section:"settings",service:mode==="ai"?"ai":"payments",kind:"account-devices"};
 if(root==="settings"&&view.length===2&&view[0]==="help"&&view[1]==="videos")
  return {section:"help",service:mode==="ai"?"ai":"payments",kind:"help-videos"};
 if(root==="settings"&&view.length===2&&view[0]==="team"&&view[1]==="scopes")
  return mode==="commerce"?null:{section:"team",service:"ai",kind:"member-channel-scopes"};
 if(root==="settings"&&view.length===2&&view[0]==="team"&&view[1]==="groups")
  return {section:"team",service:mode==="ai"?"ai":"payments",kind:"team-groups"};
 // The campaign post editor has a canonical nested destination as well as
 // the pre-existing /customers/posts entry. Neither path sends or publishes.
 if(root==="customers"&&view.length===2&&view[0]==="campaigns"&&view[1]==="posts")
  return mode==="commerce"?null:{section:"posts",service:"ai"};
 // Catalog sync is a real subview, not an arbitrary two-part financial record.
 if(root==="catalog"&&view.length===2&&view[0]==="products"&&view[1]==="sync")
  return {section:"products",service:mode==="ai"?"ai":"payments"};
 if(root==="catalog"&&view.length===2&&view[0]==="products"&&view[1]==="photos")
  return {section:"products",service:mode==="ai"?"ai":"payments",kind:"product-photos"};
 // Only explicitly mapped, UUID-shaped finance details may have two segments.
 // The selected business and financial realm are still resolved by the server.
 if(view.length>1||view.length===1&&financialRecordId.test(view[0])){
  if(mode==="ai"||view.length>2)return null;
  return financialDetail(root,view);
 }
 const part=view[0]??"";
 const payments=mode!=="ai";
 const defaultService:Service=payments?"payments":"ai";
 const main:Record<Exclude<UnifiedRoot,"settings">,Record<string,UnifiedDestination>>={
  dashboard:{"":{section:"overview",service:defaultService}},
  inbox:{"":{section:"inbox",service:"ai",kind:"inbox"},comments:{section:"comments",service:"ai"},"saved-replies":{section:"saved-replies",service:"ai"},tickets:{section:"tickets",service:"ai"},"agent-desk":{section:"ai-agent",service:"ai"}},
  orders:{"":{section:"orders",service:payments?"payments":"ai"},scan:{section:"orders",service:payments?"payments":"ai"},"to-chase":{section:"orders",service:payments?"payments":"ai"},delivery:{section:"shipping",service:defaultService},courier:{section:"shipping",service:defaultService},returns:{section:"returns",service:defaultService},"payment-review":{section:"orders",service:payments?"payments":"ai",kind:"ai-payment-review"}},
  catalog:{"":{section:"products",service:payments?"payments":"ai"},products:{section:"products",service:payments?"payments":"ai"},services:{section:"products",service:payments?"payments":"ai"},inventory:{section:"inventory",service:defaultService},coupons:{section:"coupons",service:defaultService}},
  payments:{"":{section:"transactions",service:"payments"},transactions:{section:"transactions",service:"payments"},links:{section:"payment-links",service:"payments"},refunds:{section:"refunds",service:"payments"},receipts:{section:"transactions",service:"payments",kind:"payment-receipts"},pending:{section:"transactions",service:"payments",kind:"payment-pending"},reconciliation:{section:"reconciliation",service:"payments"}},
  "sms-data":{"":{section:"incoming",service:"payments"}},
  invoices:{"":{section:"invoices",service:"payments"}},
  customers:{financial:{section:"customers",service:"payments"},"":{section:payments?"customers":"contacts",service:defaultService},leads:{section:"leads",service:"ai"},"follow-ups":{section:"follow-ups",service:"ai"},broadcasts:{section:"broadcasts",service:"ai"},bookings:{section:"bookings",service:"ai"},posts:{section:"posts",service:"ai"}},
  reports:{"":{section:"reports",service:defaultService},orders:{section:"reports",service:defaultService},payments:{section:"reports",service:"payments"},ai:{section:"reports",service:"ai"}},
 };
 let destination:UnifiedDestination|undefined;
 if(root==="settings"){
  if(!part)return {section:"settings",service:defaultService,kind:"settings-index"};
  if(part==="apps")return payments?{section:"apps",service:"payments"}:null;
  const setting=unifiedSettings.flatMap(g=>g.items).find(item=>item.slug===part);
  if(!setting||setting.external)return null;
  destination={section:setting.section,service:setting.service==="common"||setting.service==="fulfilment"?defaultService:setting.service};
  if(part==="business"&&mode==="ai")destination.kind="business-profile";
  if(part==="channels")destination.kind="channels";
  if(part==="ai-selling"){if(mode==="commerce")return null;destination.kind="ai-selling";}
  if(part==="devices"&&mode==="ai")destination.kind="devices";
  if(part==="devices"&&mode==="both")destination.kind="mixed-devices";
 }else{
  // URL segments are untrusted keys. Inherited Object properties are not routes.
  if(!Object.hasOwn(main,root)||!Object.hasOwn(main[root],part))return null;
  destination=main[root][part];
 }
 if(!destination)return null;
 if(destination.service==="payments"&&!payments)return null;
 if(destination.service==="ai"&&mode==="commerce")return null;
 return destination;
}
