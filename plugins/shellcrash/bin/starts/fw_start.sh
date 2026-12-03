#!/bin/ash
# Copyright (C) Juewuy

# ============ 【断网防御】写劫持规则前必须确认代理端口真实监听 ============
# 背景：afstart 仅凭 pidof CrashCore / db_port(9090) 探测即判定"启动成功"并调用本脚本写规则；
# 若内核配置无效(自定义配置校验失败退回基础配置)则 mix_port 并未监听，
# 此时写入劫持规则 = 全流量进黑洞 = 路由器断网。
# 守卫策略：宁可不代理，也不断网 —— 端口未监听或代理连通测试失败时直接退出，不写任何规则。
#
# 【2.4.11 根治】"直接退出"必须区分本文件是【被执行】还是【被 source】：
#   ① 被执行：bin/starts/shellcrash.procd:15、bin/starts/shellcrash.openrc:24 直接跑本文件
#      —— exit 1 正是要的效果（整条命令就此结束，什么规则都不写）。
#   ② 被 source（. fw_start.sh）：bin/start.sh:43、bin/starts/afstart.sh:22、
#      bin/starts/start_legacy_wd.sh 规则自愈段（【2.4.19】起由子进程执行改为 source）——
#      exit 1 会把【调用者】一起杀掉。11.1 实测（开机时 WAN 未就绪，21:22:38）：source 进来的
#      那一次连通性测试失败 → exit 1 → afstart 当场结束，它后面「记录 crash_start_time /
#      重登 cron 三行 / 同步 ntp / 加载条件任务」全都没跑；而几乎同一时刻 /etc/crontabs/root
#      里的守护进程行已被 bin/start.sh:71-73 的 stop 分支用
#      `cronload | grep -vE '^$|start_legacy_wd.sh|运行时每'` 滤掉（实测 root 只剩 104 那行，
#      而 cron.d/shellcrash 三行完好），于是 bin/starts/start_legacy_wd.sh:137-147 那条
#      「劫持规则缺失但代理已通就自动重建规则」的自愈【永远等不到触发者】——现象就是
#      "内核在跑、7890 也通、就是不代理"，只能人工重启（或等次日 00:00 ikuai 用 cron.d/* 重建 root）。
#   修法：被 source 时只 return 1（只结束本文件，调用者继续把 cron 补完），被执行时仍 exit 1。
#   由调用者先置 SC_FW_SOURCED=1 告知；故意不 export，执行本文件的子进程看不到它。
[ -n "$mix_port" ] || mix_port=7890
port_ok=0
netstat -tln 2>/dev/null | grep -qE "[:.]$mix_port[[:space:]]" && port_ok=1
[ "$port_ok" = 0 ] && { hex=$(printf '%04X' "$mix_port" 2>/dev/null); grep -qiE ":$hex[[:space:]]" /proc/net/tcp 2>/dev/null && port_ok=1; }
[ "$port_ok" = 0 ] && curl -s -m 2 -o /dev/null http://127.0.0.1:$mix_port 2>/dev/null && port_ok=1
if [ "$port_ok" != 1 ]; then
    logger "代理端口 $mix_port 未监听，内核未就绪！已跳过防火墙规则避免断网，请查看核心日志(/tmp/ShellCrash/core_test.log)" 31
    killall CrashCore 2>/dev/null
    if [ "$SC_FW_SOURCED" = "1" ]; then return 1; else exit 1; fi
fi
# 代理连通性守卫：用代理实测一次(generate_204)，不通说明节点/路由异常，宁可不代理不断网
# 【2.4.11】开机竞态限次重试：被 source（开机首启）时给 3 次机会，最长 3×10 + 2×8 = 46 秒，
# 用来吃掉"WAN/节点比插件晚通十几秒"这个竞态；被 start_legacy_wd.sh 执行时只测 1 次——
# 它每分钟都会再来一次，没必要在一次调用里耗掉 46 秒。
# 【2.4.19】被 start_legacy_wd.sh 的规则自愈段 source 时（SC_FW_WD=1）仍只测 1 次：
#   守护进程每分钟都会再来一次，一次调用里耗掉 46 秒会与下一次重叠。
conn_ok=0
conn_try=1
[ "$SC_FW_SOURCED" = "1" ] && [ "$SC_FW_WD" != "1" ] && conn_try=3
while [ "$conn_try" -gt 0 ]; do
    if curl -s -m 10 -x http://127.0.0.1:$mix_port -o /dev/null http://www.gstatic.com/generate_204 2>/dev/null; then
        conn_ok=1
        break
    fi
    conn_try=$((conn_try - 1))
    [ "$conn_try" -gt 0 ] && sleep 8
done
if [ "$conn_ok" != 1 ]; then
    logger "代理连通性测试失败(127.0.0.1:$mix_port)，跳过劫持规则避免断网；内核保留，线路恢复后由 watchdog 自动补规则！" 31
    echo "CONN_GUARD_FAIL" > /tmp/ShellCrash/fw_guard_fail
    if [ "$SC_FW_SOURCED" = "1" ]; then return 1; else exit 1; fi
fi
rm -f /tmp/ShellCrash/fw_guard_fail
# ============ 断网防御结束 ============

#获取局域网host地址
. "$CRASHDIR"/starts/fw_getlanip.sh && getlanip
#缺省值
[ -z "$macfilter_type" ] && macfilter_type='黑名单'
[ -z "$common_ports" ] && common_ports='ON'
[ -z "$multiport" ] && multiport='22,80,443,8080,8443'
[ "$common_ports" = "ON" ] && ports="-m multiport --dports $multiport"
[ -z "$redir_mod" ] && [ "$USER" = "root" -o "$USER" = "admin" ] && redir_mod='Redir模式'
[ -z "$dns_mod" ] && dns_mod='redir_host'
[ -z "$redir_mod" ] && firewall_area='4'

#设置策略路由
[ "$firewall_area" != 4 ] && {
	[ "$redir_mod" = "Tproxy模式" ] && ip route add local default dev lo table $table 2>/dev/null
	[ "$redir_mod" = "Tun模式" -o "$redir_mod" = "混合模式" ] && {
		i=1
		while [ -z "$(ip route list | grep utun)" -a "$i" -le 29 ]; do
			sleep 1
			i=$((i + 1))
		done
		if [ -z "$(ip route list | grep utun)" ]; then
			logger "找不到tun模块，放弃启动tun相关防火墙规则！" 31
		else
			ip route add default dev utun table $table && tun_statu=true
		fi
	}
	[ "$firewall_area" = 5 ] && ip route add default via $bypass_host table $table 2>/dev/null
	[ "$redir_mod" != "Redir模式" ] && ip rule add fwmark $fwmark table $table 2>/dev/null
}
#添加ipv6路由
[ "$ipv6_redir" = "ON" -a "$firewall_area" -le 3 ] && {
	[ "$redir_mod" = "Tproxy模式" ] && ip -6 route add local default dev lo table $((table + 1)) 2>/dev/null
	[ -n "$(ip route list | grep utun)" ] && ip -6 route add default dev utun table $((table + 1)) 2>/dev/null
	[ "$redir_mod" != "Redir模式" ] && ip -6 rule add fwmark $fwmark table $((table + 1)) 2>/dev/null
}
#判断代理用途
[ "$firewall_area" = 2 -o "$firewall_area" = 3 ] && local_proxy=true
[ "$firewall_area" = 1 -o "$firewall_area" = 3 -o "$firewall_area" = 5 ] && lan_proxy=true
#防火墙配置
[ "$firewall_mod" = 'iptables' ] && . "$CRASHDIR"/starts/fw_iptables.sh && start_iptables
[ "$firewall_mod" = 'nftables' ] && . "$CRASHDIR"/starts/fw_nftables.sh && start_nftables
#修复部分虚拟机dns查询失败的问题
# 仅在 DNS 劫持开启(dns_no 未禁用)时才改 resolv.conf：
# 劫持关闭(dns_no=已禁用)时内核不接管 :53，若强行塞 127.0.0.1 会让内核没起时设备 DNS 全挂(断网)
[ "$dns_no" != "已禁用" ] && \
[ "$firewall_area" = 2 -o "$firewall_area" = 3 ] && [ -z "$(grep '127.0.0.1' /etc/resolv.conf 2>/dev/null)" ] && [ "$systype" != 'container' ] && {
	line=$(grep -n 'nameserver' /etc/resolv.conf | awk -F: 'FNR==1{print $1}')
	sed -i "$line i\nameserver 127.0.0.1 #shellcrash-dns-repair" /etc/resolv.conf >/dev/null 2>&1
}
#移除openwrt-dnsmasq的DNS重定向
[ "$(uci get dhcp.@dnsmasq[0].dns_redirect 2>/dev/null)" = 1 ] && {
		uci del dhcp.@dnsmasq[0].dns_redirect
		uci commit dhcp.@dnsmasq[0]
}
