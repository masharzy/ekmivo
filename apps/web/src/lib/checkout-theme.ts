export const checkoutThemes=['official','gateway','receipt','studio','sheet','hero','rail','journal','dial','night'] as const;
export type CheckoutTheme=typeof checkoutThemes[number];
export const logoPositions=['top-left','top-center','top-right','beside-left','beside-right'] as const;
export type LogoPosition=typeof logoPositions[number];
// faq (Phase 12d, shown while BRIOFOLD_PAYMENT_GATEWAYS_ENABLED is on): the shop's own questions on the checkout.
export type CheckoutFaqItem={q:string;a:string};
export type CheckoutThemeConfig={theme:CheckoutTheme;store:{name:string;logo:string;size:number;radius:number;position:LogoPosition;invert:boolean};info:boolean;f:{name:boolean;email:boolean;addr:boolean;note:boolean};faq?:CheckoutFaqItem[]};
export const defaultCheckoutTheme=(name:string):CheckoutThemeConfig=>({theme:'official',store:{name,logo:'',size:40,radius:0,position:'beside-left',invert:false},info:true,f:{name:true,email:true,addr:false,note:false}});
export const FAQ_MAX=8,FAQ_Q_MAX=120,FAQ_A_MAX=600;
// Absent is valid (older settings). Questions are one line; answers may have line breaks, no other control characters.
export function validCheckoutFaq(value:unknown):value is CheckoutFaqItem[]|undefined{
 if(value===undefined)return true;
 if(!Array.isArray(value)||value.length>FAQ_MAX)return false;
 return value.every(x=>!!x&&typeof x==='object'&&Object.keys(x).every(k=>k==='q'||k==='a')&&typeof x.q==='string'&&typeof x.a==='string'
  &&x.q.trim().length>0&&x.q.length<=FAQ_Q_MAX&&x.a.trim().length>0&&x.a.length<=FAQ_A_MAX&&!/[\u0000-\u001f\u007f]/.test(x.q)&&!/[\u0000-\u0009\u000b-\u001f\u007f]/.test(x.a));
}
export function validCheckoutTheme(value:unknown):value is CheckoutThemeConfig{
 if(!value||typeof value!=='object')return false;const v=value as CheckoutThemeConfig;
 if(!validCheckoutFaq(v.faq))return false;
 return checkoutThemes.includes(v.theme)&&typeof v.info==='boolean'&&!!v.store&&typeof v.store.name==='string'&&v.store.name.trim().length>0&&v.store.name.length<=100&&!/[\u0000-\u001f]/.test(v.store.name)&&typeof v.store.logo==='string'&&v.store.logo.length<=1500000&&Number.isInteger(v.store.size)&&v.store.size>=24&&v.store.size<=96&&Number.isInteger(v.store.radius)&&v.store.radius>=0&&v.store.radius<=48&&logoPositions.includes(v.store.position)&&typeof v.store.invert==='boolean'&&!!v.f&&['name','email','addr','note'].every(k=>typeof v.f[k as keyof typeof v.f]==='boolean');
}
export function parseCheckoutTheme(raw?:string):CheckoutThemeConfig|null{try{const v=JSON.parse(raw||'null');return validCheckoutTheme(v)?v:null}catch{return null}}

// Missing, legacy or invalid saved settings use the same Official renderer as the editor.
export function resolveCheckoutTheme(raw:string|undefined,name:string,logo=""):CheckoutThemeConfig{
 const saved=parseCheckoutTheme(raw);
 if(saved)return saved;
 const fallback=defaultCheckoutTheme(name);
 return {...fallback,store:{...fallback.store,logo}};
}
