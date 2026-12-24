#!/bin/bash

SELF_DIR=$(cd "$(dirname "$0")" && pwd)
BASE_DIR="/etc/log/ikdocker"
CFG_DIR="$BASE_DIR/etc"
STATE_DIR="/etc/mnt/plugins/configs/ikdocker"
LNK_HTML="/usr/ikuai/www/plugins/ikdocker"
LNK_FUNC="/usr/ikuai/function/plugin_ikdocker"
OFFICIAL_HTML_LNK="/usr/ikuai/www/plugins/docker"
PERSIST_TAR="$BASE_DIR/ikpkg.tar"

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
	link_official_html
	safe_link "$SELF_DIR/html" "$LNK_HTML"
	safe_link "$SELF_DIR/script/service.sh" "$LNK_FUNC"
	chmod +x "$SELF_DIR/script/service.sh" "$SELF_DIR/script/engine_boot.sh" 2>/dev/null

	cp -f "$SELF_DIR/html/metadata.json" "$SELF_DIR/html/ikdocker.json" 2>/dev/null || true
	cp -f "$SELF_DIR/html/logo.png" "/usr/ikuai/www/plugins/ikdocker.png" 2>/dev/null || true

	# 磁贴 png/html 生成到官方 docker 目录（若该软链指向官方 html 目录，直接在其内落文件即可；绝不 mkdir 替换软链）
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
	# 写入官方 cron 目录并通过官方 crond 机制生效（每分钟自检 /tmp/ikpkg 与自启）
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
	mkdir -p /tmp/ikpkg "$BASE_DIR"
	local merged_gz="/tmp/iktmp/ikpkg_merged.tar.gz"
	if [ ! -f "$SELF_DIR/engine/ikpkg.tar" ] && ls "$SELF_DIR"/engine/ikpkg.tar.gz.part* >/dev/null 2>&1; then
		if [ ! -s "$PERSIST_TAR" ]; then
			cat "$SELF_DIR"/engine/ikpkg.tar.gz.part* > "$merged_gz" 2>/dev/null
			zcat "$merged_gz" > "$PERSIST_TAR.new" 2>/dev/null && mv -f "$PERSIST_TAR.new" "$PERSIST_TAR"
			rm -f "$merged_gz"
		fi
	fi
	if [ -f "$SELF_DIR/engine/ikpkg.tar" ]; then
		if [ ! -s "$PERSIST_TAR" ]; then
			cp -f "$SELF_DIR/engine/ikpkg.tar" "$PERSIST_TAR.new" && mv -f "$PERSIST_TAR.new" "$PERSIST_TAR"
		fi
	fi
	if [ ! -x /tmp/ikpkg/container-bin/dockerd ]; then
		if [ -s "$PERSIST_TAR" ]; then
			tar -xf "$PERSIST_TAR" -C /tmp 2>/dev/null
		elif [ -f "$SELF_DIR/engine/ikpkg.tar" ]; then
			tar -xf "$SELF_DIR/engine/ikpkg.tar" -C /tmp 2>/dev/null
		elif ls "$SELF_DIR"/engine/ikpkg.tar.gz.part* >/dev/null 2>&1; then
			cat "$SELF_DIR"/engine/ikpkg.tar.gz.part* | tar -xz -f - -C /tmp 2>/dev/null
		fi
		chmod +x /tmp/ikpkg/container-bin/* /tmp/ikpkg/container/script/*.lua /tmp/ikpkg/container/script/*.sh 2>/dev/null
	fi
	# 释放 tmpfs 中的包内引擎副本，后续恢复走 sda5 上的持久 tar
	rm -rf "$SELF_DIR/engine" 2>/dev/null
}


apply_login_patch()
{
	if [ -f "$SELF_DIR/script/login_uri.sh" ]; then
		mkdir -p /etc/log/ikdocker
		cp -f "$SELF_DIR/script/login_uri.sh" /etc/log/ikdocker/login_uri.sh 2>/dev/null
		chmod +x /etc/log/ikdocker/login_uri.sh 2>/dev/null
		/etc/log/ikdocker/login_uri.sh patch >/dev/null 2>&1 || true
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
		"$SELF_DIR/script/service.sh" start >/dev/null 2>&1 || true
		;;
	boot)
		link_all
		install_persistent_boot_guard
		if [ -f "$STATE_DIR/autostart" ]; then
			"$SELF_DIR/script/service.sh" start >/dev/null 2>&1 &
		fi
		;;
	uninstall|remove)
		"$SELF_DIR/script/service.sh" stop >/dev/null 2>&1 || true
		rm -f "$LNK_FUNC" "$LNK_HTML" "$CFG_STATE_DIR/../ikdocker/autostart" 2>/dev/null || true
		rm -f /usr/ikuai/www/plugins/ikdocker.png 2>/dev/null || true
		# 保留 /etc/log/ikdocker/storage 容器与应用数据及引擎持久备份，避免误删用户数据
		;;
esac
exit 0
