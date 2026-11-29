package main

import (
	"context"
	"crypto/rand"
	"database/sql"
	"encoding/hex"
	"encoding/json"
	"errors"
	_ "github.com/masharzy/briofold/backend/internal/envcompat"
	"log"
	"net/http"
	"os"
	"os/signal"
	"syscall"
	"time"

	_ "github.com/jackc/pgx/v5/stdlib"
	"github.com/masharzy/briofold/backend/internal/authz"
	"github.com/masharzy/briofold/backend/internal/checkout"
	"github.com/masharzy/briofold/backend/internal/receiptnotice"
	"github.com/masharzy/briofold/backend/internal/servicehealth"
	"github.com/masharzy/briofold/backend/internal/workerruntime"
)

type responseError struct {
	Code    string `json:"code"`
	Message string `json:"message"`
}

func writeJSON(w http.ResponseWriter, status int, payload any) {
	w.Header().Set("Content-Type", "application/json")
	w.Header().Set("Cache-Control", "no-store")
	w.WriteHeader(status)
	_ = json.NewEncoder(w).Encode(payload)
}
// observed records whether a platform-side handler answered without a server
// error. Client errors (4xx) are the caller's problem and are not recorded.
func observed(c servicehealth.Component, h http.HandlerFunc) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		rec := &statusRecorder{ResponseWriter: w, status: http.StatusOK}
		h(rec, r)
		if rec.status >= 500 {
			servicehealth.Result(c, false)
		} else if rec.status < 400 {
			servicehealth.Result(c, true)
		}
	}
}

type statusRecorder struct {
	http.ResponseWriter
	status int
	wrote  bool
}

func (s *statusRecorder) WriteHeader(code int) {
	if !s.wrote {
		s.status, s.wrote = code, true
	}
	s.ResponseWriter.WriteHeader(code)
}
func (s *statusRecorder) Write(b []byte) (int, error) {
	s.wrote = true
	return s.ResponseWriter.Write(b)
}
func (s *statusRecorder) Unwrap() http.ResponseWriter { return s.ResponseWriter }

func merchantError(w http.ResponseWriter, status int, code, message string, retryable bool) {
	id := make([]byte, 12)
	if _, err := rand.Read(id); err != nil {
		// Missing entropy is a dependency failure: do not send a fake request ID.
		writeJSON(w, http.StatusServiceUnavailable, map[string]any{"error": map[string]any{
			"code": "AUTH_SERVICE_UNAVAILABLE", "message": "Request identifier unavailable", "retryable": true}})
		return
	}
	correlationID := hex.EncodeToString(id)
	w.Header().Set("X-Correlation-ID", correlationID)
	writeJSON(w, status, map[string]any{"error": map[string]any{
		"code": code, "message": message, "retryable": retryable, "correlation_id": correlationID}})
}
func authFailure(w http.ResponseWriter, err error) {
	switch {
	case errors.Is(err, authz.ErrUnauthorized):
		writeJSON(w, http.StatusUnauthorized, responseError{Code: "UNAUTHENTICATED", Message: "Sign in required"})
	case errors.Is(err, authz.ErrMFANeeded):
		writeJSON(w, http.StatusForbidden, responseError{Code: "MFA_REQUIRED", Message: "Administrator verification required"})
	case errors.Is(err, authz.ErrForbidden):
		writeJSON(w, http.StatusForbidden, responseError{Code: "ACCESS_DENIED", Message: "Not authorized"})
	default:
		writeJSON(w, http.StatusServiceUnavailable, responseError{Code: "AUTH_SERVICE_UNAVAILABLE", Message: "Authorization unavailable"})
	}
}
func newHandler() http.Handler { return newHandlerWithRepository(nil) }
func newHandlerWithRepository(repo *authz.Repository) http.Handler {
	return newHandlerWithCheckout(repo, nil)
}
func newHandlerWithCheckout(repo *authz.Repository, pay *checkout.Service) http.Handler {
	mux := http.NewServeMux()
	mux.HandleFunc("GET /v1/workspaces/{workspaceID}/inbox-connections", pay.HandleInboxConnection)
	mux.HandleFunc("POST /v1/workspaces/{workspaceID}/inbox-connections/{connectionID}/disconnect", pay.HandleInboxConnection)
	mux.HandleFunc("POST /v1/workspaces/{workspaceID}/inbox", pay.HandleWebInbox)
	mux.HandleFunc("OPTIONS /v1/workspaces/{workspaceID}/inbox", pay.HandleWebInbox)
	mux.HandleFunc("GET /v1/workspaces/{workspaceID}/inbox/realtime", pay.HandleInboxRealtime)
	mux.HandleFunc("GET /v1/workspaces/{workspaceID}/inbox/avatar/{threadID}", pay.HandleInboxAvatar)
	mux.HandleFunc("GET /v1/workspaces/{workspaceID}/website-chat", pay.HandleWebsiteSettings)
	mux.HandleFunc("POST /v1/workspaces/{workspaceID}/website-chat", pay.HandleWebsiteSettings)
	mux.HandleFunc("GET /v1/workspaces/{workspaceID}/ai-selling", pay.HandleAISelling)
	mux.HandleFunc("POST /v1/workspaces/{workspaceID}/ai-selling", pay.HandleAISelling)
	mux.HandleFunc("GET /v1/workspaces/{workspaceID}/ai-payment-reviews", pay.HandleAIPaymentReviews)
	mux.HandleFunc("POST /v1/workspaces/{workspaceID}/ai-payment-reviews", pay.HandleAIPaymentReviews)
	mux.HandleFunc("GET /v1/workspaces/{workspaceID}/comments", pay.HandleComments)
	mux.HandleFunc("GET /v1/workspaces/{workspaceID}/commerce", pay.HandleCommerce)
	mux.HandleFunc("POST /v1/workspaces/{workspaceID}/commerce", pay.HandleCommerce)
	mux.HandleFunc("POST /v1/commerce/orders", pay.HandleCommerceAPI)
	mux.HandleFunc("GET /v1/commerce/orders", pay.HandleCommerceAPI)
	mux.HandleFunc("POST /v1/products", pay.HandleProductAPI)
	mux.HandleFunc("GET /v1/products", pay.HandleProductAPI)
	mux.HandleFunc("GET /v1/products/{id}", pay.HandleProductAPI)
	mux.HandleFunc("PUT /v1/products/{id}", pay.HandleProductAPI)
	mux.HandleFunc("DELETE /v1/products/{id}", pay.HandleProductAPI)
	mux.HandleFunc("PUT /v1/products/{id}/stock", pay.HandleProductAPI)
	mux.HandleFunc("GET /v1/workspaces/{workspaceID}/crm", pay.HandleCustomers)
	mux.HandleFunc("POST /v1/workspaces/{workspaceID}/crm", pay.HandleCustomers)
	mux.HandleFunc("GET /v1/workspaces/{workspaceID}/growth", pay.HandleGrowth)
	mux.HandleFunc("POST /v1/workspaces/{workspaceID}/growth", pay.HandleGrowth)
	mux.HandleFunc("POST /v1/customer-verify", pay.HandleCustomerVerify)
	mux.HandleFunc("POST /v1/crm/customers", pay.HandleCustomerAPI)
	mux.HandleFunc("POST /v1/workspaces/{workspaceID}/comments", pay.HandleComments)
	mux.HandleFunc("POST /v1/channels/website/{siteID}", pay.HandleWebsiteChat)
	mux.HandleFunc("OPTIONS /v1/channels/website/{siteID}", pay.HandleWebsiteChat)
	mux.HandleFunc("GET /v1/channels/website/widget.js", pay.HandleWebsiteWidget)
	mux.HandleFunc("POST /v1/workspaces/{workspaceID}/ai/test", pay.HandleAITest)
	mux.HandleFunc("POST /v1/workspaces/{workspaceID}/ai/studio-test", pay.HandleStudioTest)
	mux.HandleFunc("POST /v1/workspaces/{workspaceID}/ai/knowledge-import", pay.HandleKnowledgeImport)
	mux.HandleFunc("POST /v1/workspaces/{workspaceID}/inbox-connect", pay.HandleInboxOAuthBegin)
	mux.HandleFunc("GET /v1/platform/channel-config", pay.HandleChannelPlatform)
	mux.HandleFunc("POST /v1/platform/channel-config", pay.HandleChannelPlatform)
	mux.HandleFunc("GET /v1/workspaces/{workspaceID}/inbox-channel-status", pay.HandleChannelReadiness)
	mux.HandleFunc("POST /v1/workspaces/{workspaceID}/inbox-telegram", pay.HandleTelegramConnect)
	mux.HandleFunc("POST /v1/channels/telegram/{botID}/webhook", observed(servicehealth.Chat, pay.HandleTelegramWebhook))
	mux.HandleFunc("GET /v1/channels/meta/callback", pay.HandleInboxOAuthCallback)
	mux.HandleFunc("GET /v1/channels/media/{mediaID}", pay.HandleInboxMedia)
	mux.HandleFunc("POST /v1/channels/upload/{mediaID}", pay.HandleInboxUpload)
	mux.HandleFunc("OPTIONS /v1/channels/upload/{mediaID}", pay.HandleInboxUpload)
	mux.HandleFunc("POST /v1/channels/woocommerce/{sourceID}", pay.HandleWooWebhook)
	mux.HandleFunc("GET /v1/channels/meta/webhook", pay.HandleInboxWebhook)
	mux.HandleFunc("POST /v1/channels/meta/webhook", observed(servicehealth.Chat, pay.HandleInboxWebhook))
	mux.HandleFunc("POST /v1/workspaces/{workspaceID}/inbox-connections", pay.HandleInboxConnection)
	mux.HandleFunc("GET /v1/workspaces/{workspaceID}/mobile-devices", pay.HandleMobileDevices)
	mux.HandleFunc("POST /v1/workspaces/{workspaceID}/mobile-devices", pay.HandleMobileDevices)
	mux.HandleFunc("POST /v1/workspaces/{workspaceID}/mobile-devices/{mobileID}/{mobileAction}", pay.HandleMobileDevices)
	mux.HandleFunc("GET /v1/platform/workspaces/{workspaceID}/payment-usage", pay.HandleAdminPlanUsage)
	mux.HandleFunc("GET /v1/platform/workspaces/{workspaceID}/operations/{resource}", pay.HandleAdminWorkspaceOperations)
	mux.HandleFunc("POST /v1/public-sandbox/receiver/{receiverID}", pay.HandlePublicSandboxReceiver)
	mux.HandleFunc("GET /v1/workspaces/{workspaceID}/activity/{activityKind}", pay.HandleActivity)
	mux.HandleFunc("POST /v1/public/checkout/{token}/notices/{noticeAction}", pay.HandleNotice)
	mux.HandleFunc("POST /v1/public/checkout/{token}/refunds", pay.HandlePublicRefund)
	mux.HandleFunc("GET /v1/public/documents/{token}", pay.HandlePublicDocument)
	mux.HandleFunc("POST /v1/public/documents/{token}", pay.HandlePublicDocument)
	mux.HandleFunc("POST /v1/public/documents/{token}/files", pay.HandlePublicFile)
	mux.HandleFunc("GET /v1/workspaces/{workspaceID}/files/{fileID}", pay.HandleFile)
	mux.HandleFunc("GET /v1/workspaces/{workspaceID}/integrations", pay.HandleIntegrations)
	mux.HandleFunc("POST /v1/workspaces/{workspaceID}/integrations", pay.HandleIntegrations)
	mux.HandleFunc("POST /v1/workspaces/{workspaceID}/integrations/{integrationID}/{integrationAction}", pay.HandleIntegrations)
	mux.HandleFunc("GET /v1/workspaces/{workspaceID}/sandbox/{sandboxAction}", pay.HandleSandboxTools)
	mux.HandleFunc("POST /v1/workspaces/{workspaceID}/sandbox/{sandboxAction}", pay.HandleSandboxTools)
	mux.HandleFunc("GET /v1/workspaces/{workspaceID}/reports", pay.HandleReports)
	mux.HandleFunc("GET /v1/workspaces/{workspaceID}/reports/ledger", pay.HandleReportLedger)
	mux.HandleFunc("GET /v1/workspaces/{workspaceID}/notifications", pay.HandleNotifications)
	mux.HandleFunc("POST /v1/workspaces/{workspaceID}/notifications/{notificationID}/read", pay.HandleNotifications)
	mux.HandleFunc("GET /v1/workspaces/{workspaceID}/workspace-tools/{tool}", pay.HandleWorkspaceTools)
	mux.HandleFunc("GET /v1/workspaces/{workspaceID}/workspace-tools/{tool}/{targetID}", pay.HandleWorkspaceTools)
	mux.HandleFunc("POST /v1/workspaces/{workspaceID}/workspace-tools/{tool}", pay.HandleWorkspaceTools)
	mux.HandleFunc("POST /v1/workspaces/{workspaceID}/workspace-tools/{tool}/{targetID}", pay.HandleWorkspaceTools)
	mux.HandleFunc("POST /v1/workspace-invites/{tool}", pay.HandleWorkspaceTools)
	mux.HandleFunc("POST /v1/platform/payment-support/{ticketID}/reply", pay.HandleSupportReply)
	mux.HandleFunc("GET /v1/workspaces/{workspaceID}/billing/limits", func(w http.ResponseWriter, r *http.Request) {
		r.SetPathValue("billingAction", "limits")
		pay.HandleBilling(w, r)
	})
	mux.HandleFunc("POST /v1/platform/purchase-intents/{intentID}/quote", pay.HandleSubscriptionCouponQuote)
	mux.HandleFunc("GET /v1/platform/purchase-intents/{intentID}/quote", pay.HandleSubscriptionCouponQuote)
	mux.HandleFunc("GET /v1/admin/billing/coupons", pay.HandleSubscriptionCouponsAdmin)
	mux.HandleFunc("POST /v1/admin/billing/coupons", pay.HandleSubscriptionCouponsAdmin)
	mux.HandleFunc("GET /v1/workspaces/{workspaceID}/billing", pay.HandleBilling)
	// Store-first platform Order Summary; seller checkout routes remain separate.
	mux.HandleFunc("GET /v1/workspaces/{workspaceID}/subscription-orders/{intentID}", pay.HandleSubscriptionOrder)
	mux.HandleFunc("POST /v1/workspaces/{workspaceID}/subscription-orders/{intentID}/{orderAction}", pay.HandleSubscriptionOrder)
	mux.HandleFunc("GET /v1/workspaces/{workspaceID}/billing/usage", func(w http.ResponseWriter, r *http.Request) {
		r.SetPathValue("billingAction", "usage")
		pay.HandleBilling(w, r)
	})
	mux.HandleFunc("POST /v1/workspaces/{workspaceID}/billing/{billingAction}", pay.HandleBilling)
	mux.HandleFunc("GET /v1/workspaces/{workspaceID}/privacy", pay.HandlePrivacy)
	mux.HandleFunc("POST /v1/workspaces/{workspaceID}/privacy", pay.HandlePrivacy)
	mux.HandleFunc("POST /v1/workspaces/{workspaceID}/privacy/{requestID}/cancel", pay.HandlePrivacy)
	mux.HandleFunc("POST /v1/workspaces/{workspaceID}/exports", pay.HandleExports)
	mux.HandleFunc("GET /v1/workspaces/{workspaceID}/exports/{exportID}", pay.HandleExports)
	mux.HandleFunc("GET /v1/workspaces/{workspaceID}/exports/{exportID}/{exportAction}", pay.HandleExports)
	// Store-first SaaS payment handoff, intentionally distinct from seller checkout.
	mux.HandleFunc("GET /v1/workspaces/{workspaceID}/subscription-purchases/{intentID}/payment", pay.HandleSubscriptionPayment)
	mux.HandleFunc("POST /v1/workspaces/{workspaceID}/subscription-purchases/{intentID}/payment", pay.HandleSubscriptionPayment)
	mux.HandleFunc("POST /v1/workspaces/{workspaceID}/billing", pay.HandleBilling)
	mux.HandleFunc("POST /v1/workspaces/{workspaceID}/billing/free", func(w http.ResponseWriter, r *http.Request) {
		r.SetPathValue("billingAction", "free")
		pay.HandleBilling(w, r)
	})
	mux.HandleFunc("POST /v1/workspaces/{workspaceID}/billing/{invoiceID}/{billingAction}", pay.HandleBilling)
	// Verified-only prepaid AI credit purchases; separate from gateway subscriptions.
	mux.HandleFunc("POST /v1/workspaces/{workspaceID}/ai-credits/purchase", func(w http.ResponseWriter, r *http.Request) {
		r.SetPathValue("aiCreditAction", "purchase")
		pay.HandleAICreditTopup(w, r)
	})
	// One-time free credit; flag BRIOFOLD_AI_FREE_CREDIT_ENABLED, amount fixed in SQL (0259).
	mux.HandleFunc("POST /v1/workspaces/{workspaceID}/ai-credits/free", func(w http.ResponseWriter, r *http.Request) {
		r.SetPathValue("aiCreditAction", "free")
		pay.HandleAICreditTopup(w, r)
	})
	mux.HandleFunc("POST /v1/workspaces/{workspaceID}/ai-credits/{topupID}/reconcile", func(w http.ResponseWriter, r *http.Request) {
		r.SetPathValue("aiCreditAction", "reconcile")
		pay.HandleAICreditTopup(w, r)
	})
	for _, method := range []string{"GET", "POST", "PATCH"} {
		mux.HandleFunc(method+" /v1/workspaces/{workspaceID}/documents/{document}", pay.HandleDocuments)
		mux.HandleFunc(method+" /v1/workspaces/{workspaceID}/documents/{document}/{documentID}", pay.HandleDocuments)
		mux.HandleFunc(method+" /v1/workspaces/{workspaceID}/documents/{document}/{documentID}/{documentAction}", pay.HandleDocuments)
	}
	mux.HandleFunc("POST /v1/workspaces/{workspaceID}/documents/{document}/commands/{documentAction}", pay.HandleDocuments)
	for _, method := range []string{"GET", "POST"} {
		mux.HandleFunc(method+" /v1/workspaces/{workspaceID}/refunds", pay.HandleRefunds)
		mux.HandleFunc(method+" /v1/workspaces/{workspaceID}/refunds/{refundID}", pay.HandleRefunds)
		mux.HandleFunc(method+" /v1/workspaces/{workspaceID}/refunds/{refundID}/{refundAction}", pay.HandleRefunds)
		mux.HandleFunc(method+" /v1/workspaces/{workspaceID}/reconciliation", pay.HandleReconciliation)
		mux.HandleFunc(method+" /v1/workspaces/{workspaceID}/reconciliation/{reconcileAction}", pay.HandleReconciliation)
	}
	mux.HandleFunc("GET /v1/workspaces/{workspaceID}/phones", pay.HandlePhones)
	mux.HandleFunc("POST /v1/workspaces/{workspaceID}/phones", pay.HandlePhones)
	mux.HandleFunc("POST /v1/workspaces/{workspaceID}/phones/{phoneID}/{phoneAction}", pay.HandlePhones)
	mux.HandleFunc("POST /v1/workspaces/{workspaceID}/automatic-webhook-secret", pay.HandleSigningSecret)
	mux.HandleFunc("GET /v1/workspaces/{workspaceID}/operations/{resource}", pay.HandleOperations)
	mux.HandleFunc("GET /v1/workspaces/{workspaceID}/operations/{resource}/{resourceID}", pay.HandleOperations)
	mux.HandleFunc("POST /v1/workspaces/{workspaceID}/operations/{resource}", pay.HandleOperations)
	mux.HandleFunc("POST /v1/workspaces/{workspaceID}/operations/{resource}/{resourceID}/{action}", pay.HandleOperations)
	mux.HandleFunc("POST /v1/device/{action}", observed(servicehealth.SMS, pay.HandleDevice))
	mux.HandleFunc("GET /v1/workspaces/{workspaceID}/linked-sources", pay.HandleSources)
	mux.HandleFunc("POST /v1/workspaces/{workspaceID}/linked-sources", pay.HandleSources)
	// Public merchant integration: resolve tenant/realm from the authenticated API key.
	// Keep workspace-prefixed routes for existing signed-in dashboard clients.
	merchantByKey := func(w http.ResponseWriter, r *http.Request) {
		if action := r.PathValue("action"); action != "" && action != "cancel" && action != "verify-transaction" && action != "verify" {
			merchantError(w, http.StatusNotFound, "NOT_FOUND", "Unknown payment action", false)
			return
		}
		if r.URL.Query().Has("environment") {
			merchantError(w, http.StatusBadRequest, "ENVIRONMENT_FROM_KEY", "Environment is selected by your API key, not the URL", false)
			return
		}
		authorization := r.Header.Get("Authorization")
		if len(authorization) < len("Bearer ") || authorization[:len("Bearer ")] != "Bearer " {
			merchantError(w, http.StatusUnauthorized, "INVALID_API_KEY", "A server API key is required", false)
			return
		}
		_, realm, _, valid := authz.ParseMerchantToken(authorization[len("Bearer "):])
		if !valid {
			merchantError(w, http.StatusUnauthorized, "INVALID_API_KEY", "Invalid API key", false)
			return
		}
		if repo == nil || pay == nil {
			merchantError(w, http.StatusServiceUnavailable, "AUTH_SERVICE_UNAVAILABLE", "Merchant API is unavailable", true)
			return
		}
		scope := "payments:read"
		if r.Method != http.MethodGet && r.PathValue("action") != "verify-transaction" && r.PathValue("action") != "verify" {
			scope = "payments:write"
		}
		credential, err := repo.AuthenticateMerchant(r.Context(), authorization, realm, scope)
		if err != nil {
			switch {
			case errors.Is(err, authz.ErrUnauthorized):
				merchantError(w, http.StatusUnauthorized, "INVALID_API_KEY", "Invalid or expired API key", false)
			case errors.Is(err, authz.ErrForbidden):
				merchantError(w, http.StatusForbidden, "SCOPE_DENIED", "API key cannot perform this action", false)
			default:
				merchantError(w, http.StatusServiceUnavailable, "AUTH_SERVICE_UNAVAILABLE", "Merchant authorization is unavailable", true)
			}
			return
		}
		// The caller cannot select any other workspace or the other financial database.
		next := r.Clone(r.Context())
		u := *next.URL
		query := u.Query()
		query.Set("environment", string(credential.Environment))
		u.RawQuery = query.Encode()
		next.URL = &u
		next.SetPathValue("workspaceID", credential.WorkspaceID)
		next = checkout.WithAuthenticatedMerchant(next, credential)
		if next.PathValue("action") == "verify-transaction" {
			pay.HandleTransactionLookup(w, next)
			return
		}
		if next.PathValue("action") == "verify" {
			pay.HandleSimpleVerify(w, next)
			return
		}
		if r.URL.Path == "/v1/payment/create" {
			pay.HandleSimpleCreate(w, next)
			return
		}
		pay.HandleMerchant(w, next)
	}
	mux.HandleFunc("POST /v1/payment/create", merchantByKey)
	// UddoktaPay-compatible routes (Phase 9a, flag BRIOFOLD_UDDOKTAPAY_COMPAT_ENABLED; 404 while off).
	uddokta := func(action string) http.HandlerFunc {
		return func(w http.ResponseWriter, r *http.Request) { pay.HandleUddoktaPay(w, r, action, merchantByKey) }
	}
	mux.HandleFunc("POST /api/checkout-v2", uddokta("create"))
	mux.HandleFunc("POST /api/checkout", uddokta("create"))
	mux.HandleFunc("POST /api/verify-payment", uddokta("verify"))
	mux.HandleFunc("POST /api/refund-payment", uddokta("refund"))
	mux.HandleFunc("POST /v1/payment/verify", func(w http.ResponseWriter, r *http.Request) { r.SetPathValue("action", "verify"); merchantByKey(w, r) })
	mux.HandleFunc("GET /v1/payment-intents", merchantByKey)
	mux.HandleFunc("POST /v1/payment-intents", merchantByKey)
	mux.HandleFunc("GET /v1/payment-intents/{intentID}", merchantByKey)
	mux.HandleFunc("POST /v1/payment-intents/{intentID}/{action}", merchantByKey)
	mux.HandleFunc("GET /v1/workspaces/{workspaceID}/payment-intents", pay.HandleMerchant)
	mux.HandleFunc("GET /v1/workspaces/{workspaceID}/payment-intents/{intentID}", pay.HandleMerchant)
	mux.HandleFunc("POST /v1/workspaces/{workspaceID}/payment-intents", pay.HandleMerchant)
	mux.HandleFunc("POST /v1/workspaces/{workspaceID}/payment-intents/{intentID}/{action}", pay.HandleMerchant)
	mux.HandleFunc("GET /v1/workspaces/{workspaceID}/payment-proofs", pay.HandleMerchantProofs)
	mux.HandleFunc("GET /v1/workspaces/{workspaceID}/payment-proofs/{intentID}/images/{n}", pay.HandleMerchantProofs)
	mux.HandleFunc("POST /v1/workspaces/{workspaceID}/payment-proofs/{intentID}/{action}", pay.HandleMerchantProofs)
	mux.HandleFunc("GET /v1/workspaces/{workspaceID}/payment-providers", pay.HandlePaymentGateways)
	mux.HandleFunc("GET /v1/workspaces/{workspaceID}/gateways", pay.HandlePaymentGateways)
	mux.HandleFunc("POST /v1/workspaces/{workspaceID}/gateways", pay.HandlePaymentGateways)
	mux.HandleFunc("POST /v1/workspaces/{workspaceID}/gateways/{action}", pay.HandlePaymentGateways)
	mux.HandleFunc("PATCH /v1/workspaces/{workspaceID}/gateways/{gatewayID}", pay.HandlePaymentGateways)
	mux.HandleFunc("GET /v1/workspaces/{workspaceID}/gateways/{gatewayID}/{action}", pay.HandlePaymentGateways)
	mux.HandleFunc("POST /v1/workspaces/{workspaceID}/gateways/{gatewayID}/{action}", pay.HandlePaymentGateways)
	mux.HandleFunc("GET /v1/workspaces/{workspaceID}/gateway-webhooks", pay.HandlePaymentGateways)
	mux.HandleFunc("POST /v1/workspaces/{workspaceID}/gateway-webhooks/{reviewID}/{action}", pay.HandlePaymentGateways)
	mux.HandleFunc("POST /v1/workspaces/{workspaceID}/gateway-accounts/{accountID}/{action}", pay.HandlePaymentGateways)
	mux.HandleFunc("GET /v1/workspaces/{workspaceID}/gateway-qr/{gatewayID}", pay.HandleGatewayQR)
	mux.HandleFunc("POST /v1/workspaces/{workspaceID}/gateway-qr/{gatewayID}", pay.HandleGatewayQR)
	mux.HandleFunc("POST /v1/workspaces/{workspaceID}/gateway-qr/{gatewayID}/{action}", pay.HandleGatewayQR)
	mux.HandleFunc("GET /v1/workspaces/{workspaceID}/payment-reviews", pay.HandlePaymentGateways)
	mux.HandleFunc("POST /v1/workspaces/{workspaceID}/payment-reviews/{reviewID}/{action}", pay.HandlePaymentGateways)
	mux.HandleFunc("GET /v1/workspaces/{workspaceID}/unclaimed-payments", pay.HandlePaymentGateways)
	mux.HandleFunc("GET /v1/workspaces/{workspaceID}/balance-warnings", pay.HandlePaymentGateways)
	mux.HandleFunc("POST /v1/workspaces/{workspaceID}/unclaimed-payments/{reviewID}/{action}", pay.HandlePaymentGateways)
	mux.HandleFunc("GET /v1/public/checkout/{token}", pay.HandlePublic)
	mux.HandleFunc("GET /v1/public/checkout/{token}/gateways", pay.HandlePublicGateways)
	mux.HandleFunc("GET /v1/public/checkout/{token}/qr", pay.HandlePublicCheckoutQR)
	mux.HandleFunc("POST /v1/public/checkout/{token}/api/{gatewayID}", pay.HandlePublicAPIStart)
	mux.HandleFunc("GET /v1/public/api-gateways/bkash/callback", pay.HandleBkashCallback)
	mux.HandleFunc("GET /v1/public/api-gateways/nagad/callback/{token}/{gatewayID}", pay.HandleNagadCallback)
	mux.HandleFunc("POST /v1/public/api-gateways/sslcommerz/{result}/{token}/{gatewayID}", pay.HandleSSLCommerzReturn)
	mux.HandleFunc("GET /v1/public/api-gateways/paystation/callback/{token}/{gatewayID}/{invoice}", pay.HandlePayStationCallback)
	mux.HandleFunc("POST /v1/public/api-gateways/paystation/callback/{token}/{gatewayID}/{invoice}", pay.HandlePayStationCallback)
	mux.HandleFunc("GET /v1/public/api-gateways/stripe/return/{token}/{gatewayID}", pay.HandleStripeReturn)
	mux.HandleFunc("GET /v1/public/api-gateways/paypal/return/{token}/{gatewayID}", pay.HandlePayPalReturn)
	mux.HandleFunc("GET /v1/public/api-gateways/cryptomus/return/{token}/{gatewayID}/{order}", pay.HandleCryptomusReturn)
	mux.HandleFunc("POST /v1/public/api-gateways/cryptomus/callback/{token}/{gatewayID}/{order}", pay.HandleCryptomusCallback)
	mux.HandleFunc("GET /v1/public/checkout/{token}/proof", pay.HandlePublicProof)
	mux.HandleFunc("POST /v1/public/checkout/{token}/proof", pay.HandlePublicProof)
	mux.HandleFunc("POST /v1/public/checkout/{token}/proof/{part}", pay.HandlePublicProof)
	mux.HandleFunc("POST /v1/public/checkout/{token}/{action}", pay.HandlePublic)
	mux.HandleFunc("GET /v1/mobile/releases/latest", handleAndroidRelease)
	mux.HandleFunc("GET /healthz", func(w http.ResponseWriter, _ *http.Request) {
		writeJSON(w, http.StatusOK, map[string]string{"status": "ok", "service": "briofold-api"})
	})
	// The financial API, workers and jobs are intentionally not ready before PG03/PG04.
	mux.HandleFunc("GET /readyz", func(w http.ResponseWriter, r *http.Request) {
		if os.Getenv("PG10_EXTENSIONS_ENABLED") == "true" && pay.OperationalReadiness(r.Context()) {
			writeJSON(w, http.StatusOK, map[string]any{"status": "operationally_ready", "release_verified": false})
			return
		}
		writeJSON(w, http.StatusServiceUnavailable, map[string]string{"status": "not_ready", "reason": "financial_release_verification_pending"})
	})
	// Public per-service status for the /status page. Flag off: 404, as before.
	mux.HandleFunc("GET /v1/status/services", func(w http.ResponseWriter, r *http.Request) {
		if os.Getenv("BRIOFOLD_SERVICE_STATUS_ENABLED") != "true" {
			http.NotFound(w, r)
			return
		}
		payments := servicehealth.Down
		if os.Getenv("PG10_EXTENSIONS_ENABLED") == "true" && pay.OperationalReadiness(r.Context()) {
			payments = servicehealth.Operational
		}
		services := map[string]servicehealth.State{"payments": payments}
		for c, state := range servicehealth.Default().Snapshot() {
			services[string(c)] = state
		}
		writeJSON(w, http.StatusOK, map[string]any{"services": services, "observed_at": time.Now().UTC().Format(time.RFC3339)})
	})
	identify := func(r *http.Request) (authz.Principal, error) {
		if repo == nil {
			return authz.Principal{}, authz.ErrUnavailable
		}
		cookie, err := r.Cookie("briofold-session")
		if err != nil {
			return authz.Principal{}, authz.ErrUnauthorized
		}
		return repo.Authenticate(r.Context(), cookie.Value)
	}
	// PG03: real credential verification, no simulated financial rows or writes.
	// A valid key grants only its own environment and explicitly issued scope.
	mux.HandleFunc("GET /v1/merchant/context", func(w http.ResponseWriter, r *http.Request) {
		envs := r.URL.Query()["environment"]
		if len(envs) != 1 || (envs[0] != "sandbox" && envs[0] != "live") {
			merchantError(w, http.StatusBadRequest, "INVALID_ENVIRONMENT", "One explicit sandbox or live environment is required", false)
			return
		}
		if repo == nil {
			merchantError(w, http.StatusServiceUnavailable, "AUTH_SERVICE_UNAVAILABLE", "Authorization unavailable", true)
			return
		}
		credential, err := repo.AuthenticateMerchant(r.Context(), r.Header.Get("Authorization"), authz.Environment(envs[0]), "payments:read")
		if err != nil {
			switch {
			case errors.Is(err, authz.ErrUnauthorized):
				merchantError(w, http.StatusUnauthorized, "INVALID_API_KEY", "Invalid or expired API key", false)
			case errors.Is(err, authz.ErrForbidden):
				merchantError(w, http.StatusForbidden, "SCOPE_OR_ENVIRONMENT_DENIED", "Credential is not authorized for this scope or environment", false)
			default:
				merchantError(w, http.StatusServiceUnavailable, "AUTH_SERVICE_UNAVAILABLE", "Authorization unavailable", true)
			}
			return
		}
		writeJSON(w, http.StatusOK, map[string]any{
			"workspace_id":        credential.WorkspaceID,
			"environment":         credential.Environment,
			"key_id":              credential.KeyID,
			"scopes":              credential.Scopes,
			"financial_api_ready": false,
		})
	})
	mux.HandleFunc("GET /v1/session", func(w http.ResponseWriter, r *http.Request) {
		user, err := identify(r)
		if err != nil {
			authFailure(w, err)
			return
		}
		writeJSON(w, http.StatusOK, map[string]any{"user_id": user.UserID, "email_verified": user.EmailVerified})
	})
	mux.HandleFunc("GET /v1/workspaces/{workspaceID}/access", func(w http.ResponseWriter, r *http.Request) {
		user, err := identify(r)
		if err != nil {
			authFailure(w, err)
			return
		}
		env := authz.Environment(r.URL.Query().Get("environment"))
		capability := authz.Capability(r.URL.Query().Get("capability"))
		allowed, err := repo.AuthorizeWorkspace(r.Context(), user, r.PathValue("workspaceID"), env, capability)
		if err != nil {
			authFailure(w, err)
			return
		}
		writeJSON(w, http.StatusOK, map[string]any{
			"workspace_id": allowed.WorkspaceID,
			"environment":  allowed.Environment,
			"role":         allowed.Role,
			"capability":   allowed.Capability,
		})
	})
	mux.HandleFunc("GET /v1/platform/access", func(w http.ResponseWriter, r *http.Request) {
		user, err := identify(r)
		if err != nil {
			authFailure(w, err)
			return
		}
		role, err := repo.AuthorizePlatform(r.Context(), user, true)
		if err != nil {
			authFailure(w, err)
			return
		}
		writeJSON(w, http.StatusOK, map[string]string{"role": role})
	})
	mux.HandleFunc("PATCH /v1/workspaces/{workspaceID}/settings", func(w http.ResponseWriter, r *http.Request) {
		if origin := r.Header.Get("Origin"); origin != "" && origin != "https://briofold.tech" && origin != os.Getenv("WEB_ORIGIN") {
			writeJSON(w, http.StatusForbidden, responseError{Code: "ORIGIN_DENIED", Message: "Request origin denied"})
			return
		}
		user, err := identify(r)
		if err != nil {
			authFailure(w, err)
			return
		}
		var payload struct {
			CheckoutExpiryMinutes int `json:"checkout_expiry_minutes"`
		}
		decoder := json.NewDecoder(http.MaxBytesReader(w, r.Body, 4096))
		decoder.DisallowUnknownFields()
		if err = decoder.Decode(&payload); err != nil || payload.CheckoutExpiryMinutes < 5 || payload.CheckoutExpiryMinutes > 60 {
			writeJSON(w, 422, responseError{Code: "INVALID_SETTINGS", Message: "Expiry must be an integer from 5 to 60 minutes"})
			return
		}
		if err = repo.UpdateCheckoutExpiry(r.Context(), user, r.PathValue("workspaceID"), authz.Environment(r.URL.Query().Get("environment")), payload.CheckoutExpiryMinutes); err != nil {
			authFailure(w, err)
			return
		}
		writeJSON(w, 200, map[string]int{"checkout_expiry_minutes": payload.CheckoutExpiryMinutes})
	})
	return mux
}
func main() {
	var repo *authz.Repository
	connection := os.Getenv("AUTHZ_DATABASE_URL")
	if os.Getenv("BRIOFOLD_REQUIRE_AUTHZ") == "true" && connection == "" {
		log.Fatal("authorization database is mandatory for deployed Go API")
	}
	if connection != "" {
		db, err := sql.Open("pgx", connection)
		if err != nil {
			log.Fatal("authz database driver initialization failed")
		}
		db.SetMaxOpenConns(8)
		db.SetMaxIdleConns(4)
		db.SetConnMaxLifetime(10 * time.Minute)
		ctx, cancel := context.WithTimeout(context.Background(), 8*time.Second)
		err = db.PingContext(ctx)
		if err == nil {
			repo = &authz.Repository{DB: db, GranularGrants: os.Getenv("PG10_EXTENSIONS_ENABLED") == "true"}
			err = repo.ProbeReadOnlyBoundary(ctx)
		}
		cancel()
		if err != nil {
			log.Fatal("PG01 authorization database or restricted RLS scope unavailable")
		}
		log.Print("PG01 authz runtime PASS: nonprivileged role and no-context tenant isolation verified")
		defer db.Close()
	}
	if err := checkout.SetPublicCheckoutOrigin(os.Getenv("GO_PUBLIC_WEB_ORIGIN")); err != nil {
		log.Fatal(err)
	}
	checkout.SetAllowedOrigin(os.Getenv("GO_WEB_ORIGIN"))
	if os.Getenv("GO_WEB_ORIGIN") == "" {
		checkout.SetAllowedOrigin("https://briofold.tech")
	}
	var pg05 *checkout.Service
	if dsn := os.Getenv("PG05_SANDBOX_DATABASE_URL"); dsn != "" {
		ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
		var err error
		pg05, err = checkout.Start(ctx, repo, dsn, os.Getenv("AUTHZ_DATABASE_URL"),
			[]byte(os.Getenv("PG05_TOKEN_SECRET")), []byte(os.Getenv("PG05_PAYER_SECRET")))
		cancel()
		if err != nil {
			log.Fatal("PG05 checkout startup preflight failed: ", err)
		}
		defer pg05.Close()
		pg05.NoticeSMTP, err = receiptnotice.LoadSMTP()
		if err != nil {
			log.Fatal("notice configuration blocked: ", err)
		}
		if os.Getenv("PG06_PIPELINE_ENABLED") == "true" {
			ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
			err = pg05.ConfigurePipeline(ctx, os.Getenv("PG06_ENCRYPTION_KEY_HEX"), os.Getenv("PG06_PARSER_RULES_JSON"), os.Getenv("PG06_CONTROL_PROJECTION_URL"), os.Getenv("PG06_LIVE_DATABASE_URL"))
			cancel()
			if err != nil {
				log.Fatal("receipt pipeline startup blocked: ", err)
			}
		}
		if pg05.NoticeSMTP != nil {
			if pg05.Pipeline == nil {
				log.Fatal("notices require receipt pipeline")
			}
			ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
			err = receiptnotice.CheckSchema(ctx, pg05.Sandbox)
			cancel()
			if err != nil {
				log.Fatal("notice migration is unavailable")
			}
			pg05.NoticeSchema = true
		} else if pg05.Pipeline != nil {
			ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
			pg05.NoticeSchema = receiptnotice.CheckSchema(ctx, pg05.Sandbox) == nil
			cancel()
		}
	}
	port := os.Getenv("PORT")
	if dsn := os.Getenv("PG14_PUBLIC_SANDBOX_WORKER_DATABASE_URL"); dsn != "" && pg05 != nil {
		ctx, cancel := context.WithTimeout(context.Background(), 8*time.Second)
		err := pg05.ConfigurePublicSandboxWorker(ctx, dsn, os.Getenv("PG14_PUBLIC_SANDBOX_WORKSPACE"))
		cancel()
		if err != nil {
			log.Print("public sandbox disabled: restricted worker preflight did not pass")
		}
	}
	if port == "" {
		port = "8080"
	}
	log.Printf("briofold-api listening on :%s", port)
	runtimeContext, stop := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer stop()
	if pg05 != nil && pg05.Pipeline != nil {
		servicehealth.Enable(servicehealth.SMS, 0)
		servicehealth.Enable(servicehealth.Chat, 0)
		go pg05.RunInboxRealtime(runtimeContext)
		go pg05.RunMetaCustomerNames(runtimeContext)
	}
	if pg05 != nil && pg05.Pipeline != nil && os.Getenv("INBOX_SENDER_ENABLED") == "true" {
		go pg05.RunInboxSender(runtimeContext)
	}
	if pg05 != nil && os.Getenv("BRIOFOLD_AI_RUNTIME_ENABLED") == "true" {
		go pg05.RunStudioAI(runtimeContext)
	}
	if pg05 != nil && (os.Getenv("BRIOFOLD_AI_PAYMENT_VERIFY_ENABLED") == "true" || os.Getenv("BRIOFOLD_AI_TOOLS_ENABLED") == "true") {
		go pg05.RunAIPaymentVerify(runtimeContext)
	}
	if pg05 != nil && os.Getenv("BRIOFOLD_COMMENTS_ENABLED") == "true" {
		go pg05.RunComments(runtimeContext)
	}
	workerConfigs, workerErr := workerruntime.HostedConfigs(os.Getenv)
	if workerErr != nil {
		log.Printf("API hosted workers not started: %v", workerErr)
	}
	if workerErr == nil && len(workerConfigs) > 0 {
		servicehealth.Enable(servicehealth.Webhooks, 0)
	}
	group := workerruntime.StartHosted(runtimeContext, workerConfigs)
	projectionConfig, projectionErr := workerruntime.HostedProjectionConfig(os.Getenv)
	if projectionErr != nil {
		log.Printf("API workspace projection not started: %v", projectionErr)
	}
	projectionGroup := workerruntime.StartHostedProjection(runtimeContext, projectionConfig)
	repair, closeProjection, repairErr := workerruntime.NewProjectionRepair(runtimeContext, projectionConfig)
	if repairErr != nil {
		log.Print("API on-demand workspace projection unavailable")
	} else if pg05 != nil {
		pg05.SyncProjection = repair
		if repair != nil {
			log.Print("API on-demand workspace projection active")
		}
	}
	defer closeProjection()
	server := &http.Server{Addr: ":" + port, Handler: newHandlerWithCheckout(repo, pg05), ReadHeaderTimeout: 10 * time.Second}
	httpStopped := make(chan struct{})
	go func() {
		defer close(httpStopped)
		<-runtimeContext.Done()
		drain, cancel := context.WithTimeout(context.Background(), 20*time.Second)
		defer cancel()
		_ = server.Shutdown(drain)
	}()
	err := server.ListenAndServe()
	stop()
	group.Wait()
	projectionGroup.Wait()
	<-httpStopped
	if err != nil && !errors.Is(err, http.ErrServerClosed) {
		log.Fatal(err)
	}
}
