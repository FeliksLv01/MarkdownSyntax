#!/usr/bin/env bash
set -euo pipefail
: "${DEVICE_ID:?Set DEVICE_ID to the iPhone identifier from xcrun devicectl list devices}"
: "${DEVELOPMENT_TEAM:?Set DEVELOPMENT_TEAM to your Apple development team ID}"
: "${BUNDLE_ID:?Set BUNDLE_ID to a unique benchmark app identifier}"
cd "$(dirname "$0")/.."
mkdir -p .build/ios
cp iOS/project.yml .build/ios/
cd .build/ios
xcodegen generate >&2
xcodebuild -project PhoneBench.xcodeproj -scheme PhoneBench -configuration Release \
    -destination "platform=iOS,id=$DEVICE_ID" -derivedDataPath build -allowProvisioningUpdates \
    DEVELOPMENT_TEAM="$DEVELOPMENT_TEAM" PRODUCT_BUNDLE_IDENTIFIER="$BUNDLE_ID" build 2>&1 |
    tee build.log | xcbeautify >&2
xcrun devicectl device install app --device "$DEVICE_ID" build/Build/Products/Release-iphoneos/PhoneBench.app >&2
# A unique filename prevents a previous launch from satisfying the poll.
id=$(uuidgen)
DEVICECTL_CHILD_BENCHMARK_ID="$id" xcrun devicectl device process launch \
    --device "$DEVICE_ID" --terminate-existing "$BUNDLE_ID" >&2
for ((i=0; i<90; i++)); do
    sleep 5
    if xcrun devicectl device copy from --device "$DEVICE_ID" --domain-type appDataContainer \
        --domain-identifier "$BUNDLE_ID" --source "Documents/$id.csv" --destination "$id.csv" \
        --timeout 10 >copy.log 2>&1; then
        cat "$id.csv"
        exit 0
    fi
done
cat copy.log >&2
exit 1
