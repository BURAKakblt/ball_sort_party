#!/usr/bin/env bash
set -euo pipefail

# Builds the developer preview (lib/main_preview.dart) as its own app, so it
# can sit next to the real game on a simulator or iPhone:
#
#   bundle ID     com.ballsortparty.ballSortParty.preview
#   display name  BSP Ön İzleme
#
# The production bundle ID (com.ballsortparty.ballSortParty, the TestFlight
# app) is never used: installing this build can neither replace the game nor
# reach its data container. The committed project files are not changed;
# Info.plist and the generated Flutter config are restored on exit.
#
#   tool/build_ios_preview.sh                       simulator (debug)
#   SIM_UDID=<udid> tool/build_ios_preview.sh       + install on that simulator
#   tool/build_ios_preview.sh --device              iPhone (profile, signed)
#   IOS_DEVICE_ID=<id> tool/build_ios_preview.sh --device   + install
#   tool/build_ios_preview.sh --device --no-codesign  unsigned check only
#     (verifies the bundle ID without touching signing or the Apple account)
#
# Extra --dart-define=... arguments are passed to Flutter (PREVIEW_PAGE, ...).

repo_root="$(cd "$(dirname "$0")/.." && pwd)"
preview_bundle_id="com.ballsortparty.ballSortParty.preview"
production_bundle_id="com.ballsortparty.ballSortParty"
preview_name="BSP Ön İzleme"
team_id="M8ZPWR5P7D"

mode=simulator
codesign=1
defines=()
for arg in "$@"; do
  case "$arg" in
    --device) mode=device ;;
    --no-codesign) codesign=0 ;;
    --dart-define=*) defines+=("$arg") ;;
    *) echo "Bilinmeyen argüman: $arg" >&2; exit 2 ;;
  esac
done

cd "$repo_root"
runner_info="ios/Runner/Info.plist"
generated="ios/Flutter/Generated.xcconfig"
export_env="ios/Flutter/flutter_export_environment.sh"
backup_dir="$(mktemp -d "${TMPDIR:-/tmp}/bsp-preview.XXXXXX")"
cp "$runner_info" "$backup_dir/Info.plist"
[[ -f "$generated" ]] && cp "$generated" "$backup_dir/Generated.xcconfig"
[[ -f "$export_env" ]] && cp "$export_env" "$backup_dir/flutter_export_environment.sh"
restore() {
  cp "$backup_dir/Info.plist" "$runner_info"
  # Leave the Flutter config pointing at the app (lib/main.dart) again.
  if [[ -f "$backup_dir/Generated.xcconfig" ]]; then cp "$backup_dir/Generated.xcconfig" "$generated"; else rm -f "$generated"; fi
  if [[ -f "$backup_dir/flutter_export_environment.sh" ]]; then cp "$backup_dir/flutter_export_environment.sh" "$export_env"; else rm -f "$export_env"; fi
  rm -rf "$backup_dir"
}
trap restore EXIT INT TERM

/usr/libexec/PlistBuddy -c "Set :CFBundleDisplayName '$preview_name'" "$runner_info"

if [[ "$mode" == simulator ]]; then
  flutter build ios --simulator --debug -t lib/main_preview.dart ${defines[@]+"${defines[@]}"}
  configuration=Debug
  sdk=iphonesimulator
  destination="generic/platform=iOS Simulator"
  signing=(CODE_SIGNING_ALLOWED=NO)
else
  # Debug builds cannot start on an iPhone without the Flutter tool attached;
  # profile runs on its own (the preview refuses only release mode).
  flutter build ios --profile --no-codesign -t lib/main_preview.dart ${defines[@]+"${defines[@]}"}
  configuration=Profile
  sdk=iphoneos
  destination="generic/platform=iOS"
  if [[ "$codesign" == 1 ]]; then
    signing=(-allowProvisioningUpdates DEVELOPMENT_TEAM="$team_id" CODE_SIGN_STYLE=Automatic)
  else
    signing=(CODE_SIGNING_ALLOWED=NO)
  fi
fi

out_dir="$repo_root/build/ios_preview/$sdk"
rm -rf "$out_dir"
mkdir -p "$out_dir"
xcode_log="$backup_dir/xcodebuild.log"
# The preview needs none of the app's entitlements (App Attest, ...).
if ! xcodebuild -quiet \
  -workspace ios/Runner.xcworkspace \
  -scheme Runner \
  -configuration "$configuration" \
  -sdk "$sdk" \
  -destination "$destination" \
  -derivedDataPath "$repo_root/build/ios_preview_derived" \
  -clonedSourcePackagesDirPath "$repo_root/build/ios/SourcePackages" \
  PRODUCT_BUNDLE_IDENTIFIER="$preview_bundle_id" \
  CODE_SIGN_ENTITLEMENTS= \
  CONFIGURATION_BUILD_DIR="$out_dir" \
  "${signing[@]}" \
  build >"$xcode_log" 2>&1; then
  tail -80 "$xcode_log" >&2
  exit 7
fi

app_path="$out_dir/Runner.app"
[[ -d "$app_path" ]] || { echo "Ön izleme uygulaması oluşmadı." >&2; exit 4; }
actual_id="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$app_path/Info.plist")"
actual_name="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleDisplayName' "$app_path/Info.plist")"
[[ "$actual_id" == "$preview_bundle_id" && "$actual_id" != "$production_bundle_id" ]] || {
  echo "Ön izleme bundle ID beklenen değil: $actual_id" >&2
  exit 5
}
[[ "$actual_name" == "$preview_name" ]] || { echo "Görünen ad beklenen değil: $actual_name" >&2; exit 5; }

if [[ "$mode" == simulator && -n "${SIM_UDID:-}" ]]; then
  xcrun simctl install "$SIM_UDID" "$app_path"
elif [[ "$mode" == device && "$codesign" == 1 && -n "${IOS_DEVICE_ID:-}" ]]; then
  xcrun devicectl device install app --device "$IOS_DEVICE_ID" "$app_path"
fi

echo "PREVIEW_APP_PATH=$app_path"
echo "PREVIEW_BUNDLE_ID=$actual_id"
echo "PREVIEW_DISPLAY_NAME=$actual_name"
