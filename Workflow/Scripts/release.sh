#!/bin/bash

# Build what a release publishes: a notarized disk image of the Mac app and an
# unsigned .ipa of the iOS app (for sideloading: whoever installs it signs it),
# each with a zip of its dSYMs.
#
# Usage:
#   bash Workflow/Scripts/release.sh            # both
#   bash Workflow/Scripts/release.sh mac        # Rayon-<version>.dmg, Rayon-<version>-macOS-dSYMs.zip
#   bash Workflow/Scripts/release.sh ios        # Rayon-<version>.ipa, Rayon-<version>-iOS-dSYMs.zip
#
# Products are written to $DERIVED_DATA_PATH/Release.
#
# The Mac app is signed with the keychain's Developer ID Application
# certificate, with the hardened runtime and a secure timestamp, then the disk
# image is sent to Apple's notary service and the ticket stapled to it.
#
# Notary credentials, the first that is set:
#   NOTARY_KEYCHAIN_PROFILE              a profile saved with
#                                        `xcrun notarytool store-credentials`
#   NOTARY_KEY_PATH, NOTARY_KEY_ID, NOTARY_ISSUER_ID
#                                        an App Store Connect API key (.p8)
#   NOTARY_APPLE_ID, NOTARY_PASSWORD     an Apple ID and app-specific password
# With none, the disk image is signed but not notarized, and the script says so;
# REQUIRE_NOTARIZATION=1 makes that an error.
#
# With a Developer ID provisioning profile for the app (see build-macos.sh;
# MAC_PROVISIONING_PROFILE names one), the Mac app can sync with iCloud: the
# profile grants CloudKit with the iCloud container iCloud.me.mizorewww.rayon,
# which the signing below carries over from the build.
#
# Other environment overrides:
#   CODE_SIGN_IDENTITY    Certificate for the Mac app; "-" signs ad hoc, which
#                         is only good for trying the script
#   DERIVED_DATA_PATH     Build products directory (default: .build/DerivedData)
#   RAYON_DISTRIBUTION    The channel telemetry reports (default: direct; the
#                         nightly workflow sets nightly)

set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
DERIVED_DATA_PATH="${DERIVED_DATA_PATH:-$ROOT_DIR/.build/DerivedData}"
OUTPUT_DIR="$DERIVED_DATA_PATH/Release"
export RAYON_DISTRIBUTION="${RAYON_DISTRIBUTION:-direct}"
TARGET="${1:-all}"

case "$TARGET" in
    all|mac|ios) ;;
    *) printf 'Usage: bash %s [all|mac|ios]\n' "$0" >&2; exit 2 ;;
esac

step() { printf '\n==> %s\n' "$*"; }
version_of() { /usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$1"; }

# The dSYMs of the app and of the frameworks it builds, with the UUID of every
# binary in the app (binaries.txt), so `make telemetry-crashes` can name the
# functions in this build's crash reports.
keep_dsyms() {
    local platform="$1" products="$2" app="$3" version="$4"
    local stage="$OUTPUT_DIR/dsyms-$platform" archive="$OUTPUT_DIR/Rayon-$version-$platform-dSYMs.zip"
    rm -rf "$stage" "$archive"
    mkdir -p "$stage"
    find "$products" -maxdepth 1 -name '*.dSYM' -print0 | while IFS= read -r -d '' dsym; do
        ditto "$dsym" "$stage/$(basename "$dsym")"
    done
    # dwarfdump fails on the files in the app that are not binaries; their lines are left out.
    (cd "$(dirname "$app")" && find "$(basename "$app")" -type f \( -perm +111 -o -name '*.dylib' \) -exec xcrun dwarfdump --uuid {} + 2>/dev/null || true) > "$stage/binaries.txt"
    (cd "$stage" && /usr/bin/zip -qry "$archive" .)
    rm -rf "$stage"
}

mkdir -p "$OUTPUT_DIR"

# MARK: - Mac

notarize() {
    local image="$1" credentials=()
    if [[ -n "${NOTARY_KEYCHAIN_PROFILE:-}" ]]; then
        credentials=(--keychain-profile "$NOTARY_KEYCHAIN_PROFILE")
    elif [[ -n "${NOTARY_KEY_PATH:-}" ]]; then
        credentials=(--key "$NOTARY_KEY_PATH" --key-id "$NOTARY_KEY_ID" --issuer "$NOTARY_ISSUER_ID")
    elif [[ -n "${NOTARY_APPLE_ID:-}" ]]; then
        credentials=(--apple-id "$NOTARY_APPLE_ID" --password "$NOTARY_PASSWORD" --team-id "$TEAM")
    else
        if [[ "${REQUIRE_NOTARIZATION:-}" == 1 ]]; then
            printf 'No notary credentials; see the top of %s.\n' "$0" >&2
            exit 1
        fi
        printf 'No notary credentials: %s is signed but NOT notarized.\n' "$(basename "$image")"
        return
    fi

    step "Mac: notarizing (this takes a few minutes)"
    local result
    result="$(mktemp)"
    xcrun notarytool submit "$image" "${credentials[@]}" --wait --output-format json > "$result" || true
    local status id
    status="$(/usr/bin/python3 -c 'import json,sys; print(json.load(open(sys.argv[1])).get("status",""))' "$result" 2>/dev/null || true)"
    id="$(/usr/bin/python3 -c 'import json,sys; print(json.load(open(sys.argv[1])).get("id",""))' "$result" 2>/dev/null || true)"
    if [[ "$status" != Accepted ]]; then
        printf 'Notarization did not succeed (status: %s).\n' "${status:-none}" >&2
        cat "$result" >&2
        [[ -n "$id" ]] && xcrun notarytool log "$id" "${credentials[@]}" >&2 || true
        exit 1
    fi
    rm -f "$result"
    xcrun stapler staple "$image"
    xcrun stapler validate "$image"
}

release_mac() {
    local identity="${CODE_SIGN_IDENTITY:-}"
    if [[ -z "$identity" ]]; then
        identity="$(security find-identity -v -p codesigning \
            | sed -n 's/.*"\(Developer ID Application: [^"]*\)".*/\1/p' | head -1)"
    fi
    if [[ -z "$identity" ]]; then
        printf 'No Developer ID Application certificate in the keychain.\n' >&2
        exit 1
    fi
    TEAM=""
    if [[ "$identity" != "-" ]]; then
        TEAM="$(security find-certificate -c "$identity" -p \
            | openssl x509 -noout -subject -nameopt multiline \
            | sed -n 's/^ *organizationalUnitName *= *//p' | head -1)"
    fi

    step "Mac: building ($identity)"
    CODE_SIGN_IDENTITY="$identity" DERIVED_DATA_PATH="$DERIVED_DATA_PATH" \
        bash "$ROOT_DIR/Workflow/Scripts/build-macos.sh" Release > "$OUTPUT_DIR/mac-build.log" 2>&1 || {
        grep -E 'error:' "$OUTPUT_DIR/mac-build.log" | sort -u | head -20 >&2
        printf 'Mac build failed; the full log is %s\n' "$OUTPUT_DIR/mac-build.log" >&2
        exit 1
    }

    local built="$DERIVED_DATA_PATH/Build/Products/Release/Rayon.app"
    local version stage app
    version="$(version_of "$built/Contents/Info.plist")"
    keep_dsyms macOS "$(dirname "$built")" "$built" "$version"
    stage="$OUTPUT_DIR/mac"
    app="$stage/Rayon.app"
    rm -rf "$stage"
    mkdir -p "$stage"
    ditto "$built" "$app"

    # The build's signature lets a debugger attach, which the notary service
    # refuses, and carries no secure timestamp. Signed again without the one
    # and with the other: nested code first, then the app.
    step "Mac: signing for distribution"
    local entitlements="$OUTPUT_DIR/mac-entitlements.plist"
    /usr/bin/codesign -d --entitlements - --xml "$built" 2>/dev/null > "$entitlements"
    /usr/libexec/PlistBuddy -c 'Delete :com.apple.security.get-task-allow' "$entitlements" 2>/dev/null || true
    local timestamp=(--timestamp)
    [[ "$identity" == "-" ]] && timestamp=(--timestamp=none)
    find "$app/Contents" -depth \( -name '*.framework' -o -name '*.dylib' -o -name '*.appex' -o -path '*/PlugIns/*.bundle' \) -print0 \
        | while IFS= read -r -d '' nested; do
            /usr/bin/codesign --force --sign "$identity" --options runtime "${timestamp[@]}" "$nested"
        done
    /usr/bin/codesign --force --sign "$identity" --options runtime "${timestamp[@]}" \
        --entitlements "$entitlements" "$app"
    /usr/bin/codesign --verify --deep --strict --all-architectures "$app"

    step "Mac: making the disk image"
    local image="$OUTPUT_DIR/Rayon-$version.dmg"
    rm -f "$image"
    ln -s /Applications "$stage/Applications"
    # On CI runners something (Spotlight, XProtect) can hold the temporary
    # volume, and hdiutil then fails with "Resource busy"; it works moments later.
    local attempt
    for attempt in 1 2 3 4 5; do
        hdiutil create -volname "Rayon $version" -srcfolder "$stage" -fs HFS+ -format UDZO -ov "$image" >/dev/null && break
        [[ "$attempt" -lt 5 ]] || exit 1
        sleep $((attempt * 5))
    done
    if [[ "$identity" == "-" ]]; then
        printf 'Signed ad hoc: %s will not open on another Mac.\n' "$(basename "$image")"
    else
        /usr/bin/codesign --force --sign "$identity" --timestamp "$image"
        notarize "$image"
    fi
    rm -rf "$stage" "$entitlements"
    printf '%s\n' "$image"
}

# MARK: - iOS

release_ios() {
    step "iOS: building"
    local ios_data="$DERIVED_DATA_PATH/iOS"
    if ! xcodebuild \
        -workspace "$ROOT_DIR/App.xcworkspace" \
        -onlyUsePackageVersionsFromResolvedFile \
        -scheme Rayon \
        -configuration Release \
        -destination 'generic/platform=iOS' \
        -derivedDataPath "$ios_data" \
        CODE_SIGNING_ALLOWED=NO \
        RAYON_DISTRIBUTION="$RAYON_DISTRIBUTION" \
        build > "$OUTPUT_DIR/ios-build.log" 2>&1; then
        grep -E 'error:' "$OUTPUT_DIR/ios-build.log" | sort -u | head -20 >&2
        printf 'iOS build failed; the full log is %s\n' "$OUTPUT_DIR/ios-build.log" >&2
        exit 1
    fi

    step "iOS: packaging"
    local built="$ios_data/Build/Products/Release-iphoneos/Rayon.app"
    local version stage archive
    version="$(version_of "$built/Info.plist")"
    keep_dsyms iOS "$(dirname "$built")" "$built" "$version"
    stage="$OUTPUT_DIR/ios"
    archive="$OUTPUT_DIR/Rayon-$version.ipa"
    rm -rf "$stage" "$archive"
    mkdir -p "$stage/Payload"
    ditto "$built" "$stage/Payload/Rayon.app"
    (cd "$stage" && /usr/bin/zip -qry "$archive" Payload)
    rm -rf "$stage"
    printf '%s\n' "$archive"
}

[[ "$TARGET" == all || "$TARGET" == mac ]] && release_mac
[[ "$TARGET" == all || "$TARGET" == ios ]] && release_ios

step "Done"
ls -lh "$OUTPUT_DIR"/Rayon-* | awk '{print "  " $5 "  " $9}'
