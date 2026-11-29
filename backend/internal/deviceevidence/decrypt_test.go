package deviceevidence

import (
	"bytes"
	"testing"
)

func TestDecryptOpensEncrypt(t *testing.T) {
	key := bytes.Repeat([]byte{3}, 32)
	sealed, err := Encrypt(key, []byte("secret"), "ws|live|gateway")
	if err != nil {
		t.Fatal(err)
	}
	if got, err := Decrypt(key, sealed, "ws|live|gateway"); err != nil || string(got) != "secret" {
		t.Fatalf("round trip: %v %q", err, got)
	}
	if _, err := Decrypt(key, sealed, "other|live|gateway"); err == nil {
		t.Fatal("other associated data must fail")
	}
}
