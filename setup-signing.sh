#!/bin/sh
# Creates a signing identity for Roll Call, once.
#
# Why: macOS ties permissions (such as Automation, used by the jump button) to an app's signature. An unsigned
# ("ad-hoc") build gets a new signature every time, so the permissions were lost on each rebuild.
# Signing every build with the same certificate keeps them.
#
# 1. Make a self-signed certificate that is allowed to sign code.
# 2. Put it in its own keychain, ~/.rollcall/signing.keychain-db (the login keychain is not touched).
# 3. Let codesign use the key without a password prompt, and add the keychain to the search list.
set -e
DIR="$HOME/.rollcall"
KC="$DIR/signing.keychain-db"
PASSFILE="$DIR/signing-pass"
NAME="Roll Call Local Signing"

# codesign only finds a certificate in a keychain that is on the user's search list.
# This adds ours after the existing ones; the default (login) keychain stays the default.
add_to_search_list() {
  if ! security list-keychains -d user | /usr/bin/grep -qF "$KC"; then
    security list-keychains -d user | /usr/bin/sed 's/^ *"//;s/"$//' > "$DIR/.keychains"
    echo "$KC" >> "$DIR/.keychains"
    /usr/bin/tr '\n' '\0' < "$DIR/.keychains" | /usr/bin/xargs -0 security list-keychains -d user -s
    rm -f "$DIR/.keychains"
  fi
}

if [ -f "$KC" ] && [ -f "$PASSFILE" ]; then
  add_to_search_list
  echo "signing identity already exists"
  exit 0
fi

mkdir -p "$DIR" && chmod 700 "$DIR"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
umask 077
/usr/bin/openssl rand -hex 24 > "$PASSFILE"
PASS="$(cat "$PASSFILE")"

cat > "$TMP/cert.cnf" <<EOF
[req]
distinguished_name = dn
x509_extensions = ext
prompt = no
[dn]
CN = $NAME
[ext]
basicConstraints = critical,CA:false
keyUsage = critical,digitalSignature
extendedKeyUsage = critical,codeSigning
EOF

/usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -days 7300 -config "$TMP/cert.cnf" \
  -keyout "$TMP/key.pem" -out "$TMP/cert.pem" >/dev/null 2>&1
/usr/bin/openssl pkcs12 -export -inkey "$TMP/key.pem" -in "$TMP/cert.pem" -name "$NAME" \
  -out "$TMP/id.p12" -passout "pass:$PASS" >/dev/null 2>&1

security create-keychain -p "$PASS" "$KC"
security set-keychain-settings "$KC"            # no auto-lock
security unlock-keychain -p "$PASS" "$KC"
security import "$TMP/id.p12" -k "$KC" -P "$PASS" -T /usr/bin/codesign >/dev/null
security set-key-partition-list -S apple-tool:,apple: -s -k "$PASS" "$KC" >/dev/null
add_to_search_list
echo "created signing identity \"$NAME\" in $KC"
