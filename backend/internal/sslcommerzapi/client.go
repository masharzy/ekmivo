// Package sslcommerzapi talks to SSLCommerz (payment automation Phase 11c): it opens a
// hosted payment session and validates a payment by val_id or by our transaction id.
// Whether money counts is decided by the database from the validated answer.
package sslcommerzapi

import (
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
	SandboxBase = "https://sandbox.sslcommerz.com"
	LiveBase    = "https://securepay.sslcommerz.com"
)

// Credentials are the shop's store details from SSLCommerz.
type Credentials struct {
	StoreID       string `json:"store_id"`
	StorePassword string `json:"store_password"`
	Sandbox       bool   `json:"sandbox"`
}

func (c Credentials) Valid() bool {
	return c.StoreID != "" && c.StorePassword != "" && len(c.StoreID) <= 80 && len(c.StorePassword) <= 200 &&
		!strings.ContainsAny(c.StoreID, " \t\r\n")
}

// Client calls one SSLCommerz environment. HTTP may be replaced in tests.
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

var ErrRejected = errors.New("sslcommerz rejected the request")

func (c *Client) read(res *http.Response, out any) error {
	defer res.Body.Close()
	data, err := io.ReadAll(io.LimitReader(res.Body, 131072))
	if err != nil {
		return err
	}
	if res.StatusCode != 200 {
		return fmt.Errorf("%w: http %d", ErrRejected, res.StatusCode)
	}
	return json.Unmarshal(data, out)
}

// Session is what SSLCommerz needs to open the hosted page. Customer fields are required
// by SSLCommerz; Briofold sends neutral values when the checkout has none (no personal data).
type Session struct {
	TranID      string
	Amount      string // Taka, two decimals
	SuccessURL  string
	FailURL     string
	CancelURL   string
	IPNURL      string // server-to-server notice (optional)
	ProductName string
}

// Start opens a session and returns the hosted payment page.
func (c *Client) Start(ctx context.Context, s Session) (string, error) {
	f := url.Values{
		"store_id": {c.Cred.StoreID}, "store_passwd": {c.Cred.StorePassword}, "total_amount": {s.Amount}, "currency": {"BDT"},
		"tran_id": {s.TranID}, "success_url": {s.SuccessURL}, "fail_url": {s.FailURL}, "cancel_url": {s.CancelURL},
		"cus_name": {"Customer"}, "cus_email": {"customer@example.com"}, "cus_add1": {"N/A"}, "cus_city": {"Dhaka"},
		"cus_country": {"Bangladesh"}, "cus_phone": {"01700000000"}, "shipping_method": {"NO"}, "num_of_item": {"1"},
		"product_name": {s.ProductName}, "product_category": {"general"}, "product_profile": {"general"},
	}
	if s.IPNURL != "" {
		f.Set("ipn_url", s.IPNURL)
	}
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, c.Base+"/gwprocess/v4/api.php", strings.NewReader(f.Encode()))
	if err != nil {
		return "", err
	}
	req.Header.Set("Content-Type", "application/x-www-form-urlencoded")
	res, err := c.HTTP.Do(req)
	if err != nil {
		return "", err
	}
	var out struct {
		Status         string `json:"status"`
		GatewayPageURL string `json:"GatewayPageURL"`
	}
	if err = c.read(res, &out); err != nil {
		return "", err
	}
	if !strings.EqualFold(out.Status, "SUCCESS") || !strings.HasPrefix(out.GatewayPageURL, "https://") {
		return "", ErrRejected
	}
	return out.GatewayPageURL, nil
}

// Payment is SSLCommerz's validation answer.
type Payment struct {
	Status     string `json:"status"`
	TranID     string `json:"tran_id"`
	ValID      string `json:"val_id"`
	Amount     string `json:"amount"`
	Currency   string `json:"currency"`
	BankTranID string `json:"bank_tran_id"`
	RiskLevel  string `json:"risk_level"`
}

// Paid reports whether SSLCommerz says the money arrived without a risk flag.
func (p Payment) Paid() bool {
	return (p.Status == "VALID" || p.Status == "VALIDATED") && p.Currency == "BDT" && p.RiskLevel != "1"
}

// Validate checks a val_id from the success callback (the posted fields are never trusted).
func (c *Client) Validate(ctx context.Context, valID string) (Payment, error) {
	var p Payment
	q := url.Values{"val_id": {valID}, "store_id": {c.Cred.StoreID}, "store_passwd": {c.Cred.StorePassword}, "format": {"json"}, "v": {"1"}}
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, c.Base+"/validator/api/validationserverAPI.php?"+q.Encode(), nil)
	if err != nil {
		return p, err
	}
	res, err := c.HTTP.Do(req)
	if err != nil {
		return p, err
	}
	err = c.read(res, &p)
	return p, err
}

// ByTransaction finds the paid record of one of our transaction ids (when the callback was lost).
func (c *Client) ByTransaction(ctx context.Context, tranID string) (Payment, error) {
	q := url.Values{"tran_id": {tranID}, "store_id": {c.Cred.StoreID}, "store_passwd": {c.Cred.StorePassword}, "format": {"json"}}
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, c.Base+"/validator/api/merchantTransIDvalidationAPI.php?"+q.Encode(), nil)
	if err != nil {
		return Payment{}, err
	}
	res, err := c.HTTP.Do(req)
	if err != nil {
		return Payment{}, err
	}
	var out struct {
		Element []Payment `json:"element"`
	}
	if err = c.read(res, &out); err != nil {
		return Payment{}, err
	}
	for _, p := range out.Element {
		if p.TranID == tranID && p.Paid() {
			return p, nil
		}
	}
	return Payment{}, ErrRejected
}
