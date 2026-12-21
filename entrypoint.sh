#!/bin/bash
# MT5 under WineHQ Staging + Xvfb + noVNC. No credentials in this image:
# VNC password comes from env VNC_PW, MT5 login is done manually in noVNC.
set -u

log() { echo "[mt5] $(date -u +%H:%M:%S) $*"; }

RES="${SCREEN_RESOLUTION:-1280x800}"
export DISPLAY=:99
export WINEDEBUG=-all
export WINEDLLOVERRIDES="mscoree=d"

# Prefer /data (Altare persistent app data) for the Wine prefix so the MT5
# install/login can survive restarts; fall back to home if not writable.
if mkdir -p /data/.mt5 2>/dev/null && [ -w /data/.mt5 ]; then
  export WINEPREFIX=/data/.mt5
else
  export WINEPREFIX="$HOME/.mt5"
  mkdir -p "$WINEPREFIX"
fi
log "WINEPREFIX=$WINEPREFIX"
log "wine: $(wine --version 2>&1)"

log "step 1/6 starting Xvfb $RES"
rm -f /tmp/.X99-lock
Xvfb :99 -screen 0 "${RES}x24" -nolisten tcp &
for i in $(seq 1 30); do [ -e /tmp/.X11-unix/X99 ] && break; sleep 1; done

log "step 2/6 starting openbox + x11vnc + noVNC on 6901"
openbox >/tmp/openbox.log 2>&1 &
if [ -n "${VNC_PW:-}" ]; then
  x11vnc -display :99 -forever -shared -rfbport 5901 -passwd "$VNC_PW" -bg -o /tmp/x11vnc.log
else
  log "WARNING: VNC_PW not set, x11vnc without password"
  x11vnc -display :99 -forever -shared -rfbport 5901 -nopw -bg -o /tmp/x11vnc.log
fi
websockify --web=/usr/share/novnc 6901 localhost:5901 >/tmp/websockify.log 2>&1 &
log "noVNC listening on 6901"

TERMINAL="$WINEPREFIX/drive_c/Program Files/MetaTrader 5/terminal64.exe"

if [ ! -f "$TERMINAL" ]; then
  log "step 3/6 initializing Wine prefix (win11)"
  winecfg -v win11 >/tmp/winecfg.log 2>&1 || true
  timeout 120 wineboot --init >/tmp/wineboot.log 2>&1 || true

  log "step 4/6 installing WebView2 runtime (silent, best effort)"
  if curl -fsSL --max-time 120 -o /tmp/webview2.exe https://go.microsoft.com/fwlink/p/?LinkId=2124703; then
    timeout 300 wine /tmp/webview2.exe /silent /install >/tmp/webview2.log 2>&1 \
      && log "WebView2 installed" || log "WebView2 install returned $? (continuing)"
  else
    log "WebView2 download failed (continuing)"
  fi

  log "step 5/6 downloading official mt5setup.exe"
  curl -fsSL --max-time 300 -o /tmp/mt5setup.exe \
    https://download.mql5.com/cdn/web/metaquotes.ltd/mt5/mt5setup.exe \
    || { log "ERROR: mt5setup.exe download failed"; sleep infinity; }
  ls -l /tmp/mt5setup.exe

  log "step 6/6 silent MT5 install (/auto, timeout 900s)"
  timeout 900 wine /tmp/mt5setup.exe /auto >/tmp/mt5setup.log 2>&1
  log "mt5setup exit=$?"
  # installer may spawn children; wait briefly for terminal to appear
  for i in $(seq 1 60); do [ -f "$TERMINAL" ] && break; sleep 5; done
else
  log "MT5 already installed in prefix, skipping install"
fi

if [ ! -f "$TERMINAL" ]; then
  log "ERROR: terminal64.exe not found at $TERMINAL"
  find "$WINEPREFIX" -maxdepth 6 -iname 'terminal*.exe' 2>/dev/null | head
  log "keeping container alive for noVNC inspection"
  sleep infinity
fi

log "MT5 installed: $TERMINAL"
while true; do
  log "launching terminal64.exe"
  wine "$TERMINAL" >/tmp/terminal.log 2>&1 &
  WPID=$!
  sleep 20
  if pgrep -f terminal64.exe >/dev/null; then
    log "terminal64.exe is running"
  else
    log "WARNING: terminal64.exe not seen after 20s"
  fi
  wait $WPID
  log "terminal exited ($?), restarting in 10s"
  sleep 10
done
