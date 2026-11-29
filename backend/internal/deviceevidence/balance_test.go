package deviceevidence

import "testing"

func TestReadBalance(t *testing.T) {
	cases := map[string]int64{
		"You have received Tk 1,000.00 from 01826687856. Fee Tk 0.00. Balance Tk 2,406.35. TrxID DKJ8NK8VI8 at 19/11/2026 01:36": 240635,
		"Cash Out Tk 500.00 to 01711111111 successful. Fee Tk 9.25. Balance Tk 1,897.10. TrxID DKJ8NK8VJ5":                       189710,
		"Money Received. Amount: Tk 500.00 Sender: 01826687856 TxnID: 7ABC1234 Balance: Tk 2,406.35 19/11/2026 01:36":            240635,
		"Tk500.00 received from A/C:01826687856 Fee:Tk0.00, Your A/C Balance: Tk2,406.35 TxnId:RK12345678":                       240635,
		"IBBL mCash You have received Tk: 500.00 From: 01826687856 Balance Tk: 2,406.35 TrxID: MC12345678":                       240635,
	}
	for text, want := range cases {
		if got, ok := ReadBalance(text); !ok || got != want {
			t.Errorf("%q: got %d %v, want %d", text, got, ok, want)
		}
	}
	for _, text := range []string{"Your OTP is 123456", "Balance Tk 10.00 and Balance Tk 20.00", "You have received Tk 500.00"} {
		if _, ok := ReadBalance(text); ok {
			t.Errorf("must not read a balance: %q", text)
		}
	}
}
