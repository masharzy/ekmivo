package deviceevidence

// MFSMethods are the mobile wallets a receipt may name (0272 briofold_providers,
// kind mfs). bkash, nagad and rocket are the original three; the rest arrive with
// payment automation Phase 7 (flag BRIOFOLD_PAYMENT_GATEWAYS_ENABLED on the API).
var MFSMethods = map[string]bool{"bkash": true, "nagad": true, "rocket": true, "upay": true, "tap": true,
	"okwallet": true, "cellfin": true, "mcash": true, "ipay": true, "pathaopay": true, "telecash": true,
	"tallypay": true, "dgepay": true}

// ValidMethod reports whether a parser rule may produce this method.
func ValidMethod(m string) bool { return MFSMethods[m] || m == "bank" || m == "other" }
