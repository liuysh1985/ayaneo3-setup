```bash
# Install Decky Loader
[ ! -e /home/deck ] && sudo ln -s /home/$USER /home/deck
curl -L https://github.com/SteamDeckHomebrew/decky-installer/releases/latest/download/install_release.sh | sh

# Install emulator, remote-play, tools and etc.
flatpak install -y flathub \
  net.pcsx2.PCSX2 \
  net.rpcs3.RPCS3 \
  net.lutris.Lutris \
  io.github.streetpea.Chiaki4deck

# Override setup for multiple software
flatpak override --user net.lutris.Lutris --env=ENABLE_GAMESCOPE_WSI=0 --device=all
flatpak override --user net.pcsx2.PCSX2 --env=ENABLE_GAMESCOPE_WSI=0 --device=all
flatpak override --user net.rpcs3.RPCS3 --env=ENABLE_GAMESCOPE_WSI=0 --device=all
flatpak override --user io.github.streetpea.Chiaki4deck --env=ENABLE_GAMESCOPE_WSI=0 --device=all

# Install uudeck and disable it on boot
curl -s uudeck.com | sudo bash
sudo systemctl disable uuplugin.service
```