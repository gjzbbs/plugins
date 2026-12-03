#!/bin/bash /etc/ikcommon
FEATURE_ID=0
ENABLE_FEATURE_CHECK=1
PLUGIN_NAME="gecoos"
. /etc/mnt/plugins/configs/config.sh

CONFIG_DIR=$EXT_PLUGIN_CONFIG_DIR/$PLUGIN_NAME
GECOOS_BIN=$EXT_PLUGIN_INSTALL_DIR/$PLUGIN_NAME/bin/gecoos

get_webport() { # V2二进制管理端口默认8080（V1旧版为60650），可用配置目录webport文件自定义
	local p=8080
	[ -s "$CONFIG_DIR/webport" ] && p=$(head -n1 "$CONFIG_DIR/webport")
	case "$p" in ''|*[!0-9]*) p=8080 ;; esac
	[ "$p" -lt 1 ] && p=8080
	[ "$p" -gt 65535 ] && p=8080
	echo "$p"
}

start() {

	pidof gecoos >/dev/null 2>&1 && return 0

	[ -d $CONFIG_DIR/data.db ] || passParam="-passwd gecoos"

	WEBPORT=$(get_webport)
	tmpdir=$(mktemp -d)
	# -p=接口端口(AP发现/上报,固定60650) -mp=管理端口(默认8080可自定义)
	# 官方含Web面板二进制：-token 1 开启面板登录验证（账号 admin，初始密码 gecoos）
	$GECOOS_BIN -p 60650 -mp $WEBPORT -f $tmpdir -dbpath $CONFIG_DIR -token 1 $passParam -lang zh </dev/null >/dev/null 2>&1 &
	sleep 1
	if ! pidof gecoos >/dev/null 2>&1; then
		echo "gecoos启动失败！"
		return 1
	fi
	return 0
}

stop() {
	pidof gecoos >/dev/null 2>&1 || return 0
	killall gecoos
}

set_webport() { # 自定义管理端口，运行中则自动重启生效
	case "$webport" in ''|*[!0-9]*) echo "端口号必须为1-65535的数字！"; return 1 ;; esac
	[ "$webport" -lt 1 -o "$webport" -gt 65535 ] && { echo "端口号必须为1-65535！"; return 1; }
	echo "$webport" > $CONFIG_DIR/webport
	pidof gecoos >/dev/null 2>&1 && { stop; sleep 1; start; }
	return 0
}

set_auto_start() {
	if [ "$autostart" = "true" ];then
		[ -f "$EXT_PLUGIN_CONFIG_DIR/$PLUGIN_NAME/autostart" ] || touch $EXT_PLUGIN_CONFIG_DIR/$PLUGIN_NAME/autostart
	else
		rm -f $EXT_PLUGIN_CONFIG_DIR/$PLUGIN_NAME/autostart
	fi
	return 0
}

show() {
	Show __json_result__
}

__show_data() {
	local autostart=0
	local status=0

    [ -f "$EXT_PLUGIN_CONFIG_DIR/$PLUGIN_NAME/autostart" ] && autostart=1
    [ -f /tmp/iktmp/plugins/${PLUGIN_NAME}_installed ] || status=2
    pidof gecoos >/dev/null 2>&1 && status=1

    local port=$(get_webport)

    json_append __json_result__ autostart:int
	json_append __json_result__ status:int
	json_append __json_result__ port:str
}
