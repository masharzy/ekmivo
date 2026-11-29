<?php
declare(strict_types=1);
// php integrations/woocommerce/verify-test.php — checks both webhook verifiers without WordPress.
require __DIR__ . '/verify.php';
$secret = str_repeat('s', 40); $ws = 'aaaaaaaa-0000-4000-8000-000000000001'; $now = 1764460800;
$ev = '11111111-1111-4111-8111-111111111111'; $dl = '22222222-2222-4222-8222-222222222222';
function signed(array $body, string $secret, int $ts): array {
    $raw = json_encode($body);
    return [$raw, ['X-Briofold-Timestamp' => (string)$ts, 'X-Briofold-Signature' => 'v1=' . hash_hmac('sha256', $ts . '.' . $raw, $secret),
        'X-Briofold-Key-Id' => substr(hash('sha256', $secret), 0, 16), 'X-Briofold-Event-Id' => $body['id'], 'X-Briofold-Delivery-Id' => $body['delivery_id']]];
}
$body = ['id' => $ev, 'delivery_id' => $dl, 'type' => 'payment.confirmed', 'schema_version' => 1, 'workspace_id' => $ws, 'environment' => 'live',
    'data' => ['payment_intent_id' => '33333333-3333-4333-8333-333333333333', 'merchant_reference' => 'WC-7', 'amount_minor' => 100000, 'currency' => 'BDT',
        'confirmation' => 'provider_api', 'provider' => 'bkash_api', 'status' => 'COMPLETED']];
$fails = 0;
$check = function (string $name, callable $f, bool $ok) use (&$fails) {
    try { $f(); $got = true; } catch (Throwable) { $got = false; }
    if ($got !== $ok) { $fails++; echo "FAIL $name\n"; } else { echo "ok $name\n"; }
};
[$raw, $h] = signed($body, $secret, $now);
$check('valid confirmed event', fn() => verifyBriofoldConfirmed($raw, $h, $secret, $ws, 'live', $now), true);
$check('routing by type', fn() => briofoldEventType($raw) === 'payment.confirmed' || throw new RuntimeException(), true);
$check('old verifier refuses the new type', fn() => verifyBriofold($raw, $h, $secret, $ws, 'live', $now), false);
$check('tampered body', fn() => verifyBriofoldConfirmed(str_replace('100000', '1', $raw), $h, $secret, $ws, 'live', $now), false);
$check('stale timestamp', fn() => verifyBriofoldConfirmed($raw, $h, $secret, $ws, 'live', $now + 301), false);
$check('other environment', fn() => verifyBriofoldConfirmed($raw, $h, $secret, $ws, 'sandbox', $now), false);
$bad = $body; $bad['data']['currency'] = 'USD'; [$r2, $h2] = signed($bad, $secret, $now);
$check('non-BDT refused', fn() => verifyBriofoldConfirmed($r2, $h2, $secret, $ws, 'live', $now), false);
$bad = $body; $bad['data']['confirmation'] = 'guess'; [$r3, $h3] = signed($bad, $secret, $now);
$check('unknown confirmation refused', fn() => verifyBriofoldConfirmed($r3, $h3, $secret, $ws, 'live', $now), false);
exit($fails ? 1 : 0);
