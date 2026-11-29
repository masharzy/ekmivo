<?php
// Briofold webhook receiver for WHMCS (Briofold Phase 12c). Accepts payment.verified (SMS match) and
// payment.confirmed (provider API or shop-confirmed receipt), only after reading the payment back.
require_once __DIR__ . '/../../../init.php';
require_once __DIR__ . '/../../../includes/gatewayfunctions.php';
require_once __DIR__ . '/../../../includes/invoicefunctions.php';
require_once __DIR__ . '/../briofold/Briofold.php';

$gateway = getGatewayVariables('briofold');
if (empty($gateway['type'])) { http_response_code(503); exit; }
$raw = (string)file_get_contents('php://input');
$headers = function_exists('getallheaders') ? (array)getallheaders() : [];
try {
    $client = new \Briofold\Client((string)$gateway['apiOrigin'], (string)$gateway['apiKey'], (string)$gateway['workspace'],
        (string)$gateway['environment'], (string)$gateway['webhookSecret'], (string)$gateway['checkoutOrigin']);
    $event = $client->verifyWebhook($raw, $headers);
    $paid = $client->confirmPaid($event);
    if (!preg_match('/^WHMCS-([1-9][0-9]*)-([1-9][0-9]*)$/', $paid['reference'], $m) || (int)$m[2] !== $paid['amount_minor']) {
        http_response_code(200); echo 'ignored: not a WHMCS checkout'; exit; // another store on the same business
    }
    $invoiceId = checkCbInvoiceID((int)$m[1], $gateway['name']);
    $invoice = localAPI('GetInvoice', ['invoiceid' => $invoiceId]);
    $balance = \Briofold\Client::minor(number_format((float)($invoice['balance'] ?? 0), 2, '.', ''));
    if (($invoice['status'] ?? '') === 'Paid') { http_response_code(200); echo 'already paid'; exit; }
    if ($balance !== $paid['amount_minor']) {
        logTransaction($gateway['name'], ['reference' => $paid['reference'], 'reason' => 'invoice balance changed'], 'Review');
        http_response_code(409); exit;
    }
    checkCbTransID($paid['transaction_id']);
    addInvoicePayment($invoiceId, $paid['transaction_id'], number_format($paid['amount_minor'] / 100, 2, '.', ''), 0, 'briofold');
    logTransaction($gateway['name'], ['reference' => $paid['reference'], 'type' => $event['type']], 'Success');
    http_response_code(200); echo 'ok';
} catch (\Throwable $e) {
    logTransaction($gateway['name'] ?? 'briofold', ['error' => get_class($e)], 'Failure');
    http_response_code(503);
}
