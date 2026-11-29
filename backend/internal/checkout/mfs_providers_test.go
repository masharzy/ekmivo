package checkout

import (
	"strings"
	"testing"
	"time"
)

// Phase 7: the public PipraPay templates for the other wallets parse with exactly
// one rule each, to the right provider, with the right amount (owner 2026-11-29:
// turn them on when they pass).
func TestProviderFlexRulesReadPipraPayTemplates(t *testing.T) {
	t.Setenv("BRIOFOLD_PAYMENT_GATEWAYS_ENABLED", "true")
	observed := time.Now().Add(-time.Minute)
	cases := []struct {
		sender, method, text string
		amount               int64
	}{
		{"upay", "upay", "Tk. 500.00 has been received from 01826687856. Balance Tk. 2,406.35. TrxID UP12345678 at 19/11/2026 01:36.", 50000},
		{"tap", "tap", "Received Tk 500.00 from 01826687856. Balance Tk. 2,406.35. TxID: TP12345678.", 50000},
		{"IslamiBank", "cellfin", "Islami Bank CellFin Received 500.00 Tk From CellFin: 01826687856 To CellFin: 01711111111 TrxId: CF12345678", 50000},
		{"16269", "okwallet", "(OK Wallet) Successfully received Tk 500.00 from A/C 01826687856. Balance Tk 2,406.35. TrxID OK12345678", 50000},
		{"IslamiBank", "mcash", "IBBL mCash You have received Tk: 500.00 From: 01826687856 Balance Tk: 2,406.35 TrxID: MC12345678", 50000},
		{"pathaopay", "pathaopay", "You have received BDT 500.00 from +8801826687856. Balance BDT 2,406.35 TrxID PP12345678", 50000},
		{"16216", "rocket", "Tk500.00 received from A/C:01826687856 Fee:Tk0.00, Your A/C Balance: Tk2,406.35 TxnId:RK12345678 Date:19/11/2026 01:36", 50000},
	}
	for _, c := range cases {
		if !paymentSMSSource(c.sender, c.text) {
			t.Errorf("%s: the forwarding filter drops the template", c.method)
			continue
		}
		hits := 0
		for _, rule := range providerFlexRules() {
			if !strings.EqualFold(rule.Source, c.sender) || !rule.AcceptCapture(rule.Source, "live", c.text) {
				continue
			}
			r, err := rule.ParseObserved(rule.Source, "live", c.text, observed)
			if err != nil || r.Payer == "" || r.Reference == "" || r.Amount <= 0 {
				continue
			}
			hits++
			if r.Method != c.method || r.Amount != c.amount {
				t.Errorf("%s: parsed as %s %d", c.method, r.Method, r.Amount)
			}
		}
		if hits != 1 {
			t.Errorf("%s via %s: want exactly one parsing rule, got %d", c.method, c.sender, hits)
		}
	}
}

func TestProviderFlexRulesRejectOutgoingAndOTP(t *testing.T) {
	t.Setenv("BRIOFOLD_PAYMENT_GATEWAYS_ENABLED", "true")
	for _, text := range []string{
		"Your upay OTP is 123456. Do not share it. Received from upay.",
		"Tk 500.00 sent to 01826687856 successfully. TrxID UP1. Received nothing.",
		"Cash Out Tk 500.00 from 01826687856 TrxID UP12345678 received",
	} {
		for _, rule := range providerFlexRules() {
			if strings.EqualFold(rule.Source, "upay") && rule.AcceptCapture(rule.Source, "live", text) {
				if r, err := rule.ParseObserved(rule.Source, "live", text, time.Now()); err == nil && r.Amount > 0 {
					t.Errorf("must not parse: %q", text)
				}
			}
		}
	}
}

func TestSenderTableKeepsOldBehaviourWithFlagOff(t *testing.T) {
	t.Setenv("BRIOFOLD_PAYMENT_GATEWAYS_ENABLED", "")
	if got := senderProviders("bKash"); len(got) != 1 || got[0] != "bkash" {
		t.Fatalf("bKash: %v", got)
	}
	if senderProviders("16216") != nil || senderProviders("upay") != nil || providerFlexRules() != nil {
		t.Fatal("new senders and rules must stay off without the flag")
	}
	if strings.Join(forwardSenders(), ",") != "bKash,NAGAD,Rocket" || len(mfsMethods()) != 3 {
		t.Fatal("forward list and methods must be unchanged without the flag")
	}
	t.Setenv("BRIOFOLD_PAYMENT_GATEWAYS_ENABLED", "true")
	if got := senderProviders("ISLAMIBANK"); len(got) != 2 {
		t.Fatalf("IslamiBank sends CellFin and mCash, compared without case: %v", got)
	}
	if got := senderProviders("16216"); len(got) != 1 || got[0] != "rocket" {
		t.Fatalf("Rocket short code: %v", got)
	}
	s := &Service{PayerKey: make([]byte, 32)}
	if n := len(s.trxRefs("DKJ8NK8VI8")); n != 13 {
		t.Fatalf("one TrxID HMAC per wallet: want 13, got %d", n)
	}
}
