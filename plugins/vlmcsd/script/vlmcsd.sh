#!/bin/bash /etc/ikcommon 
PLUGIN_NAME="vlmcsd"
. /etc/mnt/plugins/configs/config.sh
script_path=$(readlink -f "${BASH_SOURCE[0]}")
plugin_dir=$(dirname "$script_path")

start(){
	killall vlmcsd
	if [ ! -f /sbin/vlmcsd ];then
	chmod +x $plugin_dir/../bin/vlmcsd
	ln -s $plugin_dir/../bin/vlmcsd /sbin/vlmcsd
	fi
	if [ ! -f $EXT_PLUGIN_CONFIG_DIR/vlmcsd/vlmcsd.ini ];then
		cp $plugin_dir/../bin/vlmcsd.ini $EXT_PLUGIN_CONFIG_DIR/vlmcsd/vlmcsd.ini
	fi

	if [ ! -f /usr/ikuai/www/vlmcsd.txt ];then
		ln -s $EXT_PLUGIN_CONFIG_DIR/vlmcsd/vlmcsd.ini /usr/ikuai/www/vlmcsd.txt
	fi

	vlmcsd_number=`iptables -vnL INPUT --line-number|grep "1688"|wc -l`
	if [ $vlmcsd_number -eq 0 ];then
		iptables -I INPUT -p tcp --dport 1688 -j ACCEPT
	fi
	vlmcsd -i $EXT_PLUGIN_CONFIG_DIR/vlmcsd/vlmcsd.ini -L 0.0.0.0:1688 >>/tmp/vlmcsd.log &

}


vlmcsd_start(){

	if [ ! -f $EXT_PLUGIN_CONFIG_DIR/vlmcsd/vlmcsd.ini ];then
		cp $plugin_dir/../bin/vlmcsd.ini $EXT_PLUGIN_CONFIG_DIR/vlmcsd/vlmcsd.ini
	fi

start
}

stop(){
killall vlmcsd
rm $EXT_PLUGIN_CONFIG_DIR/vlmcsd/vlmcsd.ini
echo "stop"  >>/tmp/vlmcsd.logs
}

set_auto_start() {
	mkdir -p $EXT_PLUGIN_CONFIG_DIR/$PLUGIN_NAME
	if [ "$autostart" = "true" ]; then
		[ -f "$EXT_PLUGIN_CONFIG_DIR/$PLUGIN_NAME/autostart" ] || touch "$EXT_PLUGIN_CONFIG_DIR/$PLUGIN_NAME/autostart"
	else
		rm -f "$EXT_PLUGIN_CONFIG_DIR/$PLUGIN_NAME/autostart"
	fi
	return 0
}


config(){

 if [ -f /tmp/iktmp/import/file ]; then
   filesize=$(stat -c%s "/tmp/iktmp/import/file")
   if [ $filesize -lt 524288 ]; then
	mv /tmp/iktmp/import/file $EXT_PLUGIN_CONFIG_DIR/vlmcsd/vlmcsd.ini
	Vlmcsd_start
   fi
   
 fi

}

show(){
    local __filter=$(sql_auto_get_filter)
    local __order=$(sql_auto_get_order)
    local __limit=$(sql_auto_get_limit)
    local __where="$__filter $__order $__limit"
    Show __json_result__
}

__show_status(){
local status=0
if [ ! -f /usr/ikuai/www/vlmcsd.txt ];then

	ln -s $EXT_PLUGIN_CONFIG_DIR/vlmcsd/vlmcsd.ini /usr/ikuai/www/vlmcsd.txt
fi
if killall -q -0 vlmcsd ;then
	local status=1
else
	local status=0
fi
local autostart=0
[ -f "$EXT_PLUGIN_CONFIG_DIR/vlmcsd/autostart" ] && autostart=1
json_append __json_result__ status:int
json_append __json_result__ autostart:int
}

case "$1" in
    start)
        start
        ;;
    stop)
        stop
        ;;
    *)
      ;;
esac
