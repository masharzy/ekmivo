package paypalapi

import (
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"testing"
)

func TestCreateAndCaptureAgainstFakePayPal(t *testing.T) {
	captured := false
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		switch {
		case r.URL.Path == "/v1/oauth2/token":
			if u, p, _ := r.BasicAuth(); u != "cid" || p != "sec" {
				w.WriteHeader(401)
				return
			}
			_, _ = w.Write([]byte(`{"access_token":"tok"}`))
		case r.Header.Get("Authorization") != "Bearer tok":
			w.WriteHeader(401)
		case r.Method == "POST" && r.URL.Path == "/v2/checkout/orders":
			var body map[string]any
			_ = json.NewDecoder(r.Body).Decode(&body)
			pu := body["purchase_units"].([]any)[0].(map[string]any)
			amt := pu["amount"].(map[string]any)
			if amt["value"] != "8.17" || amt["currency_code"] != "USD" || pu["reference_id"] != "BFref" || r.Header.Get("PayPal-Request-Id") != "BFref" {
				t.Fatalf("create %v", body)
			}
			w.WriteHeader(201)
			_, _ = w.Write([]byte(`{"id":"ORD1","links":[{"href":"https://api.sandbox.paypal.com/v2/checkout/orders/ORD1","rel":"self"},{"href":"https://www.sandbox.paypal.com/checkoutnow?token=ORD1","rel":"approve"}]}`))
		case r.Method == "POST" && r.URL.Path == "/v2/checkout/orders/ORD1/capture":
			if captured {
				w.WriteHeader(422)
				return
			}
			captured = true
			w.WriteHeader(201)
			_, _ = w.Write([]byte(`{"id":"ORD1","status":"COMPLETED","purchase_units":[{"reference_id":"BFref","payments":{"captures":[{"id":"CAP1","status":"COMPLETED","amount":{"currency_code":"USD","value":"8.17"}}]}}]}`))
		case r.Method == "GET" && r.URL.Path == "/v2/checkout/orders/ORD1":
			_, _ = w.Write([]byte(`{"id":"ORD1","status":"COMPLETED","purchase_units":[{"reference_id":"BFref","payments":{"captures":[{"id":"CAP1","status":"COMPLETED","amount":{"currency_code":"USD","value":"8.17"}}]}}]}`))
		default:
			w.WriteHeader(404)
		}
	}))
	defer srv.Close()
	c := New(Credentials{ClientID: "cid", ClientSecret: "sec", Sandbox: true})
	c.Base = srv.URL
	tok, err := c.Token(context.Background())
	if err != nil {
		t.Fatal(err)
	}
	id, page, err := c.Create(context.Background(), tok, "BFref", "USD", "8.17", "https://api.example/ok", "https://api.example/back")
	if err != nil || id != "ORD1" || page != "https://www.sandbox.paypal.com/checkoutnow?token=ORD1" {
		t.Fatalf("create %q %q %v", id, page, err)
	}
	for i := 0; i < 2; i++ { // the second capture is refused by PayPal and read back instead
		cp, err := c.Capture(context.Background(), tok, "ORD1")
		if err != nil || cp.Status != "COMPLETED" || cp.Value != "8.17" || cp.Currency != "USD" || cp.CaptureID != "CAP1" || cp.Reference != "BFref" {
			t.Fatalf("capture %d %+v %v", i, cp, err)
		}
	}
}
