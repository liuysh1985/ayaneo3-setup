# Ayaneo3 System Management

A module that can manage local system services, scripts and monitor docker containers.

**Status:** scaffolded from the official Decky plugin template. The frontend/backend
round-trip works; no management features are implemented yet.

## Layout

```
plugin.json          # Decky manifest: name, flags, publish metadata
main.py              # Python backend (runs on the handheld) — systemd + docker logic goes here
src/index.tsx        # React frontend rendered in the Quick Access Menu
backend/             # Native-backend build inputs (Dockerfile + Makefile); no binary yet
defaults/            # Plain-text config/templates shipped inside the plugin zip
py_modules/          # Vendored python deps; only requirements.txt is tracked
tests/               # Backend unit tests (stdlib unittest; decky runtime stub in tests/stubs)
assets/              # Icons
dist/                # Build output (index.js) — generated, not committed
.vscode/             # setup / build / deploy tasks for VS Code derivatives
```

## Prerequisites

- Node.js 16.14+ and **pnpm v9** (`npm i -g pnpm@9`). Other major versions break
  plugin-store CI.
- Docker **or podman** + the Decky CLI (`scripts/dev-setup.sh --with-cli` installs the
  CLI into `cli/`) only if you want a distributable zip via `decky plugin build`.
  The engine is auto-detected (`docker` first, then `podman`, both via `<engine> ps`);
  podman needs no daemon or socket. Containers are unnecessary until `backend/` has
  real native code.

## Commands

```bash
pnpm install        # install frontend deps
pnpm run typecheck  # tsc --noEmit; catches bad @decky/ui imports
pnpm run build      # rollup -> dist/index.js
pnpm run watch      # rebuild on change
```

`typecheck` is separate from `build` because rollup only warns on type errors.

For the full pipeline (frozen install -> typecheck -> build -> zip -> artifact check), use
the repo-level CI script instead of running these by hand:

```bash
../../scripts/ci-build.sh --plugin ayaneo3-system-management --clean
```

It writes `out/Ayaneo3-System-Management-v<version>.zip`, the layout the plugin store
expects (root directory and zip name both derive from `plugin.json`'s `name`).

## Frontend/backend contract

Backend methods are exposed to React through `callable<Args, Return>(name)` from
`@decky/api`. Keep the three sides in sync when adding one:

1. `Plugin.<method>` in `main.py`
2. the `callable(...)` declaration in `src/index.tsx`
3. the shared `interface`/`type` describing the return shape

## Python dependencies

The backend runs **inside the Decky loader's own interpreter**, so nothing can be pip-installed
on the handheld — libraries must ship vendored inside the plugin. The loader appends
`<plugin_dir>/py_modules` to the backend's `sys.path`, so those imports work as soon as they are
in the zip. `py_modules/requirements.txt` is the tracked source of truth and the only inflow;
everything else in `py_modules/` is git-ignored and rebuilt by `ci-build.sh` at pack time —
the shape `node_modules` + `pnpm-lock.yaml` have for the frontend.

```bash
# Pin an exact version, then let the CI script vendor it into py_modules/ and the zip
echo 'PyYAML==6.0.3' >> py_modules/requirements.txt
../../scripts/ci-build.sh --plugin ayaneo3-system-management
```

Pure-Python pins work as-is. Binary wheels must match the interpreter the loader bundles
(current Decky releases: CPython 3.14, linux x86_64), never the build machine's — set both
environment variables and the script targets pip accordingly (here, on macOS, it fetched
`_yaml.cpython-314-x86_64-linux-gnu.so`):

```bash
DECKY_PYTHON_VERSION=3.14 DECKY_PYTHON_PLATFORM=manylinux_2_28_x86_64 \
  ../../scripts/ci-build.sh --plugin ayaneo3-system-management
```

`ci-build.sh` fails loudly when deps are pinned but `py_modules/` was not filled or the zip
carries no payload, so a plugin can never ship silently missing its libraries.

## Testing locally

The frontend is JS injected into Steam's browser UI (QAM router, `@decky/ui` components,
`callable()` RPC), so UI behaviour can only be verified on the handheld — there is no
standalone Decky host to run locally. The **backend is plain asyncio Python** and is fully
testable on the dev machine: Decky's injected `decky` module is only env vars plus a logger,
so `tests/stubs/decky.py` stands in for it and `main.py` imports cleanly under a bare `python3`
(≥3.8 locally; on-device the code runs inside the loader's bundled CPython — see Notes).

```bash
# Run backend unit tests (stdlib unittest; no extra deps, no device)
pnpm run test
```

Add cases in `tests/test_*.py`: it puts `tests/stubs` and the plugin root on `sys.path`
before importing `main`. Mock `subprocess`/systemctl calls; Docker-monitoring logic can be
tested for real against the dev machine's docker/podman daemon.

Fast device iteration without store installs or zips:

- Frontend-only change: `pnpm run watch` plus an rsync of just `dist/index.js`, then toggle
  the plugin off/on in Decky's plugin settings to reload it (faster than restarting
  `plugin_loader`).
- Full build over the wire: `../../scripts/ci-build.sh`, then `python3 -m http.server` in
  `out/` and install/update from `http://<dev-ip>:8000/<zip>` under Decky settings →
  Developer → install from URL.
- Debug the live frontend from the dev machine: enable Remote Debugging in Decky's developer
  settings, open `http://<handheld>:8080` in a desktop browser, and attach to the gameoverlay
  process for console/breakpoints. React DevTools on the dev machine can also connect via
  that settings page.
- Backend logs: `debug` is in `plugin.json` flags; tail
  `/home/deck/homebrew/logs/Ayaneo3 System Management/` or `journalctl -u plugin_loader`.

## Deploying to the handheld

The plugin runs on the Ayaneo 3 (Anatase), not on the dev machine. After `pnpm run build`,
copy the runtime files into the Decky plugins directory:

```bash
# On the dev machine — adjust DECK_HOST to the handheld's address
DECK_HOST=deck@steamdeck.local
PLUGIN_DIR=/home/deck/homebrew/plugins/System\ Management
ssh "$DECK_HOST" "mkdir -p '$PLUGIN_DIR'"
# py_modules rides along once deps are pinned (empty-ish otherwise; harmless)
rsync -az dist py_modules main.py plugin.json package.json README.md LICENSE "$DECK_HOST:$PLUGIN_DIR/"

# On the handheld — Decky reads plugins as root
sudo systemctl restart plugin_loader
```

`.vscode/tasks.json` automates the same flow (`build`, `deploy`, `restartdecky`)
using the `deckip`/`deckuser`/`deckpass` settings; first run copies
`.vscode/defsettings.json` to `.vscode/settings.json`, which is gitignored.
On Anatase the login user may not be `deck` — `gaming.md` symlinks `/home/deck`
to `/home/$USER`, which keeps these paths valid.

## Notes

- **Python version:** nothing in the plugin pins one — the loader loads `main.py` into its **own
  interpreter**, bundled with the `plugin_loader` binary (current Decky releases build it with
  CPython 3.14). The device may have no Python at all: `python` is absent on Anatase and Decky
  does not need one. Decky-loader declares `>=3.10,<3.15`, so target ≥3.10 and match vendored
  wheels to the loader's version (see Python dependencies above).
- `plugin.json` sets `_root`, so `main.py` runs as root. That is required to
  control system services and reach the Docker socket; keep every backend
  command narrow and never interpolate user input into a shell.
- `debug` is in `flags` for development; remove both before store submission if
  not needed.
- Built on [decky-plugin-template](https://github.com/SteamDeckHomebrew/decky-plugin-template)
  (`main` branch), BSD-3-Clause. The template's `v2` branch is the older
  `decky-frontend-lib` 3.x line — do not migrate to it.
