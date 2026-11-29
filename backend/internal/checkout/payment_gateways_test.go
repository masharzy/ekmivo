package checkout

import (
	"bytes"
	"errors"
	"image"
	"image/color"
	"image/png"
	"net/http"
	"net/http/httptest"
	"os"
	"strings"
	"testing"

	"github.com/jackc/pgx/v5/pgconn"
	"github.com/masharzy/briofold/backend/internal/deviceevidence"
)

func TestPaymentGatewaysFlagOffIsNotFound(t *testing.T) {
	t.Setenv("BRIOFOLD_PAYMENT_GATEWAYS_ENABLED", "")
	for _, c := range []struct{ method, path string }{
		{"GET", "/v1/workspaces/aaaaaaaa-0000-4000-8000-000000000001/gateways?environment=live"},
		{"POST", "/v1/workspaces/aaaaaaaa-0000-4000-8000-000000000001/gateways?environment=live"},
		{"GET", "/v1/workspaces/aaaaaaaa-0000-4000-8000-000000000001/payment-providers?environment=live"},
		{"POST", "/v1/workspaces/aaaaaaaa-0000-4000-8000-000000000001/gateway-accounts/x/limits?environment=live"},
		{"GET", "/v1/workspaces/aaaaaaaa-0000-4000-8000-000000000001/payment-reviews?environment=live&state=open"},
	} {
		rec := httptest.NewRecorder()
		(&Service{}).HandlePaymentGateways(rec, httptest.NewRequest(c.method, c.path, bytes.NewBufferString(`{}`)))
		if rec.Code != 404 {
			t.Fatalf("%s %s with the flag off must answer 404, got %d", c.method, c.path, rec.Code)
		}
	}
}

func TestPaymentGatewaysNotReadyIsNotFound(t *testing.T) {
	t.Setenv("BRIOFOLD_PAYMENT_GATEWAYS_ENABLED", "true")
	rec := httptest.NewRecorder()
	(&Service{}).HandlePaymentGateways(rec, httptest.NewRequest("GET", "/v1/workspaces/x/gateways", nil))
	if rec.Code != 404 {
		t.Fatalf("service without databases must answer 404, got %d", rec.Code)
	}
}

func TestGatewayErrorCodes(t *testing.T) {
	for state, want := range map[string]string{"P7201": "INVALID_GATEWAY", "P7202": "GATEWAY_VERSION_CONFLICT",
		"P7203": "GATEWAY_HAS_ACCOUNTS", "P7204": "NOT_FOUND", "P7205": "REVIEW_DECIDED", "23505": ""} {
		got := gatewayErrorCode(&pgconn.PgError{Code: state})
		if got != want {
			t.Fatalf("%s: got %q want %q", state, got, want)
		}
		if want != "" && gatewayErrorStatus[want] == 0 {
			t.Fatalf("%s has no HTTP status", want)
		}
	}
	if gatewayErrorCode(errors.New("plain")) != "" {
		t.Fatal("non-database error must not map")
	}
}

// The handler never computes money and never logs request values.
func TestPaymentGatewaysHandlerHasNoMoneyOrLogging(t *testing.T) {
	src, err := os.ReadFile("payment_gateways.go")
	if err != nil {
		t.Fatal(err)
	}
	text := string(src)
	for _, banned := range []string{"log.", "fmt.Print", "* 100", "/ 100", "percent_charge_bp *"} {
		if strings.Contains(text, banned) {
			t.Fatalf("payment_gateways.go must not contain %q", banned)
		}
	}
	for _, fn := range []string{"briofold_gateway_list", "briofold_gateway_save", "briofold_gateway_action",
		"briofold_gateway_reorder", "briofold_gateway_quote", "briofold_provider_list", "briofold_gateway_accounts",
		"briofold_gateway_pick_account", "briofold_account_assign", "briofold_account_set_limits",
		"briofold_review_list", "briofold_review_approve", "briofold_review_reject"} {
		if !strings.Contains(text, fn) {
			t.Fatalf("handler does not call %s", fn)
		}
	}
}

// The TrxID HMACs must be exactly what phone_forward.go stores for an SMS reference.
func TestTrxRefsMatchStoredSMSReference(t *testing.T) {
	s := &Service{PayerKey: bytes.Repeat([]byte{7}, 32)}
	refs := s.trxRefs(" dkj8-nk8vi8 ")
	if len(refs) != 6 {
		t.Fatalf("lower-case input: want 3 providers x (typed, upper) = 6 refs, got %d", len(refs))
	}
	want := deviceevidence.Identity(s.PayerKey, "receipt|bkash|DKJ8NK8VI8")
	found := false
	for _, r := range refs {
		found = found || r == want
	}
	if !found {
		t.Fatal("upper-case bKash reference HMAC missing")
	}
	if got := s.trxRefs("DKJ8NK8VI8"); len(got) != 3 {
		t.Fatalf("upper-case input: want 3 refs, got %d", len(got))
	}
	if s.trxRefs("12345") != nil || s.trxRefs(strings.Repeat("A", 25)) != nil {
		t.Fatal("TrxID outside 6-24 letters/digits must give no refs")
	}
}

func TestMergeJSON(t *testing.T) {
	got := string(mergeJSON([]byte(`{"state":"submitted","a":1}`), []byte(`{"state":"completed","trx_result":"matched"}`)))
	if !strings.Contains(got, `"state":"completed"`) || !strings.Contains(got, `"trx_result":"matched"`) || !strings.Contains(got, `"a":1`) {
		t.Fatalf("merge wrong: %s", got)
	}
	if string(mergeJSON([]byte(`{"a":1}`), []byte(`not json`))) != `{"a":1}` {
		t.Fatal("bad extra must keep base")
	}
}

func TestPublicGatewaysOffWithoutFlag(t *testing.T) {
	t.Setenv("BRIOFOLD_PAYMENT_GATEWAYS_ENABLED", "")
	s := &Service{}
	req := httptest.NewRequest(http.MethodGet, "/v1/public/checkout/x/gateways", nil)
	req.SetPathValue("token", strings.Repeat("a", 43))
	rec := httptest.NewRecorder()
	s.HandlePublicGateways(rec, req)
	if rec.Code != 404 {
		t.Fatalf("flag off must hide the endpoint, got %d", rec.Code)
	}
}

func TestCleanQRImage(t *testing.T) {
	src := image.NewGray(image.Rect(0, 0, 64, 64))
	for x := 0; x < 64; x += 8 {
		for y := 0; y < 64; y++ {
			src.SetGray(x, y, color.Gray{Y: 255})
		}
	}
	var in bytes.Buffer
	if err := png.Encode(&in, src); err != nil {
		t.Fatal(err)
	}
	out, err := cleanQRImage(in.Bytes())
	if err != nil || !bytes.HasPrefix(out, []byte("\x89PNG\r\n\x1a\n")) {
		t.Fatalf("PNG QR must come back as PNG: %v", err)
	}
	if _, err := cleanQRImage([]byte("<svg></svg>")); err == nil {
		t.Fatal("non-image must be refused")
	}
	tiny := image.NewGray(image.Rect(0, 0, 8, 8))
	in.Reset()
	_ = png.Encode(&in, tiny)
	if _, err := cleanQRImage(in.Bytes()); err == nil {
		t.Fatal("too small to scan must be refused")
	}
}
