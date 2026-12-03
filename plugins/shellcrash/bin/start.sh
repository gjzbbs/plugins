#!/bin/ash
# Copyright (C) Juewuy

#初始化目录
[ -z "$CRASHDIR" ] && CRASHDIR=$(
    cd $(dirname $0)
    pwd
)
. "$CRASHDIR"/libs/get_config.sh
#加载工具
. "$CRASHDIR"/libs/set_config.sh
. "$CRASHDIR"/libs/set_cron.sh
. "$CRASHDIR"/libs/check_cmd.sh
. "$CRASHDIR"/libs/compare.sh
. "$CRASHDIR"/libs/logger.sh
. "$CRASHDIR"/libs/web_save.sh
#特殊脚本
bfstart(){
	"$CRASHDIR"/starts/bfstart.sh
}
afstart(){
	"$CRASHDIR"/starts/afstart.sh
}
stop_firewall(){
	"$CRASHDIR"/starts/fw_stop.sh
}
#保守模式启动
start_l(){
	bfstart && {
		. "$CRASHDIR"/starts/start_legacy.sh
		start_legacy "$COMMAND" 'shellcrash'	
	} && afstart &
}

case "$1" in

start)
    # 【2.4.11】这里的 stop 只是"起服务前先清掉旧实例"，不是用户真的要停服务：
    # 必须用 SC_PRE_START=1 告诉 stop 分支【不要】清理定时任务。否则 stop 分支的
    # `cronload | grep -vE '^$|start_legacy_wd.sh|运行时每' | cronadd` 会把守护进程行和
    # "运行时每10分钟保存"行从 /etc/crontabs/root 里滤掉，而 afstart 只在 start_old=ON 时
    # 才把守护行加回来（爱快上 cfg 里写的是 已开启，不是 ON）→ 守护行就此永久丢失，
    # 只能等次日 00:00 ikuai 用 cron.d/* 重新聚合。11.1 实测 21:22 走的正是这条路径：
    # root 里本插件三行只剩 104 那行（mtime 21:22），而 cron.d/shellcrash 三行完好。
    # 【2.4.16】上面这条"只能等次日聚合"的兜底已经不再成立，别把这两处改回去：
    #   ① afstart.sh 顶部把保守模式判定归一化了（ON 与 已开启 都认），并且把 cron 装配
    #      提成 install_crons()，成功/失败两条分支都会调用；
    #   ② starts/start_error.sh 末尾那次收尾 stop 也改带 SC_PRE_START=1 了。
    # 两处合起来保证：一次启动失败绝不会把守护行拆掉，watchdog 始终有机会自愈。
    [ -n "$(pidof CrashCore)" ] && SC_PRE_START=1 $0 stop #禁止多实例
    stop_firewall                          #清理路由策略
	rm -f "$CRASHDIR"/\.start_error #移除自启失败标记
	rm -f "$TMPDIR"/.sc_stopped     #【2.4.19】启动即清除"已停服"标记，watchdog 允许拉起
	# 【2.4.20】控制端口无鉴权告警：external-controller 监听 :$db_port 且 allow-lan=true，
	# secret 为空时 LAN 内任何人可直接调 /configs、/proxies、/proxies/<组>（11.1 实测 200）。
	# 这里只提醒，不改用户配置（secret 由用户在面板设置，改了会顶掉用户自己的口令）。
	[ -z "$secret" ] && logger "【安全提示】未设置面板密码(secret)：控制端口 $db_port 对局域网无鉴权，建议在面板中设置" 0 off
    #使用不同方式启动服务
	if [ "$firewall_area" = "5" ]; then #主旁转发
        . "$CRASHDIR"/starts/fw_start.sh
    elif [ "$start_old" = "ON" ]; then
        start_l
    elif [ -f /etc/rc.common ] && grep -q 'procd' /proc/1/comm; then
        /etc/init.d/shellcrash start
    elif [ "$USER" = "root" ] && grep -q 'systemd' /proc/1/comm; then
		FragmentPath=$(systemctl show -p FragmentPath shellcrash | sed 's/FragmentPath=//')
		[ -f "$FragmentPath" ] && {
			sed -i "s#^ExecStart=.*#ExecStart=$COMMAND >/dev/null#" "$FragmentPath"
			systemctl daemon-reload
		}
		systemctl start shellcrash.service || . "$CRASHDIR"/starts/start_error.sh
    elif grep -q 's6' /proc/1/comm; then
		bfstart && /command/s6-svc -u /run/service/shellcrash && {
			[ ! -f "$CRASHDIR"/.dis_startup ] && touch /etc/s6-overlay/s6-rc.d/user/contents.d/afstart
			afstart &
		}
    elif rc-status -r >/dev/null 2>&1; then
        rc-service shellcrash stop >/dev/null 2>&1
        rc-service shellcrash start
    else
        start_l
    fi
    ;;
stop)
    logger ShellCrash服务即将关闭……
    [ -n "$(pidof CrashCore)" ] && web_save #保存面板配置
    #清理定时任务
    # 【2.4.19】不再从 root 滤掉守护行与"运行时每10分钟"行：真停服时把它们删掉，会让
    # start_legacy_wd.sh:138-147 的「劫持规则缺失但代理已通就自动重建规则」自愈永远等不到
    # 触发者（11.1 2026-10-07 09:5x 实测：规则全缺 + 代理不通，root 只剩 104 一行）。
    # 改为写停用标记：真停服时 watchdog 见标记即退出（不重启刚停掉的服务），
    # 启动/重启时清除标记（见 start 分支），守护行常驻 root ⇒ 规则自愈每分钟都有机会跑。
	if [ "$SC_PRE_START" != "1" ]; then
		touch "$TMPDIR"/.sc_stopped
	fi
    #停止tg_bot
    . "$CRASHDIR"/menus/bot_tg_service.sh && bot_tg_stop
    #多种方式结束进程
    if [ -f "$TMPDIR/shellcrash.pid" ];then
        kill -TERM "$(cat "$TMPDIR/shellcrash.pid")" 2>/dev/null
        rm -f "$TMPDIR/shellcrash.pid"
        stop_firewall
    elif [ "$USER" = "root" ] && grep -q 'systemd' /proc/1/comm; then
        systemctl stop shellcrash.service >/dev/null 2>&1
    elif [ -f /etc/rc.common ] && grep -q 'procd' /proc/1/comm; then
        /etc/init.d/shellcrash stop >/dev/null 2>&1
    elif grep -q 's6' /proc/1/comm; then
		/command/s6-svc -d /run/service/shellcrash
		stop_firewall
    elif rc-status -r >/dev/null 2>&1; then
        rc-service shellcrash stop >/dev/null 2>&1
    else
        stop_firewall
    fi
    killall CrashCore 2>/dev/null
    #清理缓存目录
    rm -rf "$TMPDIR"/CrashCore
    ;;
restart)
    # 【2.4.11】重启 = 停完立刻起，同样不该清定时任务（说明见 start 分支的 SC_PRE_START）
    SC_PRE_START=1 $0 stop
    $0 start
    ;;
init)
    . "$CRASHDIR"/starts/general_init.sh
    ;;
daemon)
    if [ -f $TMPDIR/crash_start_time ]; then
        $0 start
    else
        sleep 60 && touch $TMPDIR/crash_start_time
    fi
    ;;
debug)
    [ -n "$(pidof CrashCore)" ] && $0 stop >/dev/null #禁止多实例
    stop_firewall >/dev/null                          #清理路由策略
    bfstart
    if [ -n "$2" ]; then
        if echo "$crashcore" | grep -q 'singbox'; then
            sed -i "s/\"level\": *\"[a-z]*\"/\"level\": \"$2\"/" "$TMPDIR"/jsons/log.json 2>/dev/null
        else
            sed -i "s/log-level: info/log-level: $2/" "$TMPDIR"/config.yaml
        fi
        [ "$3" = flash ] && dir="$CRASHDIR" || dir="$TMPDIR"
        $COMMAND >"$dir"/debug.log 2>&1 &
        sleep 2
        logger "已运行debug模式!如需停止，请使用重启/停止服务功能！" 33
    else
        $COMMAND >/dev/null 2>&1 &
    fi
    afstart
    ;;
*)
    "$1" "$2" "$3" "$4" "$5" "$6" "$7"
    ;;

esac
