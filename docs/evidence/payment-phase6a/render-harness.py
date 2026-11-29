import re,glob,sys
root=sys.argv[1]
css=""
for f in ["components/dashboard-reference.css","components/reference-adapters.css","app/dashboard-v2.css","app/dashboard-pass2.css","app/dashboard-refinement.css","app/pg09-operations.css","app/dashboard-shell-v3.css","components/payment-receipts.css"]:
    css+=open(root+f).read()+"\n"
mod=open(root+"components/settings-page.module.css").read()
for c in ["page","list","row","mark","text","end","body","hint","toggle","foot","field","grid2"]:
    mod=re.sub(r'\.'+c+r'(?![a-z0-9-])','.sp-'+c,mod)
css+=mod+"body{margin:0;font-family:system-ui,sans-serif;background:#fafafa}*{animation:none!important;transition:none!important}"
def page(body): return f'<!doctype html><html data-theme="light"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><style>{css}</style></head><body><div class="ref-dashboard" style="padding:12px">{body}</div></body></html>'
pending='''<div class="opw-workbench rc-page"><header class="opw-header"><div><h1>Pending</h1><p>Money that came in but did not fit a checkout exactly. Check your account, then accept it for an order or reject it.</p></div></header>
<div class="opw-record-card"><div class="ref-table-tools"><form><input placeholder="Order reference or number ending…"></form><select class="rc-filter"><option>To decide</option></select></div>
<div class="opw-list-head"><div><span>3 payments</span></div></div><div class="opw-scroll rc-scroll"><table><thead><tr><th>Why</th><th>Order</th><th>Received</th><th class="opw-num">Came in</th><th class="opw-num">Due</th><th class="opw-num">Difference</th><th class="rc-actcol"></th></tr></thead><tbody>
<tr><td><span class="opw-status ekv3-status" data-tone="warning">Less than due</span><small class="rc-why">BKASH · …4242</small></td><td><span class="opw-reference">ORD-1042</span></td><td class="rc-when">29 Nov, 2:10 pm</td><td class="opw-num">BDT 950.00</td><td class="opw-num">BDT 1,000.00</td><td class="opw-num">− BDT 50.00</td><td class="rc-act"><button class="rc-btn pri">Accept</button><button class="rc-btn">Reject</button></td></tr>
<tr><td><span class="opw-status ekv3-status" data-tone="warning">Above auto-pending amount</span><small class="rc-why">NAGAD · …1180</small></td><td><span class="opw-reference">ORD-1043</span></td><td class="rc-when">29 Nov, 2:31 pm</td><td class="opw-num">BDT 12,000.00</td><td class="opw-num">BDT 12,000.00</td><td class="opw-num">BDT 0.00</td><td class="rc-act"><span class="rc-ask">Money is in your account?</span><button class="rc-btn pri">Yes</button><button class="rc-btn">No</button></td></tr>
<tr><td><span class="opw-status ekv3-status" data-tone="warning">Fits two checkouts</span><small class="rc-why">BKASH · …4242</small></td><td><select class="rc-filter"><option>Choose order…</option></select></td><td class="rc-when">29 Nov, 2:45 pm</td><td class="opw-num">BDT 500.00</td><td class="opw-num">—</td><td class="opw-num">—</td><td class="rc-act"><button class="rc-btn pri" disabled>Accept</button><button class="rc-btn">Reject</button></td></tr>
</tbody></table></div></div></div>'''
def row(name,sub,first=False):
    return f'<div class="sp-row"><span class="sp-mark">{name[0]}</span><span class="sp-text"><strong>{name}</strong><small>{sub}</small></span><span class="sp-end"><button class="ib">↑</button><button class="ib">↓</button><label class="sp-toggle"><input type="checkbox" checked>On</label><button class="ib">Edit</button><button class="ib">Duplicate</button><button class="ib" {"disabled" if first else ""}>Delete</button></span></div>'
gw=f'''<section class="ref-page sp-page"><div class="top"><h1>Gateways</h1><p>Each gateway is a wallet and number type with its own limits, charges, verification and hours.</p></div>
<div class="card"><div class="sp-list">{row("bKash","bKash · Personal · 2 numbers",True)}{row("bKash Agent","bKash · Agent · 1 numbers · TrxID",True)}{row("Nagad","Nagad · Personal · 0 numbers · closed now")}<div class="sp-row"><button class="ib pri">Add gateway</button></div></div></div>
<div class="card"><div class="sp-body"><h2>bKash · Personal</h2><div class="sp-foot"><button class="ib">General</button><button class="ib">Numbers</button><button class="ib pri">Verification</button><button class="ib">Advanced</button><button class="ib">Availability</button></div>
<label class="sp-field">Verification method<select><option>Sender number (automatic)</option></select></label><label class="sp-field">Payment window (minutes)<input placeholder="Checkout expiry"></label><p class="sp-hint">Empty uses the checkout's own expiry. It is never longer than the checkout.</p>
<div class="sp-grid2"><label class="sp-field">Underpaid tolerance (৳)<input placeholder="0"></label><label class="sp-field">Overpaid tolerance (৳)<input value="10"></label></div>
<label class="sp-toggle"><input type="checkbox" checked>Send mismatches to Pending</label><label class="sp-field">Auto-pending above (৳)<input placeholder="Off"></label>
<label class="sp-toggle"><input type="checkbox" checked>Pause payments during set hours</label><div class="sp-grid2"><label class="sp-field">From (Dhaka time)<input type="time" value="23:00"></label><label class="sp-field">Until<input type="time" value="07:00"></label></div>
<div class="sp-foot"><button class="ib pri">Save</button><button class="ib">Close</button></div></div></div></section>'''
open('/tmp/dash/pending.html','w').write(page(pending)); open('/tmp/dash/gateways.html','w').write(page(gw))
