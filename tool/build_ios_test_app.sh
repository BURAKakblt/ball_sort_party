#!/usr/bin/env bash
set -euo pipefail

# Builds the isolated physical-device test app without changing the committed
# DEV plist or the production app's bundle identifier. The Firebase test plist
# is supplied from outside the repository and is restored before this script
# exits, including on failure.

repo_root="$(cd "$(dirname "$0")/.." && pwd)"
test_bundle_id="com.ballsortparty.ballSortParty.test"
test_display_name="Ball Sort Party Test"
team_id="M8ZPWR5P7D"
device_id="${IOS_TEST_DEVICE_ID:-}"
test_plist="${TEST_FIREBASE_PLIST:-}"
# TEST_ADS=1 enables Google's official sample ads in this isolated build only.
# Production AdMob IDs are never passed; the Xcode guard rejects this mode for
# any other bundle ID.
test_ads="${TEST_ADS:-0}"
if [[ "$test_ads" == "1" ]]; then
  ads_disabled=0
  build_env=isolated-ad-test
  ad_env_define=(--dart-define=AD_ENV=test)
else
  ads_disabled=1
  build_env=technical-beta
  ad_env_define=()
fi

if [[ -z "$test_plist" || ! -f "$test_plist" ]]; then
  echo "TEST_FIREBASE_PLIST, test uygulamasının GoogleService-Info.plist yolunu göstermelidir." >&2
  exit 2
fi

plist_value() {
  /usr/libexec/PlistBuddy -c "Print :$1" "$test_plist" 2>/dev/null
}

project_id="$(plist_value PROJECT_ID)"
plist_bundle_id="$(plist_value BUNDLE_ID)"
firebase_app_id="$(plist_value GOOGLE_APP_ID)"
sender_id="$(plist_value GCM_SENDER_ID)"
api_key="$(plist_value API_KEY)"
storage_bucket="$(plist_value STORAGE_BUCKET)"

[[ "$project_id" == "ball-sort-party-prod" ]] || { echo "Test plist PROD project değil." >&2; exit 3; }
[[ "$plist_bundle_id" == "$test_bundle_id" ]] || { echo "Test plist bundle ID eşleşmiyor." >&2; exit 3; }
[[ "$firebase_app_id" == 1:752310727522:ios:* ]] || { echo "Test Firebase App ID beklenen PROD uygulamasına ait değil." >&2; exit 3; }

runner_plist="$repo_root/ios/Runner/GoogleService-Info.plist"
runner_info="$repo_root/ios/Runner/Info.plist"
backup_dir="$(mktemp -d "${TMPDIR:-/tmp}/ball-sort-party-test.XXXXXX")"
backup_plist="$backup_dir/GoogleService-Info.plist"
backup_info="$backup_dir/Info.plist"
cp "$runner_plist" "$backup_plist"
cp "$runner_info" "$backup_info"
restore() {
  cp "$backup_plist" "$runner_plist"
  cp "$backup_info" "$runner_info"
  rm -rf "$backup_dir"
}
trap restore EXIT INT TERM
cp "$test_plist" "$runner_plist"
# The committed plist intentionally keeps the main app name. Change only the
# temporary build input; the trap restores it before returning.
/usr/libexec/PlistBuddy -c "Set :CFBundleDisplayName '$test_display_name'" "$runner_info"

cd "$repo_root"

defines=(
  --dart-define=APP_ENV=prod
  --dart-define=FIREBASE_ENV=prod
  --dart-define=ADS_DISABLED="$ads_disabled"
  --dart-define=BSP_TEST_APP=1
  --dart-define=BSP_TEST_BUNDLE_ID="$test_bundle_id"
  --dart-define=FIREBASE_PROD_API_KEY="$api_key"
  --dart-define=FIREBASE_PROD_APP_ID="$firebase_app_id"
  --dart-define=FIREBASE_PROD_MESSAGING_SENDER_ID="$sender_id"
  --dart-define=FIREBASE_PROD_PROJECT_ID="$project_id"
  --dart-define=FIREBASE_PROD_STORAGE_BUCKET="$storage_bucket"
  --dart-define=FIREBASE_PROD_IOS_BUNDLE_ID="$plist_bundle_id"
  --dart-define=BSP_GIT_COMMIT="$(git rev-parse --short HEAD)"
  ${ad_env_define[@]+"${ad_env_define[@]}"}
)

# Generate Flutter's release artifacts with the isolated PROD options. The
# Xcode invocation below supplies the test bundle ID and signing overrides.
flutter build ios --release --no-codesign --build-name=1.0.0 --build-number=1 "${defines[@]}"

derived_data="$repo_root/build/ios_test_derived"
configuration_dir="$repo_root/build/ios_test_device"
rm -rf "$derived_data" "$configuration_dir"
mkdir -p "$configuration_dir"

xcode_args=(
  -workspace ios/Runner.xcworkspace
  -scheme Runner
  -configuration Release
  -sdk iphoneos
  -destination generic/platform=iOS
  -clonedSourcePackagesDirPath "$repo_root/build/ios/SourcePackages"
  -derivedDataPath "$derived_data"
  -allowProvisioningUpdates
  PRODUCT_BUNDLE_IDENTIFIER="$test_bundle_id"
  INFOPLIST_KEY_CFBundleDisplayName="$test_display_name"
  DEVELOPMENT_TEAM="$team_id"
  CODE_SIGN_STYLE=Automatic
  BSP_BUILD_ENV="$build_env"
  FIREBASE_ENV=prod
  FIREBASE_PROD_CONFIGURED=1
  FIREBASE_PROD_APP_ID="$firebase_app_id"
  FIREBASE_PROD_MESSAGING_SENDER_ID="$sender_id"
  FIREBASE_PROD_PROJECT_ID="$project_id"
  FIREBASE_PROD_STORAGE_BUCKET="$storage_bucket"
  FIREBASE_PROD_IOS_BUNDLE_ID="$plist_bundle_id"
  ADS_DISABLED="$ads_disabled"
  ADMOB_APP_ID=ca-app-pub-3940256099942544~1458002511
  CONFIGURATION_BUILD_DIR="$configuration_dir"
)
if [[ "$test_ads" == "1" ]]; then
  # Preserve Xcode's package-defined SWIFT_PACKAGE condition. Overriding
  # SWIFT_ACTIVE_COMPILATION_CONDITIONS globally would make Firebase's SPM
  # sources select their CocoaPods imports and break GoogleUtilities.
  xcode_args+=("SWIFT_ACTIVE_COMPILATION_CONDITIONS=\$(inherited) ISOLATED_AD_TEST")
fi
xcode_log="$backup_dir/xcodebuild.log"
if ! xcodebuild -quiet "${xcode_args[@]}" build >"$xcode_log" 2>&1; then
  tail -80 "$xcode_log" >&2
  exit 7
fi

app_path="$configuration_dir/Runner.app"
[[ -d "$app_path" ]] || { echo "İmzalı test uygulaması oluşmadı." >&2; exit 4; }

actual_bundle_id="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$app_path/Info.plist")"
actual_display_name="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleDisplayName' "$app_path/Info.plist")"
embedded_project="$(/usr/libexec/PlistBuddy -c 'Print :PROJECT_ID' "$app_path/GoogleService-Info.plist")"
embedded_bundle="$(/usr/libexec/PlistBuddy -c 'Print :BUNDLE_ID' "$app_path/GoogleService-Info.plist")"
embedded_app_id="$(/usr/libexec/PlistBuddy -c 'Print :GOOGLE_APP_ID' "$app_path/GoogleService-Info.plist")"
embedded_admob="$(/usr/libexec/PlistBuddy -c 'Print :GADApplicationIdentifier' "$app_path/Info.plist")"

[[ "$actual_bundle_id" == "$test_bundle_id" ]] || { echo "Üretilen bundle ID test bundle değil." >&2; exit 5; }
[[ "$actual_display_name" == "$test_display_name" ]] || { echo "Üretilen görünen ad test adı değil." >&2; exit 5; }
[[ "$embedded_project" == "$project_id" && "$embedded_bundle" == "$test_bundle_id" && "$embedded_app_id" == "$firebase_app_id" ]] || { echo "Bundle içindeki Firebase plist eşleşmiyor." >&2; exit 5; }
[[ "$embedded_admob" == ca-app-pub-3940256099942544~1458002511 ]] || { echo "Test App ID doğrulanamadı." >&2; exit 5; }

codesign_entitlements="$backup_dir/codesign-entitlements.plist"
codesign -d --entitlements :- "$app_path" > "$codesign_entitlements" 2>/dev/null
app_identifier="$(/usr/libexec/PlistBuddy -c 'Print :application-identifier' "$codesign_entitlements" 2>/dev/null || true)"
attest_environment="$(/usr/libexec/PlistBuddy -c 'Print :com.apple.developer.devicecheck.appattest-environment' "$codesign_entitlements" 2>/dev/null || true)"
[[ "$app_identifier" == "$team_id.$test_bundle_id" ]] || { echo "İmzalı application-identifier test bundle ile eşleşmiyor." >&2; exit 6; }
[[ "$attest_environment" == production ]] || { echo "App Attest production entitlement doğrulanamadı." >&2; exit 6; }

if [[ -n "$device_id" ]]; then
  xcrun devicectl device install app --device "$device_id" "$app_path"
fi

echo "TEST_APP_PATH=$app_path"
echo "TEST_BUNDLE_ID=$actual_bundle_id"
echo "TEST_DISPLAY_NAME=$actual_display_name"
echo "TEST_FIREBASE_PROJECT=$embedded_project"
echo "TEST_FIREBASE_APP_ID=$embedded_app_id"
echo "TEST_APP_IDENTIFIER=$app_identifier"
echo "TEST_APP_ATTEST=$attest_environment"
echo "TEST_ADS_DISABLED=$ads_disabled"
echo "TEST_AD_ENV=$([[ "$test_ads" == "1" ]] && echo google-sample || echo disabled)"
