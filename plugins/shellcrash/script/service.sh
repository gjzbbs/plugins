#!/bin/bash /etc/ikcommon
PLUGIN_NAME=shellcrash
. /etc/mnt/plugins/configs/config.sh

CRASHDIR=$EXT_PLUGIN_INSTALL_DIR/$PLUGIN_NAME/bin
CHROOTDIR=$(chrootmgt get_chroot_dir)
# 面板 RPC 经 /etc/ikcommon 拉起本脚本，PATH 被钉成 '/usr/bin:/bin:/usr/sbin:/sbin'。
# 这里显式给全（插件 bin 前置，tr 垫片与补位命令靠它生效），不依赖调用方继承的值。
PATH="$CRASHDIR:/bin:/sbin:/usr/bin:/usr/sbin"
export PATH

# 【重要】绝对不要把 chroot 侧的环境变量写进 chrootmgt 的参数里。
# /etc/ikcommon 的 Command() 有一句不加引号的 `local $@`，参数中任何 "NAME=值"
# 形态的词都会被当成赋值执行、把 chrootmgt 自己的 PATH 改掉，连 chroot 命令都找不到，
# 整条命令直接报废（实测 chrootmgt run "echo PATH=FIXED" 即失败）。
# 2.2.6 之前写的 chrootmgt run "export PATH=$CRASHDIR:\$PATH; menu.sh -s start"
# 正是因此失效——面板上的启动/停止/更新订阅/网页终端全部不可用。
# 改为统一调用 bin/service_exec.sh，由脚本内部自行补全 PATH。
SC_EXEC="$CRASHDIR/service_exec.sh"

# 【根治 autostart 先开后漏 cron】install.sh 只在【自启分支】(autostart 标记已在)才写；若先
# fresh-install 再开 autostart、或只 start 不 reboot，这三行就漏 → 无守护/无自动保存/无每日更新订阅。
# 这里在 service.sh 层同步(与 autostart 标记联动)，由 start() 与 set_auto_start() 调用，
# 覆盖 面板启动/订阅更新/DNS切换/开自启 所有入口。
# 【2.4.9 重构，采纳 2.1.14 的 setup_cron 设计】cron.d/shellcrash 是唯一权威存放点，
# /etc/crontabs/root 只是 ikuai 聚合出来的【派生物】，不能直接往里写。
#
# 为什么必须改（11.1 实测，2.4.8 装机后立刻复现）：root 与 `cat cron.d/*` 内容一致
# （各 23 行，仅排序不同——cron.d 按字母序聚合，而 2.4.5~2.4.8 是"往 root 末尾追加"）。
# 也就是说 root 随时会被 ikuai 用 cron.d/* 重建（框架 crond_commit()；每晚 00:00 亦有
# 定时重建）。2.4.5~2.4.8 把三行"直接写进 root"，等于写在副本上：2.4.8 装机时内核启动流程
# 内部又跑一次 cronset（crontab 读-改-写），就把 root 里的守护进程行抹掉了。真机实测装机后
# root 只剩 104 一行 + 一条 $CRASHDIR 没展开的死行，而 cron.d/shellcrash 里三行完好——
# 等于"守护进程要等第二天 0 点被聚合时才回来"，中间这段时间内核挂了没人拉。
# 2.1.14 早已踩过这个坑并写在注释里（其 script/service.sh 的 setup_cron）：
#   "iKuai 每晚00:00会从 /etc/crontabs/cron.d/* 重建 /etc/crontabs/root(已验证
#    root==cron.d聚合), 直接 crontab 写 root 会在重建时丢失, 因此必须同时维护
#    cron.d/shellcrash 文件"。
# 故：只维护 cron.d/shellcrash，再用与 ikuai 完全相同的聚合方式重建并按 crontab 推送。
ensure_shellcrash_crons() {
	local CDS=/etc/crontabs/cron.d/shellcrash
	local TMPC=/tmp/sc_cron.$$
	mkdir -p /etc/crontabs/cron.d 2>/dev/null
	if [ -f "$EXT_PLUGIN_CONFIG_DIR/$PLUGIN_NAME/autostart" ]; then
		{
			echo "* * * * * /bin/sh $CRASHDIR/starts/start_legacy_wd.sh shellcrash #ShellCrash保守模式守护进程"
			echo "*/10 * * * * $CRASHDIR/task/task.sh 106 运行时每10分钟自动保存面板配置"
			echo "0 8 * * * $CRASHDIR/task/task.sh 104 在每日的8点0分更新订阅并重启服务"
		} >"$CDS"
		chmod 644 "$CDS" 2>/dev/null
	else
		# 关自启：撤掉暂存文件，聚合时自然不再出现本插件任务
		rm -f "$CDS" 2>/dev/null
	fi
	# 按 ikuai 的聚合方式重建生效 crontab，并用 crontab 命令让 crond 真正重读。
	# 【2.4.6 实测】BusyBox v1.23.2 crond 不会因文件变化自行重载：只往 root 追加一行、
	# 等 2 分钟打点文件始终不出现；紧接着 `crontab <file>`，同样的行 70 秒内就执行了，
	# 且 crond 进程号全程不变。所以写完文件必须 crontab 推一次。
	# 空聚合保护：cron.d/* 若为空则一律不推，避免把爱快自己的任务清空。
	cat /etc/crontabs/cron.d/* 2>/dev/null | grep -v '^$' >"$TMPC" 2>/dev/null
	[ -s "$TMPC" ] && crontab "$TMPC" 2>/dev/null
	rm -f "$TMPC"
	# 【2.4.5】这里原本有 killall -HUP crond，已删除。
	# 实测(爱快 11.1, BusyBox v1.23.2): 该 crond 不支持 SIGHUP, 收到 HUP 会被直接杀死,
	# 导致【全机】定时任务(DHCP/云切换/流量监控/ddns...)全部停摆且不自恢复 —— 影响面
	# 远大于本插件自身。上面用的是 crontab 命令(只重载、不发信号), 与 SIGHUP 不是一回事。
	# 爱快框架自己的 crond_commit() 也从不发信号。
	return 0
}

# 【2.4.11】启动后把 cron 三行"钉"回来（限次后台任务，不常驻）
#
# 为什么光在 start() 末尾调一次 ensure_shellcrash_crons 不够（11.1 实测）：开机会发生两条
# 并行的 ShellCrash 启动路径，其中【宿主侧】那一次命中 bin/start.sh:38 的
# `[ -n "$(pidof CrashCore)" ] && $0 stop`，而 stop 分支(bin/start.sh:71-73)是
#   cronload | grep -vE '^$|start_legacy_wd.sh|运行时每' | cronadd
# —— 它按设计把"守护进程"行和"运行时每10分钟保存"行滤掉，于是 /etc/crontabs/root 里本插件
# 三行只剩 104 那行（实测 21:22：root mtime 21:22、grep -c shellcrash = 1，而
# cron.d/shellcrash 三行完好）。后果：这一轮因为 WAN 未就绪根本没写劫持规则，
# bin/starts/start_legacy_wd.sh:137-147 的"劫持规则缺失但代理已通就自动重建规则"自愈
# 又没有人触发 → 表面正常（内核在跑、7890 通）却完全不代理，只能人工重启。
# 2.4.9 的 cron.d 权威策略保证次日 00:00 ikuai 聚合时必然恢复；这里补的是"分钟级"恢复：
# start 之后按 +70s / +150s / +300s 各重登一次（三个点都落在宿主那次 stop 重写之后，
# 且 +70s 晚于 afstart 的 cronadd —— 它要先等 start_delay、再等 start_wait 那 29 秒）。
# 同一台设备 5 分钟内只排一轮，避免面板反复点启动时堆叠后台进程。
schedule_cron_reassert() {
	local _stamp=/tmp/sc_cron_reassert.stamp
	local _now _last
	_now=$(date +%s)
	_last=$(cat "$_stamp" 2>/dev/null)
	case "$_last" in ''|*[!0-9]*) _last=0 ;; esac
	[ $((_now - _last)) -lt 300 ] && return 0
	echo "$_now" >"$_stamp" 2>/dev/null
	(
		sleep 70
		ensure_shellcrash_crons
		sleep 80
		ensure_shellcrash_crons
		sleep 150
		ensure_shellcrash_crons
	) >/dev/null 2>&1 &
	return 0
}

# 【2.4.8 修复】chroot 内看不见插件数据 → 每次启动都被判定「未找到配置文件」
#
# 爱快框架把 configs/<插件>/jsons 做成了指向 /etc/log/ikuai/plugin-data/<插件>/jsons
# 的软链（config.json 有 2MB，而配置分区 /etc/mnt 整个只有 43MB 且全机插件共用，
# 所以框架把它挪到了 /etc/log 所在的 sda5）。但框架给 chroot 只挂了 configs/<插件> 这一层：
#     /dev/sda3 → chroot:/etc/mnt/plugins/configs/shellcrash
# /etc/log 整层并没有挂进 chroot，于是 chroot 内顺着软链找不到 config.json：
#   bin/libs/check_target.sh 算出的 core_config 不存在 → bin/starts/bfstart.sh:84 的
#   `if [ ! -f "$core_config" ]` 成立 → 打印「未找到配置文件，正在下载！」并重新拉订阅。
# 实测（11.1，chroot 内 `ls -d /etc/log` 直接 No such file or directory）：
#   重启耗时 47 秒 → 修复后 13 秒，省掉的正是重新下载订阅的那 34 秒；
#   且一旦订阅不可达，重启就会彻底起不来（本地明明存着 2MB 的可用配置）。
#
# 这里按框架同样的手法补一条 bind，让软链在 chroot 内解析得通：不改框架行为、
# 不动数据存放位置（仍在 sda5），只把缺的那一层挂进去。
# 幂等：已挂载直接返回；框架未启用 plugin-data（源目录不存在）也直接返回。
ensure_chroot_plugin_data() {
	[ -n "$PLUGIN_NAME" ] || PLUGIN_NAME=shellcrash
	_SRC=/etc/log/ikuai/plugin-data/$PLUGIN_NAME
	_DST=$CHROOTDIR/etc/log/ikuai/plugin-data/$PLUGIN_NAME
	[ -d "$_SRC/jsons" ] || return 0
	mkdir -p "$_DST" 2>/dev/null || return 0
	mount | grep -F " $_DST " >/dev/null 2>&1 && return 0
	mount --bind "$_SRC" "$_DST" 2>/dev/null &&
		echo "$(date "+%G-%m-%d_%H:%M:%S")~chroot 插件数据可见性已修复(bind)" >> /tmp/ShellCrash/ShellCrash.log
	return 0
}

# 【2.4.18】bin 在 tmpfs：框架每次重启会 rm -rf 安装目录后重新解包 ipk，面板（用户
# 9-4 装的）与运行时数据文件（ruleset/geo）都在 bin 里 → 重启即丢。启动前先从 sda5
# 持久区把快照补回；chroot 内 bfstart 也会再补一次（双保险、幂等，无标记则什么都不做）。
ensure_ui_and_data() {
	[ -f "$CRASHDIR"/libs/data_persist.sh ] || return 0
	[ -z "$BINDIR" ] && BINDIR="$CRASHDIR"
	[ -n "$TMPDIR" ] || TMPDIR=/tmp/ShellCrash
	. "$CRASHDIR"/libs/data_persist.sh
	ui_restore >/dev/null 2>&1
	for __p in ruleset/cn.mrs Country.mmdb GeoSite.dat cn_ip.txt cn_ipv6.txt; do
		dp_restore "$__p" >/dev/null 2>&1
	done
	return 0
}

# 【2.4.10】chroot 是 tmpfs，每次设备重启都会被 iKuai 用固定清单重建：见
# /usr/bin/chrootmgt 的 build_chroot()（binary 列表里只有 grep/cp/mv/tar/ls/cat/awk/
# sed/curl/nc/wget... 等），而它由 /usr/ikuai/script/rc:262 的 boot_load_sync plugins.sh
# 在开机时调用。那份清单里【没有】tr/gzip/logger/base64/modprobe/sysctl/readlink/xargs，
# 宿主 busybox 却有（11.1 实测 busysbox --list = 165 个 applet）。
# 2.1.14 的 v2.1.9 只在 install.sh 里补一次，所以设备一重启就又缺了（crash 菜单
# 「防火墙-自定义网段」会报 tr: not found）。这里在每次 start() 时幂等补齐，做到重启自愈——
# 与 2.4.8 把 chroot bind 同时放进 install.sh 与 service.sh 是同一个道理。
ensure_chroot_busybox_applets() {
	[ -n "$CHROOTDIR" ] || return 0
	[ -x "$CHROOTDIR/bin/busybox" ] || return 0
	_BB=/bin/busybox
	[ -x "$_BB" ] || _BB=$(command -v busybox 2>/dev/null)
	[ -n "$_BB" ] || return 0
	_n=0
	for _app in $("$_BB" --list 2>/dev/null); do
		[ -e "$CHROOTDIR/bin/$_app" ] || [ -e "$CHROOTDIR/usr/bin/$_app" ] || [ -e "$CHROOTDIR/sbin/$_app" ] || [ -e "$CHROOTDIR/usr/sbin/$_app" ] || {
			ln -sf /bin/busybox "$CHROOTDIR/bin/$_app" 2>/dev/null && _n=$((_n + 1))
		}
	done
	[ "$_n" -gt 0 ] &&
		echo "$(date "+%G-%m-%d_%H:%M:%S")~chroot applet 补齐完成，新增 $_n 个软链" >> /tmp/ShellCrash/ShellCrash.log
	return 0
}

# 【2.4.20】网页终端强制凭据：ttyd 跑的是 bin/menu.sh（root，且 chroot 内 bin 是 bind 回去的，
# 等于设备自身根文件系统）——原来 -i 0.0.0.0 无 -c，局域网内任何人都能拿到 root shell（11.1 实测
# http://192.168.11.1:2222/token 返回 {"token":""}）。本函数产出 username:password 供 -c 使用：
#   1) 管理后台 configs/ttyd_cred 存在且形如 user:pass → 直接用（用户自定义，持久区保存，重启不丢）
#   2) 否则随机生成一次并写回 configs/ttyd_cred（0600），此后固定不变
#   3) 文件不可写（只读分区等）→ 退回本次进程内的随机口令，仍然带凭据，绝不无凭据启动
TTYD_CRED_FILE="$EXT_PLUGIN_CONFIG_DIR/$PLUGIN_NAME/configs/ttyd_cred"
ttyd_cred() {
	if [ -s "$TTYD_CRED_FILE" ]; then
		_c=$(head -n 1 "$TTYD_CRED_FILE" 2>/dev/null | tr -d '\r\n ')
		case "$_c" in
		*:*[!:]*) [ ${#_c} -ge 9 ] && { echo "$_c"; return 0; } ;;
		esac
	fi
	_r=$(awk 'BEGIN{srand();for(i=0;i<12;i++)printf "%c",int(rand()*26)+97}' 2>/dev/null)
	[ -n "$_r" ] || _r=shellcrash$$
	_c="crash:$PLUGIN_NAME$_r"
	{ echo "$_c" >"$TTYD_CRED_FILE" && chmod 600 "$TTYD_CRED_FILE"; } 2>/dev/null
	echo "$_c"
}

start_ttyd() {

	killall ttyd 2>/dev/null

	# 优先chroot内启动（爱快官方方案），日志落在chroot的/tmp里
	chrootmgt run "$SC_EXEC ttyd $(ttyd_cred)"
	sleep 1
	pidof ttyd >/dev/null && return 0

	# chroot启动失败，直接在主机启动（爱快无nohup/setsid，Web RPC无控制终端，直接&即可存活）
	$CRASHDIR/ttyd -W -m 1 -p 2222 -i 0.0.0.0 -c "$(ttyd_cred)" $CRASHDIR/menu.sh </dev/null >>/tmp/shellcrash_ttyd.log 2>&1 &
	sleep 1
	if ! pidof ttyd >/dev/null; then
		echo "ttyd启动失败！"
		return 1
	fi
	return 0
}

set_auto_start() {
	if [ "$autostart" = "true" ];then
		[ -f "$EXT_PLUGIN_CONFIG_DIR/$PLUGIN_NAME/autostart" ] || touch $EXT_PLUGIN_CONFIG_DIR/$PLUGIN_NAME/autostart
	else
		rm -f $EXT_PLUGIN_CONFIG_DIR/$PLUGIN_NAME/autostart
	fi
	ensure_shellcrash_crons # 开自启→登记宿主 cron; 关自启→移除
	return 0
}

# DNS劫持开关（v2.1.14/1.9.2beta3 同款语义）：cfg 主键 dns_no，取值 未禁用(劫持开启)/已禁用(劫持关闭)，
# 缺省=未禁用=劫持开启。面板开关 ON→dns_no=未禁用，OFF→dns_no=已禁用。
# 仅写配置本身不改变已生效的规则，服务在跑时立即 stop+start 重建防火墙规则。
set_dns_hijack() {
	CFG=$CRASHDIR/configs/ShellCrash.cfg
	[ "$dns_hijack" = "ON" -o "$dns_hijack" = "已开启" ] && dns_no=未禁用 || dns_no=已禁用
	sed -i '/^dns_no=/d' $CFG 2>/dev/null
	echo "dns_no=$dns_no" >>$CFG
	# 清理 2.3.0 遗留的 dns_hijack 键，避免旧键与 dns_no 语义冲突
	sed -i '/^dns_hijack=/d' $CFG 2>/dev/null
	# 服务在跑则重建防火墙规则让开关立即生效（fw_iptables/fw_nftables 按 dns_no 门控 DNS 块）
	pidof CrashCore >/dev/null && { stop; start; }
	return 0
}

show() {
	Show __json_result__
}

__show_data() {
	local status=0
	pidof CrashCore >/dev/null && status=1
	[ -f /tmp/iktmp/plugins/shellcrash_installed ] || status=2

	local autostart=0
	[ -f $EXT_PLUGIN_CONFIG_DIR/$PLUGIN_NAME/autostart ] && autostart=1

	local yamlStatus=0
	[ -f $EXT_PLUGIN_CONFIG_DIR/$PLUGIN_NAME/yamls/config.yaml ] && yamlStatus=1

	local jsonStatus=0
	[ -f $EXT_PLUGIN_CONFIG_DIR/$PLUGIN_NAME/jsons/config.json ] && jsonStatus=1

	local supportTtyd=0
	[ -f /usr/bin/ttyd ] && supportTtyd=1

	# 【2.4.21】把网页终端凭据一并回传给面板。2.4.20 强制了 -c 凭据，但面板只开新窗口跳
	# http://host:2222/，浏览器弹 Basic 认证框时用户根本不知道该填什么（11.1 实测反馈
	# "打不开ttyd了，根本没账号密码"）。ttyd_cred 是幂等的：文件在则原样返回，不在才生成
	# 一次并写回持久区(0600)——所以在 show 里调用不会改变已有密码，也不会启动 ttyd。
	local ttydUser="" ttydPass="" _tc=""
	if [ "$supportTtyd" = "1" ]; then
		_tc=$(ttyd_cred)
		ttydUser=${_tc%%:*}
		ttydPass=${_tc#*:}
	fi

	. $EXT_PLUGIN_INSTALL_DIR/$PLUGIN_NAME/bin/configs/ShellCrash.cfg

	# dns_hijack: 1=劫持开启。v2.1.14 模式——cfg 缺省(dns_no 缺失或=未禁用)即视为开启，
	# 仅 dns_no=已禁用 时为 0（不能直接引用 source 进来的同名变量：上面 . cfg 后会被 local 遮蔽）
	local dns_hijack=1
	grep -qE '^dns_no=已禁用' $EXT_PLUGIN_INSTALL_DIR/$PLUGIN_NAME/bin/configs/ShellCrash.cfg 2>/dev/null && dns_hijack=0

	local coreInfo=""
	coreInfo="当前内核：$crashcore ($redir_mod)"
	
	local runningTime=""
	start_time=$(cat ${CHROOTDIR}/tmp/ShellCrash/crash_start_time)
	if [ -n "$start_time" ]; then 
		time=$((`date +%s`-start_time))
		day=$((time/86400))
		[ "$day" = "0" ] && day='' || day="$day天"
		time=`date -u -d @${time} +%H小时%M分%S秒`
		runningTime="已运行: ${day}${time}"
	fi

	json_append __json_result__ status:int
	json_append __json_result__ coreInfo:str
	json_append __json_result__ runningTime:str
	json_append __json_result__ autostart:int
	json_append __json_result__ yamlStatus:int
	json_append __json_result__ jsonStatus:int
	json_append __json_result__ supportTtyd:int
	json_append __json_result__ ttydUser:str
	json_append __json_result__ ttydPass:str
	json_append __json_result__ dns_hijack:int
	json_append __json_result__ Url:str
	json_append __json_result__ hostdir:str
}

update_yaml() {

	if [ "$fileType" = "yaml" ]; then
		mv /tmp/iktmp/import/file $EXT_PLUGIN_CONFIG_DIR/$PLUGIN_NAME/yamls/config.yaml
	elif [ "$fileType" = "json" ]; then
		mv /tmp/iktmp/import/file $EXT_PLUGIN_CONFIG_DIR/$PLUGIN_NAME/jsons/config.json
	else
		echo "文件格式不正确!"
		return 1
	fi

	# 如果已经启动，则重新启动
	pidof CrashCore >/dev/null || return 0
	start && return 0
	
	echo "更新订阅地址已经更新，但重启服务失败！"
	return 1
}

download_yaml() {
	cp $EXT_PLUGIN_CONFIG_DIR/$PLUGIN_NAME/yamls/config.yaml /tmp/iktmp/export/
}

download_json() {
	cp $EXT_PLUGIN_CONFIG_DIR/$PLUGIN_NAME/jsons/config.json /tmp/iktmp/export/
}

update_subUrl() {
	url=$(echo "$suburl" | base64 -d)

	# 校验订阅地址格式
	echo "$url" | grep -E -q '^https?:\/\/[a-zA-Z0-9.-]+(:[0-9]+)?(\/[a-zA-Z0-9._~:/?#@!$&*+=%-]*)?$'
    if [ $? -ne 0 ]; then
		echo "订阅地址格式不正确！"
		return 1
	fi

	configpath=$EXT_PLUGIN_CONFIG_DIR/$PLUGIN_NAME/configs/ShellCrash.cfg
	sed -i '/Url=/d' $configpath && echo "Url='${url}'" >> $configpath

	# 【修复】原前台同步 chrootmgt run 要等 get_core_config 全流程走完（4 源轮询+超时最长数分钟），
	# 面板 AjaxPost 期间一直转圈 = 用户看到的"在线订阅卡着不动"。改为后台预拉配置：
	# RPC 立即返回（Url 已保存成功），后台慢慢生成；用户随后点"启动"时 start.sh 也会重新生成，
	# 所以后台预拉失败不影响功能，只影响"更新完马上可用"的体验。
	chrootmgt run "$SC_EXEC get_core_config" >/dev/null 2>&1 &

	# 如果已经启动，则重新启动
	pidof CrashCore >/dev/null || return 0
	start && return 0
	
	echo "重启ShellCrash服务失败！"
	return 1
}

start() {

	mkdir -p /tmp/ShellCrash 2>/dev/null # 升级后 /tmp/ShellCrash 会被清掉，先保证目录存在（日志/pid 都落这里）
	rm -f $CRASHDIR/.start_error # 清除上次失败标记（上游 start.sh 因引号笔误从未删过此标记；残留会让 watchdog 拒绝重试拉起）

	ensure_shellcrash_crons # 按 autostart 标记幂等登记/移除宿主 watchdog/106/104 cron(函数见上)

	pidof CrashCore >/dev/null && stop

	# 检测 AdGuardHome 是否启动且 DNS 端口真的在监听，正常才把基础 DNS 指过去。
	# 【2.4.9 采纳 2.1.14 的 v2.1.12 修复】原来只看 pidof：AGH 进程还活着但 5353 端口
	# 已经不监听时（崩在初始化、或改了监听端口），仍然会把 dns_nameserver 指过去，
	# 结果 sing-box 的 DNS 全部发往一个死端口 → 全设备域名解析失败，且现象极难定位。
	# 故改为 pid 存活 + 端口可连 双条件；不满足则撤掉该行，宁可回落到订阅自带的 DNS。
	# （注意：v2.1.12 当年那个"端口可连"用的是 `nc -z`，在爱快上恒假——见下一段的纠正。）
	#
	# 【2.4.12 纠正】上面这句存活判定一直是 `nc -z 127.0.0.1 5353`，而爱快自带的是
	# BusyBox v1.23.2 的 nc，**根本不支持 -z**（`nc: invalid option -- z`）⇒ 判定恒假：
	#   · "检测到 AdGuardHome 就设置基础DNS"那一支成了死代码，永远写不进去；
	#   · 反而每次服务启动都走 else 分支，把干净的 dns_nameserver='127.0.0.1:5353' 删掉。
	# 11.1 之所以没被删，纯属配置里的值是脏的：`127.0.0.1<0xEF>:5353`
	# （全角冒号 `：`= EF BC 9A 被按字节截断的残留），精确字面匹配失败才躲过——脏值在保护配置。
	# 而且 `netstat -an | grep 5353` 同样看不到 AGH：它绑在 IPv6 `::`:5353 上
	# （/proc/net/udp6 + /proc/net/tcp6 可见，fd 属于 AdGuardHome；bindv6only=0 ⇒ IPv4 也能连），
	# 与 sing-box 的 7890 只出现在 /proc/net/tcp6 是同一个坑。
	# 故存活判定改为：pid 存活 + （`nc -w 2 127.0.0.1 5353` 连得上 或 /proc/net 里真有
	# 本地地址监听在 5353）。11.1 实测：AGH(pid 6823) 在跑，`nc -z` rc=1 并报错，`nc -w 2` rc=0，
	# data/querylog.json 持续写入且含局域网客户端查询记录 ⇒ 5353 一直是活的。
	# 匹配仍用宽松正则（`[^0-9]*` 吞掉 0xEF 这类夹在中间的非数字字节）：命中即视为
	# "已经指向本机 AGH"。指向本机 AGH 但写法不干净时**规整**成规范值（先备份），而不是删掉；
	# 只有 AGH 确实不通时才撤行（先备份）。已用真机 BusyBox v1.23.2 的 grep -E / sed -E 实测：
	# 能命中带坏字节的行，且对 "223.5.5.5" / "1.1.1.1, 8.8.8.8" 这类干净值零误伤。
	sc_cfg=$CRASHDIR/configs/ShellCrash.cfg
	sc_log=/tmp/ShellCrash/ShellCrash.log
	# 5353 有本地监听才算"活"：BusyBox nc 无 -z，用连接式探测；再以 /proc/net 兜底（只认本地地址列 $2）
	agh_port_alive() {
		nc -w 2 127.0.0.1 5353 </dev/null >/dev/null 2>&1 && return 0
		awk -v p=":$(printf '%04X' 5353)" '$2 ~ p"$" {f=1} END {exit !f}' \
			/proc/net/tcp /proc/net/tcp6 /proc/net/udp /proc/net/udp6 2>/dev/null && return 0
		return 1
	}
	# $1=键名：该键指向本机 5353 但写法不干净时规整成规范写法（先备份 configs/ShellCrash.cfg.bak_dns）
	agh_dns_normalize() {
		grep -qE "^$1=.*(127\.0\.0\.1|localhost)[^0-9]*5353" "$sc_cfg" || return 0
		grep -q "^$1='127\.0\.0\.1:5353'$" "$sc_cfg" && return 0
		# 备份只做一次：三个键依次规整时，第二次再 cp 会把"原始脏值"覆盖掉
		if [ -z "$SC_DNS_BAKED" ]; then
			cp -f "$sc_cfg" "$sc_cfg.bak_dns" 2>/dev/null
			SC_DNS_BAKED=1
		fi
		sed -i "/^$1=/d" "$sc_cfg"
		echo "$1='127.0.0.1:5353'" >>"$sc_cfg"
		echo "$(date "+%G-%m-%d_%H:%M:%S")~$1 原值指向本机 AdGuardHome 但写法不干净，已规整为 127.0.0.1:5353（备份 configs/ShellCrash.cfg.bak_dns）" >>"$sc_log"
	}
	dns_ns_set=$(grep -cE "^dns_nameserver=.*(127\.0\.0\.1|localhost)[^0-9]*5353" $CRASHDIR/configs/ShellCrash.cfg 2>/dev/null)
	dns_cnt=$(grep -cE "^dns_nameserver=|^dns_fallback=|^dns_resolver=" $CRASHDIR/configs/ShellCrash.cfg 2>/dev/null)
	db_port=$(cat $CRASHDIR/configs/ShellCrash.cfg | grep "hostdir" | cut -d ':' -f2 | cut -d '/' -f1)
	PID=$(pidof AdGuardHome | awk '{print $NF}')
	if [ -n "$PID" ] && agh_port_alive; then
		if [ "$dns_ns_set" = "0" ]; then
			echo "$(date "+%G-%m-%d_%H:%M:%S")~检测到AdGuardHome，设置基础DNS为AdGuardHome" >>"$sc_log"
			sed -i '/^dns_nameserver=/d' "$sc_cfg"
			echo "dns_nameserver='127.0.0.1:5353'" >>"$sc_cfg"
		else
			# 已经指向本机 AGH：只把脏写法规整干净（别删、别重复追加）
			agh_dns_normalize dns_nameserver
			agh_dns_normalize dns_fallback
			agh_dns_normalize dns_resolver
		fi
	else
		[ -n "$PID" ] && echo "$(date "+%G-%m-%d_%H:%M:%S")~AdGuardHome 进程在但 5353 端口未监听，不设置基础DNS" >> /tmp/ShellCrash/ShellCrash.log
		# 【2.4.12】5353 不通时，把所有"指向 127.0.0.1/localhost … 5353"的 DNS 键一起撤掉（撤前备份）：
		# 留下任何一条，内核的 DNS 就会全部发往一个死端口。撤掉后由 ShellCrash 自己的
		# bin/libs/get_config.sh 兜底默认值（dns_fallback=1.1.1.1, 8.8.8.8 / dns_resolver=223.5.5.5 …）。
		if [ "${dns_cnt:-0}" -gt 0 ]; then
			if grep -qE "^(dns_nameserver|dns_fallback|dns_resolver)=.*(127\.0\.0\.1|localhost)[^0-9]*5353" $CRASHDIR/configs/ShellCrash.cfg 2>/dev/null; then
				cp -f $CRASHDIR/configs/ShellCrash.cfg $CRASHDIR/configs/ShellCrash.cfg.bak_dns 2>/dev/null
				sed -i -E "/^(dns_nameserver|dns_fallback|dns_resolver)=.*(127\.0\.0\.1|localhost)[^0-9]*5353/d" $CRASHDIR/configs/ShellCrash.cfg
				echo "$(date "+%G-%m-%d_%H:%M:%S")~AdGuardHome 5353 不可用，已撤掉指向它的 dns 配置行（备份 configs/ShellCrash.cfg.bak_dns）" >> /tmp/ShellCrash/ShellCrash.log
			fi
		fi
	fi

	# 【SELF-HEAL】框架 mount/重装可能清空 bin/（rm 失败前会删内容），启动前从持久备份恢复
	[ -d "$CRASHDIR/starts" ] || {
		BAK=/etc/mnt/plugins/configs/shellcrash_bin_bak
		[ -d "$BAK/starts" ] && {
			echo "$(date "+%G-%m-%d_%H:%M:%S")~检测到 bin 被重置，从备份自愈恢复" >> /tmp/ShellCrash/ShellCrash.log
			mkdir -p "$CRASHDIR"
			cp -a "$BAK/." "$CRASHDIR/"
			find "$CRASHDIR" -maxdepth 1 -type f -exec chmod +x {} \;
			find "$CRASHDIR" -type f -name "*.sh" -exec chmod +x {} \;
			[ -f /etc/mnt/plugins/configs/shellcrash/configs/ShellCrash.cfg ] && cp -f /etc/mnt/plugins/configs/shellcrash/configs/ShellCrash.cfg "$CRASHDIR/configs/ShellCrash.cfg"
		}
	}
	# 【SELF-HEAL2】chroot 可见性：框架 mount 可能把 chroot 内 bin/ 覆盖成空(sda6)，bind 恢复
	_MP="${CHROOTDIR}/etc/disk/$(basename $(dirname $(dirname $CRASHDIR)))/plugins/shellcrash/bin"
	if ! chrootmgt run "ls ${CRASHDIR}/service_exec.sh" >/dev/null 2>&1; then
		umount -l "$_MP" 2>/dev/null
		mkdir -p "$_MP"
		mount --bind "$CRASHDIR" "$_MP" 2>/dev/null && echo "$(date "+%G-%m-%d_%H:%M:%S")~chroot bin 可见性已修复(bind)" >> /tmp/ShellCrash/ShellCrash.log
	fi
	# 【2.4.8】启动前先补 chroot 数据可见性（开机时 chroot 已重建，install.sh 那次挂的会丢，
	# 必须在这条路径上再挂一次，否则开机首启又会走「重新下载订阅」的老路）
	ensure_chroot_plugin_data
	ensure_chroot_busybox_applets
	ensure_ui_and_data
	chrootmgt run "$SC_EXEC start"
	# 【2.4.11】宿主那次 start.sh stop 会在启动前后把 root 里的守护行滤掉，
	# 这里排一轮限时补登（+70/+150/+300 秒），做到"分钟级"恢复而不是等次日 00:00 聚合。
	schedule_cron_reassert

	# 检查启动是否成功。ShellCrash 内置 start_delay（默认15秒）才真正拉内核，
	# 原先固定 4 秒轮询必然误报"服务启动失败, 请检查订阅地址"；开机 WAN 未就绪时更甚。
	# 现按 cfg 的 start_delay 自适应等待：轮询上限 start_delay+30 秒（再设 90 秒硬顶防 RPC 卡死）。
	_sd=$(grep '^start_delay=' $CRASHDIR/configs/ShellCrash.cfg 2>/dev/null | cut -d= -f2 | tr -cd '0-9')
	[ -z "$_sd" ] && _sd=15
	_limit=$((_sd + 30)); [ $_limit -gt 90 ] && _limit=90
	i=1 test=""
	while [ -z "$test" -a "$i" -lt "$_limit" ];do
		sleep 1
		if curl --version > /dev/null 2>&1;then
			test=$(curl -s http://127.0.0.1:${db_port}/configs | grep -o port)
		else
			test=$(wget -q -O - http://127.0.0.1:${db_port}/configs | grep -o port)
		fi
		i=$((i+1))
	done
	if [ -n "$test" -o -n "$(pidof CrashCore)" ]; then
		# 【2.4.6】内核启动流程内部会跑它自己的 libs/set_cron.sh: cronset 的实现是
		# "crontab -l(读当前 spool) → grep -vF 掉某个关键字 → crontab 写回"。它读到的
		# spool 仍是我们登记之前的内容，于是把我们刚写好的三行整个覆盖掉。
		# 2.4.5 在真机升级后就是这样丢的: /etc/crontabs/root 里守护进程那行消失、
		# 还多出一条 $CRASHDIR 没展开的死行，等于升级完就没有守护了。
		# 启动结束后再登记一次，稳定压过内核内部那一次写入。
		ensure_shellcrash_crons
		echo "启动成功"
		return 0
	fi

	# 失败兜底（主要针对"手动 start 时 WAN 还没通"的场景，开机场景另有前置注册的 watchdog
	# 每分钟重试）：后台每 30 秒再拉一次、最多 3 次；期间内核起来即停手。后台子进程直接走
	# chroot 执行器，不回调本 RPC（避免递归，也不重复改 DNS 联动等前置动作）。
	(
		_j=0
		while [ $_j -lt 3 ]; do
			sleep 30
			pidof CrashCore >/dev/null && break
			rm -f $CRASHDIR/.start_error
			# 【SELF-HEAL】框架 mount/重装可能清空 bin/（rm 失败前会删内容），启动前从持久备份恢复
	[ -d "$CRASHDIR/starts" ] || {
		BAK=/etc/mnt/plugins/configs/shellcrash_bin_bak
		[ -d "$BAK/starts" ] && {
			echo "$(date "+%G-%m-%d_%H:%M:%S")~检测到 bin 被重置，从备份自愈恢复" >> /tmp/ShellCrash/ShellCrash.log
			mkdir -p "$CRASHDIR"
			cp -a "$BAK/." "$CRASHDIR/"
			find "$CRASHDIR" -maxdepth 1 -type f -exec chmod +x {} \;
			find "$CRASHDIR" -type f -name "*.sh" -exec chmod +x {} \;
			[ -f /etc/mnt/plugins/configs/shellcrash/configs/ShellCrash.cfg ] && cp -f /etc/mnt/plugins/configs/shellcrash/configs/ShellCrash.cfg "$CRASHDIR/configs/ShellCrash.cfg"
		}
	}
	chrootmgt run "$SC_EXEC start" >/dev/null 2>&1
			# 【2.4.6】同上：内核每次拉起都会重写 spool，这里跟着补一次登记。
			ensure_shellcrash_crons
			_j=$((_j + 1))
		done
	) &

	echo "本次未能确认启动(多为WAN未就绪/延迟未到)。后台将每30秒自动重试(最多3次)，开机自启模式下 watchdog 还会每分钟兜底重试；若持续失败请查 /tmp/ShellCrash/ShellCrash.log。"
	return 1
}

stop() {

	pidof CrashCore >/dev/null || return 0

	chrootmgt run "$SC_EXEC stop"

	Vmen=0 success=0
	while true;do
		sleep 1
		pidof CrashCore >/dev/null || { success=1; break; }

		Vmen=$((Vmen + 1))
		[ $Vmen -gt 30 ] && break
	done

	if  [ $success -eq 1 ]; then
		return 0
	else
		echo "停止ShellCrash失败！" 
		return 1
	fi
}
