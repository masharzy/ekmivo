package checkout

import (
	"context"
	"crypto/rand"
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"net"
	"net/http"
	"net/url"
	"os"
	"strings"
	"time"

	"github.com/jackc/pgx/v5/pgxpool"

	"github.com/masharzy/briofold/backend/internal/bkashapi"
	"github.com/masharzy/briofold/backend/internal/cryptomusapi"
	"github.com/masharzy/briofold/backend/internal/deviceevidence"
	"github.com/masharzy/briofold/backend/internal/nagadapi"
	"github.com/masharzy/briofold/backend/internal/paypalapi"
	"github.com/masharzy/briofold/backend/internal/paystationapi"
	"github.com/masharzy/briofold/backend/internal/sslcommerzapi"
	"github.com/masharzy/briofold/backend/internal/stripeapi"
)

// API gateways (payment automation Phase 11a, flag BRIOFOLD_PAYMENT_GATEWAYS_ENABLED),
// starting with bKash Tokenized Checkout. The customer pays on bKash's page; this
// server executes the payment and hands bKash's answer to the database (0285),
// which confirms the checkout only for Completed and the exact amount.
//
//	POST /v1/workspaces/{ws}/gateways/{id}/api                {"credentials":{...}|null}   (dashboard, owner/admin)
//	POST /v1/public/checkout/{token}/api/{gatewayID}          start, answers {redirect_url}
//	GET  /v1/public/api-gateways/bkash/callback?t=&g=&paymentID=&status=   bKash returns here

// sealAPICredentials seals one gateway's credentials JSON; the database never sees them in clear.
func (s *Service) sealAPICredentials(ws, realm, gateway string, plain []byte) ([]byte, error) {
	if s.Pipeline == nil || len(s.Pipeline.Key) != 32 {
		return nil, errors.New("sealing key unavailable")
	}
	return deviceevidence.Encrypt(s.Pipeline.Key, plain, "gateway-api|"+ws+"|"+realm+"|"+gateway)
}

func (s *Service) openAPIPlain(ws, realm, gateway, sealedB64 string) ([]byte, error) {
	sealed, err := base64.StdEncoding.DecodeString(sealedB64)
	if err != nil || s.Pipeline == nil || len(s.Pipeline.Key) != 32 {
		return nil, errors.New("credentials unavailable")
	}
	plain, err := deviceevidence.Decrypt(s.Pipeline.Key, sealed, "gateway-api|"+ws+"|"+realm+"|"+gateway)
	if err != nil {
		return nil, errors.New("credentials unavailable")
	}
	return plain, nil
}

func (s *Service) openAPICredentials(ws, realm, gateway, sealedB64 string) (bkashapi.Credentials, error) {
	var c bkashapi.Credentials
	plain, err := s.openAPIPlain(ws, realm, gateway, sealedB64)
	if err != nil || json.Unmarshal(plain, &c) != nil || !c.Valid() {
		return c, errors.New("credentials unavailable")
	}
	return c, nil
}

func (s *Service) openNagadCredentials(ws, realm, gateway, sealedB64 string) (nagadapi.Credentials, error) {
	var c nagadapi.Credentials
	plain, err := s.openAPIPlain(ws, realm, gateway, sealedB64)
	if err != nil || json.Unmarshal(plain, &c) != nil || !c.Valid() {
		return c, errors.New("credentials unavailable")
	}
	return c, nil
}

// validAPICredentials checks raw credentials for the gateway's provider and returns the JSON to seal.
func validAPICredentials(provider string, raw json.RawMessage) ([]byte, bool, bool) {
	switch provider {
	case "bkash_api":
		var c bkashapi.Credentials
		if json.Unmarshal(raw, &c) != nil || !c.Valid() {
			return nil, false, false
		}
		out, _ := json.Marshal(c)
		return out, c.Sandbox, true
	case "stripe_api":
		var c stripeapi.Credentials
		if json.Unmarshal(raw, &c) != nil || !c.Valid() {
			return nil, false, false
		}
		out, _ := json.Marshal(c)
		return out, c.Sandbox, true
	case "cryptomus_api":
		var c cryptomusapi.Credentials
		if json.Unmarshal(raw, &c) != nil || !c.Valid() {
			return nil, false, false
		}
		out, _ := json.Marshal(c)
		return out, c.Sandbox, true
	case "paypal_api":
		var c paypalapi.Credentials
		if json.Unmarshal(raw, &c) != nil || !c.Valid() {
			return nil, false, false
		}
		out, _ := json.Marshal(c)
		return out, c.Sandbox, true
	case "paystation_api":
		var c paystationapi.Credentials
		if json.Unmarshal(raw, &c) != nil || !c.Valid() {
			return nil, false, false
		}
		out, _ := json.Marshal(c)
		return out, c.Sandbox, true
	case "sslcommerz_api":
		var c sslcommerzapi.Credentials
		if json.Unmarshal(raw, &c) != nil || !c.Valid() {
			return nil, false, false
		}
		out, _ := json.Marshal(c)
		return out, c.Sandbox, true
	case "nagad_api":
		var c nagadapi.Credentials
		if json.Unmarshal(raw, &c) != nil || !c.Valid() {
			return nil, false, false
		}
		out, _ := json.Marshal(c)
		return out, c.Sandbox, true
	}
	return nil, false, false
}

// customerIPv4 is the address Nagad asks for (X-KM-IP-V4): the first forwarded address, else the peer.
func customerIPv4(r *http.Request) string {
	for _, v := range []string{strings.TrimSpace(strings.Split(r.Header.Get("X-Forwarded-For"), ",")[0]), r.RemoteAddr} {
		if h, _, err := net.SplitHostPort(v); err == nil {
			v = h
		}
		if ip := net.ParseIP(v); ip != nil && ip.To4() != nil {
			return ip.To4().String()
		}
	}
	return "127.0.0.1"
}

func publicAPIBase() string {
	if v := strings.TrimRight(os.Getenv("BRIOFOLD_PUBLIC_API_URL"), "/"); strings.HasPrefix(v, "https://") {
		return v
	}
	return "https://api.briofold.tech"
}

func publicWebBase() string {
	if v := strings.TrimRight(os.Getenv("BRIOFOLD_PUBLIC_WEB_URL"), "/"); strings.HasPrefix(v, "https://") {
		return v
	}
	return "https://briofold.tech"
}

// newBkash is replaced in tests.
var newBkash = func(c bkashapi.Credentials) *bkashapi.Client { return bkashapi.New(c) }
var newNagad = func(c nagadapi.Credentials) (*nagadapi.Client, error) { return nagadapi.New(c) }

type apiCheckout struct {
	WorkspaceID  string `json:"workspace_id"`
	Environment  string `json:"environment"`
	IntentID     string `json:"intent_id"`
	Reference    string `json:"reference"`
	Provider     string `json:"provider"`
	PayableMinor int64  `json:"payable_minor"`
	Sandbox      bool   `json:"sandbox"`
	Sealed       string `json:"sealed"`
	// Phase 11f: the currency the provider charges in and the amount in it (Taka providers: BDT, payable).
	Currency       string `json:"currency"`
	ProviderAmount int64  `json:"provider_amount"`
	pool           *pgxpool.Pool
}

func (s *Service) loadAPICheckout(r *http.Request, token, gateway string) (*apiCheckout, error) {
	pool, initial, err := s.lookupCheckout(r, token)
	if err != nil || pool == nil || len(initial) == 0 || string(initial) == "null" {
		return nil, errors.New("not found")
	}
	var raw []byte
	if err = pool.QueryRow(r.Context(), "SELECT briofold_api_checkout($1,$2::uuid)", digest(token), gateway).Scan(&raw); err != nil {
		return nil, err
	}
	var c apiCheckout
	if len(raw) == 0 || string(raw) == "null" || json.Unmarshal(raw, &c) != nil || (c.Provider != "bkash_api" && c.Provider != "nagad_api" && c.Provider != "sslcommerz_api" && c.Provider != "paystation_api" &&
		c.Provider != "stripe_api" && c.Provider != "paypal_api" && c.Provider != "cryptomus_api") {
		return nil, errors.New("not found")
	}
	c.pool = pool
	return &c, nil
}

// HandlePublicAPIStart creates the bKash payment and answers where to send the customer.
func (s *Service) HandlePublicAPIStart(w http.ResponseWriter, r *http.Request) {
	if !paymentGatewaysEnabled() || !s.ready() {
		fail(w, 404, "NOT_FOUND")
		return
	}
	token, gateway := r.PathValue("token"), r.PathValue("gatewayID")
	if !tokenPattern.MatchString(token) || !uuidPattern.MatchString(gateway) {
		fail(w, 404, "NOT_FOUND")
		return
	}
	if !s.budget(w, "api-start:"+digest(token), 20) {
		return
	}
	c, err := s.loadAPICheckout(r, token, gateway)
	if err != nil {
		fail(w, 404, "NOT_FOUND")
		return
	}
	ctx, cancel := context.WithTimeout(r.Context(), 30*time.Second)
	defer cancel()
	switch c.Provider {
	case "nagad_api":
		s.startNagad(ctx, w, r, c, token, gateway)
		return
	case "sslcommerz_api":
		s.startSSLCommerz(ctx, w, r, c, token, gateway)
		return
	case "paystation_api":
		s.startPayStation(ctx, w, r, c, token, gateway)
		return
	case "stripe_api":
		s.startStripe(ctx, w, r, c, token, gateway)
		return
	case "paypal_api":
		s.startPayPal(ctx, w, r, c, token, gateway)
		return
	case "cryptomus_api":
		s.startCryptomus(ctx, w, r, c, token, gateway)
		return
	}
	cred, err := s.openAPICredentials(c.WorkspaceID, c.Environment, gateway, c.Sealed)
	if err != nil {
		fail(w, 503, "GATEWAY_NOT_CONFIGURED")
		return
	}
	client := newBkash(cred)
	idToken, err := client.Token(ctx)
	if err != nil {
		fail(w, 502, "GATEWAY_UNAVAILABLE")
		return
	}
	callback := publicAPIBase() + "/v1/public/api-gateways/bkash/callback?" + url.Values{"t": {token}, "g": {gateway}}.Encode()
	invoice := c.Reference
	if len(invoice) == 0 || len(invoice) > 50 {
		invoice = c.IntentID[:8]
	}
	p, err := client.Create(ctx, idToken, formatTaka(c.PayableMinor), invoice, callback)
	if err != nil {
		fail(w, 502, "GATEWAY_UNAVAILABLE")
		return
	}
	if _, err = c.pool.Exec(r.Context(), "SELECT briofold_api_payment_start($1,$2::uuid,$3,$4)", digest(token), gateway, p.PaymentID, c.PayableMinor); err != nil {
		mapped(w, err)
		return
	}
	write(w, 200, map[string]any{"redirect_url": p.BkashURL})
}

// HandleBkashCallback executes an approved payment and returns the customer to the checkout.
func (s *Service) HandleBkashCallback(w http.ResponseWriter, r *http.Request) {
	q := r.URL.Query()
	token, gateway, paymentID, status := q.Get("t"), q.Get("g"), q.Get("paymentID"), q.Get("status")
	back := publicWebBase() + "/bn/checkout/" + url.PathEscape(token)
	if !paymentGatewaysEnabled() || !s.ready() || !tokenPattern.MatchString(token) || !uuidPattern.MatchString(gateway) ||
		len(paymentID) < 4 || len(paymentID) > 80 {
		http.Redirect(w, r, publicWebBase(), http.StatusFound)
		return
	}
	if status != "success" {
		http.Redirect(w, r, back, http.StatusFound)
		return
	}
	if !s.budget(w, "api-callback:"+digest(token), 30) {
		return
	}
	c, err := s.loadAPICheckout(r, token, gateway)
	if err == nil && c.Provider == "bkash_api" {
		var cred bkashapi.Credentials
		if cred, err = s.openAPICredentials(c.WorkspaceID, c.Environment, gateway, c.Sealed); err == nil {
			s.executeBkash(r, c, cred, paymentID)
		}
	}
	// Whatever happened, the checkout page shows the database's state.
	http.Redirect(w, r, back, http.StatusFound)
}

func (s *Service) executeBkash(r *http.Request, c *apiCheckout, cred bkashapi.Credentials, paymentID string) {
	ctx, cancel := context.WithTimeout(r.Context(), 30*time.Second)
	defer cancel()
	client := newBkash(cred)
	idToken, err := client.Token(ctx)
	if err != nil {
		return
	}
	p, err := client.Execute(ctx, idToken, paymentID)
	if err != nil || p.TransactionStatus == "" {
		// The answer may be lost after bKash completed it: ask again.
		if p, err = client.Query(ctx, idToken, paymentID); err != nil {
			return
		}
	}
	if p.PaymentID != "" && p.PaymentID != paymentID {
		return
	}
	amount, err := deviceevidence.MinorUnits(strings.TrimSpace(p.Amount))
	if err != nil {
		amount = -1
	}
	var trx any
	if p.TrxID != "" {
		trx = deviceevidence.Identity(s.PayerKey, "api|bkash|"+p.TrxID)
	}
	if _, err = c.pool.Exec(ctx, "SELECT briofold_api_payment_finish('bkash_api',$1,$2,$3,$4)", paymentID, p.TransactionStatus, amount, trx); err != nil {
		logPhoneIngestFailure("api_finish", err)
	}
}

// startNagad initializes and completes a Nagad checkout and answers where to send the customer.
func (s *Service) startNagad(ctx context.Context, w http.ResponseWriter, r *http.Request, c *apiCheckout, token, gateway string) {
	cred, err := s.openNagadCredentials(c.WorkspaceID, c.Environment, gateway, c.Sealed)
	if err != nil {
		fail(w, 503, "GATEWAY_NOT_CONFIGURED")
		return
	}
	client, err := newNagad(cred)
	if err != nil {
		fail(w, 503, "GATEWAY_NOT_CONFIGURED")
		return
	}
	// Nagad wants a fresh order id per attempt (letters and digits only).
	b := make([]byte, 9)
	_, _ = rand.Read(b)
	order := fmt.Sprintf("BF%x", b)
	callback := publicAPIBase() + "/v1/public/api-gateways/nagad/callback/" + url.PathEscape(token) + "/" + gateway
	ref, page, err := client.Start(ctx, customerIPv4(r), order, formatTaka(c.PayableMinor), callback)
	if err != nil {
		fail(w, 502, "GATEWAY_UNAVAILABLE")
		return
	}
	if _, err = c.pool.Exec(r.Context(), "SELECT briofold_api_payment_start($1,$2::uuid,$3,$4)", digest(token), gateway, ref, c.PayableMinor); err != nil {
		mapped(w, err)
		return
	}
	write(w, 200, map[string]any{"redirect_url": page})
}

// HandleNagadCallback verifies the payment with Nagad (the query string is never trusted)
// and returns the customer to the checkout.
//
//	GET /v1/public/api-gateways/nagad/callback/{token}/{gatewayID}?payment_ref_id=&status=
func (s *Service) HandleNagadCallback(w http.ResponseWriter, r *http.Request) {
	token, gateway, ref := r.PathValue("token"), r.PathValue("gatewayID"), r.URL.Query().Get("payment_ref_id")
	back := publicWebBase() + "/bn/checkout/" + url.PathEscape(token)
	if !paymentGatewaysEnabled() || !s.ready() || !tokenPattern.MatchString(token) || !uuidPattern.MatchString(gateway) ||
		len(ref) < 4 || len(ref) > 80 {
		http.Redirect(w, r, publicWebBase(), http.StatusFound)
		return
	}
	if !s.budget(w, "api-callback:"+digest(token), 30) {
		return
	}
	if c, err := s.loadAPICheckout(r, token, gateway); err == nil && c.Provider == "nagad_api" {
		if cred, err := s.openNagadCredentials(c.WorkspaceID, c.Environment, gateway, c.Sealed); err == nil {
			s.verifyNagad(r, c, cred, ref)
		}
	}
	http.Redirect(w, r, back, http.StatusFound)
}

func (s *Service) verifyNagad(r *http.Request, c *apiCheckout, cred nagadapi.Credentials, ref string) {
	ctx, cancel := context.WithTimeout(r.Context(), 30*time.Second)
	defer cancel()
	client, err := newNagad(cred)
	if err != nil {
		return
	}
	p, err := client.Verify(ctx, customerIPv4(r), ref)
	if err != nil || (p.PaymentRefID != "" && p.PaymentRefID != ref) {
		return
	}
	status := p.Status
	if status == "Success" {
		status = "Completed" // the database's word for a finished payment
	}
	amount, err := deviceevidence.MinorUnits(strings.TrimSpace(p.Amount))
	if err != nil {
		amount = -1
	}
	var trx any
	if p.IssuerPaymentRef != "" {
		trx = deviceevidence.Identity(s.PayerKey, "api|nagad|"+p.IssuerPaymentRef)
	}
	if _, err = c.pool.Exec(ctx, "SELECT briofold_api_payment_finish('nagad_api',$1,$2,$3,$4)", ref, status, amount, trx); err != nil {
		logPhoneIngestFailure("api_finish", err)
	}
}
