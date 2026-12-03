
crondir="$(crond -h 2>&1 | grep -oE 'Default:.*' | awk -F ":" '{print $2}'| tr -d ' ')"
[ ! -w "$crondir" ] && crondir="/etc/storage/cron/crontabs"
[ ! -w "$crondir" ] && crondir="/var/spool/cron/crontabs"
[ ! -w "$crondir" ] && crondir="/var/spool/cron"
[ -z "$USER" ] && USER=$(whoami 2>/dev/null)
tmpcron=/tmp/cron_tmp
touch "$tmpcron"

cronadd() { #定时任务工具
	if [ -n "$(crontab -h 2>&1 | grep '\-l')" ]; then
        crontab "$1"
	elif [ -w "$crondir" ] && [ -n "$USER" ];then
		[ "$1" = "-l" ] && cat "$crondir"/"$USER" 2>/dev/null
		[ -f "$1" ] && cat "$1" >"$crondir"/"$USER"
		cru a REFRESH "0 0 1 1 * /bin/true" 2>/dev/null
		killall -HUP crond 2>/dev/null
	else
		echo "找不到可用的crond或者crontab应用！No available crond or crontab application can be found!"
	fi
}
cronload() { #定时任务工具
	if crontab -h 2>&1 | grep -q '\-l'; then
        # 【2.4.14】静默 stderr。爱快等"插件独立 chroot"环境里，chroot 的 crontabs 目录是空的
        # （chrootmgt 只 mkdir -p，spool 文件要等第一次 cronadd 才被创建；chroot 在 tmpfs 上，
        # 每次重启都重建），此时 BusyBox crontab 会往 stderr 打
        # `crontab: can't open 'root': No such file or directory`，并在用户按
        # "是否现在重启服务？(1/0) >1" 时直接糊在控制台上（11.1 实测 2026-10-02 00:09）。
        # 该消息对功能零影响——宿主 crontab 由 cron.d/* 聚合维护、与 chroot 里的 spool 无关，
        # 但会严重误导排查，故这里静默（只静默"列出"，cronadd 的写入仍保留 stderr 以便暴露真问题）。
        crontab -l 2>/dev/null
	elif [ -f "$crondir/$USER" ];then
		cat "$crondir"/"$USER" 2>/dev/null
	else
		return 1
	fi
}
cronset() { #定时任务设置
    # 参数1代表要移除的关键字,参数2代表要添加的任务语句
    cronload | grep -v '^$' | grep -vF "$1" >"$tmpcron"
    [ -n "$2" ] && echo "$2" >>"$tmpcron"
	cronadd "$tmpcron"
	#华硕/Padavan固件存档在本地,其他则删除
	if [ -d /jffs ] || [ -d /etc/storage/ShellCrash ];then
		mv -f "$tmpcron" "$CRASHDIR"/task/cron
	else
		rm -f "$tmpcron"
	fi
}
