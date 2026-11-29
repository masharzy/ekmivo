// Package cryptomusapi talks to Cryptomus (payment automation Phase 11g): it creates a crypto invoice
// priced in USD and reads an invoice by our order id. Whether money counts is decided by the database.
//
// API as published at doc.cryptomus.com (read 2026-11-29): POST /v1/payment and /v1/payment/info with
// headers merchant (UUID) and sign = md5(base64(JSON body) + API key).
package cryptomusapi

import (
	"bytes"
	"context"
	"crypto/md5"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"regexp"
	"strings"
	"time"
)

const Base = "https://api.cryptomus.com"

var merchantPattern = regexp.MustCompile(`^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$`)

// Credentials are the shop's Cryptomus merchant UUID and payment API key.
type Credentials struct {
	MerchantID string `json:"merchant_id"`
	APIKey     string `json:"api_key"`
	Sandbox    bool   `json:"sandbox"` // Cryptomus has no sandbox host; kept so the dashboard shows test/live
}

func (c Credentials) Valid() bool {
	return merchantPattern.MatchString(c.MerchantID) && len(c.APIKey) >= 20 && len(c.APIKey) <= 300 && !strings.ContainsAny(c.APIKey, " \t\r\n")
}

type Client struct {
	Base string
	HTTP *http.Client
	Cred Credentials
}

func New(c Credentials) *Client {
	return &Client{Base: Base, HTTP: &http.Client{Timeout: 25 * time.Second}, Cred: c}
}

var ErrRejected = errors.New("cryptomus rejected the request")

// Sign is Cryptomus's request signature for a JSON body.
func Sign(body []byte, apiKey string) string {
	sum := md5.Sum([]byte(base64.StdEncoding.EncodeToString(body) + apiKey))
	return hex.EncodeToString(sum[:])
}

// Invoice is the part of a Cryptomus invoice Briofold reads.
type Invoice struct {
	UUID          string `json:"uuid"`
	OrderID       string `json:"order_id"`
	Amount        string `json:"amount"`
	Currency      string `json:"currency"`
	PaymentStatus string `json:"payment_status"`
	URL           string `json:"url"`
	TxID          string `json:"txid"`
	IsFinal       bool   `json:"is_final"`
}

// Paid: Cryptomus received at least the invoice amount.
func (i Invoice) Paid() bool { return i.PaymentStatus == "paid" || i.PaymentStatus == "paid_over" }

// Failed: the invoice ended without the full amount.
func (i Invoice) Failed() bool {
	switch i.PaymentStatus {
	case "wrong_amount", "fail", "cancel", "system_fail":
		return true
	}
	return false
}

func (c *Client) post(ctx context.Context, path string, body any) (Invoice, error) {
	raw, _ := json.Marshal(body)
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, c.Base+path, bytes.NewReader(raw))
	if err != nil {
		return Invoice{}, err
	}
	req.Header.Set("Content-Type", "application/json")
	req.Header.Set("merchant", c.Cred.MerchantID)
	req.Header.Set("sign", Sign(raw, c.Cred.APIKey))
	res, err := c.HTTP.Do(req)
	if err != nil {
		return Invoice{}, err
	}
	defer res.Body.Close()
	data, err := io.ReadAll(io.LimitReader(res.Body, 131072))
	if err != nil {
		return Invoice{}, err
	}
	if res.StatusCode != 200 {
		return Invoice{}, fmt.Errorf("%w: http %d", ErrRejected, res.StatusCode)
	}
	var out struct {
		State  int     `json:"state"`
		Result Invoice `json:"result"`
	}
	if err = json.Unmarshal(data, &out); err != nil || out.State != 0 {
		return Invoice{}, ErrRejected
	}
	return out.Result, nil
}

// Create makes an invoice of amount (e.g. "8.17") in currency (e.g. "USD") for our order id.
func (c *Client) Create(ctx context.Context, orderID, currency, amount, returnURL, successURL, callbackURL string) (Invoice, error) {
	inv, err := c.post(ctx, "/v1/payment", map[string]any{"amount": amount, "currency": currency, "order_id": orderID,
		"url_return": returnURL, "url_success": successURL, "url_callback": callbackURL, "lifetime": 3600})
	if err == nil && (inv.OrderID != orderID || !strings.HasPrefix(inv.URL, "https://")) {
		err = ErrRejected
	}
	return inv, err
}

// Info reads the invoice of our order id (never trust a callback's body).
func (c *Client) Info(ctx context.Context, orderID string) (Invoice, error) {
	inv, err := c.post(ctx, "/v1/payment/info", map[string]string{"order_id": orderID})
	if err == nil && inv.OrderID != orderID {
		err = ErrRejected
	}
	return inv, err
}
