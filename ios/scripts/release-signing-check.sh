#!/bin/sh
# Proves that Xcode signs a Release build only with the team of ios/Config/Signing.xcconfig.
# With no team there, Xcode must refuse to sign it, also when Xcode or ios/Config/Local.xcconfig knows another team:
# else a free Personal Team that archives the app registers the App Store IDs for good.
# Each build stops at the signing check, before any compile, in a few seconds.
# It never passes -allowProvisioningUpdates, so Xcode never talks to Apple and registers nothing.
# The settings on the command line win over ios/Config/Signing.xcconfig, so the check is the same on every Mac,
# and never prints the team of that file.
set -eu

project=${1:-TROME.xcodeproj}
work=${2:-.build/release-signing-check}
xcodebuild=${XCODEBUILD:-xcodebuild}
# Not a real team: Xcode only needs a value to turn on automatic signing.
sample_team=SAMPLETEAM
failed=0

fail() {
    echo "release-signing-check: FAILED: $1" >&2
    failed=1
}

# build <log> <setting>...: build Release for a device with these settings, with all of its output in <log>;
# print the exit status of xcodebuild.
build() {
    log=$1
    shift
    status=0
    "$xcodebuild" -project "$project" -scheme TROME -configuration Release -destination 'generic/platform=iOS' \
        -derivedDataPath "$work/DerivedData" -clonedSourcePackagesDirPath "$work/SourcePackages" \
        "$@" build > "$log" 2>&1 || status=$?
    echo "$status"
}

# answered <status> <log>: true when xcodebuild gave a result: it passed, it printed an error, or it ended its build.
answered() {
    [ "$1" -eq 0 ] || grep -qE 'error: |^\*\* BUILD (SUCCEEDED|FAILED) \*\*' "$2"
}

# sign <name> <setting>...: build Release for a device with these settings; print "signed" when it passed,
# then the error lines of the build; or "no-result <exit status>" when xcodebuild twice ended with no result.
# Why the second build: under load, an xcodebuild once ended right after its header, with no error and no result,
# stopped from outside; the check read that as a build that did not stop at the signing, and failed.
# Such a build says nothing of the signing, so it runs once more, and the check says so.
sign() {
    name=$1
    shift
    mkdir -p "$work"
    log="$work/$name.log"
    rm -f "$work/$name.first.log"
    status=$(build "$log" "$@")
    if ! answered "$status" "$log"; then
        mv "$log" "$work/$name.first.log"
        echo "release-signing-check: the $name build ended with no result (xcodebuild exit $status, log: ios/$work/$name.first.log), so it runs once more" >&2
        status=$(build "$log" "$@")
        answered "$status" "$log" || {
            echo "no-result $status"
            return
        }
    fi
    [ "$status" -ne 0 ] || echo signed
    grep 'error: ' "$log" | sed 's/.*error: //' || true
}

# no_result <label> <name> <output of sign>: fail, and be true, when the build gave no result twice.
no_result() {
    case $3 in
        no-result*)
            fail "a Release build with $1 ended twice with no result (xcodebuild exit ${3#no-result }), so it says nothing of the signing: xcodebuild was stopped, or could not start (log: ios/$work/$2.log)"
            return 0 ;;
    esac
    return 1
}

# refused <name> <label> <setting>...: the build must stop with the error of manual signing with no profile, for the app and its extension.
refused() {
    name=$1
    label=$2
    shift 2
    errors=$(sign "$name" "$@")
    no_result "$label" "$name" "$errors" && return
    case $errors in
        signed*)
            fail "a Release build with $label signed: Xcode could then register the App Store IDs to any team"
            return ;;
    esac
    for target in TROME TROMEWidget; do
        echo "$errors" | grep -qF "\"$target\" requires a provisioning profile" || {
            fail "a Release build with $label did not stop at the manual signing of the app and its extension; its errors:
$errors
(log: ios/$work/$name.log)"
            return
        }
    done
}

# automatic <setting>...: with a team in TROME_RELEASE_TEAM, Xcode must sign the app and its extension automatically, with their App Store IDs.
automatic() {
    errors=$(sign automatic "$@")
    no_result "a sample team" automatic "$errors" && return
    case $errors in
        signed*)
            fail "a Release build with a sample team signed with no profile of that team"
            return ;;
    esac
    for id in io.github.valfur03.trome io.github.valfur03.trome.widget; do
        echo "$errors" | grep -qF "No profiles for '$id' were found" || {
            fail "a Release build with TROME_RELEASE_TEAM set did not ask for automatic profiles of io.github.valfur03.trome and its extension; its errors:
$errors
(log: ios/$work/automatic.log)"
            return
        }
    done
}

refused no-team "no team" TROME_RELEASE_TEAM=
refused other-team "no TROME_RELEASE_TEAM but a team in DEVELOPMENT_TEAM" TROME_RELEASE_TEAM= DEVELOPMENT_TEAM="$sample_team"
automatic TROME_RELEASE_TEAM="$sample_team"

[ "$failed" -eq 0 ] || exit 1
echo "release-signing-check: OK (with no TROME_RELEASE_TEAM, Xcode refuses to sign a Release build; with one, it signs automatically)"
