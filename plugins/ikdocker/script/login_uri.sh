#!/bin/bash
export PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin:/tmp/ikpkg/container-bin

get_lan_ip() {
	local lip=$(ip -4 addr show dev lan1 2>/dev/null | awk '/inet /{split($2,a,"/");print a[1];exit}')
	if [ -z "$lip" ]; then
		lip=$(ip -4 addr show scope global 2>/dev/null | awk '/inet /{split($2,a,"/"); if(a[1]!~/^172\.(1[7-9]|2[0-9]|3[01])\./){print a[1];exit}}')
	fi
	[ -z "$lip" ] && lip="127.0.0.1"
	echo "$lip"
}

ensure_dnat() {
	local lan_ip="$1" port="$2" tip="$3"
	case "$port" in ''|*[!0-9]*) return 0 ;; esac
	[ -z "$tip" ] && return 0
	[ "$tip" = "$lan_ip" ] || [ "$tip" = "0.0.0.0" ] || [ "$tip" = "127.0.0.1" ] || [ "$tip" = "*" ] || [ "$tip" = "::" ] && return 0
	iptables -t nat -C POSTROUTING -d "$tip" -p tcp --dport "$port" -j MASQUERADE 2>/dev/null || \
		iptables -t nat -A POSTROUTING -d "$tip" -p tcp --dport "$port" -j MASQUERADE 2>/dev/null
	if ! iptables -t nat -C PREROUTING -d "$lan_ip" -p tcp --dport "$port" -j DNAT --to-destination "$tip:$port" 2>/dev/null; then
		local pos=1
		if iptables -t nat -S PREROUTING 2>/dev/null | awk '/-P PREROUTING/{next}/PREROUTING/{if($0~/docker0/)print "d0";exit}' | grep -q d0; then
			pos=2
		fi
		iptables -t nat -I PREROUTING $pos -d "$lan_ip" -p tcp --dport "$port" -j DNAT --to-destination "$tip:$port" 2>/dev/null
	fi
}

process_app() {
	local appid="$1"
	[ -z "$appid" ] && return 0
	local line atype name envf wp h bip
	line=$(sqlite3 /etc/mnt/ikuai/appmarket.db "select type,name from applist where appid=$appid;" 2>/dev/null | head -1)
	[ -z "$line" ] && return 0
	atype=${line%%|*}
	name=${line#*|}
	[ -d "/var/appmarket/$name/.pkg" ] || return 0

	envf="/var/appmarket/$name/.pkg/app/.env"
	wp=$(awk -F= '$1=="APP_PORT_WEB"{print $2;exit}' "$envf" 2>/dev/null)

	if [ "$atype" = "0" ]; then
		echo "$wp"
		return 0
	fi

	[ -z "$wp" ] && return 0
	local lan_ip=$(get_lan_ip)
	# 若已绑定通配地址（0.0.0.0 / * / ::），LAN IP 直接可达，绝不建 DNAT
	if netstat -tln 2>/dev/null | awk -v p="$wp" '{n=split($4,a,":"); h=""; for(i=1;i<n;i++) h=h (i>1?":":"") a[i]; if(a[n]==p && (h=="0.0.0.0" || h=="*" || h=="::" || h=="[::]" || h=="")) f=1} END{exit !f}'; then
		echo "$wp"
		return 0
	fi
	bip=$(netstat -tlnp 2>/dev/null | awk -v p="$wp" '{n=split($4,a,":"); if(a[n]==p){print a[1];exit}}')
	if [ -n "$bip" ] && [ "$bip" != "0.0.0.0" ] && [ "$bip" != "127.0.0.1" ] && [ "$bip" != "$lan_ip" ]; then
		ensure_dnat "$lan_ip" "$wp" "$bip"
	fi
	echo "$wp"
}

do_patch_appmarket() {
	local am=/usr/ikuai/script/appmarket.sh
	local dir=/etc/log/ikdocker
	local pristine=$dir/appmarket.sh.pristine
	local patched=$dir/appmarket.sh.patched
	mkdir -p "$dir" 2>/dev/null || true

	# 已指向持久盘补丁副本且内容就绪则直接返回
	if [ -L "$am" ] && [ "$(readlink "$am")" = "$patched" ] && [ -s "$am" ] && grep -q 'ikd_login_fix_v1' "$am" 2>/dev/null; then
		return 0
	fi

	# 优先用当前合法完整的非软链脚本做基底；未打补丁时顺手存一份 pristine
	local base=""
	if [ ! -L "$am" ] && [ -s "$am" ] && grep -q '^__show_login_uri()' "$am" 2>/dev/null && grep -q '^__get_app_diskused()' "$am" 2>/dev/null; then
		base="$am"
		if ! grep -q 'ikd_login_fix_v1' "$am" 2>/dev/null; then
			if [ ! -s "$pristine" ] || ! grep -q '^__get_app_diskused()' "$pristine" 2>/dev/null; then
				cat "$am" > "$pristine.tmp" 2>/dev/null && mv -f "$pristine.tmp" "$pristine"
			fi
		fi
	fi
	if [ -z "$base" ] && [ -s "$pristine" ] && grep -q '^__show_login_uri()' "$pristine" 2>/dev/null; then
		base="$pristine"
	fi
	if [ -z "$base" ] && [ -s "$dir/appmarket.sh.official" ] && grep -q '^__show_login_uri()' "$dir/appmarket.sh.official" 2>/dev/null; then
		base="$dir/appmarket.sh.official"
		if ! grep -q 'ikd_login_fix_v1' "$base" 2>/dev/null; then
			[ -s "$pristine" ] || cat "$base" > "$pristine" 2>/dev/null
		fi
	fi
	[ -z "$base" ] && return 1

	# 在 tmpfs 生成完整补丁文件（不依赖字节偏移，按函数边界替换）
	awk '
		BEGIN { skip=0 }
		/^__show_login_uri\(\)/ {
			print "__show_login_uri()"
			print "{"
			print "\t# ikd_login_fix_v1"
			print "\tlocal login_uri=$([ -x /etc/log/ikdocker/login_uri.sh ] && /etc/log/ikdocker/login_uri.sh \"$appid\" 2>/dev/null)"
			print "\t[ -z \"$login_uri\" ] && login_uri=\"\""
			print "\tjson_append __json_result__ login_uri:str"
			print "}"
			skip=1; next
		}
		/^__get_app_diskused\(\)/ { skip=0 }
		skip == 0 { print }
	' "$base" > /tmp/iktmp/.appmarket_patched.new 2>/dev/null || { rm -f /tmp/iktmp/.appmarket_patched.new; return 1; }

	# 严格校验：大小合理、语法通过、目标函数存在，绝不触碰 rootfs 上的 $am 数据块
	local sz=$(wc -c < /tmp/iktmp/.appmarket_patched.new | tr -d ' ')
	if [ -z "$sz" ] || [ "$sz" -lt 60000 ] || ! grep -q 'ikd_login_fix_v1' /tmp/iktmp/.appmarket_patched.new || ! bash -n /tmp/iktmp/.appmarket_patched.new 2>/dev/null; then
		rm -f /tmp/iktmp/.appmarket_patched.new
		# 若 $am 当前是空文件坏档，用软链指向可用基底立即恢复应用市场功能
		if [ ! -s "$am" ] && [ -n "$base" ]; then
			rm -f "$am" && ln -s "$base" "$am"
		fi
		return 1
	fi

	mv -f /tmp/iktmp/.appmarket_patched.new "$patched" && chmod +x "$patched" || return 1

	# 通过软链接指向持久盘补丁文件（软链接仅占 inode，不占满盘 rootfs 的数据块）
	rm -f "${am}.ikdln" 2>/dev/null
	if ln -s "$patched" "${am}.ikdln" 2>/dev/null && mv -f "${am}.ikdln" "$am" 2>/dev/null; then
		chmod +x "$am" 2>/dev/null || true
		[ -s "$am" ] && return 0
	fi
	rm -f "${am}.ikdln" 2>/dev/null
	return 1
}

arg="$1"
if [ "$arg" = "patch" ]; then
	do_patch_appmarket
	exit $?
fi

if [ "$arg" = "all" ]; then
	for aid in $(sqlite3 /etc/mnt/ikuai/appmarket.db "select appid from applist;" 2>/dev/null); do
		process_app "$aid" >/dev/null
	done
	exit 0
fi

case "$arg" in ''|*[!0-9]*) exit 0 ;; esac
wp=$(process_app "$arg")
[ -z "$wp" ] && exit 0

atype=$(sqlite3 /etc/mnt/ikuai/appmarket.db "select type from applist where appid=$arg;" 2>/dev/null | head -1)
name=$(sqlite3 /etc/mnt/ikuai/appmarket.db "select name from applist where appid=$arg;" 2>/dev/null | head -1)
envf="/var/appmarket/$name/.pkg/app/.env"
login_path=""
[ -f "$envf" ] && login_path=$(awk -F= '$1=="APP_WEB_LOGIN_URI"{print substr($0,index($0,"=")+1);exit}' "$envf" 2>/dev/null)

lan_ip=$(get_lan_ip)
if [ "$atype" = "0" ]; then
	h=$(awk -F= '$1=="HOST_IP"{print $2;exit}' "$envf" 2>/dev/null)
	if [ -n "$h" ] && [ "$h" != "0.0.0.0" ] && [ "$h" != "127.0.0.1" ] && [ "$h" != "172.18.20.1" ]; then
		lan_ip="$h"
	fi
fi

printf 'http://%s:%s%s' "$lan_ip" "$wp" "$login_path"
