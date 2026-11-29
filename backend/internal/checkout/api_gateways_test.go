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
	sealed, err := s.sealAPICredentials(ws, "live", gw, c)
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
