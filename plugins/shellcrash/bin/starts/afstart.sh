#!/bin/ash
# Copyright (C) Juewuy

#初始化目录
[ -z "$CRASHDIR" ] && CRASHDIR=$( cd $(dirname $0);cd ..;pwd)
. "$CRASHDIR"/libs/get_config.sh
#加载工具
. "$CRASHDIR"/libs/check_cmd.sh
. "$CRASHDIR"/libs/logger.sh
. "$CRASHDIR"/libs/set_cron.sh
#缺省值
[ -z "$firewall_area" ] && firewall_area=1
# 【2.4.16】保守模式判定归一化：包内默认值与面板写入口径不一致 ——
#   bin/configs/ShellCrash.cfg 第2行是 start_old=已开启（init.sh:69 也写 已开启），而
#   menus/4_setboot.sh:63-64 写的是 ON。历史上本文件原第21/52行、start.sh:51、
#   start_error.sh:2、check_autostart.sh:2 全都只比对 ON ⇒ 11.1 上 [ "$start_old" = ON ]
#   恒为假（实测输出 start_old=[已开启]）。后果：afstart 永远补不回 watchdog 那行。
start_old_on=''
if [ "$start_old" = ON ] || [ "$start_old" = 已开启 ]; then start_old_on=1; fi
# 【2.4.16】cron 装配独立成函数，成功/失败两条分支都要调用。
#   旧写法把整段放在 `pidof CrashCore` 门控【里面】：核心没起来的这一次（恰恰是最需要
#   watchdog 去重试的那一次）根本不执行装配。再配合 start_error.sh 末尾那次真停服
#   （start.sh stop 不带 SC_PRE_START 会把 watchdog 行和"运行时每"行从 root 滤掉），
#   就构成"启动失败 ⇒ 守护进程被拆 ⇒ 没人重试 ⇒ 永远起不来"的自锁死结。11.1
#   2026-10-02 08:00 起的全天不代理正是这个死结：root 里本插件只剩 104 一行，而能自愈
#   劫持规则的 start_legacy_wd.sh 已不在 crontab 里，没有任何人去跑它。
install_crons(){
	#加载定时任务
	cronload | grep -v '^$' > "$TMPDIR"/cron_tmp
	# 【2.4.14】task/cron 与 task/running 里存的是【未展开的 $CRASHDIR 字面量】，原样 cat 进
	# crontab 就是一条死行：crond 环境里没有 CRASHDIR，实际跑的是 /task/task.sh（不存在），
	# 而 ikuai 的 crond 是 `crond -L /dev/null`，连报错都看不到。11.1 实测 /etc/crontabs/root
	# 第 24 行就是它。官方源码树里没有 bin/task/running，该文件是插件模板自带、2.1.14 起就有
	# （不是 2.4.x 回归）。这里读入时展开：用 [$] 字符组而非裸 $，双引号里不必转义，且任何
	# sed 下都是无歧义的字面量匹配（sed 只在模式末尾把 $ 当行尾锚）。展开后与 service.sh 写进
	# cron.d 的那行 106 逐字相同，会被下面 awk '!x[$0]++' 去重合并——不重复执行、不留死行。
	[ -s "$CRASHDIR"/task/cron ] && sed "s#[\$]CRASHDIR#$CRASHDIR#g" "$CRASHDIR"/task/cron >> "$TMPDIR"/cron_tmp
	[ -s "$CRASHDIR"/task/running ] && sed "s#[\$]CRASHDIR#$CRASHDIR#g" "$CRASHDIR"/task/running >> "$TMPDIR"/cron_tmp
	[ "$bot_tg_service" = ON ] && echo "* * * * * /bin/sh $CRASHDIR/starts/start_legacy_wd.sh bot_tg #ShellCrash-TG_BOT守护进程" >> "$TMPDIR"/cron_tmp
	[ -n "$start_old_on" ] && echo "* * * * * /bin/sh $CRASHDIR/starts/start_legacy_wd.sh shellcrash #ShellCrash保守模式守护进程" >> "$TMPDIR"/cron_tmp
	awk '!x[$0]++' "$TMPDIR"/cron_tmp > "$TMPDIR"/cron_tmp2 #删除重复行
	cronadd "$TMPDIR"/cron_tmp2
	rm -f "$TMPDIR"/cron_tmp "$TMPDIR"/cron_tmp2
}
#延迟启动
[ ! -f "$TMPDIR"/crash_start_time ] && [ -n "$start_delay" ] && [ "$start_delay" -gt 0 ] && {
	logger "ShellCrash将延迟$start_delay秒启动" 31
	sleep "$start_delay"
}
#设置循环检测面板端口以判定服务启动是否成功
. "$CRASHDIR"/libs/start_wait.sh
if [ -n "$test" -o -n "$(pidof CrashCore)" ]; then
	[ -n "$start_old_on" ] && [ ! -L "$TMPDIR"/CrashCore ] && rm -f "$TMPDIR"/CrashCore	#删除缓存目录内核文件
	# 【2.4.19】提前登记 cron（含 watchdog 行）：若后续 fw_start/后台段异常退出，root 里
	# 守护行也已就位，规则自愈（start_legacy_wd.sh:138-147）不依赖 afstart 跑完全程。
	# install_crons 幂等（awk 去重 + cronadd 整体替换），末尾的调用保留无副作用。
	install_crons
# 【2.4.11】先告诉 fw_start.sh 它是"被 source"的：其断网守卫用 return 而非 exit，否则一次
# 连通性误判就把它【调用者 afstart】一起杀掉 —— 后面"记录启动时间 / 重登 cron 三行 /
# 同步 ntp / 加载条件任务"全部丢失。这正是 11.1 开机后"内核在跑、7890 也通、就是不代理"
# 的一环。详见 bin/starts/fw_start.sh 顶部的【2.4.11 根治】。故意不 export。
	SC_FW_SOURCED=1
	. "$CRASHDIR"/starts/fw_start.sh										#配置防火墙流量劫持
	date +%s >"$TMPDIR"/crash_start_time                                    #标记启动时间
	#后台还原面板配置
	[ -s "$CRASHDIR"/configs/web_save ] && {
		. "$CRASHDIR"/libs/web_restore.sh
		web_restore >/dev/null 2>&1 &
	}
	#推送日志
	{
		sleep 5
		logger ShellCrash服务已启动！
	} &
	ckcmd mtd_storage.sh && mtd_storage.sh save >/dev/null 2>&1 #Padavan保存/etc/storage
	install_crons
	#加载条件任务
	[ -s "$CRASHDIR"/task/afstart ] && { . "$CRASHDIR"/task/afstart; } &
	[ -s "$CRASHDIR"/task/affirewall -a -s /etc/init.d/firewall -a ! -f /etc/init.d/firewall.bak ] && {
		#注入防火墙
		line=$(grep -En "fw.* restart" /etc/init.d/firewall | cut -d ":" -f 1)
		sed -i.bak "${line}a\\. $CRASHDIR/task/affirewall" /etc/init.d/firewall
		line=$(grep -En "fw.* start" /etc/init.d/firewall | cut -d ":" -f 1)
		sed -i "${line}a\\. $CRASHDIR/task/affirewall" /etc/init.d/firewall
	} &
	exit 0
else
	. "$CRASHDIR"/starts/start_error.sh
	# 【2.4.16】失败分支也必须重装 cron —— 这一行就是"自锁死结"的解药。
	#   核心起不来时，唯一能把它拉回来的就是 crontab 里那行 start_legacy_wd.sh；它同时
	#   负责"内核在跑但劫持规则缺失"的自动重建（见 start_legacy_wd.sh 的规则完整性自愈段）。
	#   所以启动失败时最不能做的事就是把那行删掉。这里无条件重装，配合 start_error.sh
	#   里 SC_PRE_START=1 的收尾 stop，保证 root 里始终留着守护行。
	install_crons
fi
