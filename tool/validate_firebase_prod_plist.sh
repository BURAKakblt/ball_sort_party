#!/bin/sh
set -eu

plist_path=${1:-"$HOME/Downloads/GoogleService-Info.plist"}
expected_project_id=ball-sort-party-prod
expected_bundle_id=com.ballsortparty.ballSortParty

if [ ! -f "$plist_path" ]; then
  echo "PROD GoogleService-Info.plist bulunamadı: $plist_path" >&2
  exit 2
fi

project_id=$(/usr/libexec/PlistBuddy -c 'Print :PROJECT_ID' "$plist_path" 2>/dev/null || true)
bundle_id=$(/usr/libexec/PlistBuddy -c 'Print :BUNDLE_ID' "$plist_path" 2>/dev/null || true)

if [ "$project_id" != "$expected_project_id" ]; then
  echo "Yanlış PROD PROJECT_ID: '$project_id'" >&2
  exit 1
fi
if [ "$bundle_id" != "$expected_bundle_id" ]; then
  echo "Yanlış PROD BUNDLE_ID: '$bundle_id'" >&2
  exit 1
fi

echo "PROD plist doğrulandı: PROJECT_ID=$project_id BUNDLE_ID=$bundle_id"
