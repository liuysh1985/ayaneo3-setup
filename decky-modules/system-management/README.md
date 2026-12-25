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
py_modules/          # Vendored python deps for the backend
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
../../scripts/ci-build.sh --plugin system-management --clean
```

It writes `out/Ayaneo3-System-Management-v<version>.zip`, the layout the plugin store
expects (root directory and zip name both derive from `plugin.json`'s `name`).

## Frontend/backend contract

Backend methods are exposed to React through `callable<Args, Return>(name)` from
`@decky/api`. Keep the three sides in sync when adding one:

1. `Plugin.<method>` in `main.py`
2. the `callable(...)` declaration in `src/index.tsx`
3. the shared `interface`/`type` describing the return shape

## Deploying to the handheld

The plugin runs on the Ayaneo 3 (Anatase), not on the dev machine. After `pnpm run build`,
copy the runtime files into the Decky plugins directory:

```bash
# On the dev machine — adjust DECK_HOST to the handheld's address
DECK_HOST=deck@steamdeck.local
PLUGIN_DIR=/home/deck/homebrew/plugins/System\ Management
ssh "$DECK_HOST" "mkdir -p '$PLUGIN_DIR'"
rsync -az dist main.py plugin.json package.json README.md LICENSE "$DECK_HOST:$PLUGIN_DIR/"

# On the handheld — Decky reads plugins as root
sudo systemctl restart plugin_loader
```

`.vscode/tasks.json` automates the same flow (`build`, `deploy`, `restartdecky`)
using the `deckip`/`deckuser`/`deckpass` settings; first run copies
`.vscode/defsettings.json` to `.vscode/settings.json`, which is gitignored.
On Anatase the login user may not be `deck` — `gaming.md` symlinks `/home/deck`
to `/home/$USER`, which keeps these paths valid.

## Notes

- `plugin.json` sets `_root`, so `main.py` runs as root. That is required to
  control system services and reach the Docker socket; keep every backend
  command narrow and never interpolate user input into a shell.
- `debug` is in `flags` for development; remove both before store submission if
  not needed.
- Built on [decky-plugin-template](https://github.com/SteamDeckHomebrew/decky-plugin-template)
  (`main` branch), BSD-3-Clause. The template's `v2` branch is the older
  `decky-frontend-lib` 3.x line — do not migrate to it.
