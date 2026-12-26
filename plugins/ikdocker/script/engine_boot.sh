#!/bin/bash
# Persistent boot guard for ikdocker + disk-resident official Docker engine (zero tmpfs engine footprint)
export PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin

STATE_DIR="/etc/mnt/plugins/configs/ikdocker"
BASE_DIR="/etc/log/ikdocker"
ENGINE_DISK_DIR="$BASE_DIR/ikpkg"
PLUG_DIR="/tmp/iktmp/plugins/ikdocker"
LOG="/tmp/iktmp/ikdocker_boot.log"
LOCK="/tmp/iktmp/ikdocker_boot.lock"

mkdir -p /tmp/iktmp "$STATE_DIR" 2>/dev/null

# Only act when plugin autostart is enabled
[ -f "$STATE_DIR/autostart" ] || exit 0

if ! mkdir "$LOCK" 2>/dev/null; then
    if [ -d "$LOCK" ] && find "$LOCK" -mmin +3 2>/dev/null | grep -q .; then
        rm -rf "$LOCK" 2>/dev/null
        mkdir "$LOCK" 2>/dev/null || exit 0
    else
        exit 0
    fi
fi
trap 'rm -rf "$LOCK" 2>/dev/null' EXIT

# Wait for /etc/log (sda5) mount
i=0
while [ ! -d "/etc/log" ] && [ $i -lt 30 ]; do
    sleep 2
    i=$((i+1))
done

# 1. Ensure engine is extracted on persistent disk (sda5), never resident in tmpfs
if [ ! -x "$ENGINE_DISK_DIR/container-bin/dockerd" ]; then
    mkdir -p "$BASE_DIR"
    if [ -f "$BASE_DIR/ikpkg.tar" ]; then
        tar -xf "$BASE_DIR/ikpkg.tar" -C "$BASE_DIR" 2>/dev/null
    else
        for ipk in /etc/log/plugins/ikdocker.ipk /etc/mnt/plugins/ikdocker.ipk /etc/disk/*/ik-plugin-dir/ikdocker.ipk; do
            if [ -s "$ipk" ]; then
                tar -xzOf "$ipk" ./engine/ikpkg.tar 2>/dev/null | tar -xf - -C "$BASE_DIR" 2>/dev/null
                if [ ! -x "$ENGINE_DISK_DIR/container-bin/dockerd" ]; then
                    mkdir -p /tmp/iktmp/ik_engine_parts
                    tar -xzf "$ipk" -C /tmp/iktmp/ik_engine_parts ./engine 2>/dev/null
                    if ls /tmp/iktmp/ik_engine_parts/engine/ikpkg.tar.gz.part* >/dev/null 2>&1; then
                        cat /tmp/iktmp/ik_engine_parts/engine/ikpkg.tar.gz.part* | zcat 2>/dev/null | tar -xf - -C "$BASE_DIR" 2>/dev/null
                    fi
                    rm -rf /tmp/iktmp/ik_engine_parts 2>/dev/null
                fi
                break
            fi
        done
    fi
fi

if [ ! -x "$ENGINE_DISK_DIR/container-bin/dockerd" ]; then
    echo "[$(date '+%F %T')] ERROR: dockerd missing in disk dir $ENGINE_DISK_DIR" >> "$LOG"
    exit 1
fi
chmod +x "$ENGINE_DISK_DIR"/container-bin/* "$ENGINE_DISK_DIR"/container/script/*.lua "$ENGINE_DISK_DIR"/container/script/*.sh 2>/dev/null

# 2. Link engine dirs from tmpfs path into disk directory (keep other system dirs in /tmp/ikpkg untouched)
mkdir -p /tmp/ikpkg
for sub in container container-bin; do
    if [ -L "/tmp/ikpkg/$sub" ]; then
        rm -f "/tmp/ikpkg/$sub" 2>/dev/null
    elif [ -d "/tmp/ikpkg/$sub" ]; then
        rm -rf "/tmp/ikpkg/$sub" 2>/dev/null
    fi
    ln -s "$ENGINE_DISK_DIR/$sub" "/tmp/ikpkg/$sub" 2>/dev/null
done

# 3. Restore plugin runtime dir from persistent ipk WITHOUT unpacking the big engine/ payload
if [ ! -f "$PLUG_DIR/script/service.sh" ]; then
    mkdir -p "$PLUG_DIR"
    for ipk in /etc/log/plugins/ikdocker.ipk /etc/mnt/plugins/ikdocker.ipk /etc/disk/*/ik-plugin-dir/ikdocker.ipk; do
        if [ -s "$ipk" ]; then
            tar -xzf "$ipk" -C "$PLUG_DIR" ./install.sh ./script ./html 2>/dev/null
            break
        fi
    done
fi
[ -d "$PLUG_DIR/engine" ] && rm -rf "$PLUG_DIR/engine" 2>/dev/null

# 4. Start engine idempotently
if [ -f "$PLUG_DIR/script/service.sh" ]; then
    chmod +x "$PLUG_DIR/script/service.sh"
    /bin/bash /etc/ikcommon "$PLUG_DIR/script/service.sh" start >/dev/null 2>&1 || \
        /usr/ikuai/function/func_api.sh plugin_ikdocker start >/dev/null 2>&1
fi
