FROM ubuntu:24.04

ENV DEBIAN_FRONTEND=noninteractive \
    DISPLAY=:99 \
    WINEDEBUG=-all \
    WINEDLLOVERRIDES="mscoree=d" \
    SCREEN_RESOLUTION=1280x800

# WineHQ Staging pinned to 11.23: current MT5 builds reject WineHQ stable
# 11.0 / Debian Wine 10 with "A debugger has been found running in your
# system", while Staging 11.23 opens the official installer normally.
RUN dpkg --add-architecture i386 \
 && apt-get update \
 && apt-get install -y --no-install-recommends \
      ca-certificates curl wget gnupg \
      xvfb openbox x11vnc novnc websockify \
      fonts-liberation2 fonts-dejavu-core cabextract procps psmisc \
      libegl1 libgl1-mesa-dri libvulkan1 mesa-vulkan-drivers libegl1:i386 libgl1-mesa-dri:i386 libvulkan1:i386 mesa-vulkan-drivers:i386 libgl1:i386 \
 && mkdir -pm755 /etc/apt/keyrings \
 && wget -qO- https://dl.winehq.org/wine-builds/winehq.key | gpg --dearmor -o /etc/apt/keyrings/winehq-archive.key \
 && wget -qNP /etc/apt/sources.list.d/ https://dl.winehq.org/wine-builds/ubuntu/dists/noble/winehq-noble.sources \
 && apt-get update \
 && apt-get install -y --install-recommends \
      winehq-staging=11.23~noble-1 \
      wine-staging=11.23~noble-1 \
      wine-staging-amd64=11.23~noble-1 \
      wine-staging-i386=11.23~noble-1 \
 && wine --version \
 && apt-get clean \
 && rm -rf /var/lib/apt/lists/*

RUN useradd -m -u 1001 -s /bin/bash mt5

COPY entrypoint.sh /usr/local/bin/entrypoint.sh
RUN chmod +x /usr/local/bin/entrypoint.sh

EXPOSE 6901
ENTRYPOINT ["/usr/local/bin/entrypoint.sh"]
