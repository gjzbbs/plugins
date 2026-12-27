#!/bin/bash
# ikdocker native Docker tab bridge: make native "Docker" tab and storage disk picker work with our engine
export PATH='/usr/sbin:/usr/bin:/sbin:/bin'

BASE_DIR="/etc/log/ikdocker"
DOCKER_SH="/usr/ikuai/script/docker.sh"
ORIG_BAK="$BASE_DIR/docker.sh.orig"
DB="/etc/mnt/ikuai/docker.db"
CONF="/tmp/ikpkg/container/script/docker.conf"
MARK="ikdocker-native-tab-bridge"

apply_db_schema()
{
	[ -d /etc/mnt/ikuai ] || mkdir -p /etc/mnt/ikuai
	if [ ! -s "$DB" ] && [ -f "$CONF" ]; then
		sqlite3 "$DB" < "$CONF" 2>/dev/null
	fi
	# create missing tables (version, docker_compose)
	local sql="CREATE TABLE IF NOT EXISTS version(ver);
CREATE TABLE IF NOT EXISTS docker_compose(id integer primary key,enabled text default 'no',tagname text unique,timestamp integer,workdir text default '',filename text default '',file_64 text default '');
CREATE TABLE IF NOT EXISTS global(id integer primary key,enabled text default 'no',workdisk text default '',mirrors text default '',comment text default '',autostart integer default 1);"
	printf '%s\n' "$sql" | sqlite3 "$DB" 2>/dev/null

	# add missing columns to global
	local cols c
	cols=$(sqlite3 "$DB" "PRAGMA table_info(global);" 2>/dev/null | awk -F'|' '{print $2}' | tr '\n' ' ')
	for c in comment autostart workdisk enabled mirrors; do
		case " $cols " in
			*" $c "*) ;;
			*) case "$c" in
				comment) sqlite3 "$DB" "ALTER TABLE global ADD COLUMN comment text default '';" 2>/dev/null ;;
				autostart) sqlite3 "$DB" "ALTER TABLE global ADD COLUMN autostart integer default 1;" 2>/dev/null ;;
				workdisk) sqlite3 "$DB" "ALTER TABLE global ADD COLUMN workdisk text default '';" 2>/dev/null ;;
				enabled) sqlite3 "$DB" "ALTER TABLE global ADD COLUMN enabled text default 'no';" 2>/dev/null ;;
				mirrors) sqlite3 "$DB" "ALTER TABLE global ADD COLUMN mirrors text default '';" 2>/dev/null ;;
			esac ;;
		esac
	done
	sqlite3 "$DB" "INSERT INTO version(ver) SELECT 6 WHERE NOT EXISTS (SELECT 1 FROM version); UPDATE global SET enabled='yes' WHERE id=1;" 2>/dev/null
}

patch_docker_sh()
{
	[ -f "$DOCKER_SH" ] || return 0
	if grep -q "$MARK" "$DOCKER_SH" 2>/dev/null; then
		return 0
	fi
	cp -f "$DOCKER_SH" "$ORIG_BAK" 2>/dev/null
	local bs bd
	bs='# ikdocker-native-tab-bridge
	if killall -q -0 dockerd 2>/dev/null && [ -S /var/run/docker.sock ];then
		status=100; state="successful"
		json_append __json_result__ status:int state:str
		return 0
	fi'
	bd='# ikdocker-native-tab-bridge
	if killall -q -0 dockerd 2>/dev/null && [ -S /var/run/docker.sock ];then
		docker_status=1
		json_append __json_result__ docker_status:int
		return 0
	fi'
	awk -v bs="$bs" -v bd="$bd" '
		/^__show_status\(\)/ { print; if (index($0, "{") > 0) { print bs } else { pend=1 }; next }
		/^__show_docker_status\(\)/ { print; if (index($0, "{") > 0) { print bd } else { pend=2 }; next }
		pend==1 && index($0, "{") > 0 { print; print bs; pend=0; next }
		pend==2 && index($0, "{") > 0 { print; print bd; pend=0; next }
		{ print }
	' "$DOCKER_SH" > /tmp/iktmp/.docker.sh.bridge 2>/dev/null
	if [ "$(grep -c "$MARK" /tmp/iktmp/.docker.sh.bridge 2>/dev/null)" = "2" ] && /bin/bash -n /tmp/iktmp/.docker.sh.bridge 2>/dev/null; then
		chmod 755 /tmp/iktmp/.docker.sh.bridge
		cp -f /tmp/iktmp/.docker.sh.bridge "$DOCKER_SH" 2>/dev/null || cat /tmp/iktmp/.docker.sh.bridge > "$DOCKER_SH"
		chmod 755 "$DOCKER_SH" 2>/dev/null
	fi
	rm -f /tmp/iktmp/.docker.sh.bridge 2>/dev/null
	# 立即清理一次可能含错误文本的 compose_cache，避免 overview_get 崩溃
	if [ -f /tmp/compose_cache ] && grep -q 'tagname' /tmp/compose_cache 2>/dev/null; then
		: >/tmp/compose_cache 2>/dev/null || true
	fi
}

# 确保 /etc/disk_user/data 的 realpath 位于 /etc/disk/ 或 /etc/disk_user/ 下（file_find.lua 白名单要求），
# 当真实存储在 /etc/log/ikdocker/storage 时通过 /etc/disk/ikdocker-data bind mount 映射
# 禁止官方 docker_server.sh 强塞默认镜像加速器（默认留空，由用户自行决定是否设置）
patch_docker_server_mirrors()
{
	local srv="/tmp/ikpkg/container/script/docker_server.sh"
	[ -f "$srv" ] || return 0
	if grep -q 'ikdocker-no-default-mirrors' "$srv" 2>/dev/null; then
		return 0
	fi
	[ -f "$BASE_DIR/docker_server.sh.orig" ] || cp -f "$srv" "$BASE_DIR/docker_server.sh.orig" 2>/dev/null
	awk '
		/^__check_mirrors\(\)/ {
			print "__check_mirrors() # ikdocker-no-default-mirrors";
			print "{";
			print "\treturn 0";
			print "}";
			skip=1;
			next
		}
		skip==1 && /^\}/ { skip=0; next }
		skip==1 { next }
		{ print }
	' "$srv" > /tmp/iktmp/.docker_server.sh.mir 2>/dev/null
	if grep -q 'ikdocker-no-default-mirrors' /tmp/iktmp/.docker_server.sh.mir && /bin/bash -n /tmp/iktmp/.docker_server.sh.mir 2>/dev/null; then
		cat /tmp/iktmp/.docker_server.sh.mir > "$srv" 2>/dev/null && chmod 755 "$srv" 2>/dev/null
	fi
	rm -f /tmp/iktmp/.docker_server.sh.mir 2>/dev/null
}

apply_disk_visibility()
{
	[ -x /usr/ikuai/script/utils/file_find.lua ] || return 0
	local target_real root_dev real_dev
	root_dev=$(stat -c %d / 2>/dev/null)
	target_real=$(readlink -f /etc/disk_user/data 2>/dev/null)
	case "$target_real" in
		/etc/disk/*|/etc/disk_user/*) return 0 ;;
	esac
	[ -n "$target_real" ] || target_real="/etc/log/ikdocker/storage"
	case "$target_real" in
		/etc/disk/ikdocker-data) target_real="/etc/log/ikdocker/storage" ;;
	esac
	mkdir -p "$target_real" /etc/disk/ikdocker-data 2>/dev/null || return 0
	real_dev=$(stat -c %d "$target_real" 2>/dev/null)
	[ -n "$real_dev" ] && [ "$real_dev" = "$root_dev" ] && return 0
	if ! grep -q ' /etc/disk/ikdocker-data ' /proc/mounts 2>/dev/null; then
		mount --bind "$target_real" /etc/disk/ikdocker-data 2>/dev/null || return 0
	fi
	# 清理 data 指向的软链，改指 /etc/disk/ikdocker-data（经 bind 到达真实大盘存储）
	if [ -L /etc/disk_user/data ]; then
		rm -f /etc/disk_user/data 2>/dev/null
	fi
	if [ ! -e /etc/disk_user/data ]; then
		ln -s /etc/disk/ikdocker-data /etc/disk_user/data 2>/dev/null
	fi
}

restore_docker_sh()
{
	if [ -f "$DOCKER_SH" ] && grep -q "$MARK" "$DOCKER_SH" 2>/dev/null && [ -f "$ORIG_BAK" ]; then
		cp -f "$ORIG_BAK" /tmp/iktmp/.docker.sh.orig 2>/dev/null && \
		cat /tmp/iktmp/.docker.sh.orig > "$DOCKER_SH" 2>/dev/null
		chmod 755 "$DOCKER_SH" 2>/dev/null
		rm -f /tmp/iktmp/.docker.sh.orig 2>/dev/null
	fi
}

case "${1:-apply}" in
	apply)
		apply_db_schema
		patch_docker_sh
		patch_docker_server_mirrors
		apply_disk_visibility
		;;
	restore)
		restore_docker_sh
		;;
esac
exit 0
