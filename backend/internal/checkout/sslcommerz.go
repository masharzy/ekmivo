package checkout

import (
	"context"
	"crypto/rand"
	"encoding/json"
	"errors"
	"fmt"
	"net/http"
	"net/url"
	"regexp"
	"strings"
	"time"

	"github.com/masharzy/briofold/backend/internal/deviceevidence"
	"github.com/masharzy/briofold/backend/internal/sslcommerzapi"
)

// SSLCommerz (payment automation Phase 11c, flag BRIOFOLD_PAYMENT_GATEWAYS_ENABLED). The customer
// pays on SSLCommerz's hosted page (cards, banks, wallets); SSLCommerz posts the customer's browser
// back to us and we validate the payment with SSLCommerz before the database decides (0285 rule).
//
//	POST /v1/public/api-gateways/sslcommerz/{result}/{token}/{gatewayID}   result = success|fail|cancel|ipn

var sslTranPattern = regexp.MustCompile(`^BF[0-9a-f]{18}$`)

var newSSLCommerz = func(c sslcommerzapi.Credentials) *sslcommerzapi.Client { return sslcommerzapi.New(c) }

func (s *Service) openSSLCommerzCredentials(ws, realm, gateway, sealedB64 string) (sslcommerzapi.Credentials, error) {
	var c sslcommerzapi.Credentials
	plain, err := s.openAPIPlain(ws, realm, gateway, sealedB64)
	if err != nil || json.Unmarshal(plain, &c) != nil || !c.Valid() {
		return c, errors.New("credentials unavailable")
	}
	return c, nil
}

func (s *Service) startSSLCommerz(ctx context.Context, w http.ResponseWriter, r *http.Request, c *apiCheckout, token, gateway string) {
	cred, err := s.openSSLCommerzCredentials(c.WorkspaceID, c.Environment, gateway, c.Sealed)
	if err != nil {
		fail(w, 503, "GATEWAY_NOT_CONFIGURED")
		return
	}
	b := make([]byte, 9)
	_, _ = rand.Read(b)
	tran := fmt.Sprintf("BF%x", b)
	back := publicAPIBase() + "/v1/public/api-gateways/sslcommerz/"
	tail := "/" + url.PathEscape(token) + "/" + gateway
	name := c.Reference
	if name == "" || len(name) > 100 {
		name = "Order"
	}
	// Record first: a payment SSLCommerz confirms must always find its row.
	if _, err = c.pool.Exec(r.Context(), "SELECT briofold_api_payment_start($1,$2::uuid,$3,$4)", digest(token), gateway, tran, c.PayableMinor); err != nil {
		mapped(w, err)
		return
	}
	page, err := newSSLCommerz(cred).Start(ctx, sslcommerzapi.Session{TranID: tran, Amount: formatTaka(c.PayableMinor),
		SuccessURL: back + "success" + tail, FailURL: back + "fail" + tail, CancelURL: back + "cancel" + tail, IPNURL: back + "ipn" + tail, ProductName: name})
	if err != nil {
		fail(w, 502, "GATEWAY_UNAVAILABLE")
		return
	}
	write(w, 200, map[string]any{"redirect_url": page})
}

// HandleSSLCommerzReturn validates with SSLCommerz (posted fields are never trusted) and sends the
// customer back to the checkout, which shows the database's state.
func (s *Service) HandleSSLCommerzReturn(w http.ResponseWriter, r *http.Request) {
	token, gateway, result := r.PathValue("token"), r.PathValue("gatewayID"), r.PathValue("result")
	back := publicWebBase() + "/bn/checkout/" + url.PathEscape(token)
	if !paymentGatewaysEnabled() || !s.ready() || !tokenPattern.MatchString(token) || !uuidPattern.MatchString(gateway) {
		http.Redirect(w, r, publicWebBase(), http.StatusSeeOther)
		return
	}
	ipn := result == "ipn" // SSLCommerz's server notice (Phase 12e): same check, answers instead of redirecting
	if result != "success" && !ipn {
		http.Redirect(w, r, back, http.StatusSeeOther)
		return
	}
	if !s.budget(w, "api-callback:"+digest(token), 30) {
		return
	}
	r.Body = http.MaxBytesReader(w, r.Body, 65536)
	if r.ParseForm() == nil {
		tran, val := r.PostForm.Get("tran_id"), r.PostForm.Get("val_id")
		if sslTranPattern.MatchString(tran) && len(val) <= 100 {
			if c, err := s.loadAPICheckout(r, token, gateway); err == nil && c.Provider == "sslcommerz_api" {
				if cred, err := s.openSSLCommerzCredentials(c.WorkspaceID, c.Environment, gateway, c.Sealed); err == nil {
					s.validateSSLCommerz(r, c, cred, tran, val)
				}
			}
		}
	}
	if ipn {
		write(w, 200, map[string]any{"ok": true})
		return
	}
	http.Redirect(w, r, back, http.StatusSeeOther)
}

func (s *Service) validateSSLCommerz(r *http.Request, c *apiCheckout, cred sslcommerzapi.Credentials, tran, val string) {
	ctx, cancel := context.WithTimeout(r.Context(), 30*time.Second)
	defer cancel()
	client := newSSLCommerz(cred)
	var p sslcommerzapi.Payment
	var err error
	if val != "" {
		p, err = client.Validate(ctx, val)
	}
	if val == "" || err != nil || p.TranID != tran {
		if p, err = client.ByTransaction(ctx, tran); err != nil {
			return
		}
	}
	if p.TranID != tran {
		return
	}
	if (p.Status == "VALID" || p.Status == "VALIDATED") && p.RiskLevel == "1" {
		// SSLCommerz holds risky payments for the shop's own review: leave the checkout open.
		return
	}
	status := "Failed"
	if p.Paid() {
		status = "Completed"
	}
	amount, err := deviceevidence.MinorUnits(strings.TrimSpace(p.Amount))
	if err != nil {
		amount = -1
	}
	var trx any
	if p.BankTranID != "" {
		trx = deviceevidence.Identity(s.PayerKey, "api|sslcommerz|"+p.BankTranID)
	}
	if _, err = c.pool.Exec(ctx, "SELECT briofold_api_payment_finish('sslcommerz_api',$1,$2,$3,$4)", tran, status, amount, trx); err != nil {
		logPhoneIngestFailure("api_finish", err)
	}
}
