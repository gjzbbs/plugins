#!/bin/bash
BASH_SOURCE=$0
INSTALL_DIR="$(cd "$(dirname "$0")" && pwd)"
PLUGIN_NAME="$(jq -r '.name' $INSTALL_DIR/html/metadata.json)"
chmod +x $INSTALL_DIR/script/*
. /etc/mnt/plugins/configs/config.sh
install()
{
	# 安装类型如下：
	# 1、new:新安装; 
	# 2、upgrade:保留配置更新; 
	# 3、reinstall:不保留配置更新; 
	# 4、boot:开机启动
	type=$1 

	rm -rf /usr/ikuai/www/plugins/$PLUGIN_NAME
	ln -sf $INSTALL_DIR/html /usr/ikuai/www/plugins/$PLUGIN_NAME

	ln -sf $INSTALL_DIR/script/service.sh /usr/ikuai/function/plugin_$PLUGIN_NAME

	mkdir -p $EXT_PLUGIN_CONFIG_DIR/$PLUGIN_NAME
	ln -sf ./install.sh $INSTALL_DIR/uninstall.sh

	if [ ! -d $EXT_PLUGIN_CONFIG_DIR/$PLUGIN_NAME/config ]; then
		cp -rf $INSTALL_DIR/bin/config $EXT_PLUGIN_CONFIG_DIR/$PLUGIN_NAME
	fi

	if [ "$type" = "new" -o "$type" = "reinstall" ]; then
		cp -rf $INSTALL_DIR/bin/config $EXT_PLUGIN_CONFIG_DIR/$PLUGIN_NAME
	fi

	# 开启过自启动时，安装/开机后自动拉起服务
	if [ -f "$EXT_PLUGIN_CONFIG_DIR/$PLUGIN_NAME/autostart" ]; then
		[ -f "$EXT_PLUGIN_CONFIG_DIR/$PLUGIN_NAME/smartdns" ] || echo "1" >$EXT_PLUGIN_CONFIG_DIR/$PLUGIN_NAME/smartdns
		/usr/ikuai/function/plugin_$PLUGIN_NAME start
	fi
}

__uninstall()
{
	for p in /proc/[0-9]*; do
		[ "$(readlink "$p/exe" 2>/dev/null)" = "$INSTALL_DIR/bin/smartdns" ] && kill "${p#/proc/}" 2>/dev/null
	done
	
	rm -rf $INSTALL_DIR
	rm -rf /usr/ikuai/www/plugins/$PLUGIN_NAME
	rm -rf $EXT_PLUGIN_CONFIG_DIR/$PLUGIN_NAME
	rm -f $EXT_PLUGIN_IPK_DIR/$PLUGIN_NAME.ipk
	rm -f $EXT_PLUGIN_LOG_DIR/$PLUGIN_NAME.log
	rm -f /usr/ikuai/function/plugin_$PLUGIN_NAME
	[ -L /etc/smartdns ] && rm -f /etc/smartdns
	[ -L /usr/sbin/smartdns ] && rm -f /usr/sbin/smartdns
}

uninstall()
{
	__uninstall >/dev/null 2>&1
}

procname=$(basename $BASH_SOURCE)
if [ "$procname" = "install.sh" ];then
        install ${1-boot}
elif [ "$procname" = "uninstall.sh" ];then
        uninstall
fi
