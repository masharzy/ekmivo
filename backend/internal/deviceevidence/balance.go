package deviceevidence

import (
	"regexp"
	"strings"
)

// Balance chain (payment automation Phase 10a): wallet SMS state the account
// balance after the transaction. ReadBalance returns it in poisha when the message
// names exactly one balance figure.
var balanceFigure = regexp.MustCompile(`(?i)(?:\bbalance\b|\bbal\b\.?|ব্যালেন্স)[^0-9]{0,24}([0-9][0-9,]*(?:\.[0-9]{1,2})?)`)

func ReadBalance(text string) (int64, bool) {
	found := map[int64]bool{}
	var value int64
	for _, m := range balanceFigure.FindAllStringSubmatch(text, -1) {
		grouped, ok := stripAmountGrouping(strings.TrimRight(m[1], ","))
		if !ok {
			return 0, false
		}
		minor, err := MinorUnits(grouped)
		if err != nil {
			return 0, false
		}
		found[minor] = true
		value = minor
	}
	if len(found) != 1 {
		return 0, false
	}
	return value, true
}
