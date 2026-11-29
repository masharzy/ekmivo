// Package nagadapi talks to the Nagad Online Payment Gateway (payment automation Phase 11b).
// It initializes a checkout, completes it (gets the page to send the customer to) and
// verifies a payment; whether money counts is decided by the database from the verified answer.
//
// Protocol (Nagad merchant integration guide, API version v-0.2.0): every request carries
// sensitiveData = base64(RSA-PKCS1v15(Nagad public key, JSON)) and
// signature = base64(RSA-SHA256(merchant private key, JSON)); Nagad answers in the same way
// with the merchant public key. Exact base paths are as published by Nagad for merchants
// (checked against the guide's examples; confirm with the sandbox credentials).
package nagadapi

import (
	"bytes"
	"context"
	"crypto"
	"crypto/rand"
	"crypto/rsa"
	"crypto/sha256"
	"crypto/x509"
	"encoding/base64"
	"encoding/json"
	"encoding/pem"
	"errors"
	"fmt"
	"io"
	"net/http"
	"strings"
	"time"
)

const (
	SandboxBase = "http://sandbox.mynagad.com:10080/remote-payment-gateway-1.0/api/dfs"
	LiveBase    = "https://api.mynagad.com/api/dfs"
)

// Credentials are the shop's merchant details from Nagad.
type Credentials struct {
	MerchantID     string `json:"merchant_id"`
	MerchantNumber string `json:"merchant_number"`
	PrivateKey     string `json:"private_key"`      // merchant private key, PEM or base64 PKCS#8/PKCS#1
	NagadPublicKey string `json:"nagad_public_key"` // Nagad's public key, PEM or base64 X.509
	Sandbox        bool   `json:"sandbox"`
}

func (c Credentials) Valid() bool {
	if c.MerchantID == "" || len(c.MerchantID) > 40 || len(c.MerchantNumber) < 11 || len(c.MerchantNumber) > 14 ||
		len(c.PrivateKey) > 8192 || len(c.NagadPublicKey) > 4096 {
		return false
	}
	_, e1 := parsePrivate(c.PrivateKey)
	_, e2 := parsePublic(c.NagadPublicKey)
	return e1 == nil && e2 == nil
}

func der(s string) ([]byte, error) {
	s = strings.TrimSpace(s)
	if b, _ := pem.Decode([]byte(s)); b != nil {
		return b.Bytes, nil
	}
	return base64.StdEncoding.DecodeString(strings.Join(strings.Fields(s), ""))
}

func parsePrivate(s string) (*rsa.PrivateKey, error) {
	b, err := der(s)
	if err != nil {
		return nil, err
	}
	if k, err := x509.ParsePKCS8PrivateKey(b); err == nil {
		if r, ok := k.(*rsa.PrivateKey); ok {
			return r, nil
		}
		return nil, errors.New("not an RSA key")
	}
	return x509.ParsePKCS1PrivateKey(b)
}

func parsePublic(s string) (*rsa.PublicKey, error) {
	b, err := der(s)
	if err != nil {
		return nil, err
	}
	if k, err := x509.ParsePKIXPublicKey(b); err == nil {
		if r, ok := k.(*rsa.PublicKey); ok {
			return r, nil
		}
		return nil, errors.New("not an RSA key")
	}
	return x509.ParsePKCS1PublicKey(b)
}

// Client calls one Nagad environment. HTTP and Now may be replaced in tests.
type Client struct {
	Base  string
	HTTP  *http.Client
	Cred  Credentials
	Now   func() time.Time
	priv  *rsa.PrivateKey
	nagad *rsa.PublicKey
}

func New(c Credentials) (*Client, error) {
	priv, err := parsePrivate(c.PrivateKey)
	if err != nil {
		return nil, err
	}
	pub, err := parsePublic(c.NagadPublicKey)
	if err != nil {
		return nil, err
	}
	base := LiveBase
	if c.Sandbox {
		base = SandboxBase
	}
	return &Client{Base: base, HTTP: &http.Client{Timeout: 25 * time.Second}, Cred: c, Now: time.Now, priv: priv, nagad: pub}, nil
}

var ErrRejected = errors.New("nagad rejected the request")

var dhaka = time.FixedZone("Asia/Dhaka", 6*3600)

func (c *Client) stamp() string { return c.Now().In(dhaka).Format("20060102150405") }

func (c *Client) seal(v any) (sensitive, signature string, err error) {
	plain, _ := json.Marshal(v)
	enc, err := rsa.EncryptPKCS1v15(rand.Reader, c.nagad, plain)
	if err != nil {
		return "", "", err
	}
	sum := sha256.Sum256(plain)
	sig, err := rsa.SignPKCS1v15(rand.Reader, c.priv, crypto.SHA256, sum[:])
	if err != nil {
		return "", "", err
	}
	return base64.StdEncoding.EncodeToString(enc), base64.StdEncoding.EncodeToString(sig), nil
}

// open decrypts Nagad's answer with the merchant key and checks Nagad's signature on it.
func (c *Client) open(sensitive, signature string, out any) error {
	enc, err := base64.StdEncoding.DecodeString(sensitive)
	if err != nil {
		return ErrRejected
	}
	plain, err := rsa.DecryptPKCS1v15(rand.Reader, c.priv, enc)
	if err != nil {
		return ErrRejected
	}
	sig, err := base64.StdEncoding.DecodeString(signature)
	sum := sha256.Sum256(plain)
	if err != nil || rsa.VerifyPKCS1v15(c.nagad, crypto.SHA256, sum[:], sig) != nil {
		return ErrRejected
	}
	return json.Unmarshal(plain, out)
}

func (c *Client) do(ctx context.Context, method, path, ip string, body any, out any) error {
	var rd io.Reader
	if body != nil {
		raw, _ := json.Marshal(body)
		rd = bytes.NewReader(raw)
	}
	req, err := http.NewRequestWithContext(ctx, method, c.Base+path, rd)
	if err != nil {
		return err
	}
	req.Header.Set("Content-Type", "application/json")
	req.Header.Set("Accept", "application/json")
	req.Header.Set("X-KM-Api-Version", "v-0.2.0")
	req.Header.Set("X-KM-IP-V4", ip)
	req.Header.Set("X-KM-Client-Type", "PC_WEB")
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

type sealed struct {
	SensitiveData string `json:"sensitiveData"`
	Signature     string `json:"signature"`
}

// Start initializes and completes a checkout for orderID and amount (Taka, two decimals).
// It returns Nagad's payment reference and the page to send the customer to.
func (c *Client) Start(ctx context.Context, ip, orderID, amount, callback string) (paymentRef, redirect string, err error) {
	now := c.stamp()
	challenge := make([]byte, 20)
	_, _ = rand.Read(challenge)
	ch := fmt.Sprintf("%x", challenge)
	s, sig, err := c.seal(map[string]string{"merchantId": c.Cred.MerchantID, "datetime": now, "orderId": orderID, "challenge": ch})
	if err != nil {
		return "", "", err
	}
	var init sealed
	if err = c.do(ctx, http.MethodPost, "/check-out/initialize/"+c.Cred.MerchantID+"/"+orderID+"?locale=EN", ip,
		map[string]string{"accountNumber": c.Cred.MerchantNumber, "dateTime": now, "sensitiveData": s, "signature": sig}, &init); err != nil {
		return "", "", err
	}
	var got struct {
		PaymentReferenceID string `json:"paymentReferenceId"`
		Challenge          string `json:"challenge"`
	}
	if err = c.open(init.SensitiveData, init.Signature, &got); err != nil || got.PaymentReferenceID == "" || got.Challenge == "" {
		return "", "", ErrRejected
	}
	s, sig, err = c.seal(map[string]string{"merchantId": c.Cred.MerchantID, "orderId": orderID, "currencyCode": "050",
		"amount": amount, "challenge": got.Challenge})
	if err != nil {
		return "", "", err
	}
	var done struct {
		Status      string `json:"status"`
		CallBackURL string `json:"callBackUrl"`
	}
	if err = c.do(ctx, http.MethodPost, "/check-out/complete/"+got.PaymentReferenceID, ip,
		map[string]string{"sensitiveData": s, "signature": sig, "merchantCallbackURL": callback}, &done); err != nil {
		return "", "", err
	}
	if done.Status != "Success" || !strings.HasPrefix(done.CallBackURL, "https://") && !c.Cred.Sandbox {
		return "", "", ErrRejected
	}
	return got.PaymentReferenceID, done.CallBackURL, nil
}

// Payment is Nagad's verify answer.
type Payment struct {
	MerchantID       string `json:"merchantId"`
	OrderID          string `json:"orderId"`
	PaymentRefID     string `json:"paymentRefId"`
	Amount           string `json:"amount"`
	IssuerPaymentRef string `json:"issuerPaymentRefNo"`
	Status           string `json:"status"`
	StatusCode       string `json:"statusCode"`
}

// Verify reads a payment's final status from Nagad (never trust the callback's query string).
func (c *Client) Verify(ctx context.Context, ip, paymentRef string) (Payment, error) {
	var p Payment
	err := c.do(ctx, http.MethodGet, "/verify/payment/"+paymentRef, ip, nil, &p)
	if err == nil && p.MerchantID != "" && p.MerchantID != c.Cred.MerchantID {
		err = ErrRejected
	}
	return p, err
}
