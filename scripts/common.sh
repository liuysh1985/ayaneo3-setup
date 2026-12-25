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
PLUGINS_DIR="$REPO_ROOT/decky-plugins"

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

# Prints a script's leading comment block as its usage text, minus the shebang.
# Keeps the header comment the single source of truth, so usage cannot drift.
usage_from_header() {
	awk 'NR == 1 { next } /^#/ { sub(/^# ?/, ""); print; next } { exit }' "$1"
}

# --- container engine ------------------------------------------------------------
# The decky CLI has no Docker SDK: src/container_engine.rs shells out to
# `<engine> build` / `<engine> run` and the engine is chosen with `-e/--engine <name>`.
# Nothing here speaks the Docker API, so podman needs neither podman.socket nor
# DOCKER_HOST, and rootless podman works as-is. The CLI's own availability test is
# `<engine> ps`, so that is the test used below (not `docker info`).
CONTAINER_CLI=""
CONTAINER_REASON=""

# Picks docker or podman into CONTAINER_CLI; returns 1 with CONTAINER_REASON set.
# The first engine that answers `ps` wins. DECKY_CONTAINER_ENGINE forces one and then
# must work, so a CI job can never change engines by accident.
detect_container_engine() {
	CONTAINER_CLI=""
	CONTAINER_REASON=""

	if [[ -n "${DECKY_CONTAINER_ENGINE:-}" ]]; then
		if [[ "$DECKY_CONTAINER_ENGINE" != docker && "$DECKY_CONTAINER_ENGINE" != podman ]]; then
			CONTAINER_REASON="DECKY_CONTAINER_ENGINE must be docker or podman, got '$DECKY_CONTAINER_ENGINE'"
			return 1
		fi
		if ! have "$DECKY_CONTAINER_ENGINE"; then
			CONTAINER_REASON="DECKY_CONTAINER_ENGINE=$DECKY_CONTAINER_ENGINE, but that program is not on PATH"
			return 1
		fi
		if ! "$DECKY_CONTAINER_ENGINE" ps >/dev/null 2>&1; then
			CONTAINER_REASON="DECKY_CONTAINER_ENGINE=$DECKY_CONTAINER_ENGINE, but '$DECKY_CONTAINER_ENGINE ps' failed"
			return 1
		fi
		CONTAINER_CLI="$DECKY_CONTAINER_ENGINE"
		return 0
	fi

	if have docker && docker ps >/dev/null 2>&1; then
		CONTAINER_CLI=docker
		return 0
	fi
	if have podman && podman ps >/dev/null 2>&1; then
		CONTAINER_CLI=podman
		return 0
	fi

	if have docker && have podman; then
		CONTAINER_REASON="docker and podman are both installed, but neither answers 'ps'"
	elif have docker; then
		CONTAINER_REASON="docker is installed but 'docker ps' fails; is the daemon running?"
	elif have podman; then
		CONTAINER_REASON="podman is installed but 'podman ps' fails"
	else
		CONTAINER_REASON="neither docker nor podman is installed"
	fi
	return 1
}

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
# spaces, so artifacts do the same: "Ayaneo3 System Management" -> "Ayaneo3-System-Management".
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

# One line per plugin directory under decky-plugins/, identified by having a plugin.json.
list_plugins() {
	for _dir in "$PLUGINS_DIR"/*/; do
		if [[ -f "${_dir}plugin.json" ]]; then
			printf '%s\n' "${_dir%/}"
		fi
	done
}
