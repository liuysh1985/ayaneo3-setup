#!/usr/bin/env bash
# Shared helpers for the scripts in this directory.
# Sourced, not executed.
#
# Portability rules. The shebang resolves through `env`, so this normally runs on bash 5.x
# on both the mac and Anatase, but the code stays bash 3.2-compatible because macOS still
# ships /bin/bash 3.2 and that copy cannot be replaced (SIP):
#   - array expansions are guarded with ${arr[@]+"${arr[@]}"} (empty arrays are
#     "unbound" under bash 3.2 + set -u)
#   - no GNU-only find flags (-printf, -quit); BSD find is what macOS has
#   - decisions are made with if/fi, never `[[ ... ]] && cmd`, so a false test can
#     never leak a non-zero status into `set -e`
#   - nothing pipes into an early-exiting consumer (`grep -q`, `head`): the producer takes
#     a SIGPIPE and pipefail reports failure even when the data was found. Capture output
#     into a variable and match with a here-string instead.

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
MODULES_DIR="$REPO_ROOT/decky-modules"

# Decky's own build/deploy pipeline expects pnpm v9; other majors break store CI.
PNPM_MAJOR=9

if [[ -t 2 ]]; then
	C_RED=$'\033[31m'; C_YEL=$'\033[33m'; C_GRN=$'\033[32m'; C_DIM=$'\033[2m'; C_OFF=$'\033[0m'
else
	C_RED=""; C_YEL=""; C_GRN=""; C_DIM=""; C_OFF=""
fi

log()  { printf '%s\n' "$*"; }
step() { printf '\n%s==> %s%s\n' "$C_GRN" "$*" "$C_OFF"; }
note() { printf '    %s%s%s\n' "$C_DIM" "$*" "$C_OFF"; }
warn() { printf '%swarn:%s %s\n' "$C_YEL" "$C_OFF" "$*" >&2; }
err()  { printf '%serror:%s %s\n' "$C_RED" "$C_OFF" "$*" >&2; }
die()  { err "$*"; exit 1; }

have() { command -v "$1" >/dev/null 2>&1; }

os_kernel() {
	case "$(uname -s)" in
	Darwin) echo macos ;;
	Linux)  echo linux ;;
	*)      die "unsupported OS: $(uname -s)" ;;
	esac
}

# arm64 | x86_64, normalising macOS and Arch naming.
arch_name() {
	case "$(uname -m)" in
	arm64 | aarch64) echo arm64 ;;
	x86_64 | amd64)  echo x86_64 ;;
	*)               die "unsupported architecture: $(uname -m)" ;;
	esac
}

# Sets PKG to the detected package manager, or empty.
detect_pkg_manager() {
	PKG=""
	if have brew; then
		PKG=brew
	elif have pacman; then
		PKG=pacman
	fi
}

pkg_install() {
	if [[ -z "$PKG" ]]; then
		die "no package manager found (expected brew or pacman)."
	fi
	case "$PKG" in
	brew) brew install "$@" ;;
	pacman) sudo pacman -Sy --needed --noconfirm "$@" ;;
	esac
}

# True when running on the handheld itself (Anatase/Arch) rather than a mac.
on_handheld() { [[ "$(os_kernel)" == linux ]]; }

# Read a JSON field: json_field <file> <key...>. node is a hard requirement here.
json_field() {
	node -e '
		const fs = require("fs");
		const [file, ...path] = process.argv.slice(1);
		let v = JSON.parse(fs.readFileSync(file, "utf8"));
		for (const k of path) { v = v[k]; }
		if (v === undefined) { process.exit(3); }
		process.stdout.write(String(v));
	' "$@"
}

# Decky derives plugin directory names from the display name and its own tasks strip
# spaces, so artifacts do the same: "System Management" -> "System-Management".
sanitize_name() { printf '%s' "$1" | tr ' ' '-'; }

# True if dir holds at least one (non-hidden) file, optionally excluding one name.
# Uses globs rather than `find | head`: head exits as soon as it has a line, which
# SIGPIPEs find, and pipefail then turns that into a bogus failure.
has_files() {
	_dir="$1"
	_excl="${2:-}"
	if [[ ! -d "$_dir" ]]; then
		return 1
	fi
	for _f in "$_dir"/*; do
		if [[ ! -f "$_f" ]]; then
			continue
		fi
		if [[ -n "$_excl" ]] && [[ "$(basename "$_f")" == "$_excl" ]]; then
			continue
		fi
		return 0
	done
	return 1
}

# One line per plugin directory under decky-modules/, identified by having a plugin.json.
list_plugins() {
	for _dir in "$MODULES_DIR"/*/; do
		if [[ -f "${_dir}plugin.json" ]]; then
			printf '%s\n' "${_dir%/}"
		fi
	done
}
