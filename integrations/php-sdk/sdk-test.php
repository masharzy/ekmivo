<?php
declare(strict_types=1);
// php integrations/php-sdk/sdk-test.php — the SDK against a fake Briofold API.
require __DIR__ . '/Briofold.php';
use Briofold\Client;
$secret = str_repeat('k', 40); $ws = 'aaaaaaaa-0000-4000-8000-000000000001'; $now = 1764460800;
$calls = [];
$intent = '33333333-3333-4333-8333-333333333333'; $state = 'completed';
$fake = function (string $m, string $url, array $h, ?string $b) use (&$calls, $intent, &$state) {
    $calls[] = [$m, $url, $h, $b];
    if ($m === 'POST' && str_contains($url, '/payment-intents?')) return [201, json_encode(['id' => $intent, 'checkout_token' => str_repeat('A', 43)])];
    if ($m === 'GET' && str_contains($url, '/payment-intents/' . $intent)) return [200, json_encode(['id' => $intent, 'merchant_reference' => 'WHMCS-9', 'amount_minor' => 150050, 'currency' => 'BDT', 'state' => $state])];
    if ($m === 'GET' && str_contains($url, '/operations/payments/')) return [200, json_encode(['items' => [['id' => '44444444-4444-4444-8444-444444444444', 'merchant_reference' => 'WHMCS-9', 'verified_amount_minor' => 150050, 'currency' => 'BDT']]])];
    return [404, '{}'];
};
$c = new Client('https://api.briofold.tech', 'bf_live_key_0123456789', $ws, 'live', $secret, 'https://briofold.tech', $fake);
$fails = 0;
function check(string $name, bool $ok): void { global $fails; echo ($ok ? 'ok ' : 'FAIL ') . $name . "\n"; if (!$ok) $fails++; }
function throws(callable $f): bool { try { $f(); return false; } catch (Throwable) { return true; } }
function signed(array $body, string $secret, int $ts): array {
    $raw = json_encode($body);
    return [$raw, ['X-Briofold-Timestamp' => (string)$ts, 'X-Briofold-Signature' => 'v1=' . hash_hmac('sha256', $ts . '.' . $raw, $secret),
        'X-Briofold-Key-Id' => substr(hash('sha256', $secret), 0, 16), 'X-Briofold-Event-Id' => $body['id'], 'X-Briofold-Delivery-Id' => $body['delivery_id']]];
}
check('minor from text', Client::minor('1500.5') === 150050 && Client::minor('12') === 1200 && Client::minor(1500.50) === 150050);
check('minor refuses junk', throws(fn() => Client::minor('1,500')) && throws(fn() => Client::minor('-3')));
$url = $c->createCheckout('WHMCS-9', 150050, 'https://shop.example/viewinvoice.php?id=9', 'https://shop.example/viewinvoice.php?id=9', 'whmcs-live-9');
check('checkout url', $url === 'https://briofold.tech/bn/checkout/' . str_repeat('A', 43));
$sent = json_decode($calls[0][3], true);
check('create body and key', $sent['amount_minor'] === 150050 && $sent['currency'] === 'BDT' && $calls[0][2]['Idempotency-Key'] === 'whmcs-live-9' && str_contains($calls[0][1], 'environment=live'));
$base = ['id' => '11111111-1111-4111-8111-111111111111', 'delivery_id' => '22222222-2222-4222-8222-222222222222', 'schema_version' => 1, 'workspace_id' => $ws, 'environment' => 'live'];
$conf = $base + ['type' => 'payment.confirmed', 'data' => ['payment_intent_id' => $intent, 'merchant_reference' => 'WHMCS-9', 'amount_minor' => 150050, 'currency' => 'BDT', 'confirmation' => 'shop_receipt', 'status' => 'COMPLETED']];
[$raw, $h] = signed($conf, $secret, $now);
$ev = $c->verifyWebhook($raw, $h, $now);
$paid = $c->confirmPaid($ev);
check('confirmed: paid after reading the checkout', $paid['transaction_id'] === $intent && $paid['amount_minor'] === 150050);
$state = 'awaiting_payment';
check('confirmed: refused if the checkout is not completed', throws(fn() => $c->confirmPaid($ev)));
$ver = $base + ['type' => 'payment.verified', 'data' => ['payment_id' => '44444444-4444-4444-8444-444444444444', 'merchant_reference' => 'WHMCS-9', 'amount_minor' => 150050, 'currency' => 'BDT', 'verification_status' => 'verified']];
[$raw2, $h2] = signed($ver, $secret, $now);
check('verified: paid after reading the payment', $c->confirmPaid($c->verifyWebhook($raw2, $h2, $now))['transaction_id'] === '44444444-4444-4444-8444-444444444444');
check('tampered body refused', throws(fn() => $c->verifyWebhook(str_replace('150050', '1', $raw), $h, $now)));
check('stale refused', throws(fn() => $c->verifyWebhook($raw, $h, $now + 400)));
$other = $base; $other['environment'] = 'sandbox'; [$r3, $h3] = signed($other + ['type' => 'payment.confirmed', 'data' => $conf['data']], $secret, $now);
check('other environment refused', throws(fn() => $c->verifyWebhook($r3, $h3, $now)));
[$r4, $h4] = signed($base + ['type' => 'payment.expired', 'data' => $conf['data']], $secret, $now);
check('other event types refused', throws(fn() => $c->verifyWebhook($r4, $h4, $now)));
check('http origin refused', throws(fn() => new Client('http://api.briofold.tech', 'bf_live_key_0123456789', $ws, 'live', $secret, 'https://briofold.tech', $fake)));
exit($fails ? 1 : 0);
