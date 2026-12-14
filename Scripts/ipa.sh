#!/bin/bash
# Builds an unsigned IPA by default, or a development-signed IPA for one device.
set -euo pipefail
cd "$(dirname "$0")/.."
[[ -d Vendor/b10000/build-apple/llama.xcframework ]] || ./Scripts/bootstrap.sh
destination="generic/platform=iOS"
signing=(CODE_SIGNING_ALLOWED=NO)
suffix=unsigned
if [[ -n "${DEVICE_UDID:-}" ]]; then
    : "${DEVELOPMENT_TEAM:?Set your personal team ID}"
    : "${BUNDLE_ID:?Set your unique bundle identifier}"
    destination="platform=iOS,id=$DEVICE_UDID"
    signing=(-allowProvisioningUpdates "DEVELOPMENT_TEAM=$DEVELOPMENT_TEAM" "PRODUCT_BUNDLE_IDENTIFIER=$BUNDLE_ID")
    suffix=development
fi
out="${1:-$PWD/build/LocalAI-$suffix.ipa}"
mkdir -p "$(dirname "$out")"
out="$(cd "$(dirname "$out")" && pwd)/$(basename "$out")"
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT
args=()
if [[ -n "$(printenv LOCALAI_NESTED_BUILD || true)" ]]; then args+=('OTHER_SWIFT_FLAGS=$(inherited) -Xfrontend -disable-sandbox'); fi
xcodebuild -project LocalAI.xcodeproj -scheme LocalAI -configuration Release \
    -destination "$destination" -derivedDataPath "$scratch/build" \
    "${signing[@]}" ${args[@]+"${args[@]}"} build
mkdir "$scratch/Payload"
ditto "$scratch/build/Build/Products/Release-iphoneos/LocalAI.app" "$scratch/Payload/LocalAI.app"
(cd "$scratch" && /usr/bin/zip -qry -y archive.ipa Payload)
mv "$scratch/archive.ipa" "$out"
echo "$out"

