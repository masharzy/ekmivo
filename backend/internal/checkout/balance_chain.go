package checkout

import (
	"net/http"
	"os"
	"regexp"
	"strings"
	"time"

	"github.com/jackc/pgx/v5/pgxpool"
	"github.com/masharzy/briofold/backend/internal/deviceevidence"
)

// Balance chain (payment automation Phase 10a, flag BRIOFOLD_BALANCE_CHAIN_ENABLED).
// Owner 2026-11-29: every wallet SMS (received, cash out, payment) shows the
// balance, so the balances of one SIM and wallet form a chain. A receipt whose
// balance does not equal the previous balance plus its amount was probably not
// sent by the wallet. Gateways choose what happens then (0284): nothing, a warning,
// or Pending. Only balance, amount and time are kept; never the text of an
// SMS that is not a payment.
func balanceChainEnabled() bool { return os.Getenv("BRIOFOLD_BALANCE_CHAIN_ENABLED") == "true" }

var balanceOnlyReject = regexp.MustCompile(`(?i)\b(?:otp|pin|password|code|verification)\b`)

// recordBalancePoint stores a receipt's balance; failures never block the receipt.
func (s *Service) recordBalancePoint(r *http.Request, pool *pgxpool.Pool, phoneID, binding, method string, at time.Time, text string, delta int64, reference string) {
	if !balanceChainEnabled() || pool == nil {
		return
	}
	balance, ok := deviceevidence.ReadBalance(text)
	if !ok {
		return
	}
	if _, err := pool.Exec(r.Context(), "SELECT briofold_balance_point_add($1::uuid,$2,$3,$4,$5,$6,$7)",
		phoneID, binding, method, at, balance, delta, reference); err != nil {
		logPhoneIngestFailure("balance_point", err)
	}
}

// recordBalanceOnly keeps the balance of a wallet SMS that is not a payment received.
func (s *Service) recordBalanceOnly(r *http.Request, phoneID, realm, sender, binding, text string, observed time.Time) bool {
	if !balanceChainEnabled() {
		return false
	}
	providers := senderProviders(sender)
	if len(providers) != 1 || len(text) < 12 || len(text) > 6000 || balanceOnlyReject.MatchString(text) ||
		strings.Contains(strings.ToLower(text), "received") {
		return false
	}
	now := time.Now()
	if observed.IsZero() || observed.After(now.Add(5*time.Minute)) || observed.Before(now.Add(-24*time.Hour)) {
		return false
	}
	balance, ok := deviceevidence.ReadBalance(text)
	if !ok {
		return false
	}
	pool := s.pipelinePool(realm)
	if pool == nil {
		return false
	}
	_, err := pool.Exec(r.Context(), "SELECT briofold_balance_point_add($1::uuid,$2,$3,$4,$5,NULL,NULL)",
		phoneID, binding, providers[0], observed.Truncate(time.Minute), balance)
	if err != nil {
		logPhoneIngestFailure("balance_only", err)
		return false
	}
	return true
}
