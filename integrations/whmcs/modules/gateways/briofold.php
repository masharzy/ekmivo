<?php
// Briofold payment gateway for WHMCS (Briofold Phase 12c). Source implementation, not live-tested in WHMCS.
// Customers pay on the Briofold checkout (bKash, Nagad, Rocket, banks, API gateways). WHMCS marks an invoice
// paid only from the signed webhook, after the SDK has read the payment back from the Briofold API.
if (!defined('WHMCS')) die('This file cannot be accessed directly');
require_once __DIR__ . '/briofold/Briofold.php';

function briofold_MetaData(): array
{
    return ['DisplayName' => 'Briofold', 'APIVersion' => '1.1', 'DisableLocalCreditCardInput' => true, 'TokenisedStorage' => false];
}

function briofold_config(): array
{
    return [
        'FriendlyName' => ['Type' => 'System', 'Value' => 'Briofold (bKash / Nagad / Rocket / bank)'],
        'apiOrigin' => ['FriendlyName' => 'API origin', 'Type' => 'text', 'Default' => 'https://api.briofold.tech'],
        'checkoutOrigin' => ['FriendlyName' => 'Checkout origin', 'Type' => 'text', 'Default' => 'https://briofold.tech'],
        'workspace' => ['FriendlyName' => 'Business (workspace) ID', 'Type' => 'text'],
        'environment' => ['FriendlyName' => 'Environment', 'Type' => 'dropdown', 'Options' => 'live,sandbox'],
        'apiKey' => ['FriendlyName' => 'API key (payments:write, payments:read)', 'Type' => 'password'],
        'webhookSecret' => ['FriendlyName' => 'Webhook signing secret', 'Type' => 'password',
            'Description' => 'Add https://YOUR-WHMCS/modules/gateways/callback/briofold.php as a webhook endpoint in Briofold, and turn on "Webhooks for API and receipt payments" for it.'],
    ];
}

function briofold_client(array $p): \Briofold\Client
{
    return new \Briofold\Client((string)$p['apiOrigin'], (string)$p['apiKey'], (string)$p['workspace'], (string)$p['environment'],
        (string)$p['webhookSecret'], (string)$p['checkoutOrigin']);
}

function briofold_link(array $params): string
{
    try {
        if (($params['currency'] ?? '') !== 'BDT') return '<p>Briofold accepts BDT invoices only.</p>';
        $invoice = (int)$params['invoiceid'];
        $minor = \Briofold\Client::minor((string)$params['amount']);
        // The amount is part of the reference: a changed invoice total gets a new checkout, never the old one.
        $reference = 'WHMCS-' . $invoice . '-' . $minor;
        $back = rtrim((string)$params['systemurl'], '/') . '/viewinvoice.php?id=' . $invoice;
        $url = briofold_client($params)->createCheckout($reference, $minor, $back, $back, 'whmcs-' . $params['environment'] . '-' . $reference);
        return '<a class="btn btn-success" href="' . htmlspecialchars($url, ENT_QUOTES) . '">' . htmlspecialchars((string)($params['langpaynow'] ?? 'Pay now'), ENT_QUOTES) . '</a>';
    } catch (\Throwable) {
        return '<p>Payment could not be prepared. Please refresh and try again; no payment is confirmed.</p>';
    }
}
