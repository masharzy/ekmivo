package checkout

import (
	"bytes"
	"encoding/json"
	"errors"
	"image"
	_ "image/jpeg"
	"image/png"
	"io"
	"net/http"

	"github.com/jackc/pgx/v5"
)

// Gateway QR code (payment automation Phase 6c, flag BRIOFOLD_PAYMENT_GATEWAYS_ENABLED).
//
//	GET  /v1/workspaces/{ws}/gateway-qr/{gatewayID}         the shop's QR (PNG)
//	POST /v1/workspaces/{ws}/gateway-qr/{gatewayID}         body: JPEG or PNG, at most 2 MB; stored as PNG
//	POST /v1/workspaces/{ws}/gateway-qr/{gatewayID}/clear   remove it
//	GET  /v1/public/checkout/{token}/qr                      QR of the picked number's gateway
//
// The uploaded picture is decoded and written again as a fresh PNG, so only
// pixels are kept. Reading needs payments:read, changes payments:manage.
func (s *Service) HandleGatewayQR(w http.ResponseWriter, r *http.Request) {
	if !paymentGatewaysEnabled() || !s.ready() {
		fail(w, 404, "NOT_FOUND")
		return
	}
	ws, realm, id := r.PathValue("workspaceID"), explicitRealm(r), r.PathValue("gatewayID")
	if !uuidPattern.MatchString(ws) || realm == "" {
		fail(w, 400, "INVALID_SCOPE")
		return
	}
	if !uuidPattern.MatchString(id) || r.PathValue("action") != "" && r.PathValue("action") != "clear" {
		fail(w, 404, "NOT_FOUND")
		return
	}
	read := r.Method == http.MethodGet
	if !read && !originAllowed(r) {
		fail(w, 403, "ORIGIN_DENIED")
		return
	}
	if err := s.pipelineSession(r, ws, realm, !read); err != nil {
		authError(w, err)
		return
	}
	if !s.budget(w, "gateway-qr:"+ws+":"+r.Method, 120) {
		return
	}
	if read {
		var picture []byte
		err := s.scoped(r.Context(), ws, realm, func(tx pgx.Tx) error {
			return tx.QueryRow(r.Context(), "SELECT briofold_gateway_qr_get($1::uuid,$2,$3::uuid)", ws, realm, id).Scan(&picture)
		})
		if err != nil {
			mapped(w, err)
			return
		}
		writePNG(w, picture, "private, max-age=60")
		return
	}
	var clean []byte
	if r.PathValue("action") != "clear" {
		content, err := io.ReadAll(io.LimitReader(r.Body, 2<<20+1))
		if err != nil || len(content) == 0 || len(content) > 2<<20 {
			fail(w, 413, "QR_TOO_LARGE")
			return
		}
		if clean, err = cleanQRImage(content); err != nil {
			fail(w, 422, "INVALID_QR")
			return
		}
	}
	var raw []byte
	err := s.scoped(r.Context(), ws, realm, func(tx pgx.Tx) error {
		var arg any
		if clean != nil {
			arg = clean
		}
		return tx.QueryRow(r.Context(), "SELECT briofold_gateway_qr_set($1::uuid,$2,$3::uuid,$4::bytea)", ws, realm, id, arg).Scan(&raw)
	})
	if err == nil && (len(raw) == 0 || string(raw) == "null") {
		fail(w, 404, "NOT_FOUND")
		return
	}
	if err != nil {
		if code := gatewayErrorCode(err); code != "" {
			fail(w, gatewayErrorStatus[code], code)
			return
		}
		mapped(w, err)
		return
	}
	write(w, 200, json.RawMessage(raw))
}

// HandlePublicCheckoutQR serves the QR of the gateway the customer is paying.
func (s *Service) HandlePublicCheckoutQR(w http.ResponseWriter, r *http.Request) {
	if !paymentGatewaysEnabled() || !s.ready() {
		fail(w, 404, "NOT_FOUND")
		return
	}
	token := r.PathValue("token")
	if !tokenPattern.MatchString(token) {
		fail(w, 404, "NOT_FOUND")
		return
	}
	if !s.budget(w, "checkout-qr:"+digest(token), 60) {
		return
	}
	pool, initial, err := s.lookupCheckout(r, token)
	if err != nil {
		mapped(w, err)
		return
	}
	if pool == nil || len(initial) == 0 || string(initial) == "null" {
		fail(w, 404, "NOT_FOUND")
		return
	}
	var picture []byte
	if err = pool.QueryRow(r.Context(), "SELECT briofold_checkout_qr($1)", digest(token)).Scan(&picture); err != nil {
		mapped(w, err)
		return
	}
	writePNG(w, picture, "private, no-store")
}

func writePNG(w http.ResponseWriter, picture []byte, cache string) {
	if len(picture) == 0 {
		fail(w, 404, "NOT_FOUND")
		return
	}
	w.Header().Set("Content-Type", "image/png")
	w.Header().Set("X-Content-Type-Options", "nosniff")
	w.Header().Set("Cache-Control", cache)
	w.WriteHeader(200)
	_, _ = w.Write(picture)
}

// cleanQRImage accepts a JPEG or PNG of at most 4 megapixels and returns a fresh
// PNG of the same picture, at most 512 KB (the database limit).
func cleanQRImage(content []byte) ([]byte, error) {
	typ := http.DetectContentType(content)
	if typ != "image/jpeg" && typ != "image/png" {
		return nil, errors.New("unsupported type")
	}
	config, _, err := image.DecodeConfig(bytes.NewReader(content))
	if err != nil || config.Width < 32 || config.Height < 32 || int64(config.Width)*int64(config.Height) > 4000000 {
		return nil, errors.New("invalid size")
	}
	picture, _, err := image.Decode(bytes.NewReader(content))
	if err != nil {
		return nil, err
	}
	var out bytes.Buffer
	enc := png.Encoder{CompressionLevel: png.BestCompression}
	if err = enc.Encode(&out, picture); err != nil {
		return nil, err
	}
	if out.Len() > 524288 {
		return nil, errors.New("too large")
	}
	return out.Bytes(), nil
}
