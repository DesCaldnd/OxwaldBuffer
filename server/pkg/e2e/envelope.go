package e2e

import (
	"crypto/aes"
	"crypto/cipher"
	"crypto/ecdh"
	"fmt"
	"io"
)

// Envelope is K_ns of one epoch wrapped for one recipient (§7). It mirrors
// the transport fields of buffer.v1.KeyEnvelope.
type Envelope struct {
	Epoch             uint32
	SenderDeviceID    string
	RecipientDeviceID string
	HKDFSalt          []byte // 32 bytes
	Nonce             []byte // 12 bytes
	Ciphertext        []byte // 48 bytes
}

// EnvelopeContext returns the byte string used both as HKDF info and as
// AES-GCM AAD for an envelope (§7.2):
//
//	lp("buffer/v1/envelope") || lp(ns) || u32(epoch) || lp(sender_id) ||
//	lp(recipient_id) || lp(sender_pub) || lp(recipient_pub)
func EnvelopeContext(ns string, epoch uint32, senderID, recipientID string, senderPub, recipientPub []byte) []byte {
	b := appendLPString(nil, LabelEnvelope)
	b = appendLPString(b, ns)
	b = appendU32(b, epoch)
	b = appendLPString(b, senderID)
	b = appendLPString(b, recipientID)
	b = appendLP(b, senderPub)
	return appendLP(b, recipientPub)
}

func envelopeKey(own *ecdh.PrivateKey, peerPub []byte, salt, context []byte) ([]byte, error) {
	if len(peerPub) != PublicKeySize {
		return nil, fmt.Errorf("%w: X25519 public key must be %d bytes", ErrMalformed, PublicKeySize)
	}
	pub, err := ecdh.X25519().NewPublicKey(peerPub)
	if err != nil {
		return nil, fmt.Errorf("%w: %v", ErrMalformed, err)
	}
	shared, err := own.ECDH(pub) // fails on the all-zero shared secret (low-order point)
	if err != nil {
		return nil, fmt.Errorf("%w: X25519: %v", ErrMalformed, err)
	}
	return hkdf32(shared, salt, string(context)), nil
}

func newGCM(key []byte) (cipher.AEAD, error) {
	if len(key) != KeySize {
		return nil, fmt.Errorf("%w: AES key must be %d bytes", ErrMalformed, KeySize)
	}
	block, err := aes.NewCipher(key)
	if err != nil {
		return nil, err
	}
	return cipher.NewGCM(block)
}

// WrapKeyWith wraps nsKey deterministically with the given salt (32 bytes)
// and nonce (12 bytes). Production code uses WrapKey, which draws them from
// a CSPRNG; this variant exists for test vectors.
func WrapKeyWith(nsKey []byte, ns string, epoch uint32, senderID string, sender *ecdh.PrivateKey,
	recipientID string, recipientPub, salt, nonce []byte) (Envelope, error) {
	if len(nsKey) != KeySize {
		return Envelope{}, fmt.Errorf("%w: K_ns must be %d bytes", ErrMalformed, KeySize)
	}
	if len(salt) != EnvelopeSalt || len(nonce) != NonceSize {
		return Envelope{}, fmt.Errorf("%w: envelope salt/nonce must be %d/%d bytes", ErrMalformed, EnvelopeSalt, NonceSize)
	}
	ctx := EnvelopeContext(ns, epoch, senderID, recipientID, sender.PublicKey().Bytes(), recipientPub)
	wk, err := envelopeKey(sender, recipientPub, salt, ctx)
	if err != nil {
		return Envelope{}, err
	}
	aead, err := newGCM(wk)
	if err != nil {
		return Envelope{}, err
	}
	return Envelope{
		Epoch:             epoch,
		SenderDeviceID:    senderID,
		RecipientDeviceID: recipientID,
		HKDFSalt:          append([]byte(nil), salt...),
		Nonce:             append([]byte(nil), nonce...),
		Ciphertext:        aead.Seal(nil, nonce, nsKey, ctx),
	}, nil
}

// WrapKey wraps nsKey for a recipient with fresh random salt and nonce from rand.
func WrapKey(rand io.Reader, nsKey []byte, ns string, epoch uint32, senderID string, sender *ecdh.PrivateKey,
	recipientID string, recipientPub []byte) (Envelope, error) {
	buf := make([]byte, EnvelopeSalt+NonceSize)
	if _, err := io.ReadFull(rand, buf); err != nil {
		return Envelope{}, err
	}
	return WrapKeyWith(nsKey, ns, epoch, senderID, sender, recipientID, recipientPub, buf[:EnvelopeSalt], buf[EnvelopeSalt:])
}

// UnwrapKey decrypts an envelope addressed to the holder of recipient, sent
// by the device with public key senderPub. The caller MUST have verified the
// sender's device_proof for senderPub beforehand (§7.3).
func UnwrapKey(env Envelope, ns string, recipient *ecdh.PrivateKey, senderPub []byte) ([]byte, error) {
	if len(env.HKDFSalt) != EnvelopeSalt || len(env.Nonce) != NonceSize || len(env.Ciphertext) != KeySize+TagSize {
		return nil, fmt.Errorf("%w: envelope field sizes", ErrMalformed)
	}
	ctx := EnvelopeContext(ns, env.Epoch, env.SenderDeviceID, env.RecipientDeviceID, senderPub, recipient.PublicKey().Bytes())
	wk, err := envelopeKey(recipient, senderPub, env.HKDFSalt, ctx)
	if err != nil {
		return nil, err
	}
	aead, err := newGCM(wk)
	if err != nil {
		return nil, err
	}
	k, err := aead.Open(nil, env.Nonce, env.Ciphertext, ctx)
	if err != nil {
		return nil, ErrAuth
	}
	return k, nil
}
