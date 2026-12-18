#!/bin/bash
# One-time setup on the release Mac for builds signed without Developer ID.
#   1. A self-signed code signing certificate in your login Keychain. The same
#      certificate on every release keeps the Accessibility grant across updates.
#   2. A Sparkle EdDSA key in your login Keychain. Its public half goes in
#      Info.plist so installed copies accept only updates you signed.
# Both private keys stay in your Keychain and in a backup folder you choose,
# outside the repository. Losing either one means installed copies stop
# updating. Run it again at any time: it reuses what already exists.
set -euo pipefail
cd "$(dirname "$0")/.."

fail() { echo "$*" >&2; exit 1; }
name="${SIGN_IDENTITY:-DiveKey Self-Signed}"
account="${SPARKLE_KEY_ACCOUNT:-divekey}"
keychain="${KEYCHAIN:-$HOME/Library/Keychains/login.keychain-db}"
backup="${BACKUP_DIR:-$HOME/DiveKey Signing Backup}"
repo="$PWD"
case "$backup/" in "$repo"/*) fail "Choose a BACKUP_DIR outside the repository." ;; esac
[[ "$name" != "Developer ID Application: "* ]] || fail "Developer ID builds don't need this script."
umask 077
mkdir -p "$backup"

# A self-signed certificate is untrusted, so find-identity -v would hide it.
any_identity_hash() {
    security find-identity -p codesigning "$keychain" 2>/dev/null |
        awk -v n="\"$name\"" '/Valid identities only/ { exit }
            { line = $0; sub(/^ *[0-9]+\) [0-9A-F]+ /, "", line); sub(/ \(CSSMERR_[A-Z_]+\)$/, "", line); if (line == n) print $2 }' | sort -u
}

echo "== Code signing certificate: $name"
hashes=$(any_identity_hash)
if [[ $(wc -l <<< "$hashes") -gt 1 ]]; then
    fail "More than one certificate is named \"$name\". Keep the one in your backup and delete the others in Keychain Access."
elif [[ -n "$hashes" ]]; then
    echo "Found it in your Keychain (SHA-1 $hashes). Nothing to create."
else
    work=$(mktemp -d)
    trap 'rm -rf "$work"' EXIT
    cat > "$work/cert.cnf" <<CNF
[req]
distinguished_name = dn
prompt = no
x509_extensions = ext
[dn]
CN = $name
[ext]
basicConstraints = critical, CA:false
keyUsage = critical, digitalSignature
extendedKeyUsage = critical, codeSigning
subjectKeyIdentifier = hash
CNF
    /usr/bin/openssl req -x509 -newkey rsa:3072 -nodes -sha256 -days 7300 \
        -config "$work/cert.cnf" -keyout "$work/key.pem" -out "$work/cert.pem" 2>/dev/null
    p12="$backup/$name.p12"
    [[ ! -e "$p12" ]] || fail "$p12 already exists but the certificate isn't in your Keychain. Double-click that file to restore it."
    echo "Choose a password for the certificate backup. Store it in your password manager."
    read -r -s -p "Backup password: " password; echo
    read -r -s -p "Repeat it: " again; echo
    [[ -n "$password" && "$password" == "$again" ]] || fail "The passwords didn't match."
    # The .p12 backup opens in Keychain Access. OpenSSL 3 needs -legacy for that.
    help=$(/usr/bin/openssl pkcs12 -help 2>&1 || true)
    legacy=(); if [[ "$help" == *-legacy* ]]; then legacy=(-legacy); fi
    PASS="$password" /usr/bin/openssl pkcs12 -export ${legacy[@]+"${legacy[@]}"} -inkey "$work/key.pem" \
        -in "$work/cert.pem" -name "$name" -passout env:PASS -out "$work/backup.p12"
    unset password again
    # Import the unencrypted copies so no password appears on a command line.
    # Only codesign may use the private key without asking.
    security import "$work/key.pem" -k "$keychain" -T /usr/bin/codesign >/dev/null
    security import "$work/cert.pem" -k "$keychain" >/dev/null
    hashes=$(any_identity_hash)
    [[ -n "$hashes" ]] || fail "The certificate didn't import. Check Keychain Access."
    mv "$work/backup.p12" "$p12"
    cp "$work/cert.pem" "$backup/$name.cer.pem"
    echo "Created it (SHA-1 $hashes). The first signing asks for your login password: choose Always Allow."
fi
echo "macOS lists it as not trusted. That's expected and doesn't stop signing."

echo
echo "== Sparkle update key (Keychain account \"$account\")"
sparkle=$(scripts/fetch-sparkle.sh)
# Creates the key if there is none. It prints the public key, never the private one.
"$sparkle/bin/generate_keys" --account "$account"
public_key=$("$sparkle/bin/generate_keys" --account "$account" -p)
[[ "$public_key" =~ ^[A-Za-z0-9+/]{43}=$ ]] || fail "Unexpected public key: $public_key"
current=$(plutil -extract SUPublicEDKey raw -o - Info.plist 2>/dev/null || true)
if [[ "$current" == "$public_key" ]]; then
    echo "Info.plist already has this public key."
elif [[ -n "$current" ]]; then
    fail "Info.plist has a different SUPublicEDKey. Installed copies trust that key. Import its private key with generate_keys -f instead of replacing it."
else
    # Add one line next to the feed URL. plutil -insert would reformat the file.
    awk -v k="$public_key" '/<key>SUFeedURL<\/key>/ { print "<key>SUPublicEDKey</key><string>" k "</string>" } { print }' \
        Info.plist > Info.plist.new && mv Info.plist.new Info.plist
    plutil -lint Info.plist >/dev/null
    [[ "$(plutil -extract SUPublicEDKey raw -o - Info.plist)" == "$public_key" ]] ||
        fail "Couldn't add SUPublicEDKey to Info.plist. Add it by hand: $public_key"
    echo "Added SUPublicEDKey to Info.plist. Commit that change. It is the public half only."
fi
exported="$backup/sparkle-$account-private-key.txt"
if [[ -e "$exported" ]]; then
    echo "A key backup already exists at $exported."
else
    read -r -p "Export a backup of the private update key to $backup? [y/N] " answer
    if [[ "$answer" == [yY]* ]]; then
        "$sparkle/bin/generate_keys" --account "$account" -x "$exported"
        echo "Saved $exported"
    fi
fi

cat <<NOTE

Next steps
- Copy everything in "$backup" to your password manager or an encrypted drive,
  then delete the folder. Never commit these files or put them in the repository.
- Keep the certificate password with the backup.
- To restore on another Mac: double-click the .p12 file, then run
  $sparkle/bin/generate_keys --account $account -f <key file>
- Build a release with: ./scripts/distribute.sh --unsigned
NOTE
