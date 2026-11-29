<?php
declare(strict_types=1);
// Briofold PHP SDK (Briofold Phase 12c): one dependency-free file shared by the store plugins
// (WHMCS, WiseCP, Easy Digital Downloads, Blesta, OpenCart, ...). PHP 8.1+ with curl.
//
// Flow: createCheckout() → send the customer to the returned URL → Briofold signs webhooks →
// verifyWebhook() checks the signature and scope → confirmPaid() reads the authoritative state from the
// API. Only confirmPaid()'s answer may mark an order paid; a browser return never does.

namespace Briofold;

final class BriofoldException extends \RuntimeException {}

final class Client
{
    /** @var callable(string,string,array,?string):array{0:int,1:string} */
    private $transport;

    public function __construct(
        private string $apiOrigin,
        private string $apiKey,
        private string $workspace,
        private string $environment,
        private string $webhookSecret,
        private string $checkoutOrigin,
        ?callable $transport = null
    ) {
        foreach ([$apiOrigin, $checkoutOrigin] as $o) {
            $u = parse_url($o);
            if (($u['scheme'] ?? '') !== 'https' || empty($u['host']) || isset($u['user']) || isset($u['query']) || !in_array($u['path'] ?? '', ['', '/'], true)) {
                throw new BriofoldException('HTTPS origin required');
            }
        }
        if (!in_array($environment, ['sandbox', 'live'], true) || !preg_match('/^[0-9a-f-]{36}$/', $workspace) || strlen($webhookSecret) < 32 || strlen($apiKey) < 16) {
            throw new BriofoldException('Briofold configuration incomplete');
        }
        $this->apiOrigin = rtrim($apiOrigin, '/');
        $this->checkoutOrigin = rtrim($checkoutOrigin, '/');
        $this->transport = $transport ?? [self::class, 'curl'];
    }

    /** @return array{0:int,1:string} */
    public static function curl(string $method, string $url, array $headers, ?string $body): array
    {
        $h = [];
        foreach ($headers as $k => $v) $h[] = $k . ': ' . $v;
        $c = curl_init($url);
        curl_setopt_array($c, [CURLOPT_CUSTOMREQUEST => $method, CURLOPT_RETURNTRANSFER => true, CURLOPT_FOLLOWLOCATION => false,
            CURLOPT_TIMEOUT => 15, CURLOPT_HTTPHEADER => $h, CURLOPT_PROTOCOLS => CURLPROTO_HTTPS]);
        if ($body !== null) curl_setopt($c, CURLOPT_POSTFIELDS, $body);
        $raw = curl_exec($c);
        $code = (int)curl_getinfo($c, CURLINFO_RESPONSE_CODE);
        curl_close($c);
        if (!is_string($raw)) throw new BriofoldException('Briofold API unreachable');
        return [$code, $raw];
    }

    private function api(string $method, string $path, ?array $body = null, string $idempotency = ''): array
    {
        $headers = ['Authorization' => 'Bearer ' . $this->apiKey, 'Accept' => 'application/json'];
        if ($body !== null) $headers['Content-Type'] = 'application/json';
        if ($idempotency !== '') $headers['Idempotency-Key'] = $idempotency;
        [$code, $raw] = ($this->transport)($method, $this->apiOrigin . $path . '?environment=' . $this->environment, $headers,
            $body === null ? null : json_encode($body, JSON_THROW_ON_ERROR));
        if ($code < 200 || $code >= 300 || strlen($raw) > 65536) throw new BriofoldException('Briofold API outcome unconfirmed');
        $out = json_decode($raw, true, 32, JSON_THROW_ON_ERROR);
        if (!is_array($out)) throw new BriofoldException('Briofold API answer unreadable');
        return $out;
    }

    /** Amount in Taka (string or number, two decimals at most) to paisa, without floating point. */
    public static function minor(string|int|float $amount): int
    {
        $s = is_float($amount) ? number_format($amount, 2, '.', '') : trim((string)$amount);
        if (!preg_match('/^(\d{1,10})(?:\.(\d{1,2}))?$/', $s, $m)) throw new BriofoldException('Invalid amount');
        return (int)$m[1] * 100 + (int)str_pad($m[2] ?? '', 2, '0');
    }

    /** Creates (or, with the same key, returns again) a BDT checkout and answers its page. */
    public function createCheckout(string $reference, int $amountMinor, string $redirectUrl, string $cancelUrl, string $idempotencyKey): string
    {
        if (!preg_match('/^[A-Za-z0-9._:-]{1,64}$/', $reference) || $amountMinor <= 0) throw new BriofoldException('Invalid checkout');
        $r = $this->api('POST', '/v1/workspaces/' . $this->workspace . '/payment-intents', ['merchant_reference' => $reference,
            'amount_minor' => $amountMinor, 'currency' => 'BDT', 'expires_in_minutes' => 30, 'redirect_url' => $redirectUrl, 'cancel_url' => $cancelUrl],
            $idempotencyKey);
        $token = $r['checkout_token'] ?? '';
        if (!is_string($token) || !preg_match('/^[A-Za-z0-9_-]{43}$/', $token)) throw new BriofoldException('Checkout unavailable');
        return $this->checkoutOrigin . '/bn/checkout/' . $token;
    }

    /** Checks signature, time, scope and fields of a webhook; answers the event. */
    public function verifyWebhook(string $raw, array $headers, ?int $now = null): array
    {
        if (strlen($raw) > 16384) throw new BriofoldException('Webhook too large');
        $h = array_change_key_case($headers, CASE_LOWER);
        $ts = (string)($h['x-briofold-timestamp'] ?? '');
        if (!ctype_digit($ts) || abs(($now ?? time()) - (int)$ts) > 300) throw new BriofoldException('Timestamp rejected');
        $sig = 'v1=' . hash_hmac('sha256', $ts . '.' . $raw, $this->webhookSecret);
        if (!hash_equals($sig, (string)($h['x-briofold-signature'] ?? '')) || !hash_equals(substr(hash('sha256', $this->webhookSecret), 0, 16), (string)($h['x-briofold-key-id'] ?? ''))) {
            throw new BriofoldException('Signature rejected');
        }
        $e = json_decode($raw, true, 32, JSON_THROW_ON_ERROR);
        $d = $e['data'] ?? [];
        $type = $e['type'] ?? '';
        if (($e['id'] ?? '') !== ($h['x-briofold-event-id'] ?? null) || ($e['delivery_id'] ?? '') !== ($h['x-briofold-delivery-id'] ?? null)
            || ($e['workspace_id'] ?? '') !== $this->workspace || ($e['environment'] ?? '') !== $this->environment || ($e['schema_version'] ?? 0) !== 1
            || !in_array($type, ['payment.verified', 'payment.confirmed'], true)) {
            throw new BriofoldException('Scope rejected');
        }
        $ids = [$e['id'], $e['delivery_id'], $type === 'payment.verified' ? ($d['payment_id'] ?? '') : ($d['payment_intent_id'] ?? '')];
        foreach ($ids as $id) if (!is_string($id) || !preg_match('/^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/', $id)) throw new BriofoldException('Identifier rejected');
        if (!is_int($d['amount_minor'] ?? null) || $d['amount_minor'] <= 0 || ($d['currency'] ?? '') !== 'BDT' || !is_string($d['merchant_reference'] ?? null)) throw new BriofoldException('Payment fields rejected');
        if ($type === 'payment.verified' && ($d['verification_status'] ?? '') !== 'verified') throw new BriofoldException('Payment fields rejected');
        if ($type === 'payment.confirmed' && (($d['status'] ?? '') !== 'COMPLETED' || !in_array($d['confirmation'] ?? '', ['provider_api', 'shop_receipt'], true))) throw new BriofoldException('Payment fields rejected');
        return $e;
    }

    /**
     * Reads the authoritative state behind a verified webhook event. Answers reference, amount and a
     * transaction id to record (SMS payment id, or the checkout id for API/receipt payments).
     * @return array{reference:string,amount_minor:int,transaction_id:string}
     */
    public function confirmPaid(array $event): array
    {
        $d = $event['data'];
        if ($event['type'] === 'payment.verified') {
            $rows = $this->api('GET', '/v1/workspaces/' . $this->workspace . '/operations/payments/' . $d['payment_id'])['items'] ?? [];
            $row = is_array($rows) && count($rows) === 1 ? $rows[0] : [];
            if (($row['id'] ?? '') !== $d['payment_id'] || ($row['merchant_reference'] ?? '') !== $d['merchant_reference']
                || (int)($row['verified_amount_minor'] ?? 0) !== $d['amount_minor'] || ($row['currency'] ?? '') !== 'BDT') {
                throw new BriofoldException('Payment query mismatch');
            }
            return ['reference' => $d['merchant_reference'], 'amount_minor' => $d['amount_minor'], 'transaction_id' => $d['payment_id']];
        }
        $i = $this->api('GET', '/v1/workspaces/' . $this->workspace . '/payment-intents/' . $d['payment_intent_id']);
        if (($i['id'] ?? '') !== $d['payment_intent_id'] || ($i['merchant_reference'] ?? '') !== $d['merchant_reference']
            || (int)($i['amount_minor'] ?? 0) !== $d['amount_minor'] || ($i['currency'] ?? '') !== 'BDT' || ($i['state'] ?? '') !== 'completed') {
            throw new BriofoldException('Checkout query mismatch');
        }
        return ['reference' => $d['merchant_reference'], 'amount_minor' => $d['amount_minor'], 'transaction_id' => $d['payment_intent_id']];
    }
}
