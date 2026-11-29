package checkout

import (
	"encoding/json"
	"io"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
)

func TestUddoktaPayCompatOffWithoutFlag(t *testing.T) {
	t.Setenv("BRIOFOLD_UDDOKTAPAY_COMPAT_ENABLED", "")
	rec := httptest.NewRecorder()
	(&Service{}).HandleUddoktaPay(rec, httptest.NewRequest("POST", "/api/checkout-v2", strings.NewReader("{}")), "create", nil)
	if rec.Code != 404 {
		t.Fatalf("flag off must hide the API, got %d", rec.Code)
	}
}

func TestUddoktaPayCreateIsTranslatedToTheMerchantAPI(t *testing.T) {
	t.Setenv("BRIOFOLD_UDDOKTAPAY_COMPAT_ENABLED", "true")
	var seen map[string]any
	var auth, path string
	merchant := func(w http.ResponseWriter, r *http.Request) {
		auth, path = r.Header.Get("Authorization"), r.URL.Path
		raw, _ := io.ReadAll(r.Body)
		_ = json.Unmarshal(raw, &seen)
		w.WriteHeader(201)
		_, _ = w.Write([]byte(`{"payment_url":"https://briofold.tech/en/checkout/x","invoice_id":"11111111-1111-4111-8111-111111111111"}`))
	}
	req := httptest.NewRequest("POST", "/api/checkout-v2", strings.NewReader(`{"full_name":"Rahim","email":"r@example.com","amount":"100","metadata":{"order_id":"7"},"redirect_url":"https://shop.example/ok","cancel_url":"https://shop.example/no","return_type":"GET","webhook_url":"https://shop.example/ipn"}`))
	req.Header.Set("RT-UDDOKTAPAY-API-KEY", "bf_live_test")
	rec := httptest.NewRecorder()
	(&Service{}).HandleUddoktaPay(rec, req, "create", merchant)
	if rec.Code != 200 || !strings.Contains(rec.Body.String(), `"payment_url":"https://briofold.tech/en/checkout/x"`) || !strings.Contains(rec.Body.String(), `"status":true`) {
		t.Fatalf("answer: %d %s", rec.Code, rec.Body.String())
	}
	if auth != "Bearer bf_live_test" || path != "/v1/payment/create" || seen["fullname"] != "Rahim" || seen["amount"] != "100" || seen["webhook_url"] != "https://shop.example/ipn" {
		t.Fatalf("translation: %s %s %v", auth, path, seen)
	}
	if _, ok := seen["return_type"]; ok {
		t.Fatal("UddoktaPay-only fields must not reach the merchant API")
	}
}

func TestUddoktaPayErrorsAndVerifyShape(t *testing.T) {
	t.Setenv("BRIOFOLD_UDDOKTAPAY_COMPAT_ENABLED", "true")
	rec := httptest.NewRecorder()
	(&Service{}).HandleUddoktaPay(rec, httptest.NewRequest("POST", "/api/checkout-v2", strings.NewReader(`{}`)), "create", nil)
	if rec.Code != 401 || !strings.Contains(rec.Body.String(), `"status":false`) {
		t.Fatalf("missing key: %d %s", rec.Code, rec.Body.String())
	}
	body := uddoktaVerifyBody("11111111-1111-4111-8111-111111111111", map[string]any{"state": "completed", "amount_minor": float64(12345),
		"customer_name": "Rahim", "method": "bkash", "payer_suffix": "4242"})
	if body["status"] != "COMPLETED" || body["amount"] != "123.45" || body["sender_number"] != "*******4242" || body["transaction_id"] != "" {
		t.Fatalf("verify body: %v", body)
	}
	if uddoktaVerifyBody("x", map[string]any{"state": "cancelled"})["status"] != "ERROR" {
		t.Fatal("cancelled must be ERROR in UddoktaPay terms")
	}
	if formatTaka(5) != "0.05" || formatTaka(100000) != "1000.00" {
		t.Fatal("taka format")
	}
}
