package stripeapi

import (
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"testing"
)

func TestCreateAndGetAgainstFakeStripe(t *testing.T) {
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if u, _, ok := r.BasicAuth(); !ok || u != "sk_test_abc" {
			w.WriteHeader(401)
			return
		}
		switch {
		case r.Method == "POST" && r.URL.Path == "/v1/checkout/sessions":
			_ = r.ParseForm()
			if r.Form.Get("line_items[0][price_data][unit_amount]") != "817" || r.Form.Get("line_items[0][price_data][currency]") != "usd" ||
				r.Form.Get("client_reference_id") != "BFref" || r.Header.Get("Idempotency-Key") != "BFref" || r.Form.Get("mode") != "payment" {
				t.Fatalf("create %v", r.Form)
			}
			_ = json.NewEncoder(w).Encode(Session{ID: "cs_test_1", URL: "https://checkout.stripe.com/c/pay/cs_test_1"})
		case r.Method == "GET" && r.URL.Path == "/v1/checkout/sessions/cs_test_1":
			_ = json.NewEncoder(w).Encode(Session{ID: "cs_test_1", PaymentStatus: "paid", Status: "complete", Currency: "usd", AmountTotal: 817, ClientReferenceID: "BFref", PaymentIntent: "pi_1"})
		default:
			w.WriteHeader(404)
		}
	}))
	defer srv.Close()
	cred := Credentials{SecretKey: "sk_test_abc", Sandbox: true}
	if !cred.Valid() || (Credentials{SecretKey: "sk_live_abc", Sandbox: true}).Valid() || (Credentials{SecretKey: "pk_test_abc", Sandbox: true}).Valid() {
		t.Fatal("key checks")
	}
	c := New(cred)
	c.Base = srv.URL
	s, err := c.Create(context.Background(), "BFref", "usd", 817, "Order", "https://api.example/ok?session={CHECKOUT_SESSION_ID}", "https://api.example/back")
	if err != nil || s.ID != "cs_test_1" {
		t.Fatalf("create %+v %v", s, err)
	}
	s, err = c.Get(context.Background(), "cs_test_1")
	if err != nil || s.PaymentStatus != "paid" || s.AmountTotal != 817 || s.Currency != "usd" {
		t.Fatalf("get %+v %v", s, err)
	}
}
