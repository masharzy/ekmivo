package paystationapi

import (
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"testing"
)

func TestStartAndStatusAgainstFakePayStation(t *testing.T) {
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		var body map[string]string
		_ = json.NewDecoder(r.Body).Decode(&body)
		switch r.URL.Path {
		case "/initiate-payment":
			if body["merchantId"] != "104-1" || body["password"] != "pw" || body["invoice_number"] != "BFabc" || body["payment_amount"] != "1000.00" ||
				body["pay_with_charge"] != "0" || body["callback_url"] != "https://api.example/cb" {
				t.Fatalf("initiate %v", body)
			}
			_, _ = w.Write([]byte(`{"status_code":"200","status":"success","payment_url":"https://sandbox.paystation.com.bd/checkout/x"}`))
		case "/transaction-status":
			if r.Header.Get("merchantId") != "104-1" || body["invoice_number"] == "" {
				t.Fatal("status request")
			}
			_, _ = w.Write([]byte(`{"status_code":"200","status":"success","data":{"invoice_number":"BFabc","trx_status":"Success","trx_id":"AFJ7","payment_amount":1000}}`))
		default:
			w.WriteHeader(404)
		}
	}))
	defer srv.Close()
	c := New(Credentials{MerchantID: "104-1", Password: "pw", Sandbox: true})
	c.Base = srv.URL
	page, err := c.Start(context.Background(), "BFabc", "1000.00", "INV-1", "https://api.example/cb")
	if err != nil || page != "https://sandbox.paystation.com.bd/checkout/x" {
		t.Fatalf("start %q %v", page, err)
	}
	p, err := c.Status(context.Background(), "BFabc")
	if err != nil || !p.Paid() || p.PaymentAmount.String() != "1000" || p.TrxID != "AFJ7" {
		t.Fatalf("status %+v %v", p, err)
	}
	if _, err = c.Status(context.Background(), "BFother"); err == nil {
		t.Fatal("answer for another invoice accepted")
	}
}

func TestNotPaid(t *testing.T) {
	for _, s := range []string{"processing", "failed", "refund", ""} {
		if (Payment{TrxStatus: s}).Paid() {
			t.Fatal(s)
		}
	}
}
