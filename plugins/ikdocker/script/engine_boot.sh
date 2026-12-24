#!/bin/bash
# Persistent boot guard for ikdocker + bundled official Docker engine
export PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin

STATE_DIR="/etc/mnt/plugins/configs/ikdocker"
BASE_DIR="/etc/log/ikdocker"
PLUG_DIR="/tmp/iktmp/plugins/ikdocker"
PERSIST_TAR="$BASE_DIR/ikpkg.tar"
DOCKERD="/tmp/ikpkg/container-bin/dockerd"
LOG="/tmp/iktmp/ikdocker_boot.log"
LOCK="/tmp/iktmp/ikdocker_boot.lock"

mkdir -p /tmp/iktmp "$STATE_DIR"

# Only act when plugin autostart is enabled
[ -f "$STATE_DIR/autostart" ] || exit 0

# Prevent concurrent cron runs
if ! mkdir "$LOCK" 2>/dev/null; then
    # Stale lock cleanup (older than 3 minutes)
    if [ -d "$LOCK" ] && find "$LOCK" -mmin +3 2>/dev/null | grep -q .; then
        rm -rf "$LOCK" 2>/dev/null
        mkdir "$LOCK" 2>/dev/null || exit 0
    else
        exit 0
    fi
fi
trap 'rm -rf "$LOCK" 2>/dev/null' EXIT

# Wait for /etc/log (sda5) to be mounted and contain our backup
i=0
while [ ! -d "$BASE_DIR" ] && [ $i -lt 30 ]; do
    sleep 2
    i=$((i+1))
done

find_ipk() {
    for p in /etc/log/plugins/ikdocker.ipk /etc/mnt/plugins/ikdocker.ipk /etc/disk/*/ik-plugin-dir/ikdocker.ipk; do
        if [ -s "$p" ]; then echo "$p"; return 0; fi
    done
    return 1
}

IPK=$(find_ipk || true)

# 1. Restore official engine binaries/scripts into tmpfs /tmp/ikpkg
if [ ! -x "$DOCKERD" ] || [ ! -f /tmp/ikpkg/container/script/docker_server.sh ]; then
    mkdir -p /tmp/ikpkg
    if [ -s "$PERSIST_TAR" ]; then
        tar -xf "$PERSIST_TAR" -C /tmp 2>/dev/null
    fi
    if [ ! -x "$DOCKERD" ] && [ -n "$IPK" ]; then
        tar -xzOf "$IPK" ./engine/ikpkg.tar 2>/dev/null | tar -xf - -C /tmp 2>/dev/null
        [ -x "$DOCKERD" ] && [ ! -s "$PERSIST_TAR" ] && cp -f "$PERSIST_TAR" "$PERSIST_TAR.new" 2>/dev/null
    fi
fi
if [ ! -x "$DOCKERD" ]; then
    echo "[$(date '+%F %T')] ERROR: dockerd missing in /tmp/ikpkg" >> "$LOG"
    exit 1
fi

# 2. Restore plugin runtime dir from persistent ipk WITHOUT unpacking the big engine/ payload
if [ ! -f "$PLUG_DIR/script/service.sh" ]; then
    mkdir -p "$PLUG_DIR"
    if [ -n "$IPK" ]; then
        # Only extract small plugin files into tmpfs (service.sh, install.sh, html)
        tar -xzf "$IPK" -C "$PLUG_DIR" ./install.sh ./script/service.sh ./html 2>/dev/null
    fi
fi
[ -d "$PLUG_DIR/engine" ] && rm -rf "$PLUG_DIR/engine" 2>/dev/null

# 3. Start engine idempotently (also rebuilds symlinks and doc_app_default network)
if [ -f "$PLUG_DIR/script/service.sh" ]; then
    chmod +x "$PLUG_DIR/script/service.sh"
    /bin/bash /etc/ikcommon "$PLUG_DIR/script/service.sh" start >/dev/null 2>&1 || \
        /usr/ikuai/function/func_api.sh plugin_ikdocker start >/dev/null 2>&1
fi
