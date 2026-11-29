package checkout

import (
	"context"
	"net/http"
	"net/url"
	"strings"
	"time"

	"github.com/masharzy/briofold/backend/internal/cryptomusapi"
	"github.com/masharzy/briofold/backend/internal/deviceevidence"
)

// Cryptomus (payment automation Phase 11g, flag BRIOFOLD_PAYMENT_GATEWAYS_ENABLED): a crypto invoice priced
// in USD at the shop's own rate (0290/0291). Crypto confirmations can come after the customer has left, so
// Cryptomus's callback is used too; both only trigger a read of the invoice from Cryptomus (bodies are never
// trusted), and the database decides with the 0290 rule.
//
//	GET  /v1/public/api-gateways/cryptomus/return/{token}/{gatewayID}/{order}
//	POST /v1/public/api-gateways/cryptomus/callback/{token}/{gatewayID}/{order}

var newCryptomus = func(c cryptomusapi.Credentials) *cryptomusapi.Client { return cryptomusapi.New(c) }

func (s *Service) startCryptomus(ctx context.Context, w http.ResponseWriter, r *http.Request, c *apiCheckout, token, gateway string) {
	cred, err := openSealedJSON[cryptomusapi.Credentials](s, c, gateway)
	if err != nil || c.Currency != "USD" || c.ProviderAmount < 1 {
		fail(w, 503, "GATEWAY_NOT_CONFIGURED")
		return
	}
	order := newReference()
	if _, err = c.pool.Exec(r.Context(), "SELECT briofold_api_payment_start($1,$2::uuid,$3,$4)", digest(token), gateway, order, c.PayableMinor); err != nil {
		mapped(w, err)
		return
	}
	tail := "/" + url.PathEscape(token) + "/" + gateway + "/" + order
	base := publicAPIBase() + "/v1/public/api-gateways/cryptomus/"
	inv, err := newCryptomus(cred).Create(ctx, order, "USD", foreignText(c.ProviderAmount),
		publicWebBase()+"/bn/checkout/"+url.PathEscape(token), base+"return"+tail, base+"callback"+tail)
	if err != nil {
		fail(w, 502, "GATEWAY_UNAVAILABLE")
		return
	}
	write(w, 200, map[string]any{"redirect_url": inv.URL})
}

func (s *Service) checkCryptomus(r *http.Request) bool {
	token, gateway, order := r.PathValue("token"), r.PathValue("gatewayID"), r.PathValue("order")
	if !paymentGatewaysEnabled() || !s.ready() || !tokenPattern.MatchString(token) || !uuidPattern.MatchString(gateway) || !sslTranPattern.MatchString(order) {
		return false
	}
	c, err := s.loadAPICheckout(r, token, gateway)
	if err != nil || c.Provider != "cryptomus_api" {
		return true
	}
	cred, err := openSealedJSON[cryptomusapi.Credentials](s, c, gateway)
	if err != nil {
		return true
	}
	ctx, cancel := context.WithTimeout(r.Context(), 30*time.Second)
	defer cancel()
	inv, err := newCryptomus(cred).Info(ctx, order)
	if err != nil {
		return true
	}
	var status string
	switch {
	case inv.Paid():
		status = "Completed"
	case inv.Failed():
		status = "Failed"
	default:
		return true // still waiting for the blockchain; the callback comes back later
	}
	amount, err := deviceevidence.MinorUnits(strings.TrimSpace(inv.Amount))
	if err != nil {
		amount = -1
	}
	s.finishForeign(ctx, c, "cryptomus_api", order, status, amount, inv.Currency, inv.TxID)
	return true
}

// HandleCryptomusReturn checks the invoice and returns the customer to the checkout.
func (s *Service) HandleCryptomusReturn(w http.ResponseWriter, r *http.Request) {
	if !paymentGatewaysEnabled() || !s.ready() {
		http.Redirect(w, r, publicWebBase(), http.StatusSeeOther)
		return
	}
	if !s.budget(w, "api-callback:"+digest(r.PathValue("token")), 30) {
		return
	}
	if !s.checkCryptomus(r) {
		http.Redirect(w, r, publicWebBase(), http.StatusSeeOther)
		return
	}
	http.Redirect(w, r, publicWebBase()+"/bn/checkout/"+url.PathEscape(r.PathValue("token")), http.StatusSeeOther)
}

// HandleCryptomusCallback is Cryptomus's server-to-server notice; it only triggers the same check.
func (s *Service) HandleCryptomusCallback(w http.ResponseWriter, r *http.Request) {
	if !paymentGatewaysEnabled() || !s.ready() {
		fail(w, 404, "NOT_FOUND")
		return
	}
	r.Body = http.MaxBytesReader(w, r.Body, 65536)
	if !s.budget(w, "api-notify:"+digest(r.PathValue("token")), 60) {
		return
	}
	if !s.checkCryptomus(r) {
		fail(w, 404, "NOT_FOUND")
		return
	}
	write(w, 200, map[string]any{"ok": true})
}
