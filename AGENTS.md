# AGENTS.md

## Project Overview

A reproducible setup guide for turning an Ayaneo 3 handheld PC into a versatile
device (gaming + development). The repo is mostly documentation: curated, minimal
shell snippets that are re-run whenever the handheld is flashed from scratch.
It also holds Decky Loader plugins under `decky-plugins/`.

The repo root has no build system — the top-level docs are the deliverable. Each
plugin under `decky-plugins/` is a self-contained pnpm project with its own
build; see [Decky Plugins](#decky-plugins). Do not add tooling to the repo root
unless explicitly asked.

## Repository Layout

```
README.md              # One-line project description
os-anatase-setup.md    # OS choice + base system setup
gaming.md              # Decky Loader, emulators, remote play, tools
development.md         # Developer tooling on the handheld
decky-plugins/         # One directory per Decky plugin
  ayaneo3-system-management/   # Manage local services/scripts, monitor docker
```

## Conventions for Setup Docs

- One topic per top-level `*.md` file. Add a new file for a new topic rather than
  growing existing ones.
- Title with `#` headings; explain *why* a choice was made before the commands
  (see "Why Anatase" in `os-anatase-setup.md`).
- Put runnable commands in a single fenced ```bash block, grouped into steps.
- Each step starts with a `# Comment` line naming what it does. Keep comments
  imperative and short.
- Snippets must be idempotent where possible: guard with `[ ! -e ... ]`, use
  `-y` flags, and prefer commands safe to re-run.
- Keep commands in execution order; they are meant to be copy-pasted top to bottom.
- Use `$USER` instead of a hardcoded username.

## Target Environment

- Commands run **on the handheld device**, not on the machine editing this repo.
  The repo machine is macOS and cannot run them.
- OS is Anatase (Arch-based). It is chosen because only HHD on Anatase supports the
  Ayaneo 3 joystick module; SteamOS/Bazzite do not.
- Assume `sudo`, `flatpak` (flathub), and Decky Loader. Some tools need
  `/home/deck` to exist — `gaming.md` symlinks it to `/home/$USER`.
- Network may require a proxy (`HTTPS_PROXY`) and Chinese mirrors (e.g. the SJTU
  flathub mirror in `os-anatase-setup.md`). Keep those lines; they are intentional.

## Decky Plugins

Each plugin in `decky-plugins/<plugin-name>/` is a standalone Decky Loader plugin
built from the `main` branch of
[decky-plugin-template](https://github.com/SteamDeckHomebrew/decky-plugin-template)
(TypeScript/rollup frontend + Python backend). The template's `v2` branch is the
stale `decky-frontend-lib` 3.x line — ignore it.

- Requires **pnpm v9** (not npm, not pnpm 10): store CI expects it. Node 26 no
  longer bundles corepack, so install with `npm i -g pnpm@9`.
- Run these from the plugin directory, never from the repo root:

  ```bash
  pnpm install
  pnpm run typecheck   # tsc --noEmit
  pnpm run build       # -> dist/index.js
  ```

- `pnpm run build` only *warns* on type errors and still exits 0, so always run
  `pnpm run typecheck` after changing `src/`. `skipLibCheck` is on in
  `tsconfig.json`: `@decky/api` and `react-icons` reference `react`/`react-router`
  types that are intentionally not installed, so library errors are noise.
- Adding a backend call means touching three places in sync: the `Plugin` method
  in `main.py`, the `callable<Args, Return>(...)` declaration in `src/index.tsx`,
  and the shared return-shape interface.
- Python backend deps are **vendored, never installed on-device**: pin them in the plugin's
  `py_modules/requirements.txt` (the only tracked file there; pip output in `py_modules/` is
  git-ignored). `ci-build.sh` pip-installs into `py_modules/` through a throwaway venv (brew
  and Arch pythons are PEP 668 externally-managed) and ships the dir — Decky appends
  `<plugin>/py_modules` to the backend's sys.path. Binary wheels must target the loader's
  bundled interpreter (`DECKY_PYTHON_VERSION=3.14` + `DECKY_PYTHON_PLATFORM=manylinux_2_28_x86_64`),
  never the build machine's python.
- Confirm `@decky/ui` export names against the installed
  `node_modules/@decky/ui/dist/**/*.d.ts` before importing; several familiar Steam
  UI components do not exist under the name you expect (e.g. it exports `Spinner`,
  not `Loader`).
- `plugin.json` ships the `_root` flag: `main.py` runs as root to manage services
  and the Docker socket. Keep backend commands narrow and never interpolate user
  input into a shell.
- Frontend code can only be verified by building here; behaviour must be checked
  on the handheld by deploying to `/home/deck/homebrew/plugins/` and restarting
  `plugin_loader` (commands in the plugin README).

## Dev Scripts

`scripts/` holds the repo-wide tooling. Run it from anywhere; each script resolves the
repo root itself.

```bash
scripts/dev-setup.sh --check        # report what's missing, install nothing
scripts/dev-setup.sh                # install it (prompts; --yes to skip)
scripts/dev-setup.sh --with-cli     # also fetch the decky CLI into the plugin's cli/ dir
scripts/ci-build.sh --clean         # frozen install -> py deps -> typecheck -> build -> zip -> verify
```

- Both must run on **macOS (brew) and Anatase (pacman)**: the mac is the dev box now, the
  handheld becomes one later. Any script change has to stay portable across both.
- The shebang is `#!/usr/bin/env bash`, which resolves to bash 5.x on the mac and on
  Anatase. Still write **bash 3.2-compatible** code: `/bin/bash` on macOS is 3.2, cannot be
  upgraded (SIP), and someone invoking `bin/bash scripts/...` or a mac without brew bash must
  not break. So: guard array expansions with `${arr[@]+"${arr[@]}"}` (empty arrays are
  "unbound" under bash 3.2 + `set -u`) and avoid GNU-only `find` flags (`-printf`, `-print -quit`).
- Never pipe into an early-exiting consumer (`grep -q`, `head`) while `pipefail` is set: the
  producer takes a SIGPIPE and pipefail reports failure even though the data was found.
  Capture the output into a variable and match against it with a here-string. This bit us: a
  correct zip was intermittently reported as missing `LICENSE`.
- Decide with `if/fi`, not `[[ ... ]] && cmd`, so a false test can never leak a non-zero
  status into `set -e`. `scripts/common.sh` states these rules.
- pnpm is installed through npm, never brew, so the version stays on major 9.
- Artifacts go to `decky-plugins/<plugin>/out/` (git-ignored). `ci-build.sh` verifies the zip
  holds `dist/index.js`, `main.py`, `plugin.json`, `package.json`, `README.md`, `LICENSE`;
  the store rejects zips missing them.
- `ci-build.sh` must keep failing loudly. Verified failure paths: type errors, lockfile
  drift (`ERR_PNPM_OUTDATED_LOCKFILE`), and `--skip-install` with no `node_modules`.
- `--decky-cli` is the container-based alternative packager. It works with **docker or
  podman**: `common.sh` picks the first engine answering `<engine> ps` (override with
  `DECKY_CONTAINER_ENGINE`), and `ci-build.sh` passes it as the CLI's `--engine` flag.
  The decky CLI shells out to the engine binary — no Docker API — so podman needs no
  daemon, no `podman.socket` and no `DOCKER_HOST`; rootless podman (as shipped on
  Anatase) works as-is. The default packager deliberately has no container dependency:
  `backend/` has no native code yet, so a container build only proves plumbing.
- The `--decky-cli` zip is named from `plugin.json` (`Ayaneo3 System Management.zip`, with
  a space), not the sanitized directory name. The artifact check reads the zip's own
  top-level directory instead of assuming one, so both packagers are validated the same way.

## Working Guidelines

- Preserve existing steps, including apparently redundant ones; they encode
  workarounds discovered on real hardware.
- Note device-specific quirks inline as comments instead of in prose.
- Verify flatpak app IDs against upstream before changing them; a wrong ID fails
  silently in `flatpak override`.
