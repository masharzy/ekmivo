package checkout

import (
	"context"
	"crypto/rand"
	"encoding/json"
	"errors"
	"fmt"
	"net/http"
	"net/url"
	"strings"
	"time"

	"github.com/masharzy/briofold/backend/internal/deviceevidence"
	"github.com/masharzy/briofold/backend/internal/paystationapi"
)

// PayStation (payment automation Phase 11d, flag BRIOFOLD_PAYMENT_GATEWAYS_ENABLED). The customer
// pays on PayStation's hosted page; PayStation sends the browser back to a callback that carries
// our invoice number in its path, and we read the payment's status from PayStation before the
// database decides (0285 rule). PayStation's callback parameters are never trusted.
//
//	GET|POST /v1/public/api-gateways/paystation/callback/{token}/{gatewayID}/{invoice}

var newPayStation = func(c paystationapi.Credentials) *paystationapi.Client { return paystationapi.New(c) }

func (s *Service) openPayStationCredentials(ws, realm, gateway, sealedB64 string) (paystationapi.Credentials, error) {
	var c paystationapi.Credentials
	plain, err := s.openAPIPlain(ws, realm, gateway, sealedB64)
	if err != nil || json.Unmarshal(plain, &c) != nil || !c.Valid() {
		return c, errors.New("credentials unavailable")
	}
	return c, nil
}

func (s *Service) startPayStation(ctx context.Context, w http.ResponseWriter, r *http.Request, c *apiCheckout, token, gateway string) {
	cred, err := s.openPayStationCredentials(c.WorkspaceID, c.Environment, gateway, c.Sealed)
	if err != nil {
		fail(w, 503, "GATEWAY_NOT_CONFIGURED")
		return
	}
	b := make([]byte, 9)
	_, _ = rand.Read(b)
	invoice := fmt.Sprintf("BF%x", b)
	if _, err = c.pool.Exec(r.Context(), "SELECT briofold_api_payment_start($1,$2::uuid,$3,$4)", digest(token), gateway, invoice, c.PayableMinor); err != nil {
		mapped(w, err)
		return
	}
	reference := c.Reference
	if len(reference) > 50 {
		reference = reference[:50]
	}
	callback := publicAPIBase() + "/v1/public/api-gateways/paystation/callback/" + url.PathEscape(token) + "/" + gateway + "/" + invoice
	page, err := newPayStation(cred).Start(ctx, invoice, formatTaka(c.PayableMinor), reference, callback)
	if err != nil {
		fail(w, 502, "GATEWAY_UNAVAILABLE")
		return
	}
	write(w, 200, map[string]any{"redirect_url": page})
}

// HandlePayStationCallback checks the invoice with PayStation and returns the customer to the checkout.
func (s *Service) HandlePayStationCallback(w http.ResponseWriter, r *http.Request) {
	token, gateway, invoice := r.PathValue("token"), r.PathValue("gatewayID"), r.PathValue("invoice")
	back := publicWebBase() + "/bn/checkout/" + url.PathEscape(token)
	if !paymentGatewaysEnabled() || !s.ready() || !tokenPattern.MatchString(token) || !uuidPattern.MatchString(gateway) ||
		!sslTranPattern.MatchString(invoice) {
		http.Redirect(w, r, publicWebBase(), http.StatusSeeOther)
		return
	}
	if !s.budget(w, "api-callback:"+digest(token), 30) {
		return
	}
	if c, err := s.loadAPICheckout(r, token, gateway); err == nil && c.Provider == "paystation_api" {
		if cred, err := s.openPayStationCredentials(c.WorkspaceID, c.Environment, gateway, c.Sealed); err == nil {
			s.checkPayStation(r, c, cred, invoice)
		}
	}
	http.Redirect(w, r, back, http.StatusSeeOther)
}

func (s *Service) checkPayStation(r *http.Request, c *apiCheckout, cred paystationapi.Credentials, invoice string) {
	ctx, cancel := context.WithTimeout(r.Context(), 30*time.Second)
	defer cancel()
	p, err := newPayStation(cred).Status(ctx, invoice)
	if err != nil {
		return
	}
	var status string
	switch strings.ToLower(p.TrxStatus) {
	case "success":
		status = "Completed"
	case "failed":
		status = "Failed"
	default:
		return // processing or refund: leave the checkout as it is
	}
	amount, err := deviceevidence.MinorUnits(p.PaymentAmount.String())
	if err != nil {
		amount = -1
	}
	var trx any
	if p.TrxID != "" {
		trx = deviceevidence.Identity(s.PayerKey, "api|paystation|"+p.TrxID)
	}
	if _, err = c.pool.Exec(ctx, "SELECT briofold_api_payment_finish('paystation_api',$1,$2,$3,$4)", invoice, status, amount, trx); err != nil {
		logPhoneIngestFailure("api_finish", err)
	}
}
