// Package paystationapi talks to PayStation (payment automation Phase 11d): it opens a hosted
// payment (cards, wallets, banks) and reads a payment's status by our invoice number. Whether
// money counts is decided by the database from the status answer.
//
// API as published at paystation.com.bd/documentation (checked 2026-11-29): POST /initiate-payment
// with merchantId and password in the body; POST /transaction-status with merchantId in a header.
package paystationapi

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"strings"
	"time"
)

const (
	SandboxBase = "https://sandbox.paystation.com.bd"
	LiveBase    = "https://api.paystation.com.bd"
)

// Credentials are the shop's merchant details from PayStation.
type Credentials struct {
	MerchantID string `json:"merchant_id"`
	Password   string `json:"password"`
	Sandbox    bool   `json:"sandbox"`
}

func (c Credentials) Valid() bool {
	return c.MerchantID != "" && c.Password != "" && len(c.MerchantID) <= 80 && len(c.Password) <= 200 &&
		!strings.ContainsAny(c.MerchantID, " \t\r\n")
}

// Client calls one PayStation environment. HTTP may be replaced in tests.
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

var ErrRejected = errors.New("paystation rejected the request")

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
	d := json.NewDecoder(bytes.NewReader(data))
	d.UseNumber()
	return d.Decode(out)
}

// Start opens a payment of amount (Taka, two decimals) and returns the hosted page. The
// shop pays PayStation's charge (pay_with_charge 0), so the customer pays exactly amount.
// PayStation requires customer fields; Briofold sends neutral values (no personal data).
func (c *Client) Start(ctx context.Context, invoice, amount, reference, callback string) (string, error) {
	var out struct {
		StatusCode json.Number `json:"status_code"`
		PaymentURL string      `json:"payment_url"`
	}
	err := c.post(ctx, "/initiate-payment", nil, map[string]string{"merchantId": c.Cred.MerchantID, "password": c.Cred.Password,
		"invoice_number": invoice, "currency": "BDT", "payment_amount": amount, "pay_with_charge": "0", "reference": reference,
		"cust_name": "Customer", "cust_phone": "01700000000", "cust_email": "customer@example.com", "callback_url": callback}, &out)
	if err != nil {
		return "", err
	}
	if out.StatusCode.String() != "200" || !strings.HasPrefix(out.PaymentURL, "https://") {
		return "", ErrRejected
	}
	return out.PaymentURL, nil
}

// Payment is PayStation's status answer for one invoice.
type Payment struct {
	InvoiceNumber string      `json:"invoice_number"`
	TrxStatus     string      `json:"trx_status"`
	TrxID         string      `json:"trx_id"`
	PaymentAmount json.Number `json:"payment_amount"`
}

// Paid reports whether PayStation says the money arrived.
func (p Payment) Paid() bool { return strings.EqualFold(p.TrxStatus, "success") }

// Status reads the payment of one of our invoice numbers (never trust the callback's parameters).
func (c *Client) Status(ctx context.Context, invoice string) (Payment, error) {
	var out struct {
		StatusCode json.Number `json:"status_code"`
		Data       Payment     `json:"data"`
	}
	if err := c.post(ctx, "/transaction-status", map[string]string{"merchantId": c.Cred.MerchantID},
		map[string]string{"invoice_number": invoice}, &out); err != nil {
		return Payment{}, err
	}
	if out.StatusCode.String() != "200" || out.Data.InvoiceNumber != invoice {
		return Payment{}, ErrRejected
	}
	return out.Data, nil
}
