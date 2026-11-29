# Tutor LMS gateway (Briofold)

`tutor-briofold/` is UddoktaPay's MIT-licensed Tutor LMS gateway (https://github.com/uddoktapay/tutor-uddoktapay), rebranded for Briofold and changed where Briofold differs. The original copyright stays in `LICENSE`. Source implementation, not live-tested in WordPress.

What changed:
- Name, text domain, links and settings default (`https://api.briofold.tech/api`). Talks to Briofold's UddoktaPay-compatible API (`BRIOFOLD_UDDOKTAPAY_COMPAT_ENABLED`), with a normal Briofold API key.
- Briofold does not add `invoice_id` to the return URL, so the return carries `briofold_order`; the invoice id saved at creation is looked up from it.
- A Briofold webhook (`payment.verified` or `payment.confirmed`, the latter switched on per endpoint on the Gateways page) is accepted as a trigger only: its `data.payment_intent_id` is verified with the API before anything is marked paid.
- Briofold keeps the customer's TrxID private, so the invoice id is the transaction id. The verified invoice must be the one asked about.
- No composer step: a small autoloader is built in.

Install: zip `tutor-briofold/`, upload as a WordPress plugin, enable "Briofold" in Tutor LMS → Settings → Payment, paste the API key. Optionally add the Tutor webhook URL as a Briofold webhook endpoint so payments are recorded even if the customer closes the browser.
