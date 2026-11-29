package bkashapi

import (
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"testing"
)

func TestTokenCreateExecuteAgainstAFakeBkash(t *testing.T) {
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		var body map[string]string
		_ = json.NewDecoder(r.Body).Decode(&body)
		switch r.URL.Path {
		case "/tokenized/checkout/token/grant":
			if r.Header.Get("username") != "u" || body["app_key"] != "k" {
				w.WriteHeader(401)
				return
			}
			_, _ = w.Write([]byte(`{"id_token":"tok","statusCode":"0000"}`))
		case "/tokenized/checkout/create":
			if r.Header.Get("Authorization") != "tok" || r.Header.Get("X-APP-Key") != "k" || body["amount"] != "100.50" || body["intent"] != "sale" {
				w.WriteHeader(400)
				return
			}
			_, _ = w.Write([]byte(`{"paymentID":"P1","bkashURL":"https://sandbox.bka.sh/pay/P1","statusCode":"0000"}`))
		case "/tokenized/checkout/execute":
			_, _ = w.Write([]byte(`{"paymentID":"P1","trxID":"ABC123","transactionStatus":"Completed","amount":"100.50","currency":"BDT","statusCode":"0000"}`))
		}
	}))
	defer srv.Close()
	c := &Client{Base: srv.URL, HTTP: srv.Client(), Cred: Credentials{Username: "u", Password: "p", AppKey: "k", AppSecret: "s"}}
	ctx := context.Background()
	tok, err := c.Token(ctx)
	if err != nil || tok != "tok" {
		t.Fatalf("token: %v %s", err, tok)
	}
	p, err := c.Create(ctx, tok, "100.50", "INV-1", "https://api.briofold.tech/cb")
	if err != nil || p.BkashURL == "" {
		t.Fatalf("create: %v %+v", err, p)
	}
	e, err := c.Execute(ctx, tok, p.PaymentID)
	if err != nil || e.TransactionStatus != "Completed" || e.Amount != "100.50" {
		t.Fatalf("execute: %v %+v", err, e)
	}
	bad := &Client{Base: srv.URL, HTTP: srv.Client(), Cred: Credentials{Username: "x", Password: "p", AppKey: "k", AppSecret: "s"}}
	if _, err := bad.Token(ctx); err == nil {
		t.Fatal("wrong credentials must fail")
	}
	if New(Credentials{Sandbox: true}).Base != SandboxBase || New(Credentials{}).Base != LiveBase {
		t.Fatal("base URL by mode")
	}
}
