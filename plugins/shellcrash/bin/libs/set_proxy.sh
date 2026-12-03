
# 在线生成配置等首次下载场景：内核未运行时不走代理（内网直连/公网直连都可达），
# 避免 https_proxy 指向还没起来的 127.0.0.1:7890 导致 webget 全链路超时
setproxy(){
	[ -n "$(pidof CrashCore)" ] && {
		[ -n "$authentication" ] && auth="$authentication@" || auth=""
		[ -z "$mix_port" ] && mix_port=7890
		export https_proxy="http://${auth}127.0.0.1:$mix_port"
		export http_proxy="http://${auth}127.0.0.1:$mix_port"
	}
}
# 确保在线生成配置时代理环境变量被清除（CrashCore 未运行/未启动场景）
clearproxy(){
	export https_proxy=""
	export http_proxy=""
}