# WHMCS gateway module (Briofold)

Source implementation, not live-tested in WHMCS. PHP 8.1+ with curl. Copy `modules/` into the WHMCS root.

1. Setup → Payments → Payment Gateways → activate **Briofold**. Fill API origin, checkout origin, business (workspace) ID, environment, an API key with `payments:write` and `payments:read`, and the webhook signing secret.
2. In Briofold, add the webhook endpoint `https://YOUR-WHMCS/modules/gateways/callback/briofold.php`, and turn on "Webhooks for API and receipt payments" for it (Gateways page) so API and receipt payments reach WHMCS too.
3. Invoices must be in BDT. The invoice page shows a Pay button to the Briofold checkout. The reference is `WHMCS-<invoice>-<amount in paisa>`, so a changed total gets a new checkout.

An invoice is marked paid only by the webhook: signature, time and scope are checked, the payment is read back from the Briofold API, the invoice balance must equal the paid amount, and the transaction id is recorded once (`checkCbTransID`). A browser return never marks anything paid. The SDK file `modules/gateways/briofold/Briofold.php` is a copy of `integrations/php-sdk/Briofold.php`.
