#!/bin/bash /etc/ikcommon

PLUGIN_NAME="ikdocker"
BASE_DIR="/etc/log/ikdocker"
SELF_DIR="/tmp/iktmp/plugins/ikdocker"
if [ ! -d "$SELF_DIR/script" ]; then
	_rp="$(readlink -f /usr/ikuai/www/plugins/ikdocker 2>/dev/null)"
	[ -n "$_rp" ] && SELF_DIR="$(cd "$_rp/.." 2>/dev/null && pwd)"
fi
BIN_DIR="$BASE_DIR/runtime/docker"
DATA_DIR="$BASE_DIR/data"
CFG_DIR="$BASE_DIR/etc"
CFG_FILE="$CFG_DIR/daemon.json"
ISOLATE_FILE="$CFG_DIR/isolate"
PKG_DIR="$BASE_DIR/pkg"
LOG_FILE="/tmp/iktmp/ikdocker_dockerd.log"
PID_FILE="/tmp/iktmp/ikdocker.pid"
WD_PID_FILE="/tmp/iktmp/ikdocker_wd.pid"
VIEW_LOG="/tmp/iktmp/ikdocker_view.log"
PULL_LOG="/tmp/iktmp/ikdocker_pull.log"
PULL_RC="/tmp/iktmp/ikdocker_pull.rc"
CFG_STATE_DIR="/etc/mnt/plugins/configs/ikdocker"
AUTOSTART_FILE="$CFG_STATE_DIR/autostart"
SOCK="/var/run/docker.sock"
ISOLATE_RULE='PREROUTING -i docker0 -m addrtype ! --dst-type LOCAL -j RETURN'

export PATH="$BIN_DIR:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"
export DOCKER_CLI_EXPERIMENTAL=disabled

DOCKERD="/tmp/ikpkg/container-bin/dockerd"
DOCKER="/tmp/ikpkg/container-bin/docker"
DEFAULT_MIRRORS=""
ENGINE_BACKUP="/etc/log/official-docker/ikpkg-backup.tar"

show()
{
	Show __json_result__
}

urldecode()
{
	local s="$1"
	printf '%b' "${s//%/\\x}"
}

jesc()
{
	printf '%s' "$1" | jq -R -s . 2>/dev/null | sed 's/\$/\\u0024/g; s/`/\\u0060/g'
}

to_bool_num()
{
	case "$1" in
		1|true|TRUE|yes|on) echo 1 ;;
		*) echo 0 ;;
	esac
}

safe_link()
{
	local src="$1" dst="$2"
	# BusyBox 不支持 ln -n；只删软链本身，绝不写穿软链或覆盖实体目录
	if [ -L "$dst" ]; then
		rm -f "$dst" 2>/dev/null
	elif [ -e "$dst" ]; then
		return 0
	fi
	ln -s "$src" "$dst" 2>/dev/null
}

csv_to_json_array()
{
	local out="" item
	for item in $(printf '%s' "$1" | tr ',' ' '); do
		[ -z "$item" ] && continue
		out="${out:+$out,}\"$item\""
	done
	printf '[%s]' "$out"
}

find_persistent_ipk()
{
	local p
	for p in /etc/log/plugins/ikdocker.ipk /etc/mnt/plugins/ikdocker.ipk /etc/disk/*/ik-plugin-dir/ikdocker.ipk; do
		if [ -s "$p" ]; then
			echo "$p"
			return 0
		fi
	done
	return 1
}

PERSIST_TAR="/etc/log/ikdocker/ikpkg.tar"

link_official_html()
{
	local dst="/usr/ikuai/www/plugins/docker"
	local src="/tmp/ikpkg/container/html"
	[ -d "$src" ] || return 0
	if [ -e "$dst" ] && [ ! -L "$dst" ]; then
		# 合并固件预置的普通磁贴目录进官方 html 目录，保留第三方磁贴同时恢复 docker.html/console
		cp -rf "$dst"/* "$src"/ 2>/dev/null || true
		rm -rf "$dst" 2>/dev/null || true
	fi
	safe_link "$src" "$dst"
}

ensure_official_engine()
{
	BASE_DIR="/etc/log/ikdocker"
	local disk_dir="$BASE_DIR/ikpkg"
	mkdir -p "$disk_dir" /tmp/ikpkg "$BASE_DIR" 2>/dev/null

	# 优先从持久磁盘目录直接建立软链（重启后 tmpfs 清空，磁盘目录常驻，零内存解压）
	local sub
	for sub in container container-bin; do
		if [ -d "$disk_dir/$sub" ]; then
			if [ -L "/tmp/ikpkg/$sub" ]; then
				rm -f "/tmp/ikpkg/$sub" 2>/dev/null
			elif [ -d "/tmp/ikpkg/$sub" ]; then
				rm -rf "/tmp/ikpkg/$sub" 2>/dev/null
			fi
			ln -s "$disk_dir/$sub" "/tmp/ikpkg/$sub" 2>/dev/null
		fi
	done

	# 磁盘目录不存在时才从包内或旧版持久 tar 流式解到磁盘目录
	if [ ! -x "$DOCKERD" ] || [ ! -f /tmp/ikpkg/container/script/docker_server.sh ]; then
		local self_dir local_tar ipk_path
		self_dir=$(cd "$(dirname "$0")/.." 2>/dev/null && pwd)
		[ -n "$self_dir" ] || self_dir="/tmp/iktmp/plugins/ikdocker"
		local_tar="$self_dir/engine/ikpkg.tar"
		mkdir -p "$BASE_DIR"

		if [ -f "$local_tar" ]; then
			tar -xf "$local_tar" -C "$BASE_DIR" 2>/dev/null
		elif ls "$self_dir"/engine/ikpkg.tar.gz.part* >/dev/null 2>&1; then
			cat "$self_dir"/engine/ikpkg.tar.gz.part* | zcat 2>/dev/null | tar -xf - -C "$BASE_DIR" 2>/dev/null
		elif [ -s "$PERSIST_TAR" ]; then
			tar -xf "$PERSIST_TAR" -C "$BASE_DIR" 2>/dev/null
		else
			ipk_path=$(find_persistent_ipk)
			if [ -n "$ipk_path" ]; then
				tar -xzOf "$ipk_path" ./engine/ikpkg.tar 2>/dev/null | tar -xf - -C "$BASE_DIR" 2>/dev/null
				if [ ! -x "$disk_dir/container-bin/dockerd" ]; then
					mkdir -p /tmp/iktmp/.ik_parts
					tar -xzf "$ipk_path" -C /tmp/iktmp/.ik_parts ./engine 2>/dev/null
					cat /tmp/iktmp/.ik_parts/engine/ikpkg.tar.gz.part* 2>/dev/null | zcat 2>/dev/null | tar -xf - -C "$BASE_DIR" 2>/dev/null
					rm -rf /tmp/iktmp/.ik_parts 2>/dev/null
				fi
			fi
		fi
		chmod +x "$disk_dir"/container-bin/* "$disk_dir"/container/script/*.lua "$disk_dir"/container/script/*.sh 2>/dev/null
		for sub in container container-bin; do
			if [ -d "$disk_dir/$sub" ]; then
				[ -L "/tmp/ikpkg/$sub" ] && rm -f "/tmp/ikpkg/$sub" 2>/dev/null
				[ ! -e "/tmp/ikpkg/$sub" ] && ln -s "$disk_dir/$sub" "/tmp/ikpkg/$sub" 2>/dev/null
			fi
		done
	fi

	chmod +x /tmp/ikpkg/container-bin/* /tmp/ikpkg/container/script/*.lua /tmp/ikpkg/container/script/*.sh 2>/dev/null
	local fn
	for fn in docker_server docker_container docker_image docker_network docker_compose; do
		if [ -f "/tmp/ikpkg/container/script/$fn.sh" ]; then
			safe_link "/tmp/ikpkg/container/script/$fn.sh" "/usr/ikuai/function/$fn"
		fi
	done
	[ ! -e /usr/bin/luajit ] && [ -x /usr/bin/ikluajit ] && ln -s /usr/bin/ikluajit /usr/bin/luajit 2>/dev/null || true
	if [ -x "$DOCKER" ]; then
		safe_link "$DOCKER" /usr/bin/docker
		safe_link "$DOCKER" /usr/sbin/docker
	fi
	if [ -x /tmp/ikpkg/container-bin/docker-compose ]; then
		safe_link /tmp/ikpkg/container-bin/docker-compose /usr/bin/docker-compose
		safe_link /tmp/ikpkg/container-bin/docker-compose /usr/sbin/docker-compose
	fi
	if [ -f /tmp/ikpkg/container/script/ikdocker.lua ]; then
		safe_link /tmp/ikpkg/container/script/ikdocker.lua /usr/sbin/ikdocker
	fi
	if [ -f /tmp/ikpkg/container/script/docker_stats.lua ]; then
		safe_link /tmp/ikpkg/container/script/docker_stats.lua /usr/sbin/docker_stats
	fi
	if [ -d /tmp/ikpkg/container/html ]; then
		link_official_html
	fi
	mkdir -p "$BIN_DIR"
	local b bn
	for b in /tmp/ikpkg/container-bin/*; do
		[ -f "$b" ] || continue
		bn=$(basename "$b")
		safe_link "$b" "$BIN_DIR/$bn"
	done
	# 清理包内副本与旧版 tar 备份释放 tmpfs 和磁盘
	[ -d "$self_dir/engine" ] && rm -rf "$self_dir/engine" 2>/dev/null
	[ -f "$PERSIST_TAR" ] && [ -x "$disk_dir/container-bin/dockerd" ] && rm -f "$PERSIST_TAR" 2>/dev/null
	[ -x "$DOCKERD" ] && [ -x "$DOCKER" ] && [ -f /tmp/ikpkg/container/script/docker_server.sh ]
}

# 免分区工作盘：确保 /etc/disk_user/<workdisk> 软链指向非 rootfs 的持久大盘（sda5 /etc/log）
ensure_workdisk_no_partition()
{
	local db="/etc/mnt/ikuai/docker.db"
	local conf="/tmp/ikpkg/container/script/docker.conf"
	[ -f "$conf" ] || return 0
	mkdir -p /etc/mnt/ikuai /etc/disk_user /etc/log/ikdocker/storage "$CFG_STATE_DIR"
	if [ ! -s "$db" ]; then
		sqlite3 "$db" < "$conf" 2>/dev/null
	fi

	local root_dev cur_wd real wd_dev use_wd
	root_dev=$(stat -c %d / 2>/dev/null)
	cur_wd=$(sqlite3 "$db" "select workdisk from global limit 1" 2>/dev/null)
	use_wd="data"
	if [ -n "$cur_wd" ]; then
		real=$(readlink -f "/etc/disk_user/$cur_wd" 2>/dev/null)
		if [ -L "/etc/disk_user/$cur_wd" ] && [ -n "$real" ] && [ -d "$real" ]; then
			wd_dev=$(stat -c %d "$real" 2>/dev/null)
			if [ -n "$wd_dev" ] && [ "$wd_dev" != "$root_dev" ]; then
				use_wd="$cur_wd"
			fi
		fi
	fi
	# data 若指向满掉的 rootfs 假目录，删掉假软链重建指向大盘
	local data_real data_dev
	data_real=$(readlink -f /etc/disk_user/data 2>/dev/null)
	if [ -L /etc/disk_user/data ] && [ -n "$data_real" ]; then
		data_dev=$(stat -c %d "$data_real" 2>/dev/null)
		if [ "$data_dev" = "$root_dev" ] || [ ! -w "$data_real" ]; then
			rm -f /etc/disk_user/data 2>/dev/null
		fi
	fi
	if [ ! -L /etc/disk_user/data ]; then
		[ -e /etc/disk_user/data ] || safe_link /etc/log/ikdocker/storage /etc/disk_user/data
	fi
	if [ "$use_wd" != "data" ] && [ ! -L "/etc/disk_user/$use_wd" ]; then
		use_wd="data"
	fi
	# 若最终选 use_wd=data 而 data 不可用，则建 ikd_stor 软链
	if [ "$use_wd" = "data" ] && [ ! -d /etc/disk_user/data ]; then
		safe_link /etc/log/ikdocker/storage /etc/disk_user/ikd_stor
		use_wd="ikd_stor"
	fi

	local cur_mirrors
	cur_mirrors=$(sqlite3 "$db" "select mirrors from global limit 1" 2>/dev/null)
	if [ -f "$CFG_DIR/custom_mirrors" ]; then
		cur_mirrors=$(cat "$CFG_DIR/custom_mirrors")
	fi
	local has_row
	has_row=$(sqlite3 "$db" "select count(*) from global" 2>/dev/null)
	if [ "$has_row" = "0" ] || [ -z "$has_row" ]; then
		sqlite3 "$db" "insert into global(id,enabled,workdisk,mirrors,comment,autostart) values(1,'yes','$use_wd','$cur_mirrors','',1)" 2>/dev/null
	else
		sqlite3 "$db" "update global set workdisk='$use_wd', enabled='yes', mirrors='$cur_mirrors' where rowid=1" 2>/dev/null
	fi
	return 0
}

engine_installed()
{
	ensure_official_engine && echo 1 || echo 0
}

engine_running()
{
	if [ -x "$DOCKER" ] && "$DOCKER" info >/dev/null 2>&1; then
		echo 1
	else
		echo 0
	fi
}

ensure_daemon_json()
{
	ensure_official_engine
	ensure_workdisk_no_partition
	# 安装/启动时同步原生 Docker 栏入口桥接与存储盘可见性
	if [ -f "$SELF_DIR/native_tab_bridge.sh" ]; then
		cp -f "$SELF_DIR/native_tab_bridge.sh" "$BASE_DIR/native_tab_bridge.sh" 2>/dev/null
		chmod +x "$BASE_DIR/native_tab_bridge.sh" 2>/dev/null
	fi
	if [ -x "$BASE_DIR/native_tab_bridge.sh" ]; then
		"$BASE_DIR/native_tab_bridge.sh" apply >/dev/null 2>&1 || true
	fi
	mkdir -p "$CFG_DIR" "$PKG_DIR" "$CFG_STATE_DIR"

	local cur_mirrors ndns nlsize
	cur_mirrors=$(sqlite3 /etc/mnt/ikuai/docker.db "select mirrors from global limit 1" 2>/dev/null)
	if [ -f "$CFG_DIR/custom_mirrors" ]; then
		cur_mirrors=$(cat "$CFG_DIR/custom_mirrors")
	fi
	ndns="223.5.5.5,119.29.29.29"
	nlsize="10m"
	if [ -f "$CFG_FILE" ] && jq empty "$CFG_FILE" >/dev/null 2>&1; then
		ndns=$(jq -r '(.dns // ["223.5.5.5"]) | join(",")' "$CFG_FILE" 2>/dev/null)
		nlsize=$(jq -r '.["log-opts"]["max-size"] // "10m"' "$CFG_FILE" 2>/dev/null)
	fi
	case "$nlsize" in *m|*k) ;; *) nlsize="10m" ;; esac

	local dns_csv mir_csv dns_arr mir_arr mir_field
	dns_csv=$(printf '%s' "$ndns" | tr ',' '\n' | sed 's/^ *//;s/ *$//' | grep -E '^[0-9]{1,3}(\.[0-9]{1,3}){3}$' | tr '\n' ',' | sed 's/,$//')
	[ -z "$dns_csv" ] && dns_csv="223.5.5.5,119.29.29.29"
	mir_csv=$(printf '%s' "$cur_mirrors" | tr ',' '\n' | sed 's/^ *//;s/ *$//' | grep -E '^https?://' | tr '\n' ',' | sed 's/,$//')
	dns_arr=$(csv_to_json_array "$dns_csv")
	mir_arr=$(csv_to_json_array "$mir_csv")
	mir_field=""
	[ -n "$mir_csv" ] && mir_field=",\"registry-mirrors\":$mir_arr"

	# 插件配置存档
	printf '{"dns":%s,"log-driver":"json-file","log-opts":{"max-size":"%s","max-file":"3"},"iptables":false%s}\n' \
		"$dns_arr" "$nlsize" "$mir_field" > "$CFG_FILE.tmp" && mv -f "$CFG_FILE.tmp" "$CFG_FILE"

	# 官方 __start_dockerd 生成的 /tmp/ikpkg/container/script/daemon.json 同构文件（dns 一并写入）
	local official_cfg="/tmp/ikpkg/container/script/daemon.json"
	printf '{"storage-driver":"overlay2","log-driver":"json-file","log-opts":{"max-size":"%s","max-file":"3"},"dns":%s%s}\n' \
		"$nlsize" "$dns_arr" "$mir_field" > "$official_cfg.tmp" && mv -f "$official_cfg.tmp" "$official_cfg"

	if [ ! -f "$ISOLATE_FILE" ] && [ ! -f "$CFG_DIR/.isolate_initialized" ]; then
		touch "$ISOLATE_FILE"
		touch "$CFG_DIR/.isolate_initialized"
	fi
	return 0
}

ensure_app_network()
{
	[ -x /tmp/ikpkg/container/script/ikdocker.lua ] || return 0
	if ! "$DOCKER" network inspect doc_app_default >/dev/null 2>&1; then
		if [ -x /usr/ikuai/script/appmarket.sh ]; then
			/usr/ikuai/script/appmarket.sh app_network_init >/dev/null 2>&1
		fi
	fi
	if ! "$DOCKER" network inspect doc_app_default >/dev/null 2>&1; then
		local v
		for v in $(seq 20 40); do
			if /tmp/ikpkg/container/script/ikdocker.lua network_add name=doc_app_default subnet="172.18.$v.0/24" gateway="172.18.$v.1" comment="App" >/dev/null 2>&1; then
				break
			fi
		done
	fi
	return 0
}

iso_is_first()
{
	local r
	r=$(iptables -t nat -S PREROUTING 2>/dev/null | awk '
		/-P PREROUTING/ { next }
		/PREROUTING/ {
			if ($0 ~ /-i docker0/ && $0 ~ /RETURN/) print "yes";
			else print "no";
			exit;
		}')
	[ "$r" = "yes" ] && echo 1 || echo 0
}

ensure_login_uri_fix()
{
	mkdir -p /etc/log/ikdocker
	local src_sh="$(cd "$(dirname "${BASH_SOURCE[0]}")" 2>/dev/null && pwd)/login_uri.sh"
	if [ -f "$src_sh" ]; then
		cp -f "$src_sh" /etc/log/ikdocker/login_uri.sh 2>/dev/null
		chmod +x /etc/log/ikdocker/login_uri.sh 2>/dev/null
	fi
	[ -x /etc/log/ikdocker/login_uri.sh ] && /etc/log/ikdocker/login_uri.sh patch >/dev/null 2>&1 || true
	return 0
}


apply_isolation()
{
	if [ "$(iso_is_first)" != "1" ]; then
		while iptables -t nat -C PREROUTING -i docker0 -m addrtype '!' --dst-type LOCAL -j RETURN 2>/dev/null; do
			iptables -t nat -D PREROUTING -i docker0 -m addrtype '!' --dst-type LOCAL -j RETURN 2>/dev/null || break
		done
		iptables -t nat -I PREROUTING 1 -i docker0 -m addrtype '!' --dst-type LOCAL -j RETURN 2>/dev/null
	fi
	[ -x /etc/log/ikdocker/login_uri.sh ] && /etc/log/ikdocker/login_uri.sh all >/dev/null 2>&1
	return 0
}

remove_isolation()
{
	local n=0
	while [ $n -lt 10 ] && iptables -t nat -C $ISOLATE_RULE 2>/dev/null; do
		iptables -t nat -D $ISOLATE_RULE 2>/dev/null || break
		n=$((n+1))
	done
	return 0
}

start_watchdog()
{
	local old
	old=$(cat "$WD_PID_FILE" 2>/dev/null)
	if [ -n "$old" ] && [ -d "/proc/$old" ] && grep -q 'plugin_ikdocker\|service.sh' "/proc/$old/cmdline" 2>/dev/null; then
		return 0
	fi
	(
		trap '' HUP
		while true; do
			sleep 20
			[ -f "$AUTOSTART_FILE" ] || break
			if [ "$(engine_running)" != "1" ]; then
				start >/dev/null 2>&1
			else
				[ -f "$ISOLATE_FILE" ] && apply_isolation
			fi
		done
		rm -f "$WD_PID_FILE"
	) </dev/null >>/tmp/iktmp/ikdocker_wd.log 2>&1 &
	echo $! > "$WD_PID_FILE"
	disown $! 2>/dev/null
	return 0
}

stop_watchdog()
{
	local old
	old=$(cat "$WD_PID_FILE" 2>/dev/null)
	if [ -n "$old" ]; then
		kill "$old" 2>/dev/null
	fi
	rm -f "$WD_PID_FILE"
	return 0
}

start()
{
	if [ "$(engine_installed)" != "1" ]; then
		echo "Docker runtime unpack failed" >&2
		return 1
	fi
	cgroupfs-mount >/dev/null 2>&1 || true
	ensure_daemon_json

	if [ "$(engine_running)" != "1" ]; then
		# 只清理非本引擎的残留 dockerd（如升级前 24.0.9 自编译引擎），不碰无关进程
		local p i
		for p in $(pidof dockerd 2>/dev/null); do
			if ! grep -aq '/tmp/ikpkg/container-bin/dockerd' "/proc/$p/cmdline" 2>/dev/null; then
				kill "$p" 2>/dev/null
			fi
		done
		i=0
		while [ $i -lt 8 ] && pidof dockerd >/dev/null 2>&1; do
			sleep 1
			i=$((i+1))
		done
		for p in $(pidof dockerd 2>/dev/null); do
			if ! grep -aq '/tmp/ikpkg/container-bin/dockerd' "/proc/$p/cmdline" 2>/dev/null; then
				kill -9 "$p" 2>/dev/null
			fi
		done

		local real_storage
		real_storage=$(readlink /etc/disk_user/data 2>/dev/null)
		[ -z "$real_storage" ] && real_storage="/etc/log/ikdocker/storage"
		local wpath="$real_storage/Docker"
		mkdir -p "$wpath/lib" "$wpath/run"

		# 写官方格式 /tmp/iktmp/dockerd.status，兼容官方 docker_server __monitor_dockerd 守护
		cat > /tmp/iktmp/dockerd.status <<EOF
export PATH=\$PATH:/tmp/ikpkg/container-bin
dockerd --config-file=/tmp/ikpkg/container/script/daemon.json --bridge=none --ip-forward=false --ip-masq=false --iptables=false --ip6tables=false --data-root=$wpath/lib --exec-root=$wpath/run --selinux-enabled=false --group root >/dev/null 2>&1 &
EOF
		rm -f "$SOCK"
		sh /tmp/iktmp/dockerd.status >>"$LOG_FILE" 2>&1

		i=0
		while [ $i -lt 40 ]; do
			if [ "$(engine_running)" = "1" ]; then
				break
			fi
			sleep 1
			i=$((i+1))
		done
	fi

	if [ "$(engine_running)" != "1" ]; then
		tail -n 10 "$LOG_FILE" >&2 2>/dev/null
		return 1
	fi

	ensure_app_network
	ensure_login_uri_fix
	[ -x /etc/log/ikdocker/login_uri.sh ] && /etc/log/ikdocker/login_uri.sh all >/dev/null 2>&1
	[ -f "$ISOLATE_FILE" ] && apply_isolation
	start_watchdog

	# 同步挂上官方每分钟守护（若系统支持 crond_insert）
	if type crond_insert >/dev/null 2>&1 && type crond_commit >/dev/null 2>&1; then
		(crond_clean dockerd_server; crond_insert dockerd_server "* * * * * /usr/ikuai/function/docker_server __monitor_dockerd"; crond_commit) >/dev/null 2>&1 || true
	fi
	return 0
}

stop()
{
	stop_watchdog
	local p i=0
	for p in $(pidof dockerd 2>/dev/null); do
		if grep -aq '/tmp/ikpkg/container/script/daemon.json' "/proc/$p/cmdline" 2>/dev/null; then
			kill "$p" 2>/dev/null
		fi
	done
	while [ $i -lt 10 ]; do
		local alive=0
		for p in $(pidof dockerd 2>/dev/null); do
			grep -aq '/tmp/ikpkg/container/script/daemon.json' "/proc/$p/cmdline" 2>/dev/null && alive=1
		done
		[ "$alive" = "0" ] && break
		sleep 1
		i=$((i+1))
	done
	for p in $(pidof dockerd 2>/dev/null); do
		grep -aq '/tmp/ikpkg/container/script/daemon.json' "/proc/$p/cmdline" 2>/dev/null && kill -9 "$p" 2>/dev/null
	done
	for p in $(pidof containerd 2>/dev/null); do
		if grep -aq '/etc/log/ikdocker\|/tmp/ikpkg/container' "/proc/$p/cmdline" 2>/dev/null; then
			kill "$p" 2>/dev/null
		fi
	done
	rm -f "$PID_FILE"
	return 0
}

restart()
{
	stop
	start
}

set_auto_start()
{
	local v
	v=$(to_bool_num "$autostart")
	mkdir -p "$CFG_STATE_DIR"
	if [ "$v" = "1" ]; then
		touch "$AUTOSTART_FILE"
		sqlite3 /etc/mnt/ikuai/docker.db "update global set enabled='yes' where rowid=1" 2>/dev/null
		start_watchdog
	else
		rm -f "$AUTOSTART_FILE"
		sqlite3 /etc/mnt/ikuai/docker.db "update global set enabled='no' where rowid=1" 2>/dev/null
	fi
	return 0
}

set_isolate()
{
	local v
	v=$(to_bool_num "$isolate")
	mkdir -p "$CFG_DIR"
	touch "$CFG_DIR/.isolate_initialized"
	if [ "$v" = "1" ]; then
		touch "$ISOLATE_FILE"
		apply_isolation
	else
		rm -f "$ISOLATE_FILE"
		remove_isolation
	fi
	return 0
}

check_proc()
{
	# 只统计宿主机命名空间内的进程，排除 Docker 容器内同名进程
	local name="$1" p cg
	for p in $(pidof "$name" 2>/dev/null); do
		[ -r "/proc/$p/cgroup" ] || continue
		cg=$(cat "/proc/$p/cgroup" 2>/dev/null)
		case "$cg" in
			*/docker/*|*/kubepods/*|*/lxc/*) continue ;;
		esac
		echo 1
		return 0
	done
	echo 0
}

check_container_proc()
{
	# 统计容器内运行的同名进程（用于区分宿主插件与容器应用）
	local name="$1" p cg
	for p in $(pidof "$name" 2>/dev/null); do
		cg=$(cat "/proc/$p/cgroup" 2>/dev/null)
		case "$cg" in
			*/docker/*) echo 1; return 0 ;;
		esac
	done
	echo 0
}

plugin_installed()
{
	local pn="$1"
	if [ -d "/tmp/iktmp/plugins/$pn" ] || [ -e "/usr/ikuai/function/plugin_$pn" ] || [ -e "/usr/ikuai/www/plugins/$pn" ] || ls /etc/log/plugins/${pn}*.ipk >/dev/null 2>&1 || ls /etc/mnt/plugins/${pn}*.ipk >/dev/null 2>&1; then
		echo 1
	else
		echo 0
	fi
}

__show_data()
{
	ensure_daemon_json
	local status installed autostart isolated
	status=$(engine_running)
	engine_installed=$(engine_installed)
	autostart=0; [ -f "$AUTOSTART_FILE" ] && autostart=1
	isolated=0; [ -f "$ISOLATE_FILE" ] && isolated=1

	local version="-" driver="-" ctr_total=0 ctr_running=0 img_total=0 disk_free="-" disk_used="-" mem_total=0 mem_used=0 bip="-"
	if [ "$status" = "1" ]; then
		version=$($DOCKER version --format '{{.Server.Version}}' 2>/dev/null)
		driver=$($DOCKER info --format '{{.Driver}}' 2>/dev/null)
		ctr_running=$($DOCKER ps -q 2>/dev/null | wc -l | tr -d ' ')
		ctr_total=$($DOCKER ps -aq 2>/dev/null | wc -l | tr -d ' ')
		img_total=$($DOCKER images -q 2>/dev/null | sort -u | wc -l | tr -d ' ')
		bip=$(ip -4 addr show br-doc_app 2>/dev/null | awk '/inet /{print $2}' | head -n 1)
		[ -z "$bip" ] && bip=$(docker network inspect doc_app_default --format '{{range .IPAM.Config}}{{.Gateway}}{{end}}' 2>/dev/null | awk '{print $1"/24"}')
		local mt ma
		mt=$(awk '/MemTotal/{print int($2/1024)}' /proc/meminfo)
		ma=$(awk '/MemAvailable/{print int($2/1024)}' /proc/meminfo)
		mem_total=$mt
		mem_used=$((mt - ma))
	fi
	local dfinfo
	dfinfo=$(df -k "$BASE_DIR" 2>/dev/null | tail -n 1)
	disk_free=$(echo "$dfinfo" | awk '{printf "%.1f GB", $4/1048576}')
	disk_used=$(du -sh /etc/disk_user/data/Docker/lib 2>/dev/null | awk '{print $1}')

	local iso_rule_ok
	iso_rule_ok=$(iso_is_first)

	# 原有插件共存检查
	local sc_p ag_p sd_p fb_p kl_p dns5353_redir proxy_preserve
	sc_p=$(check_proc CrashCore)
	ag_p=$(check_proc AdGuardHome)
	sd_p=$(check_proc smartdns)
	fb_p=$(check_proc filebrowser)
	kl_p=$(check_proc vlmcsd)
	local sc_inst ag_inst sd_inst fb_inst kl_inst sd_ctr
	sc_inst=$(plugin_installed shellcrash)
	ag_inst=$(plugin_installed adguard)
	sd_inst=$(plugin_installed smartdns)
	fb_inst=$(plugin_installed filebrowser)
	kl_inst=$(plugin_installed vlmcsd)
	sd_ctr=$(check_container_proc smartdns)
	if iptables -t nat -S PREROUTING 2>/dev/null | grep -q 'dport 53.*5353\|--to-ports 5353'; then dns5353_redir=1; else dns5353_redir=0; fi
	if [ "$sc_p" = "1" ] || iptables -t nat -S PREROUTING 2>/dev/null | grep -qi 'shellcrash\|clash\|Crash'; then proxy_preserve=1; else proxy_preserve=0; fi

	# 容器数组 JSON
	local ctr_json
	ctr_json=$($DOCKER ps -a --no-trunc --format '{{.ID}}\t{{.Names}}\t{{.Image}}\t{{.Status}}\t{{.State}}\t{{.Ports}}' 2>/dev/null | awk -F'\t' '
		BEGIN { first=1; printf "[" }
		{
			if (!first) printf ","; first=0;
			gsub(/\\/,"\\\\"); gsub(/"/,"\\\"");
			for(i=1;i<=6;i++){}
			printf "{\"id\":\"%s\",\"name\":\"%s\",\"image\":\"%s\",\"status\":\"%s\",\"state\":\"%s\",\"ports\":\"%s\"}", substr($1,1,12), $2, $3, $4, $5, $6
		}
		END { printf "]" }')
	# 清理可能干扰外层 eval 的 $ 与反引号（awk 已处理引号反斜杠，容器字段内无 $ 反引号除非镜像名含，再兜底一次）
	ctr_json=$(printf '%s' "$ctr_json" | sed 's/\$/\\u0024/g; s/`/\\u0060/g')

	# 镜像数组 JSON
	local img_json
	img_json=$($DOCKER images --format '{{.ID}}\t{{.Repository}}:{{.Tag}}\t{{.Size}}' 2>/dev/null | grep -v '<none>' | awk -F'\t' '
		BEGIN { first=1; printf "[" }
		{
			if (!first) printf ","; first=0;
			gsub(/\\/,"\\\\"); gsub(/"/,"\\\"");
			printf "{\"id\":\"%s\",\"repo\":\"%s\",\"size\":\"%s\"}", $1, $2, $3
		}
		END { printf "]" }')
	img_json=$(printf '%s' "$img_json" | sed 's/\$/\\u0024/g; s/`/\\u0060/g')

	# daemon 配置回读
	local cfg_bip cfg_dns cfg_mirrors cfg_lsize
	cfg_bip=$(ip -4 addr show br-doc_app 2>/dev/null | awk '/inet /{print $2}' | head -n 1)
	[ -z "$cfg_bip" ] && cfg_bip=$(docker network inspect doc_app_default --format '{{range .IPAM.Config}}{{.Gateway}}{{end}}' 2>/dev/null | awk '{print $1"/24"}')
	[ -z "$cfg_bip" ] && cfg_bip="auto"
	cfg_dns=$(jq -r '(.dns // ["223.5.5.5"]) | join(",")' "$CFG_FILE" 2>/dev/null)
	cfg_mirrors=$(jq -r '(.["registry-mirrors"] // []) | join(",")' /tmp/ikpkg/container/script/daemon.json 2>/dev/null)
	[ -z "$cfg_mirrors" ] && cfg_mirrors=$(jq -r '(.["registry-mirrors"] // []) | join(",")' "$CFG_FILE" 2>/dev/null)
	cfg_lsize=$(jq -r '.["log-opts"]["max-size"] // "10m"' "$CFG_FILE" 2>/dev/null)

	local storage_driver="$driver" bridge_ip="$bip"
	local sc_proc=$sc_p ag_proc=$ag_p sd_proc=$sd_p fb_proc=$fb_p kl_proc=$kl_p dns5353_intact=$dns5353_redir proxy_intact=$proxy_preserve
	local sc_installed=$sc_inst ag_installed=$ag_inst sd_installed=$sd_inst fb_installed=$fb_inst kl_installed=$kl_inst sd_container_proc=$sd_ctr
	local containers="$ctr_json" images="$img_json"

	json_append __json_result__ status:int engine_installed:int autostart:int isolated:int
	json_append __json_result__ version:str storage_driver:str ctr_total:int ctr_running:int img_total:int
	json_append __json_result__ bridge_ip:str disk_used:str disk_free:str mem_total:int mem_used:int
	json_append __json_result__ iso_rule_ok:int sc_proc:int ag_proc:int sd_proc:int fb_proc:int kl_proc:int dns5353_intact:int proxy_intact:int
	json_append __json_result__ sc_installed:int ag_installed:int sd_installed:int fb_installed:int kl_installed:int sd_container_proc:int
	json_append __json_result__ containers:json images:json
	json_append __json_result__ cfg_bip:str cfg_dns:str cfg_mirrors:str cfg_lsize:str
	return 0
}

__show_log()
{
	local content=""
	if [ -f "$VIEW_LOG" ]; then
		content=$(tail -n 300 "$VIEW_LOG")
	fi
	local log
	log=$(jesc "$content")
	json_append __json_result__ log:json
}

__show_pull()
{
	local st="idle" tail_txt=""
	if [ -f "$PULL_RC" ]; then
		local rc
		rc=$(cat "$PULL_RC" 2>/dev/null)
		if [ "$rc" = "0" ]; then st="done"; else st="fail"; fi
	elif [ -f "$PULL_LOG" ] && pidof docker >/dev/null 2>&1 && grep -q 'pull' /proc/$(pgrep -f "docker pull" | head -n 1)/cmdline 2>/dev/null; then
		st="running"
	fi
	if [ -f "$PULL_LOG" ]; then
		tail_txt=$(tail -n 15 "$PULL_LOG" | tr '\r' '\n' | tail -n 15)
	fi
	local j_st j_tail
	j_st=$(jesc "$st"); j_tail=$(jesc "$tail_txt")
	pull_status="$j_st"; pull_tail="$j_tail"
	json_append __json_result__ pull_status:json pull_tail:json
	return 0
}

pull_image()
{
	local img
	img=$(urldecode "${image:-}")
	[ -z "$img" ] && { echo "镜像名不能为空" >&2; return 1; }
	if ! printf '%s' "$img" | grep -qE '^[a-zA-Z0-9][a-zA-Z0-9._/:@-]*$'; then
		echo "镜像名格式不合法" >&2
		return 1
	fi
	if [ "$(engine_running)" != "1" ]; then
		start || return 1
	fi
	rm -f "$PULL_RC"
	(
		trap '' HUP
		"$DOCKER" pull "$img" > "$PULL_LOG" 2>&1
		echo $? > "$PULL_RC"
	) </dev/null >/dev/null 2>&1 &
	disown $! 2>/dev/null
	return 0
}

remove_image()
{
	local img
	img=$(urldecode "$image")
	[ -z "$img" ] && { echo "镜像名不能为空" >&2; return 1; }
	if ! printf '%s' "$img" | grep -qE '^[a-zA-Z0-9][a-zA-Z0-9._/:@-]*$'; then
		echo "镜像名格式不合法" >&2
		return 1
	fi
	"$DOCKER" rmi "$img" > "$VIEW_LOG" 2>&1
	local rc=$?
	[ $rc -ne 0 ] && { tail -n 3 "$VIEW_LOG" >&2; return 1; }
	return 0
}

container_op()
{
	local c_op c_id c_tail
	c_op=$(urldecode "$op")
	c_id=$(urldecode "$id")
	c_tail=$(urldecode "${tail:-200}")
	[ -z "$c_id" ] && { echo "缺少容器标识" >&2; return 1; }
	if ! printf '%s' "$c_id" | grep -qE '^[a-zA-Z0-9][a-zA-Z0-9_.-]*$'; then
		echo "容器标识不合法" >&2
		return 1
	fi
	case "$c_tail" in ''|*[!0-9]*) c_tail=200 ;; esac
	[ "$c_tail" -gt 500 ] && c_tail=500

	case "$c_op" in
		start|stop|restart)
			"$DOCKER" "$c_op" "$c_id" > "$VIEW_LOG" 2>&1 || { cat "$VIEW_LOG" >&2; return 1; }
			;;
		rm)
			"$DOCKER" rm -f "$c_id" > "$VIEW_LOG" 2>&1 || { cat "$VIEW_LOG" >&2; return 1; }
			;;
		logs)
			"$DOCKER" logs --tail "$c_tail" "$c_id" > "$VIEW_LOG" 2>&1
			;;
		*)
			echo "不支持的操作: $c_op" >&2
			return 1
			;;
	esac
	return 0
}

create_container()
{
	local raw
	raw=$(urldecode "$cfg")
	[ -z "$raw" ] && { echo "缺少创建参数" >&2; return 1; }
	if ! printf '%s' "$raw" | jq empty >/dev/null 2>&1; then
		echo "创建参数 JSON 解析失败" >&2
		return 1
	fi

	local img name netmode restart_policy mem_mb cmd_str
	img=$(printf '%s' "$raw" | jq -r '.image // ""')
	name=$(printf '%s' "$raw" | jq -r '.name // ""')
	netmode=$(printf '%s' "$raw" | jq -r '.net_mode // "bridge"')
	restart_policy=$(printf '%s' "$raw" | jq -r '.restart // "unless-stopped"')
	mem_mb=$(printf '%s' "$raw" | jq -r '.memory // ""')
	cmd_str=$(printf '%s' "$raw" | jq -r '.cmd // ""')

	if ! printf '%s' "$img" | grep -qE '^[a-zA-Z0-9][a-zA-Z0-9._/:@-]*$'; then
		echo "镜像名不合法" >&2; return 1
	fi
	if [ -n "$name" ] && ! printf '%s' "$name" | grep -qE '^[a-zA-Z0-9][a-zA-Z0-9_.-]*$'; then
		echo "容器名不合法（只允许字母数字、下划线、点、横线）" >&2; return 1
	fi
	[ "$netmode" = "bridge" ] && netmode="doc_app_default"
	[ "$netmode" != "doc_app_default" ] && [ "$netmode" != "host" ] && { echo "网络模式仅支持 bridge 或 host" >&2; return 1; }
	case "$restart_policy" in no|always|unless-stopped|on-failure) ;; *) restart_policy="unless-stopped" ;; esac
	case "$mem_mb" in ''|*[!0-9]*) mem_mb="" ;; esac

	if [ "$(engine_running)" != "1" ]; then
		start || { echo "Docker 引擎启动失败" >&2; return 1; }
	fi

	# 若本地无该镜像，先同步拉取一次（小镜像很快）
	if ! "$DOCKER" image inspect "$img" >/dev/null 2>&1; then
		"$DOCKER" pull "$img" > "$VIEW_LOG" 2>&1 || { echo "镜像拉取失败: $(tail -n 2 $VIEW_LOG)" >&2; return 1; }
	fi

	local args=(-d --restart "$restart_policy" --network "$netmode")
	[ -n "$name" ] && args+=(--name "$name")
	[ -n "$mem_mb" ] && [ "$mem_mb" -gt 0 ] && args+=(-m "${mem_mb}m")

	# 端口映射数组
	if [ "$netmode" != "host" ]; then
		local pcnt pi pval
		pcnt=$(printf '%s' "$raw" | jq '.ports | length' 2>/dev/null || echo 0)
		pi=0
		while [ $pi -lt "${pcnt:-0}" ]; do
			pval=$(printf '%s' "$raw" | jq -r ".ports[$pi]")
			if printf '%s' "$pval" | grep -qE '^[0-9]{1,5}:[0-9]{1,5}(/(tcp|udp))?$'; then
				local hp cp
				hp=${pval%%:*}; cp=${pval#*:}; cp=${cp%%/*}
				if [ "$hp" -ge 1 ] && [ "$hp" -le 65535 ] && [ "$cp" -ge 1 ] && [ "$cp" -le 65535 ]; then
					args+=(-p "$pval")
				else
					echo "端口超出范围: $pval" >&2; return 1
				fi
			elif [ -n "$pval" ]; then
				echo "端口映射格式错误（应为 宿主端口:容器端口）: $pval" >&2; return 1
			fi
			pi=$((pi+1))
		done
	fi

	# 卷挂载数组（限制宿主机路径在 /etc/log/、/etc/mnt/、/tmp/ 下，保护固件与系统目录）
	local vcnt vi vval vsrc vdst
	vcnt=$(printf '%s' "$raw" | jq '.volumes | length' 2>/dev/null || echo 0)
	vi=0
	while [ $vi -lt "${vcnt:-0}" ]; do
		vval=$(printf '%s' "$raw" | jq -r ".volumes[$vi]")
		vsrc=${vval%%:*}; vdst=${vval#*:}
		if [ -n "$vval" ] && [ "$vsrc" != "$vdst" ]; then
			case "$vsrc" in
				/data/*) vsrc="/etc/disk_user/data/${vsrc#/data/}" ;;
			esac
			case "$vsrc" in
				/etc/log/*|/etc/mnt/*|/tmp/*|/etc/disk_user/*)
					case "$vsrc" in *..*) echo "挂载路径不能包含 ..: $vsrc" >&2; return 1 ;; esac
					if [ ! -d "$vsrc" ]; then
						mkdir -p "$vsrc" 2>/dev/null || { echo "无法创建宿主机目录: $vsrc" >&2; return 1; }
					fi
					args+=(-v "$vsrc:$vdst")
					;;
				*)
					echo "宿主机挂载目录仅允许位于 /data/、/etc/log/、/etc/disk_user/、/etc/mnt/ 或 /tmp/ 下: $vsrc" >&2; return 1
					;;
			esac
		fi
		vi=$((vi+1))
	done

	# 环境变量数组
	local ecnt ei eval_str
	ecnt=$(printf '%s' "$raw" | jq '.env | length' 2>/dev/null || echo 0)
	ei=0
	while [ $ei -lt "${ecnt:-0}" ]; do
		eval_str=$(printf '%s' "$raw" | jq -r ".env[$ei]")
		if printf '%s' "$eval_str" | grep -qE '^[A-Za-z_][A-Za-z0-9_]*=.+$'; then
			args+=(-e "$eval_str")
		elif [ -n "$eval_str" ]; then
			echo "环境变量格式应为 KEY=VALUE: $eval_str" >&2; return 1
		fi
		ei=$((ei+1))
	done

	local cargs=()
	if [ -n "$cmd_str" ]; then
		local line
		while IFS= read -r line; do
			[ -n "$line" ] && cargs+=("$line")
		done <<EOF
$(printf '%s' "$cmd_str" | jq -R -r 'split(" ") | .[]' 2>/dev/null)
EOF
	fi

	"$DOCKER" run "${args[@]}" "$img" "${cargs[@]}" > "$VIEW_LOG" 2>&1
	local rc=$?
	if [ $rc -ne 0 ]; then
		cat "$VIEW_LOG" >&2
		return 1
	fi
	return 0
}

save_config()
{
	local raw
	raw=$(urldecode "$cfg")
	printf '%s' "$raw" | jq empty >/dev/null 2>&1 || { echo "配置参数解析失败" >&2; return 1; }
	ensure_official_engine
	ensure_daemon_json
	local ndns nmirror nlsize
	ndns=$(printf '%s' "$raw" | jq -r '.dns // "223.5.5.5"')
	nmirror=$(printf '%s' "$raw" | jq -r '.mirrors // ""')
	nlsize=$(printf '%s' "$raw" | jq -r '.log_size // "10m"')
	case "$nlsize" in *m|*k) ;; *) nlsize="10m" ;; esac

	local mir_clean
	mir_clean=$(printf '%s' "$nmirror" | tr ',' '\n' | sed 's/^ *//;s/ *$//' | grep -E '^https?://' | tr '\n' ',' | sed 's/,$//')
	mkdir -p "$CFG_DIR"
	printf '%s' "$mir_clean" > "$CFG_DIR/custom_mirrors"
	sqlite3 /etc/mnt/ikuai/docker.db "update global set mirrors='$mir_clean' where rowid=1" 2>/dev/null

	local dns_csv dns_json mir_json mir_field
	dns_csv=$(printf '%s' "$ndns" | tr ',' '\n' | sed 's/^ *//;s/ *$//' | grep -E '^[0-9]{1,3}(\.[0-9]{1,3}){3}$' | tr '\n' ',' | sed 's/,$//')
	[ -z "$dns_csv" ] && dns_csv="223.5.5.5,119.29.29.29"
	dns_json=$(csv_to_json_array "$dns_csv")
	mir_json=$(csv_to_json_array "$mir_clean")
	mir_field=""
	[ -n "$mir_clean" ] && mir_field=",\"registry-mirrors\":$mir_json"

	printf '{"dns":%s,"log-driver":"json-file","log-opts":{"max-size":"%s","max-file":"3"},"iptables":false%s}\n' \
		"$dns_json" "$nlsize" "$mir_field" > "$CFG_FILE"

	# 同步官方 config-file 并 SIGHUP 热加载，无需重启引擎/容器
	ensure_daemon_json
	if [ "$(engine_running)" = "1" ]; then
		kill -HUP $(pidof dockerd) 2>/dev/null || true
		sleep 1
	fi
	return 0
}
