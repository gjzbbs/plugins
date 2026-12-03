#!/bin/ash
# 面板 RPC 的实际执行体：由 script/service.sh 通过 chrootmgt run 调起。
#
# 为什么要有这个文件（重要，别改回内联写法）：
#   爱快插件框架 /etc/ikcommon 末尾用 `Command $S0` 派发子命令，而 Command() 内部是
#       [ ! "$NOT_LOCAL_VARL" ] && local $@ >/dev/null 2>&1
#   这个不加引号的 local $@ 会把参数里任何 "NAME=值" 形态的词当成【赋值】执行，
#   直接把 chrootmgt 自己的 PATH 改成该字面量，于是连 chroot 这个命令都找不到：
#       chrootmgt run "echo HI"                      -> OK
#       chrootmgt run "echo PATH=FIXED"              -> chrootmgt: chroot: command not found
#       chrootmgt run "export PATH=/bin:/sbin; ..."  -> 同上，整条命令报废
#   所以 chroot 侧需要设置的 PATH/环境变量必须写在脚本文件里，绝不能出现在
#   chrootmgt 的参数中。本文件内部 source libs/sc_path.sh 自行补全 PATH。

CRASHDIR=$(cd "$(dirname "$0")" 2>/dev/null && pwd)
[ -n "$CRASHDIR" ] || CRASHDIR=/etc/ShellCrash
. "$CRASHDIR"/libs/sc_path.sh

case "$1" in
ttyd)
	# 网页终端：菜单跑在 chroot 内，日志落在 chroot 的 /tmp
	# 【2.4.20】强制凭据：$2 = username:password，由 script/service.sh 的 ttyd_cred() 产出。
	# 缺参数时兜底一个随机口令（仍然带凭据，绝不无凭据暴露 root shell）。
	_c="$2"
	case "$_c" in
	*:*[!:]*) ;;
	*) _c="crash:$$$(date +%s | tail -c 5)" ;;
	esac
	"$CRASHDIR"/ttyd -W -m 1 -p 2222 -i 0.0.0.0 -c "$_c" "$CRASHDIR"/menu.sh </dev/null >/tmp/shellcrash_ttyd.log 2>&1 &
	;;
start | stop | restart)
	exec "$CRASHDIR"/menu.sh -s "$1" >/dev/null
	;;
get_core_config)
	# 面板改订阅地址后重新拉取配置，供 service.sh tail 结果判定成败。
	# 注意 start.sh 的 *) 分支只会转调【已定义的函数】，而 get_core_config
	# 定义在 starts/core_config.sh（start.sh 并未 source 它），直接 exec
	# start.sh get_core_config 会报 not found；这里自行 source 后再调用。
	. "$CRASHDIR"/libs/check_cmd.sh
	. "$CRASHDIR"/libs/check_target.sh
	. "$CRASHDIR"/libs/get_config.sh
	. "$CRASHDIR"/starts/core_config.sh
	exec >/tmp/shellcrashSubupdate.log 2>&1
	get_core_config
	;;
"")

	usage() {
		echo "usage: service_exec.sh {ttyd|start|stop|restart|get_core_config|...}"
	}
	usage
	exit 1
	;;
*)
	# 其余子命令透传给 start.sh（与 menu.sh -s 行为一致）
	shift
	exec "$CRASHDIR"/start.sh "$@"
	;;
esac
