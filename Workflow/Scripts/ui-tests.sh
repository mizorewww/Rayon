#!/bin/bash

# Runs the iOS UI tests (Application/RayonUITests) on a simulator of their own,
# against the app `make build-ios` built. Needs XcodeGen. The result bundle,
# with screenshots, is UITests.xcresult in DERIVED_DATA_PATH.

set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
DERIVED_DATA_PATH="${DERIVED_DATA_PATH:-$ROOT_DIR/.build/DerivedData}"
RESULT="$DERIVED_DATA_PATH/UITests.xcresult"
WORK="$(mktemp -d)"
SIMULATOR="$(xcrun simctl create rayon-ui-tests 'iPhone 17')"

cleanup() {
    xcrun simctl delete "$SIMULATOR"
    rm -rf "$WORK"
}
trap cleanup EXIT

xcrun simctl boot "$SIMULATOR"
xcrun simctl bootstatus "$SIMULATOR" >/dev/null
xcrun simctl install "$SIMULATOR" "$DERIVED_DATA_PATH/Build/Products/Debug-iphonesimulator/Rayon.app"
xcodegen generate --quiet --spec "$ROOT_DIR/Application/RayonUITests/project.yml" --project "$WORK"
rm -rf "$RESULT"
# A test that hangs fails by its name, instead of using up the job's time.
xcodebuild test -quiet \
    -test-timeouts-enabled YES \
    -default-test-execution-time-allowance 180 \
    -project "$WORK/RayonUITests.xcodeproj" \
    -scheme RayonUITests \
    -destination "id=$SIMULATOR" \
    -derivedDataPath "$WORK/DerivedData" \
    -resultBundlePath "$RESULT"
