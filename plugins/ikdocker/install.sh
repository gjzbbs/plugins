#!/bin/bash

SELF_DIR=$(cd "$(dirname "$0")" && pwd)
BASE_DIR="/etc/log/ikdocker"
ENGINE_DISK_DIR="$BASE_DIR/ikpkg"
CFG_DIR="$BASE_DIR/etc"
STATE_DIR="/etc/mnt/plugins/configs/ikdocker"
LNK_HTML="/usr/ikuai/www/plugins/ikdocker"
LNK_FUNC="/usr/ikuai/function/plugin_ikdocker"
OFFICIAL_HTML_LNK="/usr/ikuai/www/plugins/docker"

safe_link()
{
	local src="$1" dst="$2"
	if [ -L "$dst" ]; then
		rm -f "$dst" 2>/dev/null
	elif [ -e "$dst" ]; then
		return 0
	fi
	ln -s "$src" "$dst" 2>/dev/null
}

link_engine_dirs()
{
	mkdir -p /tmp/ikpkg
	local sub
	for sub in container container-bin; do
		if [ -d "$ENGINE_DISK_DIR/$sub" ]; then
			if [ -L "/tmp/ikpkg/$sub" ]; then
				rm -f "/tmp/ikpkg/$sub" 2>/dev/null
			elif [ -d "/tmp/ikpkg/$sub" ]; then
				rm -rf "/tmp/ikpkg/$sub" 2>/dev/null
			fi
			ln -s "$ENGINE_DISK_DIR/$sub" "/tmp/ikpkg/$sub" 2>/dev/null
		fi
	done
}

link_official_html()
{
	local dst="/usr/ikuai/www/plugins/docker"
	local src="/tmp/ikpkg/container/html"
	[ -d "$src" ] || return 0
	if [ -e "$dst" ] && [ ! -L "$dst" ]; then
		cp -rf "$dst"/* "$src"/ 2>/dev/null || true
		rm -rf "$dst" 2>/dev/null || true
	fi
	safe_link "$src" "$dst"
}

link_all()
{
	mkdir -p /usr/ikuai/www/plugins /usr/ikuai/function "$CFG_DIR" "$STATE_DIR" "$BASE_DIR"
	link_engine_dirs
	link_official_html
	safe_link "$SELF_DIR/html" "$LNK_HTML"
	safe_link "$SELF_DIR/script/service.sh" "$LNK_FUNC"
	chmod +x "$SELF_DIR/script/service.sh" "$SELF_DIR/script/engine_boot.sh" \
	         "$SELF_DIR/script/uninstall.sh" "$SELF_DIR/script/login_uri.sh" "$SELF_DIR/script/native_tab_bridge.sh" 2>/dev/null

	# Official plugin_ctpanel uninstall() executes /tmp/iktmp/plugins/ikdocker/uninstall.sh with NO args
	if [ -f "$SELF_DIR/script/uninstall.sh" ]; then
		cp -f "$SELF_DIR/script/uninstall.sh" "$SELF_DIR/uninstall.sh"
		chmod +x "$SELF_DIR/uninstall.sh"
	fi

	cp -f "$SELF_DIR/html/metadata.json" "$SELF_DIR/html/ikdocker.json" 2>/dev/null || true
	cp -f "$SELF_DIR/html/logo.png" "/usr/ikuai/www/plugins/ikdocker.png" 2>/dev/null || true

	if [ -d "$OFFICIAL_HTML_LNK" ]; then
		cp -f "$SELF_DIR/html/metadata.json" "$OFFICIAL_HTML_LNK/ikdocker.json" 2>/dev/null || true
		cp -f "$SELF_DIR/html/logo.png" "$OFFICIAL_HTML_LNK/ikdocker.png" 2>/dev/null || true
		cat > "$OFFICIAL_HTML_LNK/ikdocker.html" <<'EOF'
<!doctype html><html><head><meta charset="utf-8"><title>ikdocker</title><style>html,body{margin:0;padding:0;height:100%;overflow:hidden}iframe{width:100%;height:100%;border:0}</style></head><body><iframe src="/plugins/ikdocker/index.html"></iframe></body></html>
EOF
	fi

	cp -f "$SELF_DIR/script/engine_boot.sh" "$BASE_DIR/engine_boot.sh.new" 2>/dev/null && mv -f "$BASE_DIR/engine_boot.sh.new" "$BASE_DIR/engine_boot.sh" 2>/dev/null
	chmod +x "$BASE_DIR/engine_boot.sh" 2>/dev/null

	. /usr/ikuai/script/init_plugins.sh >/dev/null 2>&1 || true
	type __emit_3726_tile_assets >/dev/null 2>&1 && __emit_3726_tile_assets >/dev/null 2>&1 || true
}

install_persistent_boot_guard()
{
	if type crond_insert >/dev/null 2>&1 && type crond_commit >/dev/null 2>&1; then
		(crond_clean ikdocker_boot_guard; crond_insert ikdocker_boot_guard "* * * * * /bin/bash /etc/log/ikdocker/engine_boot.sh >/dev/null 2>&1"; crond_commit) >/dev/null 2>&1
	else
		mkdir -p /etc/crontabs/cron.d
		echo "* * * * * /bin/bash /etc/log/ikdocker/engine_boot.sh >/dev/null 2>&1" > /etc/crontabs/cron.d/ikdocker_boot_guard
		if [ -f /etc/crontabs/root ] && ! grep -q 'engine_boot.sh' /etc/crontabs/root; then
			echo "* * * * * /bin/bash /etc/log/ikdocker/engine_boot.sh >/dev/null 2>&1" >> /etc/crontabs/root
		fi
	fi
}

prepare_engine_now()
{
	# 引擎直接驻留持久大盘（sda5）/etc/log/ikdocker/ikpkg，不占 tmpfs 内存
	mkdir -p "$BASE_DIR"
	if [ ! -x "$ENGINE_DISK_DIR/container-bin/dockerd" ] || [ ! -f "$ENGINE_DISK_DIR/container/script/docker_server.sh" ]; then
		if [ -f "$SELF_DIR/engine/ikpkg.tar" ]; then
			tar -xf "$SELF_DIR/engine/ikpkg.tar" -C "$BASE_DIR" 2>/dev/null
		elif ls "$SELF_DIR"/engine/ikpkg.tar.gz.part* >/dev/null 2>&1; then
			cat "$SELF_DIR"/engine/ikpkg.tar.gz.part* | zcat 2>/dev/null | tar -xf - -C "$BASE_DIR" 2>/dev/null
		fi
	fi
	chmod +x "$ENGINE_DISK_DIR"/container-bin/* "$ENGINE_DISK_DIR"/container/script/*.lua "$ENGINE_DISK_DIR"/container/script/*.sh 2>/dev/null
	link_engine_dirs
	# 立即释放 tmpfs 里的包内引擎副本（100MB+ 分片/tar），后续恢复全部走磁盘软链
	rm -rf "$SELF_DIR/engine" 2>/dev/null
	# 清理旧版 v2.1.x 遗留的 285MB 持久 tar（磁盘目录已持久，不再需要重复备份 tar）
	[ -f "$BASE_DIR/ikpkg.tar" ] && [ -x "$ENGINE_DISK_DIR/container-bin/dockerd" ] && rm -f "$BASE_DIR/ikpkg.tar" 2>/dev/null
	return 0
}

apply_login_patch()
{
	if [ -f "$SELF_DIR/script/login_uri.sh" ]; then
		mkdir -p "$BASE_DIR"
		cp -f "$SELF_DIR/script/login_uri.sh" "$BASE_DIR/login_uri.sh" 2>/dev/null
		chmod +x "$BASE_DIR/login_uri.sh" 2>/dev/null
		"$BASE_DIR/login_uri.sh" patch >/dev/null 2>&1 || true
	fi
}

case "${1:-install}" in
	install|new|upgrade|reinstall)
		link_all
		mkdir -p "$STATE_DIR"
		[ -f "$STATE_DIR/autostart" ] || touch "$STATE_DIR/autostart"
		prepare_engine_now
		install_persistent_boot_guard
		apply_login_patch
		if [ -f "$SELF_DIR/script/native_tab_bridge.sh" ]; then
			cp -f "$SELF_DIR/script/native_tab_bridge.sh" "$BASE_DIR/native_tab_bridge.sh" 2>/dev/null
			chmod +x "$BASE_DIR/native_tab_bridge.sh" 2>/dev/null
			"$BASE_DIR/native_tab_bridge.sh" apply >/dev/null 2>&1 || true
		fi
		"$SELF_DIR/script/service.sh" start >/dev/null 2>&1 || true
		;;
	boot)
		link_all
		prepare_engine_now
		install_persistent_boot_guard
		cp -f "$SELF_DIR/script/native_tab_bridge.sh" "$BASE_DIR/native_tab_bridge.sh" 2>/dev/null && chmod +x "$BASE_DIR/native_tab_bridge.sh" && "$BASE_DIR/native_tab_bridge.sh" apply >/dev/null 2>&1 || true
		if [ -f "$STATE_DIR/autostart" ]; then
			"$SELF_DIR/script/service.sh" start >/dev/null 2>&1 &
		fi
		;;
	uninstall|remove)
		bash "$SELF_DIR/script/uninstall.sh"
		;;
esac
exit 0
