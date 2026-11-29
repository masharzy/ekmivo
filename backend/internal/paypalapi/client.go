// Package paypalapi talks to PayPal Orders v2 (payment automation Phase 11f): it creates an order for
// one amount, sends the customer to PayPal to approve it, and captures it. Whether money counts is
// decided by the database from the capture PayPal returns (COMPLETED, currency, amount).
package paypalapi

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"strings"
	"time"
)

const (
	SandboxBase = "https://api-m.sandbox.paypal.com"
	LiveBase    = "https://api-m.paypal.com"
)

// Credentials are the shop's PayPal REST app (client id and secret).
type Credentials struct {
	ClientID     string `json:"client_id"`
	ClientSecret string `json:"client_secret"`
	Sandbox      bool   `json:"sandbox"`
}

func (c Credentials) Valid() bool {
	return c.ClientID != "" && c.ClientSecret != "" && len(c.ClientID) <= 200 && len(c.ClientSecret) <= 200 &&
		!strings.ContainsAny(c.ClientID+c.ClientSecret, " \t\r\n")
}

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

var ErrRejected = errors.New("paypal rejected the request")

func (c *Client) send(req *http.Request, out any, ok ...int) error {
	res, err := c.HTTP.Do(req)
	if err != nil {
		return err
	}
	defer res.Body.Close()
	data, err := io.ReadAll(io.LimitReader(res.Body, 262144))
	if err != nil {
		return err
	}
	good := false
	for _, s := range ok {
		good = good || res.StatusCode == s
	}
	if !good {
		return fmt.Errorf("%w: http %d", ErrRejected, res.StatusCode)
	}
	return json.Unmarshal(data, out)
}

// Token gets an OAuth access token for the next calls.
func (c *Client) Token(ctx context.Context) (string, error) {
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, c.Base+"/v1/oauth2/token", strings.NewReader(url.Values{"grant_type": {"client_credentials"}}.Encode()))
	if err != nil {
		return "", err
	}
	req.SetBasicAuth(c.Cred.ClientID, c.Cred.ClientSecret)
	req.Header.Set("Content-Type", "application/x-www-form-urlencoded")
	var out struct {
		AccessToken string `json:"access_token"`
	}
	if err = c.send(req, &out, 200); err != nil {
		return "", err
	}
	if out.AccessToken == "" {
		return "", ErrRejected
	}
	return out.AccessToken, nil
}

func (c *Client) json(ctx context.Context, token, method, path, requestID string, body any, out any) error {
	var rd io.Reader = http.NoBody
	if body != nil {
		raw, _ := json.Marshal(body)
		rd = bytes.NewReader(raw)
	}
	req, err := http.NewRequestWithContext(ctx, method, c.Base+path, rd)
	if err != nil {
		return err
	}
	req.Header.Set("Authorization", "Bearer "+token)
	req.Header.Set("Content-Type", "application/json")
	if requestID != "" {
		req.Header.Set("PayPal-Request-Id", requestID)
	}
	return c.send(req, out, 200, 201)
}

// Create makes an order for amount (e.g. "8.17") in currency (e.g. "USD") and returns the order id
// and the page where the customer approves it.
func (c *Client) Create(ctx context.Context, token, reference, currency, amount, returnURL, cancelURL string) (string, string, error) {
	var out struct {
		ID    string `json:"id"`
		Links []struct {
			Href string `json:"href"`
			Rel  string `json:"rel"`
		} `json:"links"`
	}
	err := c.json(ctx, token, http.MethodPost, "/v2/checkout/orders", reference, map[string]any{
		"intent": "CAPTURE",
		"purchase_units": []map[string]any{{"reference_id": reference, "custom_id": reference,
			"amount": map[string]string{"currency_code": currency, "value": amount}}},
		"application_context": map[string]string{"return_url": returnURL, "cancel_url": cancelURL, "shipping_preference": "NO_SHIPPING", "user_action": "PAY_NOW"},
	}, &out)
	if err != nil {
		return "", "", err
	}
	for _, l := range out.Links {
		if (l.Rel == "approve" || l.Rel == "payer-action") && strings.HasPrefix(l.Href, "https://") {
			return out.ID, l.Href, nil
		}
	}
	return "", "", ErrRejected
}

// Capture is what Briofold reads from a captured order.
type Capture struct {
	OrderID   string
	Status    string // COMPLETED when the money is captured
	CaptureID string
	Currency  string
	Value     string
	Reference string
}

type order struct {
	ID            string `json:"id"`
	Status        string `json:"status"`
	PurchaseUnits []struct {
		ReferenceID string `json:"reference_id"`
		Payments    struct {
			Captures []struct {
				ID     string `json:"id"`
				Status string `json:"status"`
				Amount struct {
					Currency string `json:"currency_code"`
					Value    string `json:"value"`
				} `json:"amount"`
			} `json:"captures"`
		} `json:"payments"`
	} `json:"purchase_units"`
}

func (o order) capture() Capture {
	cp := Capture{OrderID: o.ID}
	if len(o.PurchaseUnits) == 1 {
		cp.Reference = o.PurchaseUnits[0].ReferenceID
		if caps := o.PurchaseUnits[0].Payments.Captures; len(caps) == 1 {
			cp.Status, cp.CaptureID, cp.Currency, cp.Value = caps[0].Status, caps[0].ID, caps[0].Amount.Currency, caps[0].Amount.Value
		}
	}
	return cp
}

// Capture captures an approved order. When the order was already captured it reads it instead.
func (c *Client) Capture(ctx context.Context, token, orderID string) (Capture, error) {
	var o order
	err := c.json(ctx, token, http.MethodPost, "/v2/checkout/orders/"+url.PathEscape(orderID)+"/capture", "capture-"+orderID, nil, &o)
	if err != nil {
		if err = c.json(ctx, token, http.MethodGet, "/v2/checkout/orders/"+url.PathEscape(orderID), "", nil, &o); err != nil {
			return Capture{}, err
		}
	}
	if o.ID != orderID {
		return Capture{}, ErrRejected
	}
	return o.capture(), nil
}
