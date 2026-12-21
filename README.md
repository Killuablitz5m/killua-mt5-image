# killua-mt5-image

Own-built MetaTrader 5 image for Altare: Ubuntu 24.04 + WineHQ Staging
11.23 (pinned; current MT5 builds reject WineHQ stable 11.0 / Debian
Wine 10 with a debugger dialog) + Xvfb + openbox + x11vnc + noVNC
on port 6901.

- VNC password comes from env `VNC_PW` (never baked into the image).
- Wine prefix lives in `/data/.mt5` when `/data` is writable, so the
  MT5 install/login can persist across restarts; falls back to `~/.mt5`.
- First run downloads the official `mt5setup.exe` from
  download.mql5.com and silent-installs it, then launches and
  supervises `terminal64.exe`.
- No MT5 credentials in the image; login is done manually via noVNC.

Image: `ghcr.io/killuablitz5m/killua-mt5-image:latest`
