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
# Run Wine as a non-root user: mt5setup exits silently as root under
# Wine Staging (observed 2026-12-21, GUI and /auto both, no window).
mkdir -p /data/home
chown -R mt5:mt5 "$WINEPREFIX" /data/home 2>/dev/null || true
RUN_WINE=(runuser -u mt5 -- env HOME=/data/home DISPLAY=:99
  WINEPREFIX="$WINEPREFIX" WINEDEBUG=err+all WINEDLLOVERRIDES="mscoree=d")
run_wine() { "${RUN_WINE[@]}" "$@"; }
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

# Diagnostics: are the graphics libs actually on disk / in ld cache?
ls /usr/lib/x86_64-linux-gnu/libEGL.so.1 /usr/lib/i386-linux-gnu/libEGL.so.1 \
   /usr/lib/x86_64-linux-gnu/libvulkan.so.1 /usr/lib/i386-linux-gnu/libvulkan.so.1 2>&1
ldconfig -p | grep -E "libEGL|libvulkan" || true

# Prefix created as root / with broken wineboot may lack explorer.exe
# (err:win:get_desktop_window failed to start explorer c000003a).
# One-time reset to a fresh prefix owned by the mt5 user.
if [ ! -f /data/.prefix-v3 ] && [ ! -f "$TERMINAL" ]; then
  log "resetting Wine prefix to fresh v3 official-path (old moved aside)"
  mv "$WINEPREFIX" "$WINEPREFIX.old-$(date +%s)" 2>/dev/null || true
  mkdir -p "$WINEPREFIX"
  chown -R mt5:mt5 "$WINEPREFIX"
  touch /data/.prefix-v3
fi

if [ ! -f "$TERMINAL" ]; then
  log "step 3/6 initializing Wine prefix (win11)"
  run_wine winecfg -v win11 2>&1 | tail -5 || true
  timeout 120 "${RUN_WINE[@]}" wineboot --init 2>&1 | tail -5 || true
  run_wine wineserver -w 2>/dev/null || true

  # Wine Mono provides the .NET runtime the MT5 installer needs; with
  # mscoree=d and no Mono installed, mt5setup /auto exits 0 in seconds
  # without installing anything (observed 2026-12-21).
  if [ ! -d "$WINEPREFIX/drive_c/windows/mono" ]; then
    log "step 4/6 installing Wine Mono 11.3.0"
    if curl -fsSL --max-time 300 -o /tmp/mono.msi \
        https://dl.winehq.org/wine/wine-mono/11.3.0/wine-mono-11.3.0-x86.msi; then
      timeout 600 "${RUN_WINE[@]}" wine msiexec /i /tmp/mono.msi /qn 2>&1 | tail -5
      log "mono msiexec exit=${PIPESTATUS[0]}"
    else
      log "WARNING: Mono download failed"
    fi
    run_wine wineserver -k 2>/dev/null || true
    sleep 5
  else
    log "step 4/6 Wine Mono already present"
  fi

  log "step 4b/6 installing WebView2 (official mt5linux.sh path)"
  if curl -fsSL --max-time 300 -o /tmp/webview2.exe \
      https://download.mql5.com/cdn/web/metaquotes.software.corp/mt5/MicrosoftEdgeWebview2Setup.exe; then
    timeout 600 "${RUN_WINE[@]}" wine /tmp/webview2.exe /silent /install 2>&1 | tail -5
    log "webview2 exit=${PIPESTATUS[0]}"
  else
    log "WARNING: WebView2 download failed"
  fi
  run_wine wineserver -k 2>/dev/null || true
  sleep 5

  log "step 5/6 downloading official mt5setup.exe"
  curl -fsSL --max-time 300 -o /tmp/mt5setup.exe \
    https://download.mql5.com/cdn/web/metaquotes.software.corp/mt5/mt5setup.exe \
    || { log "ERROR: mt5setup.exe download failed"; sleep infinity; }
  ls -l /tmp/mt5setup.exe

  log "step 6/6 MT5 install: /auto first, GUI installer as fallback"
  timeout 900 "${RUN_WINE[@]}" wine /tmp/mt5setup.exe /auto 2>&1 | tail -20
  log "mt5setup /auto exit=${PIPESTATUS[0]}"
  for i in $(seq 1 24); do [ -f "$TERMINAL" ] && break; sleep 5; done
  if [ ! -f "$TERMINAL" ]; then
    # Current mt5setup builds exit 0 under /auto without installing
    # (observed twice 2026-12-21, with and without Wine Mono). Launch
    # the GUI installer on the noVNC desktop and wait for a human/agent
    # to click through it; the prefix is persistent so this is one-time.
    run_wine wineserver -k 2>/dev/null || true
    sleep 5
    log "launching GUI mt5setup on noVNC desktop - click Next/Install there"
    # Diagnostic: if Notepad shows but mt5setup does not, Wine GUI works
    # and mt5setup itself is dying (anti-debugger); if neither shows,
    # the Wine display path is broken.
    run_wine wine notepad >/tmp/notepad.log 2>&1 &
    run_wine wine /tmp/mt5setup.exe 2>&1 | tail -50 &
    sleep 20
    ps aux | grep -E "notepad|mt5setup|explorer" | grep -v grep || true
    for i in $(seq 1 360); do
      [ -f "$TERMINAL" ] && break
      if [ $((i % 12)) -eq 0 ]; then log "waiting for GUI install to finish ($((i*5))s)"; fi
      sleep 5
    done
  fi
  find "$WINEPREFIX" -maxdepth 6 -iname 'terminal*.exe' 2>/dev/null | head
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
  run_wine wine "$TERMINAL" 2>&1 | tail -50 &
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
