#!/bin/bash
# Write and sign a one-item Sparkle appcast for a verified release ZIP.
# Run by scripts/distribute.sh. It reads the EdDSA private key from your
# login Keychain, so macOS may ask you to allow access.
set -euo pipefail
cd "$(dirname "$0")/.."

fail() { echo "$*" >&2; exit 1; }
[[ $# == 2 ]] || fail "Usage: $0 <release.zip> <output-folder>"
archive="$1"
out="$2"
[[ -f "$archive" && -d "$out" ]] || fail "Expected a release ZIP and an output folder."
name=$(basename "$archive")
[[ "$name" =~ ^[A-Za-z0-9._-]+[.]zip$ ]] || fail "Unexpected archive name: $name"
read_plist() { plutil -extract "$1" raw -o - Info.plist; }
version=$(read_plist CFBundleShortVersionString)
build=$(read_plist CFBundleVersion)
minimum=$(read_plist LSMinimumSystemVersion)
bundle=$(read_plist CFBundleIdentifier)
public_key=$(read_plist SUPublicEDKey 2>/dev/null) ||
    fail "Info.plist has no SUPublicEDKey. Run scripts/setup-release-signing.sh first."
[[ "$version" =~ ^[0-9]+[.][0-9]+[.][0-9]+$ && "$build" =~ ^[0-9]+$ ]] ||
    fail "Expected a three-part version and integer build number in Info.plist."
releases="${DIVEKEY_RELEASES_URL:-https://github.com/shiweis/divekey/releases}"
[[ "$releases" =~ ^https://[A-Za-z0-9./_-]+$ ]] || fail "DIVEKEY_RELEASES_URL must be a plain https URL."
tag="v$version"
account="${SPARKLE_KEY_ACCOUNT:-divekey}"
# SIGN_UPDATE and GENERATE_KEYS exist so the format can be tested without a real key.
if [[ -z "${SIGN_UPDATE:-}" || -z "${GENERATE_KEYS:-}" ]]; then sparkle=$(scripts/fetch-sparkle.sh); fi
sign_update="${SIGN_UPDATE:-$sparkle/bin/sign_update}"
generate_keys="${GENERATE_KEYS:-$sparkle/bin/generate_keys}"
keychain_key=$("$generate_keys" --account "$account" -p) ||
    fail "No Sparkle key for account $account in your Keychain. See docs/DISTRIBUTION.md."
[[ "$keychain_key" == "$public_key" ]] ||
    fail "The Sparkle key in your Keychain does not match SUPublicEDKey in Info.plist."

notes=""
if [[ -n "${RELEASE_NOTES:-}" ]]; then
    [[ -f "$RELEASE_NOTES" ]] || fail "RELEASE_NOTES must name an HTML file."
    ! grep -q ']]>' "$RELEASE_NOTES" || fail "Release notes cannot contain ]]>."
    notes="      <description><![CDATA[
$(cat "$RELEASE_NOTES")
      ]]></description>
"
fi

signature=$("$sign_update" --account "$account" -p "$archive")
[[ "$signature" =~ ^[A-Za-z0-9+/]+=*$ ]] || fail "sign_update did not return a signature."
"$sign_update" --account "$account" --verify "$archive" "$signature" >/dev/null ||
    fail "The archive signature does not verify with the key in your Keychain."
length=$(stat -f %z "$archive")
date=$(LC_ALL=C date -u "+%a, %d %b %Y %H:%M:%S +0000")
feed="$out/appcast.xml"
cat > "$feed" <<XML
<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
  <channel>
    <title>DiveKey</title>
    <link>${releases%/releases}</link>
    <sparkle:bundleIdentifier>$bundle</sparkle:bundleIdentifier>
    <item>
      <title>DiveKey $version</title>
      <link>$releases/tag/$tag</link>
      <pubDate>$date</pubDate>
      <sparkle:version>$build</sparkle:version>
      <sparkle:shortVersionString>$version</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>$minimum</sparkle:minimumSystemVersion>
$notes      <enclosure url="$releases/download/$tag/$name" type="application/octet-stream"
                 sparkle:edSignature="$signature" length="$length"/>
    </item>
  </channel>
</rss>
XML
xmllint --noout "$feed"
# SURequireSignedFeed makes the app reject a feed without this signature.
"$sign_update" --account "$account" "$feed" >/dev/null
"$sign_update" --account "$account" --verify "$feed" >/dev/null ||
    fail "The signed appcast does not verify."
echo "Signed appcast for $tag in $feed"
