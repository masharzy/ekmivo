package nagadapi

import (
	"context"
	"crypto"
	"crypto/rand"
	"crypto/rsa"
	"crypto/sha256"
	"crypto/x509"
	"encoding/base64"
	"encoding/json"
	"encoding/pem"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"
)

func pemPriv(k *rsa.PrivateKey) string {
	b, _ := x509.MarshalPKCS8PrivateKey(k)
	return string(pem.EncodeToMemory(&pem.Block{Type: "PRIVATE KEY", Bytes: b}))
}
func b64Pub(k *rsa.PublicKey) string {
	b, _ := x509.MarshalPKIXPublicKey(k)
	return base64.StdEncoding.EncodeToString(b)
}

func TestStartAndVerifyAgainstFakeNagad(t *testing.T) {
	merchant, _ := rsa.GenerateKey(rand.Reader, 2048)
	nagad, _ := rsa.GenerateKey(rand.Reader, 2048)
	signer := nagad
	answer := func(v any) map[string]string {
		plain, _ := json.Marshal(v)
		enc, _ := rsa.EncryptPKCS1v15(rand.Reader, &merchant.PublicKey, plain)
		sum := sha256.Sum256(plain)
		sig, _ := rsa.SignPKCS1v15(rand.Reader, signer, crypto.SHA256, sum[:])
		return map[string]string{"sensitiveData": base64.StdEncoding.EncodeToString(enc), "signature": base64.StdEncoding.EncodeToString(sig)}
	}
	read := func(t *testing.T, r *http.Request) (map[string]string, map[string]string) {
		var body map[string]string
		_ = json.NewDecoder(r.Body).Decode(&body)
		enc, _ := base64.StdEncoding.DecodeString(body["sensitiveData"])
		plain, err := rsa.DecryptPKCS1v15(rand.Reader, nagad, enc)
		if err != nil {
			t.Fatal("not encrypted for Nagad")
		}
		sig, _ := base64.StdEncoding.DecodeString(body["signature"])
		sum := sha256.Sum256(plain)
		if rsa.VerifyPKCS1v15(&merchant.PublicKey, crypto.SHA256, sum[:], sig) != nil {
			t.Fatal("not signed by the merchant")
		}
		var inner map[string]string
		_ = json.Unmarshal(plain, &inner)
		return body, inner
	}
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.Header.Get("X-KM-Api-Version") != "v-0.2.0" || r.Header.Get("X-KM-IP-V4") != "203.0.113.9" {
			w.WriteHeader(400)
			return
		}
		switch {
		case strings.HasPrefix(r.URL.Path, "/check-out/initialize/683002007104225/BF1"):
			body, inner := read(t, r)
			if body["accountNumber"] != "01700000000" || inner["orderId"] != "BF1" || inner["datetime"] != "20261129210000" {
				t.Fatalf("initialize %v %v", body, inner)
			}
			_ = json.NewEncoder(w).Encode(answer(map[string]string{"paymentReferenceId": "REF123", "challenge": "c-from-nagad"}))
		case r.URL.Path == "/check-out/complete/REF123":
			body, inner := read(t, r)
			if inner["amount"] != "1000.00" || inner["challenge"] != "c-from-nagad" || inner["currencyCode"] != "050" || body["merchantCallbackURL"] != "https://api.example/cb" {
				t.Fatalf("complete %v %v", body, inner)
			}
			_ = json.NewEncoder(w).Encode(map[string]string{"status": "Success", "callBackUrl": "https://sandbox.mynagad.com/pay/REF123"})
		case r.URL.Path == "/verify/payment/REF123":
			_ = json.NewEncoder(w).Encode(map[string]string{"merchantId": "683002007104225", "orderId": "BF1", "paymentRefId": "REF123",
				"amount": "1000.00", "issuerPaymentRefNo": "NG1234", "status": "Success", "statusCode": "000"})
		default:
			w.WriteHeader(404)
		}
	}))
	defer srv.Close()
	cred := Credentials{MerchantID: "683002007104225", MerchantNumber: "01700000000", PrivateKey: pemPriv(merchant), NagadPublicKey: b64Pub(&nagad.PublicKey)}
	if !cred.Valid() {
		t.Fatal("valid credentials refused")
	}
	c, err := New(cred)
	if err != nil {
		t.Fatal(err)
	}
	c.Base = srv.URL
	c.Now = func() time.Time { return time.Date(2026, 11, 29, 15, 0, 0, 0, time.UTC) }
	ref, page, err := c.Start(context.Background(), "203.0.113.9", "BF1", "1000.00", "https://api.example/cb")
	if err != nil || ref != "REF123" || page != "https://sandbox.mynagad.com/pay/REF123" {
		t.Fatalf("start %q %q %v", ref, page, err)
	}
	p, err := c.Verify(context.Background(), "203.0.113.9", "REF123")
	if err != nil || p.Status != "Success" || p.Amount != "1000.00" || p.IssuerPaymentRef != "NG1234" {
		t.Fatalf("verify %+v %v", p, err)
	}
	// An answer not signed by Nagad is refused.
	signer, _ = rsa.GenerateKey(rand.Reader, 2048)
	if _, _, err := c.Start(context.Background(), "203.0.113.9", "BF1", "1000.00", "https://api.example/cb"); err == nil {
		t.Fatal("forged initialize answer accepted")
	}
}

func TestCredentialsNeedRealKeys(t *testing.T) {
	if (Credentials{MerchantID: "1", MerchantNumber: "01700000000", PrivateKey: "x", NagadPublicKey: "y"}).Valid() {
		t.Fatal("garbage keys accepted")
	}
}
