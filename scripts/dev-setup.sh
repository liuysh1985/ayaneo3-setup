#!/usr/bin/env bash
# Prepare a machine for Decky plugin development on this repo.
# Runs on macOS (brew) and on the Ayaneo 3 running Anatase (pacman), so the same
# script bootstraps the mac now and the handheld later once the code moves there.
#
#   scripts/dev-setup.sh [--check] [--yes] [--with-cli] [--cn] [--plugin NAME] [-h]
#
#   --check      only report what is missing; install nothing (exit 1 if incomplete)
#   --yes        install without prompting
#   --with-cli   also download the decky CLI into the plugin's cli/ dir (needs Docker to use)
#   --cn         install pnpm through the npmmirror registry instead of the default one
#   --plugin     limit --with-cli to one plugin under decky-modules/
#
# An existing HTTPS_PROXY/https_proxy in the environment is honoured as-is.

set -euo pipefail
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/common.sh"

CHECK_ONLY=0
ASSUME_YES=0
WITH_CLI=0
USE_CN_MIRROR=0
ONLY_PLUGIN=""

while [[ $# -gt 0 ]]; do
	case "$1" in
	--check) CHECK_ONLY=1 ;;
	--yes | -y) ASSUME_YES=1 ;;
	--with-cli) WITH_CLI=1 ;;
	--cn) USE_CN_MIRROR=1 ;;
	--plugin)
		if [[ $# -lt 2 ]]; then die "--plugin needs a name"; fi
		ONLY_PLUGIN="$2"
		shift
		;;
	-h | --help) sed -n '3,16p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
	*) die "unknown argument: $1 (see --help)" ;;
	esac
	shift
done

KERNEL="$(os_kernel)"
ARCH="$(arch_name)"
detect_pkg_manager

MISSING=() # required, will be installed
OPTIONAL=()

say_need() { MISSING+=("$1"); }

confirm_install() {
	if [[ $CHECK_ONLY -eq 1 || $ASSUME_YES -eq 1 ]]; then
		return 0
	fi
	printf '\nInstall: %s? [Y/n] ' "${MISSING[*]}"
	read -r reply
	if [[ -z "$reply" || "$reply" =~ ^[Yy] ]]; then
		return 0
	fi
	return 1
}

# --- 1. base tools -------------------------------------------------------------
step "Checking base tools ($KERNEL/$ARCH, package manager: ${PKG:-none})"
if [[ -z "$PKG" ]]; then
	die "no package manager found. Install brew (macOS) or use pacman (Anatase), then re-run."
fi
for t in git curl tar rsync zip; do
	if have "$t"; then
		log "    $t ok"
	else
		say_need "$t"
	fi
done
# Decky's own deploy tasks extract plugin zips on the device with bsdtar.
if have bsdtar; then
	log "    bsdtar ok"
else
	warn "bsdtar not found; only needed to deploy zips (provided by libarchive on Arch)."
	OPTIONAL+=("bsdtar")
fi

# --- 2. Node.js ----------------------------------------------------------------
step "Checking Node.js"
if have node; then
	node_version="$(node -p 'process.versions.node')"
	node_major="$(cut -d. -f1 <<<"$node_version")"
	node_minor="$(cut -d. -f2 <<<"$node_version")"
	if [[ $node_major -lt 16 || ($node_major -eq 16 && $node_minor -lt 14) ]]; then
		die "Node $node_version is too old; the Decky template needs >= 16.14. Upgrade it and re-run."
	fi
	log "    node $node_version"
	if [[ $node_major -lt 20 ]]; then
		warn "Node $node_version works, but 20+ is recommended."
	fi
	if ! have npm; then
		say_need npm
	fi
else
	if [[ "$KERNEL" == macos ]]; then
		say_need node
	else
		say_need nodejs
	fi
	say_need npm
fi

# --- 3. pnpm, pinned to the major Decky CI expects ------------------------------
step "Checking pnpm (must be v$PNPM_MAJOR)"
if have pnpm; then
	pnpm_version="$(pnpm --version)"
	if [[ "$(cut -d. -f1 <<<"$pnpm_version")" != "$PNPM_MAJOR" ]]; then
		warn "pnpm $pnpm_version is not v$PNPM_MAJOR; plugin-store CI requires v$PNPM_MAJOR."
		say_need "pnpm@$PNPM_MAJOR"
	else
		log "    pnpm $pnpm_version"
	fi
else
	say_need "pnpm@$PNPM_MAJOR"
fi

# --- 4. Docker (optional; only for the --decky-cli build path) -------------------
step "Checking Docker (optional)"
if ! have docker; then
	OPTIONAL+=("docker")
	note "not installed. Only needed for 'ci-build.sh --decky-cli'; the default local build does not use it."
elif ! docker info >/dev/null 2>&1; then
	warn "docker is installed but the daemon is unreachable; start it before using --decky-cli."
else
	log "    docker daemon reachable"
fi

# --- 5. ssh key for talking to the handheld -------------------------------------
step "Checking ssh key"
if [[ -f "$HOME/.ssh/id_ed25519" || -f "$HOME/.ssh/id_rsa" ]]; then
	log "    an ssh key already exists in ~/.ssh"
else
	say_need "ssh-key"
fi

# --- act on what is missing -----------------------------------------------------
if [[ ${#MISSING[@]} -gt 0 ]]; then
	step "Missing: ${MISSING[*]}"
	if [[ $CHECK_ONLY -eq 1 ]]; then
		err "--check: ${#MISSING[@]} required item(s) missing (listed above)."
		exit 1
	fi
	if ! confirm_install; then
		die "refused; nothing was installed."
	fi

	for item in "${MISSING[@]}"; do
		case "$item" in
		ssh-key)
			mkdir -p "$HOME/.ssh"
			chmod 700 "$HOME/.ssh"
			ssh-keygen -t ed25519 -N '' -f "$HOME/.ssh/id_ed25519" -C "$(whoami)@$(hostname)" >/dev/null
			log "    created ~/.ssh/id_ed25519"
			;;
		pnpm@*)
			# Always through npm, never brew: brew's pnpm tracks a newer major than Decky CI wants.
			if [[ $USE_CN_MIRROR -eq 1 ]]; then
				registry_args=(--registry=https://registry.npmmirror.com)
			else
				registry_args=()
			fi
			npm_prefix="$(npm prefix -g)/lib/node_modules"
			if [[ -w "$npm_prefix" ]]; then
				npm install -g ${registry_args[@]+"${registry_args[@]}"} "pnpm@$PNPM_MAJOR"
			else
				log "    npm global prefix is not writable, using sudo"
				sudo npm install -g ${registry_args[@]+"${registry_args[@]}"} "pnpm@$PNPM_MAJOR"
			fi
			;;
		node) pkg_install node ;;
		nodejs)
			pkg_install nodejs
			pkg_install npm
			;;
		npm)
			if [[ "$KERNEL" != macos ]]; then
				pkg_install npm
			fi
			;;
		*) pkg_install "$item" ;;
		esac
	done
else
	if [[ $CHECK_ONLY -eq 1 ]]; then
		step "Environment complete"
	else
		step "Nothing to install"
	fi
fi

# --- 6. optional: decky CLI ------------------------------------------------------
if [[ $WITH_CLI -eq 1 ]]; then
	step "Installing the decky CLI (builds store-shaped zips; requires Docker)"
	if ! have docker; then
		warn "the decky CLI cannot build without Docker."
	fi
	case "$KERNEL/$ARCH" in
	macos/arm64) cli_binary=decky-macOS-arm64 ;;
	macos/x86_64) cli_binary=decky-macOS-x86_64 ;;
	linux/arm64) cli_binary=decky-linux-aarch64 ;;
	linux/x86_64) cli_binary=decky-linux-x86_64 ;;
	esac
	cli_url="https://github.com/SteamDeckHomebrew/cli/releases/latest/download/$cli_binary"

	if [[ -n "$ONLY_PLUGIN" ]]; then
		plugin_list=("$MODULES_DIR/$ONLY_PLUGIN")
		if [[ ! -d "${plugin_list[0]}" ]]; then
			die "no such plugin: ${plugin_list[0]}"
		fi
	else
		plugin_list=()
		while IFS= read -r p; do
			plugin_list+=("$p")
		done < <(list_plugins)
	fi
	if [[ ${#plugin_list[@]} -eq 0 ]]; then
		die "no plugins found under $MODULES_DIR"
	fi

	for p in "${plugin_list[@]}"; do
		pname="$(basename "$p")"
		if [[ -x "$p/cli/decky" ]]; then
			note "$pname: cli/decky already present"
			continue
		fi
		if [[ $CHECK_ONLY -eq 1 ]]; then
			warn "$pname: cli/decky missing"
			continue
		fi
		mkdir -p "$p/cli"
		curl -fL -o "$p/cli/decky" "$cli_url"
		chmod +x "$p/cli/decky"
		if have xattr; then
			# Gatekeeper would block a downloaded binary on macOS.
			xattr -d com.apple.quarantine "$p/cli/decky" 2>/dev/null || true
		fi
		log "    $pname: cli/decky installed"
	done
fi

# --- next steps ------------------------------------------------------------------
step "Next steps"
log "    1. cd decky-modules/<plugin> && pnpm install"
log "    2. scripts/ci-build.sh          (typecheck + build + package a zip)"
log "    3. Deploy to the handheld: see decky-modules/<plugin>/README.md"
if on_handheld; then
	note "On the handheld: enable sshd for remote deploys -> sudo systemctl enable --now sshd"
else
	note "On a mac: copy your key over -> ssh-copy-id <user>@<handheld-address>"
fi
note "Behind a proxy: export HTTPS_PROXY=http://host:port before running these scripts."
