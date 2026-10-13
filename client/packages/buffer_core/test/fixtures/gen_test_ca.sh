#!/bin/sh
# Regenerates the test CA fixtures used by the CA-mode / pin-migration tests
# (test/api/ca_mode_test.dart, test/client/ca_migration_test.dart):
#
#   test_ca.crt          self-signed test root (trusted by the tests through
#                        ChannelFactory(trustedRootsPem: ...), never by the OS)
#   ca_leaf.crt/.key     server leaf issued by test_ca for DNS:buffer.test and
#                        IP:127.0.0.1 (the tests dial buffer.test → 127.0.0.1
#                        with ChannelFactory(resolveHost: ...))
#
# macOS rejects TLS server leaves valid for more than 825 days (also under a
# custom anchor), so the leaf is valid for 825 days and has to be regenerated
# before it expires (a test in ca_mode_test.dart fails 30 days ahead with a
# pointer here). The CA itself is valid for 100 years.
# The CA key is not kept. Run from this directory:  sh gen_test_ca.sh
# server.crt/server.key (self-signed "buffer-test") and the evil_* files are
# unrelated and not touched.
set -eu
cd "$(dirname "$0")"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

openssl ecparam -name prime256v1 -genkey -noout -out "$tmp/ca.key"
openssl req -x509 -new -key "$tmp/ca.key" -sha256 -days 36500 \
  -subj "/CN=Buffer Test Root CA" \
  -addext "basicConstraints=critical,CA:TRUE" \
  -addext "keyUsage=critical,keyCertSign,cRLSign" \
  -out test_ca.crt

openssl ecparam -name prime256v1 -genkey -noout -out "$tmp/leaf.key"
openssl pkcs8 -topk8 -nocrypt -in "$tmp/leaf.key" -out ca_leaf.key
openssl req -new -key ca_leaf.key -subj "/CN=buffer.test" -out "$tmp/leaf.csr"
cat > "$tmp/leaf.ext" <<EOF
basicConstraints=critical,CA:FALSE
keyUsage=critical,digitalSignature
extendedKeyUsage=serverAuth
subjectAltName=DNS:buffer.test,IP:127.0.0.1
EOF
openssl x509 -req -in "$tmp/leaf.csr" -CA test_ca.crt -CAkey "$tmp/ca.key" \
  -CAcreateserial -CAserial "$tmp/ca.srl" -sha256 -days 825 \
  -extfile "$tmp/leaf.ext" -out ca_leaf.crt
chmod 600 ca_leaf.key

echo "ca_leaf.crt SHA-256 (DER):"
openssl x509 -in ca_leaf.crt -outform DER | openssl dgst -sha256 -r | cut -d' ' -f1
