// Package stripeapi talks to Stripe Checkout (payment automation Phase 11f): it creates a hosted
// Checkout Session for one amount and reads the session back. Whether money counts is decided by
// the database from the session Stripe returns (payment_status paid, currency, amount_total).
package stripeapi

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"strconv"
	"strings"
	"time"
)

const Base = "https://api.stripe.com"

// Credentials hold the shop's Stripe secret key (sk_test_... in test mode, sk_live_... live).
type Credentials struct {
	SecretKey string `json:"secret_key"`
	Sandbox   bool   `json:"sandbox"`
}

func (c Credentials) Valid() bool {
	prefix := "sk_live_"
	if c.Sandbox {
		prefix = "sk_test_"
	}
	// Restricted keys (rk_) work too when they allow Checkout Sessions.
	rprefix := "rk_" + strings.TrimPrefix(prefix, "sk_")
	return (strings.HasPrefix(c.SecretKey, prefix) || strings.HasPrefix(c.SecretKey, rprefix)) && len(c.SecretKey) <= 300 &&
		!strings.ContainsAny(c.SecretKey, " \t\r\n")
}

type Client struct {
	Base string
	HTTP *http.Client
	Cred Credentials
}

func New(c Credentials) *Client {
	return &Client{Base: Base, HTTP: &http.Client{Timeout: 25 * time.Second}, Cred: c}
}

var ErrRejected = errors.New("stripe rejected the request")

// Session is the part of a Checkout Session Briofold reads.
type Session struct {
	ID                string `json:"id"`
	URL               string `json:"url"`
	PaymentStatus     string `json:"payment_status"`
	Status            string `json:"status"`
	Currency          string `json:"currency"`
	AmountTotal       int64  `json:"amount_total"`
	ClientReferenceID string `json:"client_reference_id"`
	PaymentIntent     string `json:"payment_intent"`
}

func (c *Client) do(req *http.Request, out any) error {
	req.SetBasicAuth(c.Cred.SecretKey, "")
	res, err := c.HTTP.Do(req)
	if err != nil {
		return err
	}
	defer res.Body.Close()
	data, err := io.ReadAll(io.LimitReader(res.Body, 262144))
	if err != nil {
		return err
	}
	if res.StatusCode != 200 {
		return fmt.Errorf("%w: http %d", ErrRejected, res.StatusCode)
	}
	return json.Unmarshal(data, out)
}

// Create opens a Checkout Session for amountMinor of currency (lower case ISO, e.g. "usd").
// successURL should contain {CHECKOUT_SESSION_ID}, which Stripe fills in.
func (c *Client) Create(ctx context.Context, reference, currency string, amountMinor int64, name, successURL, cancelURL string) (Session, error) {
	f := url.Values{
		"mode": {"payment"}, "client_reference_id": {reference}, "success_url": {successURL}, "cancel_url": {cancelURL},
		"line_items[0][quantity]": {"1"}, "line_items[0][price_data][currency]": {currency},
		"line_items[0][price_data][unit_amount]":        {strconv.FormatInt(amountMinor, 10)},
		"line_items[0][price_data][product_data][name]": {name},
	}
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, c.Base+"/v1/checkout/sessions", strings.NewReader(f.Encode()))
	if err != nil {
		return Session{}, err
	}
	req.Header.Set("Content-Type", "application/x-www-form-urlencoded")
	req.Header.Set("Idempotency-Key", reference)
	var s Session
	if err = c.do(req, &s); err != nil {
		return s, err
	}
	if s.ID == "" || !strings.HasPrefix(s.URL, "https://checkout.stripe.com/") {
		return s, ErrRejected
	}
	return s, nil
}

// Get reads a session back (never trust the browser's return).
func (c *Client) Get(ctx context.Context, id string) (Session, error) {
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, c.Base+"/v1/checkout/sessions/"+url.PathEscape(id), nil)
	if err != nil {
		return Session{}, err
	}
	var s Session
	err = c.do(req, &s)
	if err == nil && s.ID != id {
		err = ErrRejected
	}
	return s, err
}
