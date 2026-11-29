import re
base=open('themed-checkout.css').read(); gwcss=open('gateway-checkout.css').read(); mod=open('checkout-gateway-notes.module.css').read()
mod=re.sub(r':global\((\.[a-z-]+)\)',r'\1',mod)
for c in ['notes','lines','row','pay','tip','warn','off','ok']: mod=re.sub(r'\.'+c+r'(?![a-z-])','.cgn-'+c,mod)
css=base+gwcss+mod+"body{margin:0}*,*::before,*::after{animation:none!important;transition:none!important}"
def notes(skin,closed=False):
    if closed: return f'<div class="cgn-notes" data-skin="{skin}"><p class="cgn-warn" role="alert">Closed now. Open again from 08:00.</p></div>'
    return f'<div class="cgn-notes" data-skin="{skin}"><dl class="cgn-lines"><div class="cgn-row"><dt>Order</dt><dd>৳1,000</dd></div><div class="cgn-row"><dt>Gateway charge</dt><dd>+ ৳20</dd></div><div class="cgn-row cgn-pay"><dt>You send</dt><dd>৳1,020</dd></div></dl><p class="cgn-tip">Use "Cash Out" in your app. This is an agent number.</p><p class="cgn-warn">Payments to this number are confirmed only with the TrxID. After sending, enter the TrxID below.</p></div>'
icon='<span class="pm"><img src="file:///home/claude/ekmivo/apps/web/public/payment-assets/bkash-icon.png" alt=""></span>'
def themed(th):
    official=th=='official'; cls='tk of of-bkash' if official else 'tk tk-'+('railx' if th=='rail' else th)
    style='--lgs:40px;--lgr:10px;'+('--pc:#E2136E;--p2:#A6104F' if official else '')
    mark='<div class="tk-mk">E</div>'; ident='<div class="tk-mi"><b>Ekmivo</b><span class="tk-ref">Order 7F3A</span></div>'; total='<div class="tk-amt"><small>Total</small>৳1,000</div>'
    head=f'<header class="of-hd"><span class="of-chip">{icon}<b>bKash</b></span><div class="of-mr">{mark}{ident}</div>{total}</header>' if official else f'<aside class="tk-side"><div class="tk-brand-row">{mark}{ident}</div>{total}</aside>'
    main=f'<div class="tk-main"><div class="tk-pg"><i class="on"></i><i class="on"></i><i class="on"></i></div><div class="tk-prov">{icon}bKash</div><h2 class="tk-h">Send ৳1,020 on bKash</h2>{notes("themed")}<div class="tk-box"><div><small>Send to this number</small><strong>01XXXXXXX42</strong></div><button class="tk-cp" type="button">Copy</button></div><p class="tk-pw">Powered by <b>briofold</b></p></div>'
    return f'<div class="checkout-theme-surface"><main class="{cls}" style="{style}" data-step="waiting">{"" if official else "<div class=tk-bg></div>"}<section class="tk-card">{head}{main}</section></main></div>'
def gateway(layout):
    w='ng dark' if layout=='ng' else 'bk'; name='Nagad' if layout=='ng' else 'bKash'; body='ng-bd' if layout=='ng' else 'bk-body'
    return f'<div class="gw"><div class="{w}"><div class="{body}" style="padding-top:28px"><h3>Cash Out from your {name} app</h3><div class="box"><div><small>Send to this number</small><strong class="num">01XXXXXXX42</strong></div></div>{notes("gateway")}</div></div></div>'
pages={th:themed(th) for th in ['official','receipt','studio','sheet','hero','rail','journal','dial','night']}
pages['gateway-bkash']=gateway('bk'); pages['gateway-nagad']=gateway('ng')
pages['night-closed']=themed('night').replace(notes("themed"),notes("themed",True))
pages['gateway-pick']=f'<div class="gw"><div class="gw-sw" style="padding:20px"><h3>Choose how to pay</h3>{notes("gateway")}{notes("gateway",True)}</div></div>'
for k,v in pages.items(): open(f'/tmp/shots/{k}.html','w').write(f'<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><style>{css}</style></head><body>{v}</body></html>')
