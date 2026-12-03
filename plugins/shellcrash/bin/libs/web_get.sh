. "$CRASHDIR"/libs/set_proxy.sh

webget(){	
	if pidof CrashCore >/dev/null; then
		setproxy #设置临时代理
		# 【修复】只替换龟速/失效源：testingcf.jsdelivr.net(104 实测 139KB/s) 与 gh.jwsc.eu.org(103 挂)。
		# 保留 cdn.jsdelivr.net(101 实测 7.75MB/s 满速)——上游 sed 用 .*jsdelivr.net 会把快源也
		# 换成 raw.githubusercontent 走内核代理，导致"在线获取核心文件"下载速度超级慢。
		url=$(printf '%s\n' "$2" |
		sed -e 's#https://testingcf.jsdelivr.net/gh/juewuy/ShellCrash[@|/]#https://raw.githubusercontent.com/juewuy/ShellCrash/#' \
			-e 's#https://gh.jwsc.eu.org/#https://raw.githubusercontent.com/juewuy/ShellCrash/#')
	else
		#内核未运行(首次在线生成配置/内核未起)：不走内核代理，清除可能残留的代理变量直连外网
		clearproxy
		url=$(printf '%s\n' "$2" |
		sed 's#https://raw.githubusercontent.com/juewuy/ShellCrash/#https://testingcf.jsdelivr.net/gh/juewuy/ShellCrash@#')
	fi
	#参数【$1】代表下载目录，【$2】代表在线地址
	#参数【$3】代表输出显示，【$4】不启用重定向
	#参数【$5】代表验证证书，【$6】使用自定义UA
	#【修复】UA 值不能带字面引号：转换服务器(v1.mk/cmliussss)对带引号的 User-Agent 返回 403。
	# 拆成两个变量，命令展开时正常引用
	if [ -n "$6" ]; then
		ua_flag='--user-agent'
		ua_val="$6"
	else
		ua_flag=''
		ua_val=''
	fi
	if wget --help 2>&1 | grep -q 'show-progress' >/dev/null 2>&1; then
		[ "$3" = "echooff" ] && progress='-q' || progress='-q --show-progress'
		[ "$4" = "rediroff" ] && redirect='--max-redirect=0' || redirect=''
		if [ "$5" = "skipceroff" ] || [ "$skip_cert" = OFF ];then
			certificate=''
		else
			certificate='--no-check-certificate'
		fi
		# 首次超时 15s（上游 3s 对慢速网络下载大配置必挂，导致反复换源轮询→面板卡 5 分钟）
		# -T 30 为总时长硬限制：避免服务器持续发包(如 jsdelivr@dev servers.list)时 wget 无限下载卡死
		wget -Y on $ua_flag $ua_val $progress $redirect $certificate --timeout=15 -T 30 -O "$1" "$url" && [ -s "$1" ] && return 0 #成功(有内容)则退出
		wget -Y off $ua_flag $ua_val $progress $redirect $certificate --timeout=60 -T 60 -O "$1" "$2"
		[ -s "$1" ]
		return $?
	elif curl --version >/dev/null 2>&1; then
		[ "$3" = "echooff" ] && progress='-s' || progress='-#'
		[ "$4" = "rediroff" ] && redirect='' || redirect='-L'
		if [ "$5" = "skipceroff" ] || [ "$skip_cert" = OFF ];then
			certificate=''
		else
			certificate='-k'
		fi
		if curl --version | grep -q '^curl 8.' && ckcmd base64; then
			auth_b64=$(printf '%s' "$authentication" | base64)
			result=$(curl $ua_flag $ua_val -w '%{http_code}' --connect-timeout 3 -m 30 --proxy-header "Proxy-Authorization: Basic $auth_b64" $progress $redirect $certificate -o "$1" "$url")
		else
			result=$(curl $ua_flag $ua_val -w '%{http_code}' --connect-timeout 3 -m 30 $progress $redirect $certificate -o "$1" "$url")
		fi
		[ "$result" = "200" ] && return 0 #成功则退出否则重试
		export https_proxy=""
		export http_proxy=""
		result=$(curl $ua_flag $ua_val -w '%{http_code}' --connect-timeout 5 -m 30 $progress $redirect $certificate -o "$1" "$2")
		[ "$result" = "200" ]
		return $?
	elif ckcmd wget;then
		[ "$3" = "echooff" ] && progress='-q'
		wget -Y on $ua_flag $ua_val $progress -O "$1" "$url" && [ -s "$1" ] && return 0
		wget -Y off $ua_flag $ua_val $progress -O "$1" "$2"
		[ -s "$1" ]
		return $?
	else
		echo "找不到可用下载工具！！！No Curl or Wget！！！"
		return 1
	fi
}