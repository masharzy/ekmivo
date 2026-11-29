package checkout

import (
	"bytes"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"os"
	"strings"
)

// UddoktaPay-compatible API (payment automation Phase 9a, owner decision 2026-11-26:
// keep a compatibility layer so their plugins can be reused). Flag
// BRIOFOLD_UDDOKTAPAY_COMPAT_ENABLED, off by default.
//
//	POST /api/checkout-v2 and /api/checkout   create a payment, answer {status, message, payment_url}
//	POST /api/verify-payment                  {invoice_id} -> UddoktaPay verify fields
//	POST /api/refund-payment                  not offered here: refunds stay in the dashboard
//
// The key comes in the RT-UDDOKTAPAY-API-KEY header and is a normal Briofold API
// key; the request is translated and handed to the same merchant API (same
// authentication, scopes, immutable intents and money rules). Briofold never
// stores a customer's TrxID in clear, so transaction_id is empty and
// sender_number is only the last four digits.
func uddoktaCompatEnabled() bool { return os.Getenv("BRIOFOLD_UDDOKTAPAY_COMPAT_ENABLED") == "true" }

type uddoktaCreate struct {
	FullName    string          `json:"full_name"`
	Email       string          `json:"email"`
	Amount      json.RawMessage `json:"amount"`
	Metadata    json.RawMessage `json:"metadata"`
	RedirectURL string          `json:"redirect_url"`
	CancelURL   string          `json:"cancel_url"`
	ReturnType  string          `json:"return_type"`
	WebhookURL  string          `json:"webhook_url"`
}

func uddoktaFail(w http.ResponseWriter, status int, message string) {
	write(w, status, map[string]any{"status": false, "message": message})
}

// HandleUddoktaPay translates one UddoktaPay call; merchant is the API-key route
// of the merchant API (it authenticates the key and selects the workspace).
func (s *Service) HandleUddoktaPay(w http.ResponseWriter, r *http.Request, action string, merchant http.HandlerFunc) {
	if !uddoktaCompatEnabled() {
		fail(w, 404, "NOT_FOUND")
		return
	}
	key := strings.TrimSpace(r.Header.Get("RT-UDDOKTAPAY-API-KEY"))
	if key == "" || len(key) > 512 {
		uddoktaFail(w, 401, "Unauthorized Action")
		return
	}
	raw, err := io.ReadAll(io.LimitReader(r.Body, 8193))
	if err != nil || len(raw) > 8192 {
		uddoktaFail(w, 413, "Request too large")
		return
	}
	next := r.Clone(r.Context())
	next.Header.Set("Authorization", "Bearer "+key)
	next.Header.Del("RT-UDDOKTAPAY-API-KEY")
	switch action {
	case "create":
		var in uddoktaCreate
		if json.Unmarshal(raw, &in) != nil || len(in.Amount) == 0 {
			uddoktaFail(w, 422, "Invalid request")
			return
		}
		if in.ReturnType != "" && in.ReturnType != "GET" && in.ReturnType != "POST" {
			uddoktaFail(w, 422, "Invalid return_type")
			return
		}
		body := map[string]any{"fullname": in.FullName, "email": in.Email, "amount": in.Amount,
			"redirect_url": in.RedirectURL, "cancel_url": in.CancelURL}
		if in.WebhookURL != "" {
			body["webhook_url"] = in.WebhookURL
		}
		if len(in.Metadata) > 0 && string(in.Metadata) != "null" {
			body["metadata"] = in.Metadata
		}
		payload, _ := json.Marshal(body)
		next.Body = io.NopCloser(bytes.NewReader(payload))
		next.ContentLength = int64(len(payload))
		next.URL.Path = "/v1/payment/create"
		b := &paymentResponse{header: make(http.Header)}
		merchant(b, next)
		var result map[string]any
		if b.status != 201 || json.Unmarshal(b.body.Bytes(), &result) != nil {
			uddoktaFail(w, uddoktaStatus(b.status), uddoktaMessage(b))
			return
		}
		write(w, 200, map[string]any{"status": true, "message": "Payment Url", "payment_url": result["payment_url"], "invoice_id": result["invoice_id"]})
	case "verify":
		var in struct {
			InvoiceID string `json:"invoice_id"`
		}
		if json.Unmarshal(raw, &in) != nil || !uuidPattern.MatchString(in.InvoiceID) {
			uddoktaFail(w, 422, "Invalid invoice_id")
			return
		}
		next.Method = http.MethodGet
		next.Body = http.NoBody
		next.ContentLength = 0
		next.URL.Path = "/v1/payment-intents/" + in.InvoiceID
		next.SetPathValue("intentID", in.InvoiceID)
		b := &paymentResponse{header: make(http.Header)}
		merchant(b, next)
		var envelope struct {
			Data map[string]any `json:"data"`
		}
		if b.status != 200 || json.Unmarshal(b.body.Bytes(), &envelope) != nil || envelope.Data == nil {
			uddoktaFail(w, uddoktaStatus(b.status), uddoktaMessage(b))
			return
		}
		write(w, 200, uddoktaVerifyBody(in.InvoiceID, envelope.Data))
	default:
		uddoktaFail(w, 400, "Refunds are made from the Briofold dashboard")
	}
}

func uddoktaStatus(status int) int {
	if status == 0 || status >= 500 {
		return 503
	}
	return status
}

func uddoktaMessage(b *paymentResponse) string {
	var e struct {
		Code  string `json:"code"`
		Error struct {
			Code string `json:"code"`
		} `json:"error"`
	}
	_ = json.Unmarshal(b.body.Bytes(), &e)
	if e.Code != "" {
		return e.Code
	}
	if e.Error.Code != "" {
		return e.Error.Code
	}
	return "Request could not be completed"
}

// uddoktaVerifyBody shapes the merchant API's intent into UddoktaPay's verify answer.
func uddoktaVerifyBody(invoice string, d map[string]any) map[string]any {
	str := func(keys ...string) string {
		for _, k := range keys {
			if v, ok := d[k].(string); ok && v != "" {
				return v
			}
		}
		return ""
	}
	amount := "0.00"
	if v, ok := d["amount_minor"].(float64); ok {
		amount = formatTaka(int64(v))
	}
	state := str("state")
	status := publicPaymentStatus(state)
	if status != "COMPLETED" && status != "PENDING" {
		status = "ERROR"
	}
	sender := str("payer_suffix")
	if sender != "" {
		sender = "*******" + sender
	}
	metadata := d["metadata"]
	if metadata == nil {
		metadata = map[string]any{}
	}
	return map[string]any{"full_name": str("customer_name", "fullname"), "email": str("customer_email", "email"),
		"amount": amount, "fee": "0.00", "charged_amount": amount, "invoice_id": invoice, "metadata": metadata,
		"payment_method": str("method"), "sender_number": sender, "transaction_id": "",
		"date": str("completed_at", "updated_at", "created_at"), "status": status}
}

func formatTaka(minor int64) string {
	sign := ""
	if minor < 0 {
		sign, minor = "-", -minor
	}
	return fmt.Sprintf("%s%d.%02d", sign, minor/100, minor%100)
}
