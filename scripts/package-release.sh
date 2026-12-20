#!/bin/zsh
# Package only a verified Developer ID build. Notarization never exports a key.
set -euo pipefail
cd "${0:A:h:h}"
build_dir="${HELLOCHAT_BUILD_DIR:-$PWD/.build.noindex}"
product=$(/usr/libexec/PlistBuddy -c 'Print CFBundleDisplayName' Info.plist)
[[ -n "$product" && "$product" != */* ]]
app="$build_dir/$product.app"
profile="${HELLOCHAT_NOTARY_PROFILE:?Set HELLOCHAT_NOTARY_PROFILE to a notarytool keychain profile}"
tools="${HELLOCHAT_SPARKLE_TOOLS:?Set HELLOCHAT_SPARKLE_TOOLS to the verified Sparkle bin directory}"
account="${HELLOCHAT_SPARKLE_ACCOUNT:-com.ethansk.HelloChat}"
version=$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$app/Contents/Info.plist")
[[ "$version" == <->.<->.<-> ]] || { echo 'Invalid release version' >&2; exit 1; }
[[ "${HELLOCHAT_RELEASE_TAG:-v$version}" == "v$version" ]] || { echo 'Release tag differs from app version' >&2; exit 1; }
codesign --verify --deep --strict "$app"
codesign -dv --verbose=4 "$app" 2> "$build_dir/signature.txt"
grep -q '^Authority=Developer ID Application:' "$build_dir/signature.txt"
grep -q '^TeamIdentifier=T34G959ZG8$' "$build_dir/signature.txt"
grep -q '^Identifier=com.ethansk.HeyChat$' "$build_dir/signature.txt"
grep -q 'flags=.*runtime' "$build_dir/signature.txt"
[[ "$(lipo -archs "$app/Contents/MacOS/HelloChat")" == arm64 ]]
codesign -d --entitlements :- "$app" > "$build_dir/entitlements.plist" 2>/dev/null
[[ "$(/usr/libexec/PlistBuddy -c 'Print com.apple.security.device.audio-input' "$build_dir/entitlements.plist")" == true ]]
cmp Resources/SpeechModels.json "$app/Contents/Resources/SpeechModels.json"
python3 scripts/fetch-speech-models.py --check-bundle --output "$app/Contents/Resources/LocalSpeech"
archive="${product// /-}-macOS-arm64.zip"
zip_path="$build_dir/$archive"
ditto -c -k --sequesterRsrc --keepParent "$app" "$zip_path"
# Use the explicit hosted Keychain; local callers retain their configured profile. — GPT-6.1 Sol
keychain_args=()
if [[ -n "${NOTARY_KEYCHAIN:-}" ]]; then
  keychain_args=(--keychain "$NOTARY_KEYCHAIN")
fi
python3 scripts/apple-signing.py notarize "$zip_path" "${keychain_args[@]}" --keychain-profile "$profile" > "$build_dir/notarization.json"
# Accepted submissions can take a little longer to propagate to the ticket service.
for attempt in {1..6}; do
  if xcrun stapler staple "$app"; then break; fi
  [[ "$attempt" -lt 6 ]] || exit 1
  sleep 15
done
xcrun stapler validate "$app"
spctl --assess --type execute --verbose=2 "$app"
# Ship the stapled app, not the pre-notarization archive.
ditto -c -k --sequesterRsrc --keepParent "$app" "$zip_path"
# Sign the final stapled bytes, not the earlier notarization submission. Only
# public signatures enter the release; private signing material stays in the job.
public_key=$("$tools/generate_keys" --account "$account" -p)
[[ "$public_key" == "$(/usr/libexec/PlistBuddy -c 'Print SUPublicEDKey' "$app/Contents/Info.plist")" ]]
sparkle_args=(--account "$account")
if [[ -n "${SPARKLE_KEY_FILE:-}" ]]; then sparkle_args=(--ed-key-file "$SPARKLE_KEY_FILE"); fi
"$tools/sign_update" "${sparkle_args[@]}" -p "$zip_path" > "$build_dir/update-signature.txt"
python3 scripts/create-appcast.py --plist "$app/Contents/Info.plist" --archive "$zip_path" \
  --signature-file "$build_dir/update-signature.txt" \
  --url "https://github.com/EthanSK/hey-mac/releases/download/v$version/$archive" \
  --output "$build_dir/appcast.xml"
(cd "$build_dir" && shasum -a 256 "$archive" appcast.xml > SHA256SUMS)
echo "$zip_path"
