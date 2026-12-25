```bash
# Install OpenCode v2 directly or via Proxy
# export HTTPS_PROXY=http://xxx.xxx.xxx.xxx:xx
curl -fsSL https://opencode.ai/v2/install | bash
```

# Decky Plugin Development
```bash
# Move this repo to the handheld, then prepare it as the dev box.
# The script detects pacman here and installs node, npm and pnpm v9.
# Add --cn to pull pnpm from the npmmirror registry.
git clone <this-repo> && cd <this-repo>
./scripts/dev-setup.sh

# Build, typecheck and package every plugin into decky-plugins/<plugin>/out/
./scripts/ci-build.sh --clean

# Optional container-packaged zips (--decky-cli): Anatase ships podman, and the decky
# CLI calls it directly, so no daemon or podman.socket is needed.
# sudo pacman -S --needed podman
# ./scripts/ci-build.sh --decky-cli   # pulls ghcr.io/.../holo-base; behind a firewall
#                                      # a registry mirror may be needed

# Enable sshd so a mac can push built zips to it
sudo systemctl enable --now sshd
```