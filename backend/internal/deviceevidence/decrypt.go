package deviceevidence

import (
	"crypto/aes"
	"crypto/cipher"
	"errors"
)

// Decrypt opens a value sealed by Encrypt with the same key and associated data.
func Decrypt(key, sealed []byte, associated string) ([]byte, error) {
	b, e := aes.NewCipher(key)
	if e != nil {
		return nil, e
	}
	g, e := cipher.NewGCM(b)
	if e != nil {
		return nil, e
	}
	if len(sealed) < g.NonceSize()+g.Overhead() {
		return nil, errors.New("sealed value too short")
	}
	return g.Open(nil, sealed[:g.NonceSize()], sealed[g.NonceSize():], []byte(associated))
}
