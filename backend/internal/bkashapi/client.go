// Package bkashapi talks to bKash Tokenized Checkout (payment automation Phase 11a).
// It only grants a token, creates a payment, executes it and queries its status;
// whether money counts is decided by the database from the executed answer.
package bkashapi

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"time"
)

const (
	SandboxBase = "https://tokenized.sandbox.bka.sh/v1.2.0-beta"
	LiveBase    = "https://tokenized.pay.bka.sh/v1.2.0-beta"
)

// Credentials are the shop's merchant credentials from bKash.
type Credentials struct {
	Username  string `json:"username"`
	Password  string `json:"password"`
	AppKey    string `json:"app_key"`
	AppSecret string `json:"app_secret"`
	Sandbox   bool   `json:"sandbox"`
}

func (c Credentials) Valid() bool {
	return c.Username != "" && c.Password != "" && c.AppKey != "" && c.AppSecret != "" &&
		len(c.Username)+len(c.Password)+len(c.AppKey)+len(c.AppSecret) < 2000
}

// Client calls one bKash environment. HTTP may be replaced in tests.
type Client struct {
	Base string
	HTTP *http.Client
	Cred Credentials
}

func New(c Credentials) *Client {
	base := LiveBase
	if c.Sandbox {
		base = SandboxBase
	}
	return &Client{Base: base, HTTP: &http.Client{Timeout: 25 * time.Second}, Cred: c}
}

// Payment is the part of bKash's answer Briofold uses.
type Payment struct {
	PaymentID         string `json:"paymentID"`
	BkashURL          string `json:"bkashURL"`
	TrxID             string `json:"trxID"`
	TransactionStatus string `json:"transactionStatus"`
	Amount            string `json:"amount"`
	Currency          string `json:"currency"`
	MerchantInvoice   string `json:"merchantInvoiceNumber"`
	StatusCode        string `json:"statusCode"`
	StatusMessage     string `json:"statusMessage"`
}

var ErrRejected = errors.New("bkash rejected the request")

func (c *Client) post(ctx context.Context, path string, headers map[string]string, body any, out any) error {
	raw, _ := json.Marshal(body)
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, c.Base+path, bytes.NewReader(raw))
	if err != nil {
		return err
	}
	req.Header.Set("Content-Type", "application/json")
	req.Header.Set("Accept", "application/json")
	for k, v := range headers {
		req.Header.Set(k, v)
	}
	res, err := c.HTTP.Do(req)
	if err != nil {
		return err
	}
	defer res.Body.Close()
	data, err := io.ReadAll(io.LimitReader(res.Body, 65536))
	if err != nil {
		return err
	}
	if res.StatusCode != 200 {
		return fmt.Errorf("%w: http %d", ErrRejected, res.StatusCode)
	}
	return json.Unmarshal(data, out)
}

// Token grants an id_token for the next calls.
func (c *Client) Token(ctx context.Context) (string, error) {
	var out struct {
		IDToken    string `json:"id_token"`
		StatusCode string `json:"statusCode"`
	}
	err := c.post(ctx, "/tokenized/checkout/token/grant", map[string]string{"username": c.Cred.Username, "password": c.Cred.Password},
		map[string]string{"app_key": c.Cred.AppKey, "app_secret": c.Cred.AppSecret}, &out)
	if err != nil {
		return "", err
	}
	if out.IDToken == "" || (out.StatusCode != "" && out.StatusCode != "0000") {
		return "", ErrRejected
	}
	return out.IDToken, nil
}

func (c *Client) auth(token string) map[string]string {
	return map[string]string{"Authorization": token, "X-APP-Key": c.Cred.AppKey}
}

// Create starts a payment of amount (Taka with two decimals) and returns where to send the customer.
func (c *Client) Create(ctx context.Context, token, amount, invoice, callback string) (Payment, error) {
	var p Payment
	err := c.post(ctx, "/tokenized/checkout/create", c.auth(token), map[string]string{"mode": "0011", "payerReference": invoice,
		"callbackURL": callback, "amount": amount, "currency": "BDT", "intent": "sale", "merchantInvoiceNumber": invoice}, &p)
	if err == nil && (p.PaymentID == "" || p.BkashURL == "" || (p.StatusCode != "" && p.StatusCode != "0000")) {
		err = ErrRejected
	}
	return p, err
}

// Execute completes a payment the customer approved in bKash.
func (c *Client) Execute(ctx context.Context, token, paymentID string) (Payment, error) {
	var p Payment
	err := c.post(ctx, "/tokenized/checkout/execute", c.auth(token), map[string]string{"paymentID": paymentID}, &p)
	return p, err
}

// Query reads a payment's status (used when execute's answer was lost).
func (c *Client) Query(ctx context.Context, token, paymentID string) (Payment, error) {
	var p Payment
	err := c.post(ctx, "/tokenized/checkout/payment/status", c.auth(token), map[string]string{"paymentID": paymentID}, &p)
	return p, err
}
