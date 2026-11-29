package sslcommerzapi

import (
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"testing"
)

func TestStartAndValidateAgainstFakeSSLCommerz(t *testing.T) {
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		switch r.URL.Path {
		case "/gwprocess/v4/api.php":
			_ = r.ParseForm()
			if r.Form.Get("store_id") != "shop1" || r.Form.Get("store_passwd") != "pw" || r.Form.Get("total_amount") != "1000.00" ||
				r.Form.Get("tran_id") != "BFabc" || r.Form.Get("currency") != "BDT" || r.Form.Get("success_url") != "https://api.example/ok" || r.Form.Get("ipn_url") != "https://api.example/ipn" {
				t.Fatalf("session form %v", r.Form)
			}
			_ = json.NewEncoder(w).Encode(map[string]string{"status": "SUCCESS", "GatewayPageURL": "https://sandbox.sslcommerz.com/EasyCheckOut/x"})
		case "/validator/api/validationserverAPI.php":
			if r.URL.Query().Get("val_id") != "V1" || r.URL.Query().Get("store_passwd") != "pw" {
				t.Fatal("validation query")
			}
			_ = json.NewEncoder(w).Encode(Payment{Status: "VALID", TranID: "BFabc", ValID: "V1", Amount: "1000.00", Currency: "BDT", BankTranID: "B1", RiskLevel: "0"})
		case "/validator/api/merchantTransIDvalidationAPI.php":
			_ = json.NewEncoder(w).Encode(map[string]any{"element": []Payment{{Status: "FAILED", TranID: "BFabc"}, {Status: "VALIDATED", TranID: "BFabc", Amount: "1000.00", Currency: "BDT"}}})
		default:
			w.WriteHeader(404)
		}
	}))
	defer srv.Close()
	c := New(Credentials{StoreID: "shop1", StorePassword: "pw", Sandbox: true})
	c.Base = srv.URL
	page, err := c.Start(context.Background(), Session{TranID: "BFabc", Amount: "1000.00", SuccessURL: "https://api.example/ok", FailURL: "https://api.example/f", CancelURL: "https://api.example/c", IPNURL: "https://api.example/ipn", ProductName: "Order"})
	if err != nil || page != "https://sandbox.sslcommerz.com/EasyCheckOut/x" {
		t.Fatalf("start %q %v", page, err)
	}
	p, err := c.Validate(context.Background(), "V1")
	if err != nil || !p.Paid() || p.Amount != "1000.00" {
		t.Fatalf("validate %+v %v", p, err)
	}
	if p, err = c.ByTransaction(context.Background(), "BFabc"); err != nil || p.Status != "VALIDATED" {
		t.Fatalf("by transaction %+v %v", p, err)
	}
}

func TestRiskyOrForeignNotPaid(t *testing.T) {
	if (Payment{Status: "VALID", Currency: "BDT", RiskLevel: "1"}).Paid() || (Payment{Status: "VALID", Currency: "USD"}).Paid() ||
		(Payment{Status: "INVALID_TRANSACTION", Currency: "BDT"}).Paid() {
		t.Fatal("risky, foreign or invalid counted as paid")
	}
}
