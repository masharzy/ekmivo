package checkout

import (
	"bytes"
	"encoding/base64"
	"net/http"
	"net/http/httptest"
	"testing"

	"github.com/masharzy/briofold/backend/internal/bkashapi"
)

func TestAPICredentialsSealedPerGateway(t *testing.T) {
	s := &Service{Pipeline: &Pipeline{Key: bytes.Repeat([]byte{7}, 32)}}
	c := bkashapi.Credentials{Username: "u", Password: "p", AppKey: "k", AppSecret: "s", Sandbox: true}
	ws, gw := "aaaaaaaa-0000-4000-8000-000000000001", "bbbbbbbb-0000-4000-8000-000000000002"
	plain, sandbox, ok := validAPICredentials("bkash_api", []byte(`{"username":"u","password":"p","app_key":"k","app_secret":"s","sandbox":true}`))
	if !ok || !sandbox {
		t.Fatal("valid bKash credentials refused")
	}
	if _, _, ok := validAPICredentials("nagad_api", []byte(`{"merchant_id":"1"}`)); ok {
		t.Fatal("Nagad credentials without keys accepted")
	}
	if _, sb, ok := validAPICredentials("sslcommerz_api", []byte(`{"store_id":"shop1","store_password":"pw","sandbox":true}`)); !ok || !sb {
		t.Fatal("valid SSLCommerz credentials refused")
	}
	if _, _, ok := validAPICredentials("paystation_api", []byte(`{"merchant_id":"104-1","password":"pw"}`)); !ok {
		t.Fatal("valid PayStation credentials refused")
	}
	if _, _, ok := validAPICredentials("stripe_api", []byte(`{"secret_key":"sk_test_abc","sandbox":true}`)); !ok {
		t.Fatal("valid Stripe test key refused")
	}
	if _, _, ok := validAPICredentials("stripe_api", []byte(`{"secret_key":"pk_test_abc","sandbox":true}`)); ok {
		t.Fatal("publishable key accepted as secret")
	}
	if _, _, ok := validAPICredentials("paypal_api", []byte(`{"client_id":"cid","client_secret":"sec","sandbox":true}`)); !ok {
		t.Fatal("valid PayPal app refused")
	}
	if _, _, ok := validAPICredentials("cryptomus_api", []byte(`{"merchant_id":"8b03432e-385b-4670-8d06-064591096795","api_key":"0123456789abcdefghijKEY"}`)); !ok {
		t.Fatal("valid Cryptomus credentials refused")
	}
	if _, _, ok := validAPICredentials("bkash", []byte(`{}`)); ok {
		t.Fatal("wallet provider accepted as API")
	}
	sealed, err := s.sealAPICredentials(ws, "live", gw, plain)
	if err != nil || bytes.Contains(sealed, []byte(`"p"`)) {
		t.Fatalf("seal: %v", err)
	}
	b64 := base64.StdEncoding.EncodeToString(sealed)
	got, err := s.openAPICredentials(ws, "live", gw, b64)
	if err != nil || got != c {
		t.Fatalf("open: %v %+v", err, got)
	}
	if _, err := s.openAPICredentials(ws, "live", "cccccccc-0000-4000-8000-000000000003", b64); err == nil {
		t.Fatal("credentials of one gateway opened for another")
	}
	if _, err := s.openAPICredentials(ws, "sandbox", gw, b64); err == nil {
		t.Fatal("credentials opened in the other realm")
	}
}

func TestBkashCallbackOffWhileFlagOff(t *testing.T) {
	t.Setenv("BRIOFOLD_PAYMENT_GATEWAYS_ENABLED", "false")
	s := &Service{}
	rec := httptest.NewRecorder()
	s.HandleBkashCallback(rec, httptest.NewRequest("GET", "/v1/public/api-gateways/bkash/callback?t=x&g=y&paymentID=TR001&status=success", nil))
	if rec.Code != http.StatusFound || rec.Header().Get("Location") != publicWebBase() {
		t.Fatalf("got %d %q", rec.Code, rec.Header().Get("Location"))
	}
	rec = httptest.NewRecorder()
	s.HandlePublicAPIStart(rec, httptest.NewRequest("POST", "/v1/public/checkout/x/api/y", nil))
	if rec.Code != 404 {
		t.Fatalf("start while off: %d", rec.Code)
	}
}

func TestCustomerIPv4(t *testing.T) {
	r := httptest.NewRequest("GET", "/", nil)
	r.RemoteAddr = "198.51.100.4:5555"
	if customerIPv4(r) != "198.51.100.4" {
		t.Fatal(customerIPv4(r))
	}
	r.Header.Set("X-Forwarded-For", "203.0.113.9, 10.0.0.1")
	if customerIPv4(r) != "203.0.113.9" {
		t.Fatal(customerIPv4(r))
	}
	r.Header.Set("X-Forwarded-For", "2001:db8::1")
	if customerIPv4(r) != "198.51.100.4" {
		t.Fatal(customerIPv4(r))
	}
}

func TestSSLCommerzReturnWhileFlagOff(t *testing.T) {
	t.Setenv("BRIOFOLD_PAYMENT_GATEWAYS_ENABLED", "false")
	rec := httptest.NewRecorder()
	(&Service{}).HandleSSLCommerzReturn(rec, httptest.NewRequest("POST", "/v1/public/api-gateways/sslcommerz/success/x/y", nil))
	if rec.Code != http.StatusSeeOther || rec.Header().Get("Location") != publicWebBase() {
		t.Fatalf("got %d %q", rec.Code, rec.Header().Get("Location"))
	}
	if sslTranPattern.MatchString("BF0123") || !sslTranPattern.MatchString("BF0123456789abcdef01") {
		t.Fatal("transaction id pattern")
	}
}

func TestPayStationCallbackWhileFlagOff(t *testing.T) {
	t.Setenv("BRIOFOLD_PAYMENT_GATEWAYS_ENABLED", "false")
	rec := httptest.NewRecorder()
	(&Service{}).HandlePayStationCallback(rec, httptest.NewRequest("GET", "/v1/public/api-gateways/paystation/callback/x/y/z", nil))
	if rec.Code != http.StatusSeeOther || rec.Header().Get("Location") != publicWebBase() {
		t.Fatalf("got %d %q", rec.Code, rec.Header().Get("Location"))
	}
}

func TestForeignReturnsWhileFlagOff(t *testing.T) {
	t.Setenv("BRIOFOLD_PAYMENT_GATEWAYS_ENABLED", "false")
	for _, h := range []http.HandlerFunc{(&Service{}).HandleStripeReturn, (&Service{}).HandlePayPalReturn} {
		rec := httptest.NewRecorder()
		h(rec, httptest.NewRequest("GET", "/v1/public/api-gateways/x/return/a/b?session_id=cs_test_aaaaaaaaaaaa&token=ABCDEFGHIJ12", nil))
		if rec.Code != http.StatusSeeOther || rec.Header().Get("Location") != publicWebBase() {
			t.Fatalf("got %d %q", rec.Code, rec.Header().Get("Location"))
		}
	}
	if foreignText(817) != "8.17" || foreignText(5) != "0.05" || foreignText(100) != "1.00" {
		t.Fatal("foreignText")
	}
}

func TestCryptomusWhileFlagOff(t *testing.T) {
	t.Setenv("BRIOFOLD_PAYMENT_GATEWAYS_ENABLED", "false")
	rec := httptest.NewRecorder()
	(&Service{}).HandleCryptomusCallback(rec, httptest.NewRequest("POST", "/v1/public/api-gateways/cryptomus/callback/a/b/c", nil))
	if rec.Code != 404 {
		t.Fatalf("callback while off: %d", rec.Code)
	}
}
