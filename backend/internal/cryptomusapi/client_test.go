package cryptomusapi

import (
	"context"
	"encoding/json"
	"io"
	"net/http"
	"net/http/httptest"
	"testing"
)

func TestSignMatchesPublishedFormula(t *testing.T) {
	// md5(base64("") . key) for the empty body, as the documentation describes.
	if got := Sign(nil, "key"); got != "3c6e0b8a9c15224a8228b9a98ca1531d" {
		t.Fatal(got)
	}
}

func TestCreateAndInfoAgainstFakeCryptomus(t *testing.T) {
	key := "0123456789abcdefghijKEY"
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		body, _ := io.ReadAll(r.Body)
		if r.Header.Get("merchant") != "8b03432e-385b-4670-8d06-064591096795" || r.Header.Get("sign") != Sign(body, key) {
			w.WriteHeader(401)
			return
		}
		var in map[string]any
		_ = json.Unmarshal(body, &in)
		switch r.URL.Path {
		case "/v1/payment":
			if in["amount"] != "8.17" || in["currency"] != "USD" || in["order_id"] != "BFabc" || in["url_callback"] != "https://api.example/cb" {
				t.Fatalf("create %v", in)
			}
			_, _ = w.Write([]byte(`{"state":0,"result":{"uuid":"u1","order_id":"BFabc","amount":"8.17","currency":"USD","payment_status":"check","url":"https://pay.cryptomus.com/pay/u1"}}`))
		case "/v1/payment/info":
			_, _ = w.Write([]byte(`{"state":0,"result":{"uuid":"u1","order_id":"BFabc","amount":"8.17","currency":"USD","payment_status":"paid_over","txid":"0xabc","is_final":true}}`))
		default:
			w.WriteHeader(404)
		}
	}))
	defer srv.Close()
	cred := Credentials{MerchantID: "8b03432e-385b-4670-8d06-064591096795", APIKey: key}
	if !cred.Valid() || (Credentials{MerchantID: "x", APIKey: key}).Valid() {
		t.Fatal("credential checks")
	}
	c := New(cred)
	c.Base = srv.URL
	inv, err := c.Create(context.Background(), "BFabc", "USD", "8.17", "https://w.example/back", "https://api.example/ok", "https://api.example/cb")
	if err != nil || inv.URL != "https://pay.cryptomus.com/pay/u1" || inv.Paid() {
		t.Fatalf("create %+v %v", inv, err)
	}
	inv, err = c.Info(context.Background(), "BFabc")
	if err != nil || !inv.Paid() || inv.Amount != "8.17" || inv.TxID != "0xabc" {
		t.Fatalf("info %+v %v", inv, err)
	}
	for _, s := range []string{"wrong_amount", "cancel", "fail"} {
		if !(Invoice{PaymentStatus: s}).Failed() || (Invoice{PaymentStatus: s}).Paid() {
			t.Fatal(s)
		}
	}
	if (Invoice{PaymentStatus: "confirm_check"}).Failed() || (Invoice{PaymentStatus: "wrong_amount_waiting"}).Failed() {
		t.Fatal("waiting statuses are not failures")
	}
}
