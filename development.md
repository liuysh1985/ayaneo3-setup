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

# Build, typecheck and package every plugin into decky-modules/<plugin>/out/
./scripts/ci-build.sh --clean

# Enable sshd so a mac can push built zips to it
sudo systemctl enable --now sshd
```