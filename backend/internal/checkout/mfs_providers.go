package checkout

import (
	"strings"

	"github.com/masharzy/briofold/backend/internal/deviceevidence"
)

// Payment automation Phase 7 (flag BRIOFOLD_PAYMENT_GATEWAYS_ENABLED): every MFS
// provider of the 0272 registry. Owner decisions 2026-11-29: sender names are
// compared without case for now (Paymently's list is lower-case; exact spelling is
// known only for a few), and a provider is turned on when the public PipraPay
// templates pass the flex parser.

// mfsSenders maps an SMS sender (lower-case) to the provider. Same list as
// briofold_provider_senders (0272). "IslamiBank" sends both CellFin and mCash: the
// flex rules below tell them apart by the message text.
var mfsSenders = map[string][]string{
	"bkash": {"bkash"}, "nagad": {"nagad"}, "01708403334": {"nagad"},
	"rocket": {"rocket"}, "16216": {"rocket"}, "01190016216": {"rocket"}, "09666777777": {"rocket"},
	"upay": {"upay"}, "tap": {"tap"}, "okwallet": {"okwallet"}, "16269": {"okwallet"},
	"cellfin": {"cellfin"}, "ibbl": {"cellfin"}, "ibblcard": {"cellfin"}, "01969905628": {"cellfin"}, "01844242613": {"cellfin"},
	"islamibank": {"cellfin", "mcash"}, "ipay": {"ipay"}, "pathaopay": {"pathaopay"}, "01988114400": {"pathaopay"},
	"telecash": {"telecash"}, "tallypay": {"tallypay"}, "01309846513": {"tallypay"}, "09610987019": {"tallypay"},
	"dgepay": {"dgepay"}, "09678000005": {"dgepay"},
}

// senderProviders returns the providers an SMS sender may belong to. With the flag
// off only the original three labels count, exactly as before.
func senderProviders(sender string) []string {
	s := strings.ToLower(strings.TrimSpace(sender))
	if !paymentGatewaysEnabled() {
		if s == "bkash" || s == "nagad" || s == "rocket" {
			return []string{s}
		}
		return nil
	}
	return mfsSenders[s]
}

// forwardSenders is the list the phone forwards from (it compares lower-case).
func forwardSenders() []string {
	if !paymentGatewaysEnabled() {
		return []string{"bKash", "NAGAD", "Rocket"}
	}
	return []string{"bKash", "NAGAD", "01708403334", "Rocket", "16216", "01190016216", "09666777777", "upay", "tap",
		"okwallet", "16269", "cellfin", "ibbl", "ibblcard", "01969905628", "01844242613", "IslamiBank", "ipay",
		"pathaopay", "01988114400", "TeleCash", "tallypay", "01309846513", "09610987019", "dgepay", "09678000005"}
}

// mfsMethods lists the wallets checkout and proofs accept.
func mfsMethods() []string {
	if !paymentGatewaysEnabled() {
		return []string{"bkash", "nagad", "rocket"}
	}
	return []string{"bkash", "nagad", "rocket", "upay", "tap", "okwallet", "cellfin", "mcash", "ipay", "pathaopay",
		"telecash", "tallypay", "dgepay"}
}

func isMFSMethod(m string) bool {
	for _, x := range mfsMethods() {
		if x == m {
			return true
		}
	}
	return false
}

// providerFlexRules: one flex rule per sender of the new providers (and Rocket's
// short codes), added only with the flag. A rule's source matches the sender
// without case. CellFin and mCash share "IslamiBank" and need their name in the text.
func providerFlexRules() []deviceevidence.ParserRule {
	if !paymentGatewaysEnabled() {
		return nil
	}
	const reject = `\b(?:otp|pin|password|paid|cash[- ]?out|withdraw(?:n|al)?|recharge|bill|failed|unsuccessful|reversed|refund(?:ed)?|cancel(?:l?ed)?|request(?:ed)?|sent|send money to|transfer(?:red)? to)\b`
	const incoming = `\b(?:you have received|has been received|money received|received payment|successfully received|received|cash in)\b`
	rule := func(source, method, in string) deviceevidence.ParserRule {
		return deviceevidence.ParserRule{ID: "builtin-" + method + "-" + strings.ToLower(source) + "-flex-v1", Version: 1,
			Source: source, Method: method, TimeLayout: "02/01/2006 15:04", TimeZone: "Asia/Dhaka", Precision: "minute",
			Approved: true, Flex: true, Incoming: in, Reject: reject, TimeFromObserved: true}
	}
	var rules []deviceevidence.ParserRule
	for sender, providers := range mfsSenders {
		if sender == "bkash" || sender == "nagad" || sender == "rocket" {
			continue // the original three keep their own rules
		}
		for _, p := range providers {
			in := incoming
			if sender == "islamibank" {
				in = p + `[\s\S]*` + incoming + `|` + incoming + `[\s\S]*` + p
			}
			rules = append(rules, rule(sender, p, in))
		}
	}
	return rules
}
