#!/bin/bash /etc/ikcommon
PLUGIN_NAME="filebrowser"
. /etc/mnt/plugins/configs/config.sh
if [[ "$EXT_PLUGIN_RUN_INMEM" = "yes" && -d "$EXT_PLUGIN_IPK_DIR" ]]; then
     # 兼容京东云，它的闪存空间太小了，放不下
    EXT_PLUGIN_CONFIG_DIR=$EXT_PLUGIN_IPK_DIR
fi

# 默认端口，避免与 iKuai Web(80/443) 冲突
WEB_PORT="8180"
# 默认管理员：账号 admin，密码 Admin@123（需满足 filebrowser 密码复杂度要求）
DEF_USER="admin"
DEF_PASS="Admin@123"
# filebrowser 最低密码长度（v2.63 默认 12，这里放宽到 8 以允许简短初始密码）
DEF_MINLEN="8"

# 注意：全程【宿主机直跑、不 chroot】——
# chrootmgt run 会把进程放进精简 chroot，-r / 看到的只是空壳根，真实文件全看不见。
# filebrowser 以宿主机 root 直接启动，-r / 即真实根文件系统，全盘可见、最高权限。

# 插件安装目录可能在 noexec 挂载点上，宿主机直跑会被拒绝，
# 所以启动前先把二进制复制到 /tmp（tmpfs 保证可执行）再运行。
# 注意：二进制放 /tmp/fb/filebrowser（保持进程名为 filebrowser，pidof/killall 才能匹配），
#       start_time 目录用 /tmp/filebrowser，二者互不冲突。
FB_SRC="$EXT_PLUGIN_INSTALL_DIR/$PLUGIN_NAME/bin/filebrowser"
FB_BIN="/tmp/fb/filebrowser"
LOG_FILE="/tmp/filebrowser.log"

# 准备可执行副本（每次启动都重新复制，保证与安装目录一致）
fb_prepare_bin()
{
	mkdir -p /tmp/fb /tmp/filebrowser
	if [ ! -f "$FB_SRC" ]; then
		echo "$(date '+%F %T') 缺少二进制: $FB_SRC" >> $LOG_FILE
		return 1
	fi
	rm -f "$FB_BIN"
	cp -f "$FB_SRC" "$FB_BIN" >> $LOG_FILE 2>&1 || return 1
	chmod +x "$FB_BIN"
	return 0
}

# 初始化 / 修复管理员账号：确保 admin 存在且密码 = DEF_PASS
fb_init_admin()
{
	local DB="$1"
	fb_prepare_bin || return 1

	if [ ! -f "$DB" ]; then
		$FB_BIN config init \
			-d $DB -a 0.0.0.0 -p $WEB_PORT -r / --minimumPasswordLength $DEF_MINLEN >> $LOG_FILE 2>&1
	fi

	# 放宽密码复杂度，便于使用简短默认密码（admin123 类纯数字字母也会被判定 too easy）
	$FB_BIN config set -d $DB --minimumPasswordLength $DEF_MINLEN >> $LOG_FILE 2>&1

	# 确保 admin 用户存在：存在则改密码，不存在则创建
	if $FB_BIN users find $DEF_USER -d $DB > /dev/null 2>&1; then
		$FB_BIN users update $DEF_USER -p $DEF_PASS -d $DB >> $LOG_FILE 2>&1
	else
		$FB_BIN users add $DEF_USER $DEF_PASS --perm.admin -d $DB >> $LOG_FILE 2>&1
	fi
}

start()
{
	PID=$(pidof filebrowser | awk '{print $NF}')
	[ -n "$PID" ] && return 0

	mkdir -p $EXT_PLUGIN_CONFIG_DIR/$PLUGIN_NAME

	# 每次启动都做一次账号自愈，确保始终可用 admin / Admin@123 登录
	DB="$EXT_PLUGIN_CONFIG_DIR/$PLUGIN_NAME/filebrowser.db"
	fb_init_admin "$DB" || return 1

	# 宿主机 root 直跑：监听所有网卡、端口 8180、根目录为真实 /（全盘可见）
	$FB_BIN \
		-a 0.0.0.0 -p $WEB_PORT -r / \
		-d "$DB" </dev/null >> $LOG_FILE 2>&1 &

	echo `date +%s` > /tmp/filebrowser/filebrowser_start_time
	return 0
}

# 一键重置管理员密码为 Admin@123（用于忘记密码/账号损坏时）
resetpwd()
{
	DB="$EXT_PLUGIN_CONFIG_DIR/$PLUGIN_NAME/filebrowser.db"
	fb_init_admin "$DB"
	return 0
}

stop()
{
	killall filebrowser 2>/dev/null
	rm -f /tmp/filebrowser/filebrowser_start_time
	return 0
}

set_auto_start()
{
	if [ "$autostart" = "true" ]; then
		[ -f "$EXT_PLUGIN_CONFIG_DIR/$PLUGIN_NAME/autostart" ] || touch $EXT_PLUGIN_CONFIG_DIR/$PLUGIN_NAME/autostart
	else
		rm -f $EXT_PLUGIN_CONFIG_DIR/$PLUGIN_NAME/autostart
	fi
	return 0
}

show()
{
	Show __json_result__
}

__show_data()
{
	local status=0

	PID=$(pidof filebrowser | awk '{print $NF}')
	[ -n "$PID" ] && status=1
	[ -f /tmp/iktmp/plugins/filebrowser_installed ] || status=2

	local autostart=0
	[ -f $EXT_PLUGIN_CONFIG_DIR/$PLUGIN_NAME/autostart ] && autostart=1

	local runningTime=""
	start_time=$(cat /tmp/filebrowser/filebrowser_start_time 2>/dev/null)
	if [ -n "$start_time" ]; then
		time=$((`date +%s`-start_time))
		day=$((time/86400))
		[ "$day" = "0" ] && day='' || day="$day天"
		time=`date -u -d @${time} +%H小时%M分%S秒`
		runningTime="已运行: ${day}${time}"
	fi

	local webPort="$WEB_PORT"

	json_append __json_result__ autostart:int
	json_append __json_result__ status:int
	json_append __json_result__ runningTime:str
	json_append __json_result__ webPort:str
}
