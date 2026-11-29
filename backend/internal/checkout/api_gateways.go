package checkout

import (
	"context"
	"encoding/base64"
	"encoding/json"
	"errors"
	"net/http"
	"net/url"
	"os"
	"strings"
	"time"

	"github.com/jackc/pgx/v5/pgxpool"

	"github.com/masharzy/briofold/backend/internal/bkashapi"
	"github.com/masharzy/briofold/backend/internal/deviceevidence"
)

// API gateways (payment automation Phase 11a, flag BRIOFOLD_PAYMENT_GATEWAYS_ENABLED),
// starting with bKash Tokenized Checkout. The customer pays on bKash's page; this
// server executes the payment and hands bKash's answer to the database (0285),
// which confirms the checkout only for Completed and the exact amount.
//
//	POST /v1/workspaces/{ws}/gateways/{id}/api                {"credentials":{...}|null}   (dashboard, owner/admin)
//	POST /v1/public/checkout/{token}/api/{gatewayID}          start, answers {redirect_url}
//	GET  /v1/public/api-gateways/bkash/callback?t=&g=&paymentID=&status=   bKash returns here

// sealAPICredentials seals credentials for one gateway; the database never sees them in clear.
func (s *Service) sealAPICredentials(ws, realm, gateway string, c bkashapi.Credentials) ([]byte, error) {
	if s.Pipeline == nil || len(s.Pipeline.Key) != 32 {
		return nil, errors.New("sealing key unavailable")
	}
	plain, _ := json.Marshal(c)
	return deviceevidence.Encrypt(s.Pipeline.Key, plain, "gateway-api|"+ws+"|"+realm+"|"+gateway)
}

func (s *Service) openAPICredentials(ws, realm, gateway, sealedB64 string) (bkashapi.Credentials, error) {
	var c bkashapi.Credentials
	sealed, err := base64.StdEncoding.DecodeString(sealedB64)
	if err != nil || s.Pipeline == nil || len(s.Pipeline.Key) != 32 {
		return c, errors.New("credentials unavailable")
	}
	plain, err := deviceevidence.Decrypt(s.Pipeline.Key, sealed, "gateway-api|"+ws+"|"+realm+"|"+gateway)
	if err != nil || json.Unmarshal(plain, &c) != nil || !c.Valid() {
		return c, errors.New("credentials unavailable")
	}
	return c, nil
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

type apiCheckout struct {
	WorkspaceID  string `json:"workspace_id"`
	Environment  string `json:"environment"`
	IntentID     string `json:"intent_id"`
	Reference    string `json:"reference"`
	Provider     string `json:"provider"`
	PayableMinor int64  `json:"payable_minor"`
	Sandbox      bool   `json:"sandbox"`
	Sealed       string `json:"sealed"`
	pool         *pgxpool.Pool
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
	if len(raw) == 0 || string(raw) == "null" || json.Unmarshal(raw, &c) != nil || c.Provider != "bkash_api" {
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
	cred, err := s.openAPICredentials(c.WorkspaceID, c.Environment, gateway, c.Sealed)
	if err != nil {
		fail(w, 503, "GATEWAY_NOT_CONFIGURED")
		return
	}
	ctx, cancel := context.WithTimeout(r.Context(), 30*time.Second)
	defer cancel()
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
	if err == nil {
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
