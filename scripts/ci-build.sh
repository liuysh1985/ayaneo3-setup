#!/usr/bin/env bash
# Local CI for the Decky plugins in this repo: what the plugin-store pipeline would do,
# run on your own machine (macOS or the Ayaneo 3 under Anatase).
#
#   scripts/ci-build.sh [--plugin NAME] [--all] [--clean] [--skip-install] [--decky-cli] [-h]
#
#   --plugin        build one plugin under decky-modules/
#   --all           build every plugin found (the default when no --plugin is given)
#   --clean         remove dist/ and out/ before building
#   --skip-install  reuse node_modules (still fails if they are absent)
#   --decky-cli     package with the decky CLI in a container instead of the local packager
#
# Environment:
#   DECKY_CONTAINER_ENGINE  force "docker" or "podman" for --decky-cli; by default the
#                           first engine that answers 'ps' is used. podman needs no
#                           podman.socket, because the CLI shells out to the engine.
#   DECKY_PYTHON_VERSION    CPython the loader bundles (e.g. 3.14), plus
#   DECKY_PYTHON_PLATFORM   a wheel platform tag (e.g. manylinux_2_28_x86_64), force
#                           linux wheels for binary deps in py_modules/. Both must be
#                           set together. Pure-Python pins need neither.
#
# Artifacts land in decky-modules/<plugin>/out/, which is git-ignored. The exit status is
# non-zero if any plugin fails to build, package, or pass the artifact layout check.

set -euo pipefail
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/common.sh"

ONLY_PLUGIN=""
DO_CLEAN=0
SKIP_INSTALL=0
USE_DECKY_CLI=0

while [[ $# -gt 0 ]]; do
	case "$1" in
	--plugin)
		if [[ $# -lt 2 ]]; then die "--plugin needs a name"; fi
		ONLY_PLUGIN="$2"
		shift
		;;
	--all) ONLY_PLUGIN="" ;;
	--clean) DO_CLEAN=1 ;;
	--skip-install) SKIP_INSTALL=1 ;;
	--decky-cli) USE_DECKY_CLI=1 ;;
	-h | --help) usage_from_header "${BASH_SOURCE[0]}"; exit 0 ;;
	*) die "unknown argument: $1 (see --help)" ;;
	esac
	shift
done

have pnpm || die "pnpm not found. Run scripts/dev-setup.sh first."
have node || die "node not found. Run scripts/dev-setup.sh first."
have zip || die "zip not found; it is needed to produce the store-shaped artifact."

# Lists entry names in a zip, with whichever tool is available.
zip_list() {
	if have unzip; then
		unzip -Z1 "$1"
	elif have bsdtar; then
		bsdtar -tf "$1"
	else
		die "neither unzip nor bsdtar is available to verify $1"
	fi
}

# --- vendored python deps ---------------------------------------------------------
# Decky appends <plugin_dir>/py_modules to the backend's sys.path, so libraries ship
# inside the plugin; py_modules/requirements.txt (tracked) is the only inflow.

req_has_entries() {
	_req="$1/py_modules/requirements.txt"
	if [[ ! -f "$_req" ]]; then
		return 1
	fi
	# True when at least one non-comment, non-blank line exists.
	grep -Eqv '^[[:space:]]*(#|$)' "$_req"
}

# True when py_modules/ holds installed payload, not just the requirements file.
py_has_payload() {
	for _f in "$1"/*; do
		if [[ -e "$_f" ]] && [[ "$(basename "$_f")" != requirements.txt ]]; then
			return 0
		fi
	done
	return 1
}

# Installs py_modules/requirements.txt into py_modules/ for the plugin. No-op when
# the file pins nothing. Uses a throwaway venv because both brew's python and Arch's
# system python are marked externally-managed (PEP 668) and refuse pip installs.
install_py_deps() {
	_plugin="$1"
	if ! req_has_entries "$_plugin"; then
		note "    no python deps pinned"
		return 0
	fi

	_pip_args=()
	if [[ -n "${DECKY_PYTHON_VERSION:-}" || -n "${DECKY_PYTHON_PLATFORM:-}" ]]; then
		# Half a target is worse than none: pip would mix the host interpreter in.
		if [[ -z "${DECKY_PYTHON_VERSION:-}" || -z "${DECKY_PYTHON_PLATFORM:-}" ]]; then
			die "set both DECKY_PYTHON_VERSION and DECKY_PYTHON_PLATFORM, or neither"
		fi
		# pip wants the dotted version stripped: "3.14" -> "314".
		_pip_args=(--only-binary=:all:
			--python-version "$(printf '%s' "$DECKY_PYTHON_VERSION" | tr -d '.')"
			--platform "$DECKY_PYTHON_PLATFORM")
		note "    targeting cp$(printf '%s' "$DECKY_PYTHON_VERSION" | tr -d '.') / $DECKY_PYTHON_PLATFORM"
	fi

	have python3 || die "python3 not found; it is needed to vendor py_modules deps"
	_tmp="$(mktemp -d)"
	if ! python3 -m venv "$_tmp/venv"; then
		rm -rf "$_tmp"
		die "python3 -m venv failed"
	fi
	# --no-compile: keep host-versioned __pycache__ out of the zip.
	if ! "$_tmp/venv/bin/python" -m pip install --quiet --no-compile --upgrade \
		--target "$_plugin/py_modules" ${_pip_args[@]+"${_pip_args[@]}"} \
		-r "$_plugin/py_modules/requirements.txt"; then
		rm -rf "$_tmp"
		return 1
	fi
	rm -rf "$_tmp"
}

plugin_list=()
if [[ -n "$ONLY_PLUGIN" ]]; then
	plugin_list=("$MODULES_DIR/$ONLY_PLUGIN")
	if [[ ! -f "${plugin_list[0]}/plugin.json" ]]; then
		die "no plugin.json in ${plugin_list[0]}"
	fi
else
	while IFS= read -r p; do
		plugin_list+=("$p")
	done < <(list_plugins)
fi
if [[ ${#plugin_list[@]} -eq 0 ]]; then
	die "no plugins found under $MODULES_DIR"
fi

BUILT=()
FAILED=()

# Assembles the layout the plugin store expects from a built plugin directory.
# Everything lives under one top-level directory named after the plugin.
package_local() {
	_plugin="$1"
	_pkg_name="$2"
	_version="$3"

	_stage="$(mktemp -d)"
	_root="$_stage/$_pkg_name"
	mkdir -p "$_root"

	cp -R "$_plugin/dist" "$_root/"
	for f in main.py plugin.json package.json README.md LICENSE; do
		if [[ -f "$_plugin/$f" ]]; then
			cp "$_plugin/$f" "$_root/"
		fi
	done

	# defaults/ contents ship at the plugin's root, per the template's packaging rules
	# (repo "defaults/themes" -> zip "themes"). defaults.txt is the template's own note.
	if has_files "$_plugin/defaults" "defaults.txt"; then
		cp -R "$_plugin/defaults/." "$_root/"
		rm -f "$_root/defaults.txt"
	fi

	# Vendored python deps ship as-is: Decky appends <plugin_dir>/py_modules to the
	# backend's sys.path (decky_loader/plugin/sandboxed_plugin.py).
	if has_files "$_plugin/py_modules"; then
		cp -R "$_plugin/py_modules" "$_root/"
	fi

	# Native backend binaries must be built into backend/out and ship as bin/.
	if has_files "$_plugin/backend/out"; then
		mkdir -p "$_root/bin"
		cp -R "$_plugin/backend/out/." "$_root/bin/"
	fi

	mkdir -p "$_plugin/out"
	(cd "$_stage" && zip -qrX "$_plugin/out/$_pkg_name-v$_version.zip" "$_pkg_name")
	rm -rf "$_stage"
}

for plugin in "${plugin_list[@]}"; do
	name="$(basename "$plugin")"
	display="$(json_field "$plugin/plugin.json" name)"
	version="$(json_field "$plugin/package.json" version)"
	pkg_name="$(sanitize_name "$display")"
	artifact="$plugin/out/$pkg_name-v$version.zip"

	step "[$name] v$version"
	cd "$plugin"

	if [[ $DO_CLEAN -eq 1 ]]; then
		log "    [1/6] cleaning dist/, out/ and vendored py_modules/"
		rm -rf dist out
		if [[ -d py_modules ]]; then
			# Keep the tracked requirements file and dotfiles (.keep); drop only what
			# pip installed.
			find py_modules -mindepth 1 -maxdepth 1 ! -name requirements.txt \
				! -name '.*' -exec rm -rf {} +
		fi
	else
		log "    [1/6] clean skipped (pass --clean)"
	fi

	if [[ $SKIP_INSTALL -eq 1 ]]; then
		if [[ ! -d node_modules ]]; then
			err "node_modules is missing; drop --skip-install"
			FAILED+=("$name")
			continue
		fi
		if req_has_entries "$plugin" && ! py_has_payload "$plugin/py_modules"; then
			err "python deps are pinned but py_modules/ is not filled; drop --skip-install"
			FAILED+=("$name")
			continue
		fi
		log "    [2/6] install skipped"
	else
		# --frozen-lockfile is what CI uses: it fails if package.json drifted from the lockfile.
		log "    [2/6] pnpm install --frozen-lockfile"
		if ! pnpm install --frozen-lockfile; then
			err "install failed (lockfile drift?)"
			FAILED+=("$name")
			continue
		fi
	fi

	# Backend deps are vendored into py_modules/, the only way code reaches the
	# device's sys.path (the handheld has no usable python of its own; see README).
	log "    [3/6] python deps -> py_modules/"
	if ! install_py_deps "$plugin"; then
		err "pip install of py_modules/requirements.txt failed"
		FAILED+=("$name")
		continue
	fi

	# rollup only warns about type errors and still exits 0, so this gate is not optional.
	log "    [4/6] typecheck"
	if ! pnpm run typecheck; then
		err "typecheck failed"
		FAILED+=("$name")
		continue
	fi

	log "    [5/6] build"
	if ! pnpm run build; then
		err "build failed"
		FAILED+=("$name")
		continue
	fi
	if [[ ! -f dist/index.js ]]; then
		err "build produced no dist/index.js"
		FAILED+=("$name")
		continue
	fi

	log "    [6/6] package"
	if [[ $USE_DECKY_CLI -eq 1 ]]; then
		if [[ ! -x cli/decky ]]; then
			err "cli/decky missing; run scripts/dev-setup.sh --with-cli"
			FAILED+=("$name")
			continue
		fi
		if ! detect_container_engine; then
			err "$CONTAINER_REASON (install one, or drop --decky-cli to use the local packager)"
			FAILED+=("$name")
			continue
		fi
		log "    engine: $CONTAINER_CLI"
		# --engine is explicit because the CLI defaults to docker; --output-path keeps the
		# zip inside the plugin even if the CLI's default ever changes.
		if ! cli/decky plugin build --engine "$CONTAINER_CLI" --output-path "$plugin/out" "$plugin"; then
			err "decky CLI build failed"
			FAILED+=("$name")
			continue
		fi
		built=""
		for z in "$plugin"/out/*.zip; do
			if [[ -f "$z" ]]; then
				built="$z"
				break
			fi
		done
		if [[ -z "$built" ]]; then
			err "decky CLI produced no zip in out/"
			FAILED+=("$name")
			continue
		fi
		artifact="$built"
	else
		package_local "$plugin" "$pkg_name" "$version"
	fi

	log "    artifact: ${artifact#"$REPO_ROOT/"}"

	# The listing is captured once: piping zip_list into `grep -q` would let grep exit at
	# the first match, SIGPIPE the listing command, and make pipefail report a false miss.
	entries="$(zip_list "$artifact")"
	first_line="${entries%%$'\n'*}"

	# Decky unpacks the zip into a directory named after the plugin, but each packager picks
	# its own name: the local one uses "Ayaneo3-System-Management", the decky CLI uses the
	# raw plugin.json name ("Ayaneo3 System Management"). So read the root from the zip, never assume it.
	top="${first_line%%/*}"
	if [[ "$first_line" != */* || -z "$top" ]]; then
		err "$artifact has no single top-level directory; Decky cannot install it"
		FAILED+=("$name")
		continue
	fi
	log "    artifact root: $top"

	missing=()
	for req in "$top/dist/index.js" "$top/plugin.json" "$top/package.json"; do
		if ! grep -qx -- "$req" <<<"$entries"; then
			missing+=("$req")
		fi
	done
	if [[ -f "$plugin/main.py" ]] && ! grep -qx -- "$top/main.py" <<<"$entries"; then
		missing+=("$top/main.py")
	fi
	if [[ ${#missing[@]} -gt 0 ]]; then
		err "artifact is missing: ${missing[*]}"
		FAILED+=("$name")
		continue
	fi

	# README and LICENSE are needed for store submission. The local packager always ships
	# them, so a miss there is an error. The decky CLI decides its own copies and cannot be
	# exercised from this machine, so for its zips a miss is only a warning.
	if [[ $USE_DECKY_CLI -eq 0 ]]; then
		docs_missing=()
		for req in "$top/README.md" "$top/LICENSE"; do
			if ! grep -qx -- "$req" <<<"$entries"; then
				docs_missing+=("$req")
			fi
		done
		if [[ ${#docs_missing[@]} -gt 0 ]]; then
			err "artifact is missing: ${docs_missing[*]}"
			FAILED+=("$name")
			continue
		fi
	else
		for req in "$top/README.md" "$top/LICENSE"; do
			if ! grep -qx -- "$req" <<<"$entries"; then
				warn "decky CLI zip has no ${req##*/}; add it before store submission"
			fi
		done
	fi

	# When deps are pinned, the zip must carry the payload, not just the requirements
	# file. Same capture-then-match style as above; scanning "$entries" avoids SIGPIPE.
	if req_has_entries "$plugin"; then
		py_payload=""
		while IFS= read -r entry; do
			rel="${entry#"$top"/py_modules/}"
			if [[ "$rel" != "$entry" ]] && [[ -n "$rel" ]] && [[ "$rel" != requirements.txt ]]; then
				py_payload=1
				break
			fi
		done <<<"$entries"
		if [[ -z "$py_payload" ]]; then
			err "py_modules/requirements.txt pins deps but the artifact ships no py_modules payload"
			FAILED+=("$name")
			continue
		fi
	fi

	entry_count="$(grep -c . <<<"$entries")"
	log "    layout ok ($entry_count entries)"
	BUILT+=("${artifact#"$REPO_ROOT/"}")
done

step "Summary"
if [[ ${#BUILT[@]} -gt 0 ]]; then
	for b in "${BUILT[@]}"; do
		log "    built: $b"
	done
fi
if [[ ${#FAILED[@]} -gt 0 ]]; then
	err "failed: ${FAILED[*]}"
	exit 1
fi
log "    ${#BUILT[@]} plugin(s) built and verified."
