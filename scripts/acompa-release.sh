#!/bin/bash
# Builds "Clauds Local" (bundle id com.acompahealth.clauds): the `acompa` branch of the bderenzi/clauds fork,
# signed with the Acompa, Inc. Developer ID (team HUYCRD9366), notarized and stapled. Recipe copied from
# VoiceInk's scripts/acompa-release.sh (itself from acompa-apps/apps/kettle/scripts/release.sh).
#
#   scripts/acompa-release.sh              -> build/acompa/notarized/Clauds Local.app (+ .zip in build/acompa/)
#   scripts/acompa-release.sh --publish    -> also signs the zip for Sparkle and publishes it, with a new
#                                             appcast.xml, on jiko's apps service (svc:apps, /clauds/)
#   scripts/acompa-release.sh --install    -> also replaces /Applications/Clauds Local.app (refuses while it
#                                             runs; never launches it)
#
# Upstream's build.sh is not used: it signs ad hoc. This script does the same steps as build.sh (icons, the
# worklog-guard plugin in Resources), generates an Xcode project from acompa/project.yml (XcodeGen) and lets Xcode
# archive, sign and notarize it. When upstream changes build.sh, this script stops (UPSTREAM_BUILD_SH): bring the
# change over here and in acompa/project.yml first, so that no part of a new version is left out silently.
# It never touches the Claude desktop app or any Claude/Clauds data folder.
#
# Updates: other Macs update themselves with Sparkle from https://apps.sawfish-sun.ts.net/clauds/appcast.xml.
# On jiko, jiko/clauds-update.sh runs every day (studioctl job clauds-update). It rebases on the newest
# upstream release, runs this script with --publish and installs the result itself.
#
# Build number: CFBundleVersion is <VERSION>.<UTC yyyymmddHHMM> (e.g. 1.0.1.202612011530), so every rebuild of
# the same upstream release is newer for Sparkle, and the next upstream release (1.0.2) is newer still.
# Set CLAUDS_BUILD_NUMBER to override it.
#
# Sparkle signing key: EdDSA, in the login keychain under account "clauds-local" (generate_keys --account
# clauds-local), readable without a prompt only by that copy of generate_keys. Back it up to 1Password as studio/clauds-sparkle. Without it no update can be published.
#
# Needs Xcode signed in (Settings > Accounts) to an Apple ID in the Acompa team with Developer ID access.
# Signing and notarization both go through that account (-allowProvisioningUpdates).
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BUILD="$ROOT/build/acompa"
ICONS="$ROOT/build/icons"
PLUGIN="$ROOT/build/plugin"   # what goes into Resources: plugin/ (a marketplace folder) and worklog-guard-<version>.zip
# git blob of the upstream build.sh that this script mirrors: git rev-parse <upstream tag>:build.sh  (v2.0.0)
UPSTREAM_BUILD_SH="b70925dfcaa1dc677f1d2cb8ef953c5ef67659d2"
TEAM_ID="HUYCRD9366"
PRODUCT="Clauds Local"
BUNDLE_ID="com.acompahealth.clauds"
SPEC="$ROOT/acompa/project.yml"
OPTIONS="$ROOT/release/ExportOptions.acompa.plist"
FEED_URL="https://apps.sawfish-sun.ts.net/clauds/appcast.xml"
DOWNLOAD_BASE="https://apps.sawfish-sun.ts.net/clauds"
PUBLIC_ED_KEY="e6o7t4F64G4136HaN5cToUSSGXYaIDVBo7iXY5MDSb8="
SPARKLE_ACCOUNT="clauds-local"
APPS_DIR="${CLAUDS_APPS_DIR:-$HOME/studio/data/apps/clauds}"
# A fixed copy of Sparkle's tools, so the keychain item's access list keeps matching the binary that reads it.
SPARKLE_BIN="${CLAUDS_SPARKLE_BIN:-$HOME/studio/data/clauds-update/sparkle-bin}"
INSTALL=0
PUBLISH=0
for a in "$@"; do
    case "$a" in
        --install) INSTALL=1 ;;
        --publish) PUBLISH=1 ;;
        *) printf 'usage: %s [--publish] [--install]\n' "$0" >&2; exit 2 ;;
    esac
done

log() { printf '\n==> %s\n' "$*"; }
fail() { printf 'error: %s\n' "$*" >&2; exit 1; }

if [ -z "${DEVELOPER_DIR:-}" ] && [ -d /Applications/Xcode-27.2.0.app ]; then
    export DEVELOPER_DIR=/Applications/Xcode-27.2.0.app/Contents/Developer
fi
command -v xcodegen >/dev/null || fail "xcodegen is not installed (brew install xcodegen)"

grep -q "PRODUCT_BUNDLE_IDENTIFIER: $BUNDLE_ID" "$SPEC" || fail "$SPEC does not set $BUNDLE_ID (wrong branch? use 'acompa')"
grep -q "SUPublicEDKey: $PUBLIC_ED_KEY" "$SPEC" || fail "$SPEC does not ship our Sparkle key"
grep -q "<string>$TEAM_ID</string>" "$OPTIONS" || fail "$OPTIONS does not name team $TEAM_ID"
UPSTREAM_TAG="$(git -C "$ROOT" describe --tags --abbrev=0 --match 'v[0-9]*' HEAD)" || fail "no upstream tag under HEAD"
[ "$(git -C "$ROOT" rev-parse "$UPSTREAM_TAG:build.sh")" = "$UPSTREAM_BUILD_SH" ] \
    || fail "upstream changed build.sh in $UPSTREAM_TAG: bring the change into scripts/acompa-release.sh and acompa/project.yml, then update UPSTREAM_BUILD_SH"
sparkle="$(jq -r '.pins[] | select(.identity == "sparkle") | .state.version' "$ROOT/Package.resolved")"
grep -q "exactVersion: \"$sparkle\"" "$SPEC" || fail "$SPEC does not use upstream's Sparkle $sparkle"
if [ "$PUBLISH" = 1 ]; then
    [ -x "$SPARKLE_BIN/sign_update" ] || fail "no Sparkle sign_update in $SPARKLE_BIN"
    [ "$("$SPARKLE_BIN/generate_keys" --account "$SPARKLE_ACCOUNT" -p 2>/dev/null)" = "$PUBLIC_ED_KEY" ] \
        || fail "the login keychain has no Sparkle key '$SPARKLE_ACCOUNT' matching $PUBLIC_ED_KEY (restore studio/clauds-sparkle from 1Password: generate_keys --account $SPARKLE_ACCOUNT -f <file>)"
fi

VERSION="$(tr -d '[:space:]' <"$ROOT/VERSION")"
[[ "$VERSION" =~ ^[0-9]+(\.[0-9]+)*$ ]] || fail "VERSION '$VERSION' is not a plain version"
BUILD_NUMBER="${CLAUDS_BUILD_NUMBER:-$VERSION.$(date -u +%Y%m%d%H%M)}"

# 1. Icons, the way build.sh makes them: the app draws its own icon; iconutil and actool pack it ------------------
log "Rendering the icons"
( cd "$ROOT" && swift build -c release -q )
BIN="$(cd "$ROOT" && swift build -c release --show-bin-path)/Clauds"
rm -rf "$ICONS"
"$BIN" --render-icons "$ICONS"
iconutil -c icns "$ICONS/AppIcon.iconset" -o "$ICONS/AppIcon.icns"
mkdir -p "$ICONS/AppIcon.icon/Assets" "$ICONS/compiled"
cp "$ROOT/Resources/AppIcon.icon/icon.json" "$ICONS/AppIcon.icon/icon.json"
layers="$(jq -r '.groups[].layers[]."image-name"' "$ICONS/AppIcon.icon/icon.json" | sort -u)"
[ -n "$layers" ] || fail "icon.json names no layers"
for layer in $layers; do
    cp "$ICONS/$layer" "$ICONS/AppIcon.icon/Assets/$layer" || fail "the app did not render the icon layer $layer"
done
xcrun actool "$ICONS/AppIcon.icon" --compile "$ICONS/compiled" --app-icon AppIcon --platform macosx \
    --minimum-deployment-target 14.0 --output-partial-info-plist "$ICONS/compiled/partial.plist" >/dev/null
[ -f "$ICONS/compiled/Assets.car" ] || fail "actool made no Assets.car"

# The worklog-guard plugin, the way build.sh packs it: the zip, and a marketplace folder with the files of the zip.
# The short PATH leaves out the claude program, which build_zip.sh would run when it finds it.
log "Packing the worklog-guard plugin"
rm -rf "$PLUGIN"
PATH=/usr/bin:/bin "$ROOT/plugin/build_zip.sh" "$PLUGIN"
PLUGIN_VERSION="$(plutil -extract version raw -o - "$ROOT/plugin/worklog-guard/.claude-plugin/plugin.json")"
PLUGIN_ZIP="worklog-guard-$PLUGIN_VERSION.zip"
[ -f "$PLUGIN/$PLUGIN_ZIP" ] || fail "build_zip.sh made no $PLUGIN_ZIP"
mkdir -p "$PLUGIN/plugin/.claude-plugin" "$PLUGIN/plugin/plugin/worklog-guard"
cp "$ROOT/.claude-plugin/marketplace.json" "$PLUGIN/plugin/.claude-plugin/"
unzip -q "$PLUGIN/$PLUGIN_ZIP" -d "$PLUGIN/plugin/plugin/worklog-guard"

# 2. Archive -------------------------------------------------------------------------------------------------------
log "Generating the Xcode project and archiving $VERSION ($BUILD_NUMBER)"
mkdir -p "$BUILD"
xcodegen generate --quiet --spec "$SPEC" --project "$BUILD"
PROJ="$BUILD/ClaudsLocal.xcodeproj"
ARCHIVE="$BUILD/$PRODUCT.xcarchive"
rm -rf "$ARCHIVE" "$BUILD/upload" "$BUILD/notarized"
xcodebuild -project "$PROJ" -scheme Clauds -configuration Release \
    -destination 'generic/platform=macOS' -derivedDataPath "$BUILD/DerivedData" -archivePath "$ARCHIVE" \
    -skipPackagePluginValidation -skipMacroValidation -allowProvisioningUpdates -quiet \
    MARKETING_VERSION="$VERSION" CURRENT_PROJECT_VERSION="$BUILD_NUMBER" archive

# 3. Developer ID signing and notarization through Xcode's account ------------------------------------------------
log "Signing with Developer ID ($TEAM_ID) and uploading to Apple's notary service"
xcodebuild -exportArchive -archivePath "$ARCHIVE" -exportOptionsPlist "$OPTIONS" -exportPath "$BUILD/upload" \
    -allowProvisioningUpdates -quiet

log "Waiting for notarization (usually a few minutes)"
NOTARIZED="$BUILD/notarized"
for i in $(seq 1 90); do
    if xcodebuild -exportNotarizedApp -archivePath "$ARCHIVE" -exportPath "$NOTARIZED" \
        -allowProvisioningUpdates -quiet >"$BUILD/notarize-poll.log" 2>&1; then
        break
    fi
    if grep -Eqi 'rejected|invalid' "$BUILD/notarize-poll.log"; then
        cat "$BUILD/notarize-poll.log" >&2
        fail "Apple rejected the upload. See Xcode > Organizer > Archives > $PRODUCT > Show Status Log."
    fi
    [ "$i" -lt 90 ] || { cat "$BUILD/notarize-poll.log" >&2; fail "notarization did not finish in 30 minutes"; }
    sleep 20
done

APP="$NOTARIZED/$PRODUCT.app"
[ -d "$APP" ] || fail "the notarized export has no $PRODUCT.app"

# 4. Check the result ----------------------------------------------------------------------------------------------
log "Checking the signature, the ticket, Gatekeeper and the update feed"
plist() { /usr/libexec/PlistBuddy -c "Print :$1" "$APP/Contents/Info.plist" 2>/dev/null || true; }
codesign --verify --strict --deep "$APP"
info="$(codesign -dvv "$APP" 2>&1)"
[ "$(sed -n 's/^TeamIdentifier=//p' <<<"$info")" = "$TEAM_ID" ] || fail "app is not signed by team $TEAM_ID"
grep -q '^Authority=Developer ID Application:' <<<"$info" || fail "app is not signed with Developer ID"
[ "$(plist CFBundleIdentifier)" = "$BUNDLE_ID" ] || fail "bundle id is not $BUNDLE_ID"
# Sparkle must use our feed and key, never upstream's: those would replace this app with the official one.
[ "$(plist SUFeedURL)" = "$FEED_URL" ] || fail "SUFeedURL is '$(plist SUFeedURL)', not $FEED_URL"
[ "$(plist SUPublicEDKey)" = "$PUBLIC_ED_KEY" ] || fail "SUPublicEDKey is '$(plist SUPublicEDKey)', not ours"
[ -d "$APP/Contents/Frameworks/Sparkle.framework" ] || fail "Sparkle.framework is not embedded"
# Everything that build.sh puts into Resources is there, unchanged (hidden folders and file modes too).
for f in Assets.car AppIcon.icns; do [ -s "$APP/Contents/Resources/$f" ] || fail "the app has no $f"; done
diff -r "$PLUGIN/plugin" "$APP/Contents/Resources/plugin" || fail "the plugin folder in the app is not complete"
cmp "$PLUGIN/$PLUGIN_ZIP" "$APP/Contents/Resources/$PLUGIN_ZIP" || fail "the app has no $PLUGIN_ZIP"
[ -x "$APP/Contents/Resources/plugin/plugin/worklog-guard/hooks/run.sh" ] || fail "the plugin's run.sh is not executable"
xcrun stapler validate "$APP"
spctl --assess --type execute --verbose=2 "$APP"

SHORT="$(plist CFBundleShortVersionString)"
BUILDNUM="$(plist CFBundleVersion)"
[ "$SHORT" = "$VERSION" ] || fail "CFBundleShortVersionString is $SHORT, expected $VERSION"
[ "$BUILDNUM" = "$BUILD_NUMBER" ] || fail "CFBundleVersion is $BUILDNUM, expected $BUILD_NUMBER"
ZIPNAME="Clauds-Local-$BUILDNUM.zip"
ZIP="$BUILD/$ZIPNAME"
rm -f "$BUILD"/Clauds-Local-*.zip
ditto -c -k --keepParent "$APP" "$ZIP"

# 5. Publish for Sparkle -------------------------------------------------------------------------------------------
if [ "$PUBLISH" = 1 ]; then
    log "Publishing $ZIPNAME and appcast.xml to $APPS_DIR"
    # The keychain item trusts only generate_keys (it made the item). sign_update reading it directly would make
    # macOS show a keychain prompt, which a nightly job must never do. So generate_keys exports the key into a
    # private temporary folder, sign_update reads that file, and the folder is deleted at once.
    KEYDIR="$(umask 077; mktemp -d "${TMPDIR:-/tmp}/clauds-sparkle.XXXXXX")"
    trap 'rm -rf "$KEYDIR"' EXIT
    "$SPARKLE_BIN/generate_keys" --account "$SPARKLE_ACCOUNT" -x "$KEYDIR/key" >/dev/null || fail "cannot export the Sparkle key"
    sig="$("$SPARKLE_BIN/sign_update" --ed-key-file "$KEYDIR/key" "$ZIP")" || { rm -rf "$KEYDIR"; fail "sign_update failed"; }
    rm -rf "$KEYDIR"
    ed="$(sed -n 's/.*sparkle:edSignature="\([^"]*\)".*/\1/p' <<<"$sig")"
    [ -n "$ed" ] || fail "sign_update printed no signature"
    len="$(stat -f %z "$ZIP")"
    minos="$(plist LSMinimumSystemVersion)"
    sha="$(git -C "$ROOT" rev-parse --short HEAD)"
    base="$UPSTREAM_TAG"
    mkdir -p "$APPS_DIR"
    # Zip first, appcast last: a Mac never sees an appcast whose zip is missing.
    cp "$ZIP" "$APPS_DIR/.$ZIPNAME.tmp"
    mv -f "$APPS_DIR/.$ZIPNAME.tmp" "$APPS_DIR/$ZIPNAME"
    {
        echo '<?xml version="1.0" encoding="utf-8"?>'
        echo '<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">'
        echo '  <channel>'
        echo '    <title>Clauds Local</title>'
        echo '    <item>'
        echo "      <title>$VERSION ($BUILDNUM)</title>"
        echo "      <pubDate>$(LC_ALL=C date -u '+%a, %d %b %Y %H:%M:%S +0000')</pubDate>"
        echo "      <sparkle:version>$BUILDNUM</sparkle:version>"
        echo "      <sparkle:shortVersionString>$VERSION</sparkle:shortVersionString>"
        echo "      <sparkle:minimumSystemVersion>${minos:-14.0}</sparkle:minimumSystemVersion>"
        echo "      <description><![CDATA[<p>Clauds $VERSION (upstream $base), Acompa build $sha.</p>]]></description>"
        echo "      <enclosure url=\"$DOWNLOAD_BASE/$ZIPNAME\" length=\"$len\" type=\"application/octet-stream\" sparkle:edSignature=\"$ed\"/>"
        echo '    </item>'
        echo '  </channel>'
        echo '</rss>'
    } >"$APPS_DIR/.appcast.xml.tmp"
    mv -f "$APPS_DIR/.appcast.xml.tmp" "$APPS_DIR/appcast.xml"
    # Keep the current zip and the one before it, so a Mac that is mid-download still finds its file.
    ls -t "$APPS_DIR"/Clauds-Local-*.zip 2>/dev/null | tail -n +3 | while read -r old; do rm -f "$old"; done
    curl -fsS -o /dev/null "http://127.0.0.1:8130/clauds/appcast.xml" || fail "the apps service does not serve the appcast"
    curl -fsS -o /dev/null "http://127.0.0.1:8130/clauds/$ZIPNAME" || fail "the apps service does not serve $ZIPNAME"
fi

# 6. Install -------------------------------------------------------------------------------------------------------
if [ "$INSTALL" = 1 ]; then
    log "Installing to /Applications/$PRODUCT.app"
    # No Apple Events (they can raise a macOS automation prompt): quit the app yourself first.
    pgrep -f "/Applications/$PRODUCT.app/Contents/MacOS/" >/dev/null && fail "$PRODUCT is running; quit it first"
    rm -rf "/Applications/.$PRODUCT.app.new"
    ditto "$APP" "/Applications/.$PRODUCT.app.new"
    rm -rf "/Applications/$PRODUCT.app" && mv "/Applications/.$PRODUCT.app.new" "/Applications/$PRODUCT.app"
fi

log "Done: $PRODUCT $VERSION ($BUILDNUM), $BUNDLE_ID, Developer ID, notarized, team $TEAM_ID"
echo "  $APP"
echo "  $ZIP"
echo "VERSION=$VERSION BUILD=$BUILDNUM"
