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
	"github.com/masharzy/briofold/backend/internal/paypalapi"
	"github.com/masharzy/briofold/backend/internal/stripeapi"
)

// Stripe Checkout and PayPal (payment automation Phase 11f, flag BRIOFOLD_PAYMENT_GATEWAYS_ENABLED).
// They charge in USD at the shop's own rate (owner decision 2026-11-29); the database (0290) computes the
// USD amount and confirms the checkout only for that exact currency and amount. The browser's return is
// never trusted: the session/order is read back from Stripe/PayPal.
//
//	GET /v1/public/api-gateways/stripe/return/{token}/{gatewayID}?session_id=
//	GET /v1/public/api-gateways/paypal/return/{token}/{gatewayID}?token=<order id>

var (
	stripeSessionPattern = regexp.MustCompile(`^cs_(test|live)_[A-Za-z0-9]{10,70}$`)
	paypalOrderPattern   = regexp.MustCompile(`^[A-Z0-9]{10,30}$`)
)

var newStripe = func(c stripeapi.Credentials) *stripeapi.Client { return stripeapi.New(c) }
var newPayPal = func(c paypalapi.Credentials) *paypalapi.Client { return paypalapi.New(c) }

func openSealedJSON[T interface{ Valid() bool }](s *Service, c *apiCheckout, gateway string) (T, error) {
	var v T
	plain, err := s.openAPIPlain(c.WorkspaceID, c.Environment, gateway, c.Sealed)
	if err != nil || json.Unmarshal(plain, &v) != nil || !v.Valid() {
		return v, errors.New("credentials unavailable")
	}
	return v, nil
}

func newReference() string {
	b := make([]byte, 9)
	_, _ = rand.Read(b)
	return fmt.Sprintf("BF%x", b)
}

func foreignText(minor int64) string { return fmt.Sprintf("%d.%02d", minor/100, minor%100) }

func (s *Service) startStripe(ctx context.Context, w http.ResponseWriter, r *http.Request, c *apiCheckout, token, gateway string) {
	cred, err := openSealedJSON[stripeapi.Credentials](s, c, gateway)
	if err != nil || c.Currency != "USD" || c.ProviderAmount < 1 {
		fail(w, 503, "GATEWAY_NOT_CONFIGURED")
		return
	}
	base := publicAPIBase() + "/v1/public/api-gateways/stripe/return/" + url.PathEscape(token) + "/" + gateway
	name := c.Reference
	if name == "" || len(name) > 100 {
		name = "Order"
	}
	sess, err := newStripe(cred).Create(ctx, newReference(), "usd", c.ProviderAmount, name, base+"?session_id={CHECKOUT_SESSION_ID}", publicWebBase()+"/bn/checkout/"+url.PathEscape(token))
	if err != nil || !stripeSessionPattern.MatchString(sess.ID) {
		fail(w, 502, "GATEWAY_UNAVAILABLE")
		return
	}
	if _, err = c.pool.Exec(r.Context(), "SELECT briofold_api_payment_start($1,$2::uuid,$3,$4)", digest(token), gateway, sess.ID, c.PayableMinor); err != nil {
		mapped(w, err)
		return
	}
	write(w, 200, map[string]any{"redirect_url": sess.URL})
}

func (s *Service) startPayPal(ctx context.Context, w http.ResponseWriter, r *http.Request, c *apiCheckout, token, gateway string) {
	cred, err := openSealedJSON[paypalapi.Credentials](s, c, gateway)
	if err != nil || c.Currency != "USD" || c.ProviderAmount < 1 {
		fail(w, 503, "GATEWAY_NOT_CONFIGURED")
		return
	}
	client := newPayPal(cred)
	tok, err := client.Token(ctx)
	if err != nil {
		fail(w, 502, "GATEWAY_UNAVAILABLE")
		return
	}
	ret := publicAPIBase() + "/v1/public/api-gateways/paypal/return/" + url.PathEscape(token) + "/" + gateway
	order, page, err := client.Create(ctx, tok, newReference(), "USD", foreignText(c.ProviderAmount), ret, publicWebBase()+"/bn/checkout/"+url.PathEscape(token))
	if err != nil || !paypalOrderPattern.MatchString(order) {
		fail(w, 502, "GATEWAY_UNAVAILABLE")
		return
	}
	if _, err = c.pool.Exec(r.Context(), "SELECT briofold_api_payment_start($1,$2::uuid,$3,$4)", digest(token), gateway, order, c.PayableMinor); err != nil {
		mapped(w, err)
		return
	}
	write(w, 200, map[string]any{"redirect_url": page})
}

func (s *Service) apiReturnGuard(w http.ResponseWriter, r *http.Request, id string, pattern *regexp.Regexp) (token, gateway, back string, ok bool) {
	token, gateway = r.PathValue("token"), r.PathValue("gatewayID")
	back = publicWebBase() + "/bn/checkout/" + url.PathEscape(token)
	if !paymentGatewaysEnabled() || !s.ready() || !tokenPattern.MatchString(token) || !uuidPattern.MatchString(gateway) || !pattern.MatchString(id) {
		http.Redirect(w, r, publicWebBase(), http.StatusSeeOther)
		return "", "", "", false
	}
	if !s.budget(w, "api-callback:"+digest(token), 30) {
		return "", "", "", false
	}
	return token, gateway, back, true
}

func (s *Service) finishForeign(ctx context.Context, c *apiCheckout, provider, id, status string, amount int64, currency, trxSource string) {
	var trx any
	if trxSource != "" {
		trx = deviceevidence.Identity(s.PayerKey, "api|"+provider+"|"+trxSource)
	}
	if _, err := c.pool.Exec(ctx, "SELECT briofold_api_payment_finish($1,$2,$3,$4,$5,$6)", provider, id, status, amount, strings.ToUpper(currency), trx); err != nil {
		logPhoneIngestFailure("api_finish", err)
	}
}

// HandleStripeReturn reads the Checkout Session from Stripe and returns the customer to the checkout.
func (s *Service) HandleStripeReturn(w http.ResponseWriter, r *http.Request) {
	id := r.URL.Query().Get("session_id")
	token, gateway, back, ok := s.apiReturnGuard(w, r, id, stripeSessionPattern)
	if !ok {
		return
	}
	if c, err := s.loadAPICheckout(r, token, gateway); err == nil && c.Provider == "stripe_api" {
		if cred, err := openSealedJSON[stripeapi.Credentials](s, c, gateway); err == nil {
			ctx, cancel := context.WithTimeout(r.Context(), 30*time.Second)
			defer cancel()
			if sess, err := newStripe(cred).Get(ctx, id); err == nil {
				switch {
				case sess.PaymentStatus == "paid":
					s.finishForeign(ctx, c, "stripe_api", id, "Completed", sess.AmountTotal, sess.Currency, sess.PaymentIntent)
				case sess.Status == "expired":
					s.finishForeign(ctx, c, "stripe_api", id, "Failed", sess.AmountTotal, sess.Currency, "")
				}
			}
		}
	}
	http.Redirect(w, r, back, http.StatusSeeOther)
}

// HandlePayPalReturn captures the approved order with PayPal and returns the customer to the checkout.
func (s *Service) HandlePayPalReturn(w http.ResponseWriter, r *http.Request) {
	id := r.URL.Query().Get("token") // PayPal puts the order id in "token"
	token, gateway, back, ok := s.apiReturnGuard(w, r, id, paypalOrderPattern)
	if !ok {
		return
	}
	if c, err := s.loadAPICheckout(r, token, gateway); err == nil && c.Provider == "paypal_api" {
		if cred, err := openSealedJSON[paypalapi.Credentials](s, c, gateway); err == nil {
			ctx, cancel := context.WithTimeout(r.Context(), 30*time.Second)
			defer cancel()
			client := newPayPal(cred)
			if tok, err := client.Token(ctx); err == nil {
				if cp, err := client.Capture(ctx, tok, id); err == nil && cp.Status == "COMPLETED" {
					amount, err := deviceevidence.MinorUnits(strings.TrimSpace(cp.Value))
					if err != nil {
						amount = -1
					}
					s.finishForeign(ctx, c, "paypal_api", id, "Completed", amount, cp.Currency, cp.CaptureID)
				}
			}
		}
	}
	http.Redirect(w, r, back, http.StatusSeeOther)
}
