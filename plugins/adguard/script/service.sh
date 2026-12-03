#!/bin/bash /etc/ikcommon
PLUGIN_NAME="adguard"
. /etc/mnt/plugins/configs/config.sh

set_auto_start() {
	if [ "$autostart" = "true" ]; then
		[ -f "$EXT_PLUGIN_CONFIG_DIR/$PLUGIN_NAME/autostart" ] || touch $EXT_PLUGIN_CONFIG_DIR/$PLUGIN_NAME/autostart
	else
		rm -f $EXT_PLUGIN_CONFIG_DIR/$PLUGIN_NAME/autostart
	fi
	return 0
}

set_dns_hijacking() {

	if [ "$dnshijacking" = "true" ]; then
		PID=$(pidof CrashCore | awk '{print $NF}')
		if [ -n "$PID" ]; then
			if iptables -t nat -L shellcrash_dns -n 2>/dev/null | grep -q '^Chain'; then
				echo "检测到Crash正在劫持本机DNS，请先停止Crash或禁用其DNS劫持。"
				return 1
			fi
		fi

		[ -f "$EXT_PLUGIN_CONFIG_DIR/$PLUGIN_NAME/dnshijacking" ] || touch $EXT_PLUGIN_CONFIG_DIR/$PLUGIN_NAME/dnshijacking
		__do_dns_hijacking start
	else
		rm -f $EXT_PLUGIN_CONFIG_DIR/$PLUGIN_NAME/dnshijacking
		__do_dns_hijacking stop
	fi
	return 0
}

__do_dns_hijacking() {
	action=$1

	if [ "$action" = "start" ]; then
		iptables -t nat -A PREROUTING -p tcp --dport 53 -j REDIRECT --to-ports 5353
		iptables -t nat -A PREROUTING -p udp --dport 53 -j REDIRECT --to-ports 5353
		ip6tables -t nat -A PREROUTING -p tcp --dport 53 -j REDIRECT --to-ports 5353
		ip6tables -t nat -A PREROUTING -p udp --dport 53 -j REDIRECT --to-ports 5353
	fi
	if [ "$action" = "stop" ]; then
		while true; do
			dns5353=$(iptables -t nat -vnL PREROUTING --line-number | grep "5353" | wc -l)
			if [ $dns5353 -gt 0 ]; then
				iptables -t nat -D PREROUTING -p tcp --dport 53 -j REDIRECT --to-ports 5353
				iptables -t nat -D PREROUTING -p udp --dport 53 -j REDIRECT --to-ports 5353
				ip6tables -t nat -D PREROUTING -p tcp --dport 53 -j REDIRECT --to-ports 5353
				ip6tables -t nat -D PREROUTING -p udp --dport 53 -j REDIRECT --to-ports 5353
			else
				break
			fi
		done
	fi

}

# 修改 AdGuardHome 管理面板密码：$password 来自面板输入框。
# AdGuardHome 只在启动时读配置，且运行中保存配置会用内存里的旧哈希覆盖回写，
# 所以必须先停服务再改 yaml，改完按原状态拉起。
setpwd() {
	if [ -z "$password" ]; then
		echo "请输入新密码！"
		return 1
	fi

	__len=${#password}
	if [ "$__len" -lt 5 ] || [ "$__len" -gt 64 ]; then
		echo "密码长度需为 5-64 位！"
		return 1
	fi

	# 只允许安全字符，避免 shell/awk 二次解释带来的注入风险
	if printf '%s' "$password" | grep -q '[^A-Za-z0-9!@#%^*_+=.:?~,-]'; then
		echo "密码含不支持的字符（空格、引号、反斜杠、$、&、括号、分号等）！"
		return 1
	fi

	YAML=$EXT_PLUGIN_CONFIG_DIR/$PLUGIN_NAME/AdGuardHome.yaml
	if [ ! -f "$YAML" ]; then
		echo "未找到 AdGuardHome.yaml，请先启动一次插件！"
		return 1
	fi

	GEN=$EXT_PLUGIN_INSTALL_DIR/$PLUGIN_NAME/bin/bcryptgen
	if [ ! -x "$GEN" ]; then
		echo "缺少密码哈希工具 bin/bcryptgen！"
		return 1
	fi

	HASH="$($GEN "$password" 2>/dev/null)"
	case "$HASH" in
		\$2a\$*|\$2b\$*|\$2y\$*) ;;
		*) echo "生成密码哈希失败！" ; return 1 ;;
	esac

	__was_running=0
	PID=$(pidof AdGuardHome | awk '{print $NF}')
	[ -n "$PID" ] && __was_running=1
	[ "$__was_running" = "1" ] && stop

	awk -v h="$HASH" 'BEGIN{inu=0;done=0}
	  /^users:/{inu=1;print;next}
	  inu==1 && /^[^ \t]/{inu=0}
	  inu==1 && done==0 && /^[ \t]*password:/{sub(/password:.*/,"password: " h);print;done=1;next}
	  {print}' "$YAML" > "$YAML.new"

	if [ -s "$YAML.new" ] && grep -qF "password: $HASH" "$YAML.new"; then
		mv -f "$YAML.new" "$YAML"
		__ret=0
	else
		rm -f "$YAML.new"
		echo "写入密码失败：配置文件里没有 users/password 段！"
		__ret=1
	fi

	[ "$__was_running" = "1" ] && start
	return $__ret
}

show() {
	Show __json_result__
}

__show_data() {

	local status=0

	PID=$(pidof AdGuardHome | awk '{print $NF}')
	[ -n "$PID" ] && status=1
	[ -f /tmp/iktmp/plugins/adguard_installed ] || status=2

	local autostart=0
	[ -f $EXT_PLUGIN_CONFIG_DIR/$PLUGIN_NAME/autostart ] && autostart=1

	local dnshijacking=0
	[ -f $EXT_PLUGIN_CONFIG_DIR/$PLUGIN_NAME/dnshijacking ] && dnshijacking=1

	# 注意：AdGuardHome 保存配置时会重排 http:/dns: 段内的子块（v0.107.75 起 http: 段里
	# 多了 doh: 子块，其内部还有 port:），所以不能用固定行数的 grep -A，必须按“段”扫描。
	local yaml="$EXT_PLUGIN_CONFIG_DIR/$PLUGIN_NAME/AdGuardHome.yaml"

	local listenPort="$(awk '/^dns:/{f=1;next} f&&/^[^ \t]/{f=0} f&&/^[ \t]+port:/{v=$NF;if(v~/^[0-9]+$/)print v;exit}' "$yaml")"

	local webPort="$(awk '/^http:/{f=1;next} f&&/^[^ \t]/{f=0} f&&/^[ \t]+address:/{v=$NF;gsub(/"/,"",v);n=split(v,a,":");if(a[n]~/^[0-9]+$/)print a[n];exit}' "$yaml")"
	# 配置文件缺失/读不出时退回默认端口，避免面板显示成 http://IP:0
	[ -z "$webPort" ] && webPort=3000

	local webUser="$(awk '/^users:/{f=1;next} f&&/^[^ \t]/{f=0} f&&/^[ \t]+-?[ \t]*name:/{v=$NF;gsub(/"/,"",v);print v;exit}' "$yaml")"
	[ -z "$webUser" ] && webUser="admin"


	local runningTime=""
	start_time=$(cat /tmp/AdGuardHome/adguards_start_time)
	if [ -n "$start_time" ]; then 
		time=$((`date +%s`-start_time))
		day=$((time/86400))
		[ "$day" = "0" ] && day='' || day="$day天"
		time=`date -u -d @${time} +%H小时%M分%S秒`
		runningTime="已运行: ${day}${time}"
	fi

	json_append __json_result__ autostart:int
	json_append __json_result__ status:int
	json_append __json_result__ listenPort:int
	json_append __json_result__ webPort:int
	json_append __json_result__ webUser:str
	json_append __json_result__ dnshijacking:int
	json_append __json_result__ runningTime:str

}

start() {

	PID=$(pidof AdGuardHome | awk '{print $NF}')
	[ -n "$PID" ] && return 0

	# PID=$(pidof CrashCore | awk '{print $NF}')
	# if [ -n "$PID" ]; then
	# 	echo "请先停止ShellClash，再启动AdGuardHome！" 
	# 	return 1
	# fi

	BIN_DIR=$EXT_PLUGIN_INSTALL_DIR/$PLUGIN_NAME/bin
	CONFIG_DIR=$EXT_PLUGIN_CONFIG_DIR/$PLUGIN_NAME

	tar -zxf $BIN_DIR/AdGuardHome.tar.gz -C /tmp
	mkdir -p /tmp/AdGuardHome/data

	# 修复改密码不生效/重启还原：
	# 不再用软链接指配置文件——AdGuardHome 保存配置走“写临时文件+原子重命名”，
	# 会把 /tmp 里的软链接直接替换成普通文件，持久化目录的 yaml 永远不被更新。
	# 改用 --config 直接指向持久化目录里的真实 yaml 文件，改密码等修改会写回并持久保存；
	# -w 指向 /tmp 让查询日志/统计等运行时数据留在内存盘，避免频繁写 flash。
	ln -sf $CONFIG_DIR/filters /tmp/AdGuardHome/data/filters

	chmod +x /tmp/AdGuardHome/AdGuardHome 
	LOG_DIR=/etc/log/ikuai/plugin-data/adguard
	mkdir -p "$LOG_DIR"
	LOG="$LOG_DIR/adguard.log"
	if [ -f "$LOG" ] && [ $(stat -c %s "$LOG" 2>/dev/null || echo 0) -gt 5242880 ]; then mv -f "$LOG" "$LOG.1"; fi
	# LCS_NO_RM: 不删除可执行文件。删掉后进程 exe 变成 "(deleted)"，会被爱快 ikfix 安全巡检判为伪装进程并 kill -9
	/tmp/AdGuardHome/AdGuardHome -w /tmp/AdGuardHome --config $CONFIG_DIR/AdGuardHome.yaml >>"$LOG" 2>&1 &

	if [ -f "$EXT_PLUGIN_CONFIG_DIR/$PLUGIN_NAME/dnshijacking" ]; then
		__do_dns_hijacking start
	fi

	# 禁止外网访问
	for iface in $(ip link show | awk -F: '/: wan[0-9]+:/{print $2}' | tr -d ' '); do
		iptables -A INPUT -i "$iface" -p tcp --dport 3000 -j DROP
		iptables -A INPUT -i "$iface" -p tcp --dport 53 -j DROP
	done

	echo `date +%s` > /tmp/AdGuardHome/adguards_start_time
	return 0
}

stop() {

	PID=$(pidof AdGuardHome | awk '{print $NF}')
	[ -n "$PID" ] && kill $PID && rm -rf /tmp/AdGuardHome

	__do_dns_hijacking stop

	# 恢复外网对3000端口的访问
	for iface in $(ip link show | awk -F: '/: wan[0-9]+:/{print $2}' | tr -d ' '); do
		iptables -D INPUT -i "$iface" -p tcp --dport 3000 -j DROP
		iptables -D INPUT -i "$iface" -p tcp --dport 53 -j DROP
	done

	return 0
}
