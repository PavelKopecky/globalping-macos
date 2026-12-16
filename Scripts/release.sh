#!/usr/bin/env bash
# Builds a release of Globalping for Mac: archives it with Developer ID signing, notarizes and staples the app, packs
# it into a signed, notarized disk image, and adds that image to the Sparkle appcast. With --ad-hoc it signs ad hoc
# instead, for a release without an Apple Developer account, and skips notarization. CONTRIBUTING › Release describes
# the version scheme, the one-time setup this needs and how to publish what it produces.

set -euo pipefail

usage() {
	cat <<'EOF'
Usage: Scripts/release.sh [options]

Builds, signs, notarizes and packages a release, then signs it for Sparkle and updates the appcast.
The marketing version comes from MARKETING_VERSION in project.yml.

Options:
  --team ID                 Developer ID team (default: $DEVELOPMENT_TEAM).
  --build N                 Build number, CFBundleVersion, which Sparkle compares; must exceed every published one
                            (default: the number of commits on HEAD, or 1 without commits).
  --notary-profile NAME     notarytool keychain profile (default: $NOTARY_PROFILE or globalping-notary).
  --sparkle-account NAME    Keychain account of the Sparkle EdDSA key (default: $SPARKLE_KEY_ACCOUNT or globalping).
  --download-url-prefix URL Where the disk images are hosted (default: $SPARKLE_DOWNLOAD_URL_PREFIX, or the folder
                            of the appcast's URL).
  --updates DIR             Folder holding every published disk image and appcast.xml, kept between releases
                            (default: build/release/updates).
  --derived-data DIR        xcodebuild's derived data (default: build/release/DerivedData).
  --ad-hoc                  Sign ad hoc and skip notarization: needs only the Sparkle key, no Apple Developer
                            account. macOS asks people to approve the app the first time they open it
                            (CONTRIBUTING › Release › Without an Apple Developer account).
  -h, --help                Show this help.

The appcast's URL, built into the app as SUFeedURL, is the latest GitHub release's appcast.xml; set
SPARKLE_FEED_URL to use another (an https URL).

Output goes to build/release/<version>-<build>/ (build/release/ad-hoc/<version>-<build>/ with --ad-hoc).
EOF
}

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PROJECT="$ROOT/GlobalpingMac.xcodeproj"
SCHEME="Globalping"
APP_NAME="Globalping"
VOLUME_NAME="Globalping"
SETUP_HINT="See CONTRIBUTING › Release › One-time setup."

team="${DEVELOPMENT_TEAM:-}"
build_number=""
notary_profile="${NOTARY_PROFILE:-globalping-notary}"
sparkle_account="${SPARKLE_KEY_ACCOUNT:-globalping}"
download_prefix="${SPARKLE_DOWNLOAD_URL_PREFIX:-}"
# Only release builds get the feed: a local build, whose build number stays 1, would offer to replace itself with the
# latest release.
feed_url="${SPARKLE_FEED_URL:-https://github.com/PavelKopecky/globalping-macos/releases/latest/download/appcast.xml}"
updates_dir="$ROOT/build/release/updates"
derived_data="$ROOT/build/release/DerivedData"
ad_hoc=false

while (($#)); do
	case "$1" in
		--team) team="${2:?--team needs a value}"; shift 2 ;;
		--build) build_number="${2:?--build needs a value}"; shift 2 ;;
		--notary-profile) notary_profile="${2:?--notary-profile needs a value}"; shift 2 ;;
		--sparkle-account) sparkle_account="${2:?--sparkle-account needs a value}"; shift 2 ;;
		--download-url-prefix) download_prefix="${2:?--download-url-prefix needs a value}"; shift 2 ;;
		--updates) updates_dir="${2:?--updates needs a value}"; shift 2 ;;
		--derived-data) derived_data="${2:?--derived-data needs a value}"; shift 2 ;;
		--ad-hoc) ad_hoc=true; shift ;;
		-h | --help) usage; exit 0 ;;
		*) echo "error: unknown option $1" >&2; usage >&2; exit 64 ;;
	esac
done

step() {
	printf '\n==> %s\n' "$*"
}

fail() {
	printf '\nerror: %s\n' "$*" >&2
	exit 1
}

# Runs a command with its output in a log file, printing the log's errors, or else its end, if it fails.
run_logged() {
	local log="$1"
	shift

	if ! "$@" >"$log" 2>&1; then
		grep -E '(error|fatal):' "$log" | sort -u | head -n 20 >&2 || tail -n 20 "$log" >&2
		fail "$1 failed; the full log is $log"
	fi
}

# The value of a build setting of the app target in the Release configuration.
setting() {
	awk -v key="$1" '$1 == key && $2 == "=" { sub(/^[^=]*= ?/, ""); print; exit }' <<<"$build_settings"
}

# Submits a file to the notary service and waits for its verdict.
notarize() {
	local file="$1" result="$2"

	xcrun notarytool submit "$file" --keychain-profile "$notary_profile" --wait --output-format json >"$result" ||
		fail "notarytool couldn't submit $(basename "$file"); see $result"

	local status id
	status="$(plutil -extract status raw -o - "$result")"
	id="$(plutil -extract id raw -o - "$result")"

	if [[ "$status" != "Accepted" ]]; then
		xcrun notarytool log "$id" --keychain-profile "$notary_profile" "${result%.json}-log.json" >/dev/null 2>&1 || true
		fail "Notarization of $(basename "$file") ended as \"$status\" (submission $id); see ${result%.json}-log.json"
	fi

	echo "Notarized $(basename "$file") (submission $id)."
}

mounted_volume=""

detach_volume() {
	if [[ -n "$mounted_volume" ]]; then
		hdiutil detach "$mounted_volume" -quiet || hdiutil detach "$mounted_volume" -force -quiet || true
		mounted_volume=""
	fi
}

trap detach_volume EXIT

# Packs the app into a disk image with an Applications link, the background and the window layout of
# Scripts/dmg-layout.swift.
make_dmg() {
	local app="$1" dmg="$2" work="$3"
	local stage="$work/dmg-stage" writable="$work/writable.dmg"
	# Mounted where people will see it: the background's alias in the .DS_Store records this path.
	local mount="/Volumes/$VOLUME_NAME"

	[[ ! -e "$mount" ]] || fail "$mount is in use; eject it and run again."

	rm -rf "$stage" "$writable" "$dmg"
	mkdir -p "$stage/.background"
	ditto "$app" "$stage/$APP_NAME.app"
	ln -s /Applications "$stage/Applications"
	# One TIFF with both resolutions, so Retina displays get the 2x picture.
	tiffutil -cathidpicheck "$ROOT/Scripts/dmg/background.png" "$ROOT/Scripts/dmg/background@2x.png" -out "$stage/.background/background.tiff" >/dev/null 2>&1 ||
		fail "tiffutil couldn't combine Scripts/dmg/background.png and background@2x.png"

	local size_mb
	size_mb=$(($(du -sm "$stage" | cut -f1) + 20))
	run_logged "$work/hdiutil-create.log" hdiutil create -volname "$VOLUME_NAME" -srcfolder "$stage" -fs HFS+ -format UDRW -size "${size_mb}m" -ov "$writable"
	run_logged "$work/hdiutil-attach.log" hdiutil attach "$writable" -readwrite -noverify -noautoopen -nobrowse
	mounted_volume="$mount"
	[[ -d "$mount" ]] || fail "The disk image didn't mount at $mount; see $work/hdiutil-attach.log"

	xcrun swift "$ROOT/Scripts/dmg-layout.swift" ds-store "$mount" "$APP_NAME.app" ".background/background.tiff"
	rm -rf "$mount/.fseventsd" "$mount/.Trashes"
	detach_volume

	run_logged "$work/hdiutil-convert.log" hdiutil convert "$writable" -format ULFO -o "$dmg" -ov
	# The staged copy of the app would otherwise linger as one more Globalping in Spotlight.
	rm -rf "$stage" "$writable"
}

# MARK: - Project and settings

for tool in xcodegen xcodebuild; do
	command -v "$tool" >/dev/null || fail "$tool isn't installed (CONTRIBUTING › Setup)."
done

step "Generating the Xcode project"
(cd "$ROOT" && xcodegen generate --quiet)

mkdir -p "$ROOT/build/release"
step "Resolving packages"
run_logged "$ROOT/build/release/resolve.log" xcodebuild -resolvePackageDependencies -project "$PROJECT" -scheme "$SCHEME" -derivedDataPath "$derived_data"

build_settings="$(xcodebuild -showBuildSettings -project "$PROJECT" -scheme "$SCHEME" -configuration Release -derivedDataPath "$derived_data" 2>/dev/null)"
version="$(setting MARKETING_VERSION)"
public_key="$(setting SPARKLE_PUBLIC_ED_KEY)"
sparkle_bin="$derived_data/SourcePackages/artifacts/sparkle/Sparkle/bin"

[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || fail "MARKETING_VERSION in project.yml should be major.minor.patch, not \"$version\"."

if [[ -z "$build_number" ]]; then
	build_number="$(git -C "$ROOT" rev-list --count HEAD 2>/dev/null || echo 1)"
fi

[[ "$build_number" =~ ^[1-9][0-9]*$ ]] || fail "The build number must be a positive integer, not \"$build_number\"."

if [[ -f "$updates_dir/appcast.xml" ]]; then
	last_build="$(grep -o '<sparkle:version>[0-9]*</sparkle:version>' "$updates_dir/appcast.xml" | grep -o '[0-9]*' | sort -n | tail -n 1 || true)"

	if [[ -n "$last_build" ]] && ((build_number <= last_build)); then
		fail "Build $build_number isn't newer than build $last_build in $updates_dir/appcast.xml; pass a higher --build."
	fi
fi

if $ad_hoc; then
	output="$ROOT/build/release/ad-hoc/$version-$build_number"
else
	output="$ROOT/build/release/$version-$build_number"
fi

dmg_name="$APP_NAME-$version.dmg"

# Spotlight skips folders named *.noindex: the archive's and the export's copies of the app would otherwise each show up
# as one more Globalping.
products="$output/products.noindex"
archive="$products/$APP_NAME.xcarchive"
app="$products/export/$APP_NAME.app"
dmg="$output/$dmg_name"
echo "Globalping $version (build $build_number) into ${output#"$ROOT/"}"

# MARK: - Credentials

identity=""

step "Checking signing, notarization and Sparkle credentials"
problems=()

if ! $ad_hoc; then
	if [[ ! "$team" =~ ^[A-Z0-9]{10}$ ]]; then
		problems+=("No Developer ID team: pass --team <team ID> or set DEVELOPMENT_TEAM (the 10 characters in brackets in \`security find-identity -v -p codesigning\`).")
	else
		identity="$(security find-identity -v -p codesigning | awk -v team="($team)" '/"Developer ID Application: / && index($0, team) { print $2; exit }')"
		[[ -n "$identity" ]] || problems+=("No Developer ID Application certificate for team $team in the keychain.")
	fi

	xcrun notarytool history --keychain-profile "$notary_profile" >/dev/null 2>&1 ||
		problems+=("No working notarytool keychain profile \"$notary_profile\" (create it with \`xcrun notarytool store-credentials $notary_profile …\`).")
fi

[[ "$feed_url" == https://* ]] || problems+=("SPARKLE_FEED_URL should be an https URL, not \"$feed_url\".")

if [[ -z "$public_key" ]]; then
	problems+=("SPARKLE_PUBLIC_ED_KEY in project.yml is empty, so the app couldn't verify updates.")
else
	keychain_key="$("$sparkle_bin/generate_keys" --account "$sparkle_account" -p 2>/dev/null || true)"

	if [[ -z "$keychain_key" ]]; then
		problems+=("No Sparkle EdDSA private key for account \"$sparkle_account\" in the login keychain.")
	elif [[ "$keychain_key" != "$public_key" ]]; then
		problems+=("SPARKLE_PUBLIC_ED_KEY doesn't match the public key of the keychain's Sparkle key (account \"$sparkle_account\").")
	fi
fi

if ((${#problems[@]})); then
	printf '\nCan’t build a release yet:\n' >&2
	printf '  - %s\n' "${problems[@]}" >&2
	$ad_hoc || printf 'Without an Apple Developer account, run with --ad-hoc. ' >&2
	echo "$SETUP_HINT" >&2
	exit 1
fi

if ! $ad_hoc; then
	echo "Signing as $(security find-identity -v -p codesigning | awk -v id="$identity" '$2 == id { $1 = ""; $2 = ""; sub(/^  /, ""); print; exit }')"
fi

# MARK: - Archive and export

rm -rf "$output"
mkdir -p "$output"

if $ad_hoc; then
	# Without the hardened runtime: its library validation refuses the ad-hoc signed Sparkle framework, so the app
	# wouldn't launch. Only notarization requires the runtime.
	signing=(CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM= ENABLE_HARDENED_RUNTIME=NO)
else
	signing=(CODE_SIGN_STYLE=Manual "CODE_SIGN_IDENTITY=Developer ID Application" "DEVELOPMENT_TEAM=$team" OTHER_CODE_SIGN_FLAGS=--timestamp)
fi

step "Archiving"
run_logged "$output/archive.log" xcodebuild archive -project "$PROJECT" -scheme "$SCHEME" -configuration Release \
	-derivedDataPath "$derived_data" -archivePath "$archive" CURRENT_PROJECT_VERSION="$build_number" \
	SPARKLE_FEED_URL="$feed_url" "${signing[@]}"

step "Exporting"
mkdir -p "$products/export"

if $ad_hoc; then
	ditto "$archive/Products/Applications/$APP_NAME.app" "$app"
else
	cat >"$output/ExportOptions.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>method</key>
	<string>developer-id</string>
	<key>teamID</key>
	<string>$team</string>
	<key>signingStyle</key>
	<string>manual</string>
	<key>signingCertificate</key>
	<string>Developer ID Application</string>
</dict>
</plist>
EOF
	run_logged "$output/export.log" xcodebuild -exportArchive -archivePath "$archive" -exportPath "$products/export" -exportOptionsPlist "$output/ExportOptions.plist"
fi

step "Verifying the app's signature"
codesign --verify --deep --strict "$app"
info="$app/Contents/Info.plist"
[[ "$(plutil -extract CFBundleShortVersionString raw -o - "$info")" == "$version" ]] || fail "The app's CFBundleShortVersionString isn't $version."
[[ "$(plutil -extract CFBundleVersion raw -o - "$info")" == "$build_number" ]] || fail "The app's CFBundleVersion isn't $build_number."
signature="$(codesign -d --verbose=2 "$app" 2>&1)"
entitlements="$(codesign -d --entitlements - --xml "$app" 2>/dev/null)"
[[ "$entitlements" != *get-task-allow* ]] || fail "The app has the get-task-allow entitlement."
[[ "$(plutil -extract SUPublicEDKey raw -o - "$info")" == "$public_key" ]] || fail "The app's SUPublicEDKey isn't SPARKLE_PUBLIC_ED_KEY."
[[ "$(plutil -extract SUFeedURL raw -o - "$info")" == "$feed_url" ]] || fail "The app's SUFeedURL isn't $feed_url."

if ! $ad_hoc; then
	[[ "$signature" =~ flags=0x[0-9a-f]+\([a-z,-]*runtime ]] || fail "The app isn't signed with the hardened runtime."
	[[ "$signature" == *"TeamIdentifier=$team"* ]] || fail "The app isn't signed by team $team."
fi

# MARK: - Notarize the app

if ! $ad_hoc; then
	step "Notarizing the app"
	ditto -c -k --keepParent "$app" "$output/$APP_NAME.zip"
	notarize "$output/$APP_NAME.zip" "$output/notarize-app.json"
	xcrun stapler staple "$app"
	xcrun stapler validate "$app"
	spctl --assess --type execute --verbose=4 "$app"
	rm "$output/$APP_NAME.zip"
fi

# MARK: - Disk image

step "Building the disk image"
make_dmg "$app" "$dmg" "$output"

if $ad_hoc; then
	codesign --sign - "$dmg"
	codesign --verify --verbose=2 "$dmg"
else
	codesign --sign "$identity" --timestamp "$dmg"
	codesign --verify --verbose=2 "$dmg"

	step "Notarizing the disk image"
	notarize "$dmg" "$output/notarize-dmg.json"
	xcrun stapler staple "$dmg"
	xcrun stapler validate "$dmg"
	spctl --assess --type open --context context:primary-signature --verbose=4 "$dmg"
fi

# MARK: - Sparkle

step "Signing the update and generating the appcast"
mkdir -p "$updates_dir"
[[ ! -e "$updates_dir/$dmg_name" ]] || fail "$updates_dir/$dmg_name exists; remove it if it was never published, or raise MARKETING_VERSION."
cp "$dmg" "$updates_dir/$dmg_name"

# The version's CHANGELOG.md section becomes the update's release notes.
awk -v version="$version" '
	/^## / { if (found) exit; found = index($0, "[" version "]") || $2 == version; next }
	found
' "$ROOT/CHANGELOG.md" >"$updates_dir/${dmg_name%.dmg}.md"
[[ -s "$updates_dir/${dmg_name%.dmg}.md" ]] || rm "$updates_dir/${dmg_name%.dmg}.md"

"$sparkle_bin/sign_update" --account "$sparkle_account" "$updates_dir/$dmg_name"

download_prefix="${download_prefix:-${feed_url%/*}/}"
"$sparkle_bin/generate_appcast" --account "$sparkle_account" --download-url-prefix "$download_prefix" \
	--embed-release-notes --link "https://globalping.io" "$updates_dir"

printf '\nRelease %s (build %s) is ready:\n' "$version" "$build_number"
echo "  Disk image: ${dmg#"$ROOT/"}"
echo "  Upload $dmg_name (and any new .delta files) from ${updates_dir#"$ROOT/"} to $download_prefix,"
echo "  then appcast.xml to $feed_url. Upload the appcast last."

if $ad_hoc; then
	echo "Not signed with Developer ID and not notarized: macOS asks people to approve it the first time they open it."
fi
