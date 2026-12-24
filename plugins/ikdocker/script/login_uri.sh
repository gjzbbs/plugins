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
	[ -f "$am" ] || return 0
	grep -q 'ikd_login_fix_v1' "$am" 2>/dev/null && return 0

	local line_off end_off slot orig_size wlen
	line_off=$(awk '/^__show_login_uri\(\)/{printf "%d", pos; exit} {pos+=length($0)+1}' "$am")
	end_off=$(awk '/^__get_app_diskused\(\)/{printf "%d", pos; exit} {pos+=length($0)+1}' "$am")
	[ -z "$line_off" ] || [ -z "$end_off" ] && return 1
	[ "$end_off" -le "$line_off" ] && return 1
	slot=$((end_off - line_off))

	printf '__show_login_uri()\n{\n\t# ikd_login_fix_v1\n\tlocal login_uri=$([ -x /etc/log/ikdocker/login_uri.sh ] && /etc/log/ikdocker/login_uri.sh "$appid" 2>/dev/null)\n\t[ -z "$login_uri" ] && login_uri=""\n\tjson_append __json_result__ login_uri:str\n}\n' > /tmp/iktmp/.lk_w.bin
	wlen=$(wc -c < /tmp/iktmp/.lk_w.bin | tr -d ' ')
	[ "$wlen" -gt "$slot" ] && { rm -f /tmp/iktmp/.lk_w.bin; return 1; }

	orig_size=$(wc -c < "$am" | tr -d ' ')
	{ cat /tmp/iktmp/.lk_w.bin; head -c $((slot - wlen)) /dev/zero | tr '\0' '\n'; } > /tmp/iktmp/.lk_full.bin
	dd if=/tmp/iktmp/.lk_full.bin of="$am" bs=1 seek="$line_off" count="$slot" conv=notrunc 2>/dev/null
	rm -f /tmp/iktmp/.lk_w.bin /tmp/iktmp/.lk_full.bin

	if [ "$(wc -c < "$am" | tr -d ' ')" != "$orig_size" ] || ! bash -n "$am" 2>/dev/null; then
		[ -f /etc/log/ikdocker/appmarket.sh.orig ] && cat /etc/log/ikdocker/appmarket.sh.orig > "$am"
		return 1
	fi
	return 0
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
