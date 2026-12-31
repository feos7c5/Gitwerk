#!/bin/bash
# Builds Kodri on GitHub Actions:
#   - iPhone/iPad: unsigned Kodri.ipa (sign it yourself before installing)
#   - Mac (Mac Catalyst): Kodri-macOS.zip, ad-hoc signed
#   - optional iOS Simulator build uploaded to Appetize when APPETIZE_TOKEN is set
# Results and error lists are written to the build-status branch.
set -u
cd "$GITHUB_WORKSPACE"
OUT="$GITHUB_WORKSPACE/out"
STATUS_DIR="$GITHUB_WORKSPACE/status"
rm -rf "$OUT" "$STATUS_DIR" && mkdir -p "$OUT" "$STATUS_DIR"
ROOT="$GITHUB_WORKSPACE/"

# Newest installed Xcode (26 or later)
XCODE=$(ls -d /Applications/Xcode_2[6-9]*.app /Applications/Xcode.app 2>/dev/null | grep -v -i beta | sort -V | tail -1)
[ -z "$XCODE" ] && XCODE=$(ls -d /Applications/Xcode*.app | sort -V | tail -1)
echo "Using $XCODE"
sudo xcode-select -s "$XCODE/Contents/Developer"
xcodebuild -version

SPM="$GITHUB_WORKSPACE/.spm"
xcodebuild -resolvePackageDependencies -project Kodri.xcodeproj -scheme Kodri \
  -clonedSourcePackagesDirPath "$SPM" > resolve.log 2>&1 || cat resolve.log

COMMON=(-project Kodri.xcodeproj -scheme Kodri
        -clonedSourcePackagesDirPath "$SPM"
        -skipPackagePluginValidation -skipMacroValidation)
NOSIGN=(CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="")

# ---------- iPhone/iPad: IPA ----------
echo "::group::Build IPA"
xcodebuild archive "${COMMON[@]}" -configuration Release \
  -destination 'generic/platform=iOS' \
  -archivePath build/Kodri.xcarchive "${NOSIGN[@]}" > build-ios.log 2>&1
IOS_STATUS=$?
grep -E "error:|\*\* ARCHIVE (SUCCEEDED|FAILED)" build-ios.log | sort -u | head -200
APP="build/Kodri.xcarchive/Products/Applications/Kodri.app"
if [ $IOS_STATUS -eq 0 ] && [ -d "$APP" ]; then
  rm -rf build/ipa && mkdir -p build/ipa/Payload
  cp -R "$APP" build/ipa/Payload/
  # Ad-hoc signature that carries the entitlements, so re-signing tools see that app and widget share an app group
  IPA_APP="build/ipa/Payload/Kodri.app"
  codesign -f -s - --entitlements KodriWidget.entitlements "$IPA_APP/PlugIns/KodriWidget.appex"
  codesign -f -s - --entitlements KodriFiles.entitlements "$IPA_APP/PlugIns/KodriFiles.appex"
  codesign -f -s - --entitlements Kodri.entitlements "$IPA_APP"
  (cd build/ipa && zip -qry "$OUT/Kodri.ipa" Payload)
  ls -lh "$OUT/Kodri.ipa"
else
  IOS_STATUS=1
fi
echo "::endgroup::"

# ---------- Mac (Mac Catalyst) ----------
echo "::group::Build Mac app"
xcodebuild build "${COMMON[@]}" -configuration Release \
  -destination 'generic/platform=macOS,variant=Mac Catalyst' \
  -derivedDataPath build-mac "${NOSIGN[@]}" > build-mac.log 2>&1
MAC_STATUS=$?
grep -E "error:|\*\* BUILD (SUCCEEDED|FAILED)" build-mac.log | sort -u | head -200
MACAPP="build-mac/Build/Products/Release-maccatalyst/Kodri.app"
if [ $MAC_STATUS -eq 0 ] && [ -d "$MACAPP" ]; then
  # Ad-hoc signature so the app launches on Apple silicon Macs
  codesign --force --deep --sign - "$MACAPP" || true
  ditto -c -k --keepParent "$MACAPP" "$OUT/Kodri-macOS.zip"
else
  MAC_STATUS=1
fi
echo "::endgroup::"

# ---------- Optional: Simulator build for Appetize ----------
APPETIZE_LINE=""
if [ -n "${APPETIZE_TOKEN:-}" ] && [ $IOS_STATUS -eq 0 ]; then
  echo "::group::Simulator build for Appetize"
  if xcodebuild build "${COMMON[@]}" -configuration Debug -sdk iphonesimulator \
      -destination 'generic/platform=iOS Simulator' -derivedDataPath build-sim \
      CODE_SIGNING_ALLOWED=NO > build-sim.log 2>&1; then
    (cd build-sim/Build/Products/Debug-iphonesimulator && zip -qr "$OUT/Kodri-Simulator.zip" Kodri.app)
    KEY="${APPETIZE_KEY:-}"
    URL="https://api.appetize.io/v1/apps"; [ -n "$KEY" ] && URL="$URL/$KEY"
    RESPONSE=$(curl -sS -X POST "$URL" -H "X-API-KEY: $APPETIZE_TOKEN" \
      -F "file=@$OUT/Kodri-Simulator.zip" -F "platform=ios")
    NEW_KEY=$(echo "$RESPONSE" | python3 -c "import sys,json; print(json.load(sys.stdin).get('publicKey',''))" 2>/dev/null || true)
    [ -n "$NEW_KEY" ] && APPETIZE_LINE="https://appetize.io/app/$NEW_KEY" || echo "Appetize response: $RESPONSE"
  fi
  echo "::endgroup::"
fi

# ---------- Status ----------
for kind in ios mac; do
  grep -E -A4 "error:" "build-$kind.log" | sed "s#$ROOT##g" | head -1500 > "$STATUS_DIR/errors-$kind.txt" || true
  tail -n 150 "build-$kind.log" | sed "s#$ROOT##g" > "$STATUS_DIR/log-tail-$kind.txt"
done
label() { [ "$1" -eq 0 ] && echo "SUCCEEDED" || echo "FAILED"; }
REPO_URL="https://github.com/${GITHUB_REPOSITORY}"
{
  echo "# Build: iOS $(label $IOS_STATUS) · Mac $(label $MAC_STATUS)"
  echo
  echo "Time: $(date -u '+%Y-%m-%d %H:%M UTC')"
  echo "Commit: ${GITHUB_SHA}"
  echo "Xcode: $(xcodebuild -version | head -1)"
  echo
  [ $IOS_STATUS -eq 0 ] && echo "iPhone/iPad (unsigned): $REPO_URL/releases/download/latest/Kodri.ipa"
  [ $MAC_STATUS -eq 0 ] && echo "Mac: $REPO_URL/releases/download/latest/Kodri-macOS.zip"
  [ -n "$APPETIZE_LINE" ] && echo "In the browser: $APPETIZE_LINE"
  echo
  echo "Errors iOS: $(grep -c 'error:' "$STATUS_DIR/errors-ios.txt" || true)"
  echo "Errors Mac: $(grep -c 'error:' "$STATUS_DIR/errors-mac.txt" || true)"
} > "$STATUS_DIR/STATUS.md"
cat "$STATUS_DIR/STATUS.md" | tee -a "$GITHUB_STEP_SUMMARY"
{
  echo; echo "## Compiler errors"; echo '```'
  grep -h "error:" "$STATUS_DIR/errors-ios.txt" "$STATUS_DIR/errors-mac.txt" | sort -u | head -100
  echo '```'
} >> "$GITHUB_STEP_SUMMARY"

# Every text needs an entry in the String Catalog.
{
  echo; echo "## Languages"
  python3 ci/localization/check.py KodriShared/Localizable.xcstrings "$STATUS_DIR/localization.json" \
    build-mac/Build/Intermediates.noindex "$HOME/Library/Developer/Xcode/DerivedData" 2>&1
} | tee -a "$STATUS_DIR/STATUS.md"

echo "IOS_STATUS=$IOS_STATUS" >> "$GITHUB_ENV"
echo "MAC_STATUS=$MAC_STATUS" >> "$GITHUB_ENV"
exit 0
