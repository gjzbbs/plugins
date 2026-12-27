#!/bin/bash
# ikdocker self-contained uninstall script
# Invoked by plugin_ctpanel (no args: bash .../uninstall.sh) or install.sh uninstall.

# Re-exec from a safe path outside the plugin tmp dir so removing $SELF_DIR never truncates this script
if [ "${IK_UNINSTALL_REEXEC:-0}" != "1" ]; then
    tmp_script="/tmp/iktmp/.ik_uninstall_$$.sh"
    cp -f "$0" "$tmp_script" 2>/dev/null || true
    IK_UNINSTALL_REEXEC=1 /bin/bash "$tmp_script"
    rc=$?
    rm -f "$tmp_script" 2>/dev/null || true
    exit $rc
fi

BASE_DIR="/etc/log/ikdocker"
STATE_DIR="/etc/mnt/plugins/configs/ikdocker"
PLUG_DIR="/tmp/iktmp/plugins/ikdocker"
SELF_PID=$$

# 1. Remove cron boot guards and autostart markers first so nothing restarts the engine mid-cleanup
rm -f /etc/crontabs/cron.d/ikdocker_boot_guard 2>/dev/null
if [ -f /etc/crontabs/root ] && grep -q 'engine_boot.sh' /etc/crontabs/root 2>/dev/null; then
    grep -v 'engine_boot.sh' /etc/crontabs/root > /tmp/iktmp/.root_cron.clean 2>/dev/null && \
        cat /tmp/iktmp/.root_cron.clean > /etc/crontabs/root 2>/dev/null
    rm -f /tmp/iktmp/.root_cron.clean 2>/dev/null
fi
if type crond_commit >/dev/null 2>&1; then
    (crond_clean ikdocker_boot_guard; crond_commit) >/dev/null 2>&1 || true
fi
rm -rf "$STATE_DIR" 2>/dev/null

# 2. Kill ikdocker watchdog / engine_boot helper shells (never touch self)
for p in $(pidof bash sh 2>/dev/null); do
    [ "$p" = "$SELF_PID" ] && continue
    [ -r "/proc/$p/cmdline" ] || continue
    cmd=$(tr '\0' ' ' < "/proc/$p/cmdline" 2>/dev/null)
    case "$cmd" in
        *ikdocker*service.sh*|*engine_boot.sh*|*ikdocker_boot_guard*)
            case "$cmd" in
                *uninstall*) ;;
                *) kill -9 "$p" 2>/dev/null ;;
            esac
            ;;
    esac
done

# 3. Stop dockerd belonging to our official engine (match its unique config-file path in argv)
for p in $(pidof dockerd 2>/dev/null); do
    if [ -r "/proc/$p/cmdline" ] && grep -aq '/tmp/ikpkg/container/script/daemon.json' "/proc/$p/cmdline" 2>/dev/null; then
        kill "$p" 2>/dev/null
    fi
done
i=0
while [ $i -lt 10 ]; do
    alive=0
    for p in $(pidof dockerd 2>/dev/null); do
        if [ -r "/proc/$p/cmdline" ] && grep -aq '/tmp/ikpkg/container/script/daemon.json' "/proc/$p/cmdline" 2>/dev/null; then
            alive=1
        fi
    done
    [ "$alive" = "0" ] && break
    sleep 1
    i=$((i+1))
done
for p in $(pidof dockerd 2>/dev/null); do
    if [ -r "/proc/$p/cmdline" ] && grep -aq '/tmp/ikpkg/container/script/daemon.json' "/proc/$p/cmdline" 2>/dev/null; then
        kill -9 "$p" 2>/dev/null
    fi
done

# 4. Stop ikdocker's containerd and unmount any overlay mounts under our data dir
for p in $(pidof containerd 2>/dev/null); do
    if [ -r "/proc/$p/cmdline" ] && grep -aq '/etc/log/ikdocker' "/proc/$p/cmdline" 2>/dev/null; then
        kill "$p" 2>/dev/null
    fi
done
sleep 1
for p in $(pidof containerd 2>/dev/null); do
    if [ -r "/proc/$p/cmdline" ] && grep -aq '/etc/log/ikdocker' "/proc/$p/cmdline" 2>/dev/null; then
        kill -9 "$p" 2>/dev/null
    fi
done
for m in $(mount | grep "$BASE_DIR" | awk '{print $3}' | sort -r 2>/dev/null); do
    umount -l "$m" 2>/dev/null || true
done

# 5. Remove plugin links, official RPC links, CLI links (only symlinks pointing to our paths)
rm -f /usr/ikuai/function/plugin_ikdocker /usr/ikuai/www/plugins/ikdocker \
      /usr/ikuai/www/plugins/ikdocker.png /usr/ikuai/www/plugins/ikdocker.json 2>/dev/null
rm -f /usr/ikuai/www/plugins/docker/ikdocker.png /usr/ikuai/www/plugins/docker/ikdocker.html \
      /usr/ikuai/www/plugins/docker/ikdocker.json 2>/dev/null

if [ -L /usr/ikuai/www/plugins/docker ]; then
    case "$(readlink /usr/ikuai/www/plugins/docker 2>/dev/null)" in
        /tmp/ikpkg/*|/etc/log/ikdocker/*) rm -f /usr/ikuai/www/plugins/docker ;;
    esac
fi

for f in docker_container docker_image docker_network docker_server docker_compose; do
    if [ -L "/usr/ikuai/function/$f" ]; then
        case "$(readlink "/usr/ikuai/function/$f" 2>/dev/null)" in
            /tmp/ikpkg/*|/etc/log/ikdocker/*) rm -f "/usr/ikuai/function/$f" ;;
        esac
    fi
done

for f in /usr/bin/docker /usr/sbin/docker /usr/bin/docker-compose /usr/sbin/docker-compose \
         /usr/sbin/ikdocker /usr/sbin/docker_stats; do
    if [ -L "$f" ]; then
        case "$(readlink "$f" 2>/dev/null)" in
            /tmp/ikpkg/*|/etc/log/ikdocker/*) rm -f "$f" ;;
        esac
    fi
done

# Remove /tmp/ikpkg/container & container-bin (whether symlink or legacy extracted dir), keep system dirs in /tmp/ikpkg
for sub in container container-bin; do
    if [ -L "/tmp/ikpkg/$sub" ]; then
        rm -f "/tmp/ikpkg/$sub" 2>/dev/null
    elif [ -d "/tmp/ikpkg/$sub" ] && [ -f "/tmp/ikpkg/$sub/version" -o -d "/tmp/ikpkg/$sub/script" -o -f "/tmp/ikpkg/$sub/dockerd" ]; then
        rm -rf "/tmp/ikpkg/$sub" 2>/dev/null
    fi
done
rmdir /tmp/ikpkg 2>/dev/null || true

# 6. Remove iptables isolation rule added by plugin
while iptables -t nat -C PREROUTING -i docker0 -m addrtype '!' --dst-type LOCAL -j RETURN 2>/dev/null; do
    iptables -t nat -D PREROUTING -i docker0 -m addrtype '!' --dst-type LOCAL -j RETURN 2>/dev/null || break
done

# 7. Remove persistent ipk backups (prevent boot re-install) and plugin runtime dirs
rm -f /etc/mnt/plugins/ikdocker.ipk /etc/log/plugins/ikdocker.ipk 2>/dev/null
rm -f /etc/disk/*/ik-plugin-dir/ikdocker.ipk 2>/dev/null
rm -f /tmp/iktmp/dockerd.status /tmp/iktmp/ikpkg_merged.tar.gz /tmp/iktmp/ikdocker_boot.log 2>/dev/null
rm -rf "$PLUG_DIR" 2>/dev/null

# Restore original native docker.sh if bridged (ikdocker native tab bridge)
[ -x "$BASE_DIR/native_tab_bridge.sh" ] && "$BASE_DIR/native_tab_bridge.sh" restore >/dev/null 2>&1 || true
# Remove engine binaries & legacy temp files on sda5 (keep user container data in storage/)
rm -rf "$BASE_DIR/ikpkg" "$BASE_DIR/runtime" "$BASE_DIR/pkg" 2>/dev/null
rm -f "$BASE_DIR/ikpkg.tar" "$BASE_DIR/engine_boot.sh" "$BASE_DIR/login_uri.sh" "$BASE_DIR/native_tab_bridge.sh" 2>/dev/null

exit 0
