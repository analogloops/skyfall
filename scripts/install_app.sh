#!/usr/bin/env bash
# Build (unless --skip-build) and install build/Skyfall.app into /Applications
# while verifying that the code-signing designated requirement stays stable so
# macOS TCC permissions (Accessibility / System & App Protection Override,
# Screen Recording, Input Monitoring, Microphone) persist across reinstalls.
#
#   scripts/install_app.sh [--skip-build] [--no-launch] [--allow-adhoc] [--dest /Applications]
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
# shellcheck source=config/app.env
source "$root/config/app.env"

src="$root/build/$APP_NAME.app"
dest_dir="/Applications"
skip_build=0
launch=1
allow_adhoc=0

while [[ $# -gt 0 ]]; do
	case "$1" in
	--skip-build) skip_build=1; shift ;;
	--no-launch) launch=0; shift ;;
	--allow-adhoc) allow_adhoc=1; shift ;;
	--dest) dest_dir="$2"; shift 2 ;;
	-h|--help)
		sed -n '2,8p' "$0" | sed 's/^# \{0,1\}//'
		exit 0
		;;
	*) echo "unknown option: $1" >&2; exit 2 ;;
	esac
done

dest="$dest_dir/$APP_NAME.app"

if [[ $skip_build -eq 0 ]]; then
	"$root/scripts/build_app.sh" --release
fi

[[ -d "$src" ]] || {
	echo "missing $src — run scripts/build_app.sh --release first" >&2
	exit 1
}

designated_req() {
	codesign -dr - "$1" 2>&1 | sed -n 's/^designated => //p'
}

new_req="$(designated_req "$src")"
if [[ -z "$new_req" ]]; then
	echo "error: could not read designated requirement of $src" >&2
	exit 1
fi

if [[ "$new_req" == cdhash* && $allow_adhoc -eq 0 ]]; then
	echo "error: $src is ad-hoc signed ($new_req); macOS would reset privacy grants on reinstall." >&2
	echo "       Run scripts/setup_local_codesign.sh or set SIGN_IDENTITY, or pass --allow-adhoc." >&2
	exit 1
fi

if [[ -d "$dest" ]]; then
	old_req="$(designated_req "$dest" || true)"
	if [[ "$old_req" == "$new_req" ]]; then
		echo "==> designated requirement unchanged — macOS privacy grants will persist"
	else
		echo "==> WARNING: designated requirement changed!" >&2
		echo "    old: ${old_req:-<none>}" >&2
		echo "    new: $new_req" >&2
		echo "    macOS will require removing and re-adding $APP_NAME in System Settings > Privacy & Security." >&2
	fi
fi

# Quit the running menu-bar app cleanly before replacing the bundle (leave any
# --mcp helper processes alone; MCP clients reconnect over the socket).
if pgrep -f "$dest/Contents/MacOS/$APP_NAME$" >/dev/null 2>&1; then
	echo "==> quitting running $APP_NAME"
	osascript -e "tell application \"$dest\" to quit" >/dev/null 2>&1 || true
	for _ in $(seq 1 30); do
		pgrep -f "$dest/Contents/MacOS/$APP_NAME$" >/dev/null 2>&1 || break
		sleep 0.2
	done
	if pgrep -f "$dest/Contents/MacOS/$APP_NAME$" >/dev/null 2>&1; then
		pkill -f "$dest/Contents/MacOS/$APP_NAME$" || true
		sleep 0.5
	fi
fi

echo "==> installing $src -> $dest"
rm -rf "$dest"
ditto "$src" "$dest"

echo "==> verifying signature on $dest"
codesign --verify --deep --strict --verbose=1 "$dest"

if [[ $launch -eq 1 ]]; then
	echo "==> launching $dest"
	open -a "$dest"
fi
