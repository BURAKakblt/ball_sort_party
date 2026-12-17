#!/usr/bin/env bash
set -euo pipefail

# Builds and verifies the signed App Store IPA for com.ballsortparty.ballSortParty
# WITHOUT uploading it. The PROD Firebase plist is supplied from outside the
# repository and the committed DEV plist is restored before exit, including on
# failure. Public AdMob production IDs come from ios/Flutter/Prod.xcconfig.example.
#
#   PROD_FIREBASE_PLIST=~/Downloads/GoogleService-Info.plist \
#   BUILD_NAME=1.0.0 BUILD_NUMBER=3 tool/build_ios_release.sh

repo_root="$(cd "$(dirname "$0")/.." && pwd)"
bundle_id="com.ballsortparty.ballSortParty"
team_id="M8ZPWR5P7D"
prod_plist="${PROD_FIREBASE_PLIST:-}"
build_name="${BUILD_NAME:-}"
build_number="${BUILD_NUMBER:-}"

[[ -n "$build_name" && -n "$build_number" ]] || { echo "BUILD_NAME ve BUILD_NUMBER gerekli." >&2; exit 2; }
[[ -n "$prod_plist" && -f "$prod_plist" ]] || { echo "PROD_FIREBASE_PLIST, PROD GoogleService-Info.plist yolunu göstermelidir." >&2; exit 2; }

plist_value() { /usr/libexec/PlistBuddy -c "Print :$1" "$prod_plist" 2>/dev/null; }
project_id="$(plist_value PROJECT_ID)"
plist_bundle_id="$(plist_value BUNDLE_ID)"
firebase_app_id="$(plist_value GOOGLE_APP_ID)"
sender_id="$(plist_value GCM_SENDER_ID)"
api_key="$(plist_value API_KEY)"
storage_bucket="$(plist_value STORAGE_BUCKET)"
[[ "$project_id" == "ball-sort-party-prod" ]] || { echo "Plist PROD projesine ait değil." >&2; exit 3; }
[[ "$plist_bundle_id" == "$bundle_id" ]] || { echo "Plist bundle ID ana uygulama değil (test plist kullanılamaz)." >&2; exit 3; }

example="$repo_root/ios/Flutter/Prod.xcconfig.example"
xc_value() { sed -n "s/^$1=//p" "$example" | head -1; }
admob_app_id="$(xc_value ADMOB_APP_ID)"
banner="$(xc_value ADMOB_BANNER_UNIT_ID)"
coins="$(xc_value ADMOB_REWARDED_COINS_UNIT_ID)"
life="$(xc_value ADMOB_REWARDED_LIFE_UNIT_ID)"
rescue="$(xc_value ADMOB_REWARDED_RESCUE_UNIT_ID)"
for id in "$admob_app_id" "$banner" "$coins" "$life" "$rescue"; do
  [[ -n "$id" && "$id" != ca-app-pub-3940256099942544* && "$id" != *__SET_* ]] \
    || { echo "Üretim AdMob kimliği eksik veya Google örnek kimliği: '$id'" >&2; exit 3; }
done

runner_plist="$repo_root/ios/Runner/GoogleService-Info.plist"
work="$(mktemp -d "${TMPDIR:-/tmp}/ball-sort-party-release.XXXXXX")"
cp "$runner_plist" "$work/GoogleService-Info.plist.dev"
restore() {
  cp "$work/GoogleService-Info.plist.dev" "$runner_plist"
}
trap restore EXIT INT TERM
cp "$prod_plist" "$runner_plist"

cd "$repo_root"
commit="$(git rev-parse --short HEAD)"
defines=(
  --dart-define=APP_ENV=prod
  --dart-define=FIREBASE_ENV=prod
  --dart-define=ADS_DISABLED=0
  --dart-define=BSP_GIT_COMMIT="$commit"
  --dart-define=FIREBASE_PROD_API_KEY="$api_key"
  --dart-define=FIREBASE_PROD_APP_ID="$firebase_app_id"
  --dart-define=FIREBASE_PROD_MESSAGING_SENDER_ID="$sender_id"
  --dart-define=FIREBASE_PROD_PROJECT_ID="$project_id"
  --dart-define=FIREBASE_PROD_STORAGE_BUCKET="$storage_bucket"
  --dart-define=FIREBASE_PROD_IOS_BUNDLE_ID="$plist_bundle_id"
  --dart-define=ADMOB_BANNER_UNIT_ID="$banner"
  --dart-define=ADMOB_REWARDED_COINS_UNIT_ID="$coins"
  --dart-define=ADMOB_REWARDED_LIFE_UNIT_ID="$life"
  --dart-define=ADMOB_REWARDED_RESCUE_UNIT_ID="$rescue"
)
flutter build ios --release --no-codesign --build-name="$build_name" --build-number="$build_number" "${defines[@]}"

out="$repo_root/build/ios_release_verify"
rm -rf "$out"
mkdir -p "$out"
archive="$out/Runner.xcarchive"
xcodebuild -quiet -workspace ios/Runner.xcworkspace -scheme Runner -configuration Release \
  -sdk iphoneos -destination generic/platform=iOS -archivePath "$archive" \
  -allowProvisioningUpdates \
  PRODUCT_BUNDLE_IDENTIFIER="$bundle_id" DEVELOPMENT_TEAM="$team_id" CODE_SIGN_STYLE=Automatic \
  BSP_BUILD_ENV=production FIREBASE_ENV=prod FIREBASE_PROD_CONFIGURED=1 \
  FIREBASE_PROD_PROJECT_ID="$project_id" FIREBASE_PROD_APP_ID="$firebase_app_id" \
  FIREBASE_PROD_MESSAGING_SENDER_ID="$sender_id" FIREBASE_PROD_STORAGE_BUCKET="$storage_bucket" \
  FIREBASE_PROD_IOS_BUNDLE_ID="$plist_bundle_id" ADS_DISABLED=0 ADMOB_APP_ID="$admob_app_id" \
  archive > "$work/archive.log" 2>&1 || { tail -60 "$work/archive.log" >&2; exit 7; }

cat > "$work/export.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>method</key><string>app-store-connect</string>
  <key>destination</key><string>export</string>
  <key>teamID</key><string>$team_id</string>
  <key>signingStyle</key><string>automatic</string>
  <key>uploadSymbols</key><true/>
</dict></plist>
PLIST
xcodebuild -quiet -exportArchive -archivePath "$archive" -exportPath "$out/ipa" \
  -exportOptionsPlist "$work/export.plist" -allowProvisioningUpdates \
  > "$work/export.log" 2>&1 || { tail -60 "$work/export.log" >&2; exit 8; }

app="$archive/Products/Applications/Runner.app"
info() { /usr/libexec/PlistBuddy -c "Print :$1" "$app/Info.plist"; }
fail() { echo "DOĞRULAMA HATASI: $*" >&2; exit 9; }
[[ "$(info CFBundleIdentifier)" == "$bundle_id" ]] || fail "bundle ID"
[[ "$(info CFBundleShortVersionString)" == "$build_name" ]] || fail "sürüm"
[[ "$(info CFBundleVersion)" == "$build_number" ]] || fail "build numarası"
[[ "$(info GADApplicationIdentifier)" == "$admob_app_id" ]] || fail "AdMob App ID"
[[ "$(/usr/libexec/PlistBuddy -c 'Print :PROJECT_ID' "$app/GoogleService-Info.plist")" == ball-sort-party-prod ]] || fail "gömülü Firebase plist PROD değil"
# Capture once: `strings | grep -q` under pipefail fails on SIGPIPE.
strings -a "$app/Frameworks/App.framework/App" > "$work/app-strings.txt"
for id in "$banner" "$coins" "$life" "$rescue"; do
  grep -qF "$id" "$work/app-strings.txt" || fail "üretim reklam birimi derlemede yok: $id"
done
if grep -qF 'ca-app-pub-3940256099942544/' "$work/app-strings.txt"; then
  echo "BİLGİ: Dart derlemesi Google örnek birim sabitlerini içeriyor (AdConfig'de tanımlı; APP_ENV=prod iken seçilmez)."
fi
# The archive is development-signed; export re-signs for the App Store. Check
# the signature that will actually be uploaded: the exported IPA's.
ipa="$(ls "$out"/ipa/*.ipa)"
mkdir -p "$work/ipa"
unzip -q "$ipa" -d "$work/ipa"
signed_app="$work/ipa/Payload/Runner.app"
codesign --verify --deep --strict "$signed_app" || fail "IPA imzası doğrulanamadı"
codesign -d --entitlements :- "$signed_app" > "$work/ent.plist" 2>/dev/null
ent() { /usr/libexec/PlistBuddy -c "Print :$1" "$work/ent.plist" 2>/dev/null || true; }
[[ "$(ent application-identifier)" == "$team_id.$bundle_id" ]] || fail "application-identifier"
[[ "$(ent com.apple.developer.devicecheck.appattest-environment)" == production ]] || fail "App Attest"
[[ "$(ent get-task-allow)" == false ]] || fail "get-task-allow (debug imzası)"
signer="$(codesign -dvv "$signed_app" 2>&1 | sed -n 's/^Authority=//p' | head -1)"
[[ "$signer" == "Apple Distribution: "* ]] || fail "imza: $signer"

echo "RELEASE_IPA=$ipa"
echo "RELEASE_COMMIT=$commit"
echo "RELEASE_BUNDLE_ID=$(info CFBundleIdentifier)"
echo "RELEASE_VERSION=$build_name ($build_number)"
echo "RELEASE_SIGNER=$signer"
echo "RELEASE_FIREBASE_PROJECT=ball-sort-party-prod"
echo "RELEASE_ADMOB_APP_ID=$admob_app_id"
echo "RELEASE_APP_ATTEST=production"
echo "Yükleme YAPILMADI."
