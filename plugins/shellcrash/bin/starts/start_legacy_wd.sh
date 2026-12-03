
[ -z "$CRASHDIR" ] && CRASHDIR=$(cd "$(dirname "$0")"/.. && pwd)

# 【2.4.19】本文件由 cron 裸跑（* * * * * /bin/sh .../start_legacy_wd.sh shellcrash），
# 此前从头到尾没有加载过任何 lib，导致整个脚本的环境天然残缺：
#   · logger 函数不存在 → 文件里所有 logger 调用静默失败（stderr "not found"）；
#   · PATH 未补全 → 插件 bin 不在 PATH 里；
#   · TMPDIR / 端口默认值(redir_port/fwmark/table)缺失 → 规则自愈段下面那次
#     fw_start.sh 调用拿不到任何配置变量（见该段注释）。
# 统一在这一处加载：get_config.sh 会 source sc_path.sh(PATH) + configs/command.env(TMPDIR)
# + configs/ShellCrash.cfg + 端口/mark/table 缺省值；logger.sh 提供日志函数。
. "$CRASHDIR"/libs/get_config.sh 2>/dev/null
. "$CRASHDIR"/libs/logger.sh 2>/dev/null
[ -n "$TMPDIR" ] || TMPDIR=/tmp/ShellCrash


# ===== 策略组守护：now=DIRECT 的策略组自动切到组内第一个可用成员（防重启/模板默认直连） =====
if pidof CrashCore >/dev/null 2>&1; then
	ALL=$(curl -s -m 6 http://127.0.0.1:${db_port:-9999}/proxies 2>/dev/null)
	N={"🎥 YouTube"}; E="%F0%9F%8E%A5%20YouTube"
	if echo "$ALL" | grep -q "\"name\":\"$N\""; then
		NOW=$(echo "$ALL" | grep -oE "\"name\":\"$N\"[^}]*\"now\":\"[^\"]*\"" | grep -oE '"now":"[^"]*"' | sed 's/"now":"//;s/"//' | head -1)
		FIRST=$(echo "$ALL" | grep -oE "\"name\":\"$N\"[^}]*\"all\":\[[^]]*\]" | grep -oE '"all":\["[^"]*"' | sed 's/"all":\["//;s/"//' | head -1)
		if [ "$NOW" = "DIRECT" ] && [ -n "$FIRST" ] && [ "$FIRST" != "DIRECT" ]; then
			curl -s -m 6 -X PUT -d "{\"name\":\"$FIRST\"}" "http://127.0.0.1:${db_port:-9999}/proxies/$E" >/dev/null 2>&1 && logger "策略组[$N] 从DIRECT切到 $FIRST"
		fi
	fi
	N={"🐟 漏网之鱼"}; E="%F0%9F%90%9F%20%E6%BC%8F%E7%BD%91%E4%B9%8B%E9%B1%BC"
	if echo "$ALL" | grep -q "\"name\":\"$N\""; then
		NOW=$(echo "$ALL" | grep -oE "\"name\":\"$N\"[^}]*\"now\":\"[^\"]*\"" | grep -oE '"now":"[^"]*"' | sed 's/"now":"//;s/"//' | head -1)
		FIRST=$(echo "$ALL" | grep -oE "\"name\":\"$N\"[^}]*\"all\":\[[^]]*\]" | grep -oE '"all":\["[^"]*"' | sed 's/"all":\["//;s/"//' | head -1)
		if [ "$NOW" = "DIRECT" ] && [ -n "$FIRST" ] && [ "$FIRST" != "DIRECT" ]; then
			curl -s -m 6 -X PUT -d "{\"name\":\"$FIRST\"}" "http://127.0.0.1:${db_port:-9999}/proxies/$E" >/dev/null 2>&1 && logger "策略组[$N] 从DIRECT切到 $FIRST"
		fi
	fi
	N={"🌍 国外媒体"}; E="%F0%9F%8C%8D%20%E5%9B%BD%E5%A4%96%E5%AA%92%E4%BD%93"
	if echo "$ALL" | grep -q "\"name\":\"$N\""; then
		NOW=$(echo "$ALL" | grep -oE "\"name\":\"$N\"[^}]*\"now\":\"[^\"]*\"" | grep -oE '"now":"[^"]*"' | sed 's/"now":"//;s/"//' | head -1)
		FIRST=$(echo "$ALL" | grep -oE "\"name\":\"$N\"[^}]*\"all\":\[[^]]*\]" | grep -oE '"all":\["[^"]*"' | sed 's/"all":\["//;s/"//' | head -1)
		if [ "$NOW" = "DIRECT" ] && [ -n "$FIRST" ] && [ "$FIRST" != "DIRECT" ]; then
			curl -s -m 6 -X PUT -d "{\"name\":\"$FIRST\"}" "http://127.0.0.1:${db_port:-9999}/proxies/$E" >/dev/null 2>&1 && logger "策略组[$N] 从DIRECT切到 $FIRST"
		fi
	fi
	N={"📢 谷歌FCM"}; E="%F0%9F%93%A2%20%E8%B0%B7%E6%AD%8CFCM"
	if echo "$ALL" | grep -q "\"name\":\"$N\""; then
		NOW=$(echo "$ALL" | grep -oE "\"name\":\"$N\"[^}]*\"now\":\"[^\"]*\"" | grep -oE '"now":"[^"]*"' | sed 's/"now":"//;s/"//' | head -1)
		FIRST=$(echo "$ALL" | grep -oE "\"name\":\"$N\"[^}]*\"all\":\[[^]]*\]" | grep -oE '"all":\["[^"]*"' | sed 's/"all":\["//;s/"//' | head -1)
		if [ "$NOW" = "DIRECT" ] && [ -n "$FIRST" ] && [ "$FIRST" != "DIRECT" ]; then
			curl -s -m 6 -X PUT -d "{\"name\":\"$FIRST\"}" "http://127.0.0.1:${db_port:-9999}/proxies/$E" >/dev/null 2>&1 && logger "策略组[$N] 从DIRECT切到 $FIRST"
		fi
	fi
	N={"🤖 人工智能"}; E="%F0%9F%A4%96%20%E4%BA%BA%E5%B7%A5%E6%99%BA%E8%83%BD"
	if echo "$ALL" | grep -q "\"name\":\"$N\""; then
		NOW=$(echo "$ALL" | grep -oE "\"name\":\"$N\"[^}]*\"now\":\"[^\"]*\"" | grep -oE '"now":"[^"]*"' | sed 's/"now":"//;s/"//' | head -1)
		FIRST=$(echo "$ALL" | grep -oE "\"name\":\"$N\"[^}]*\"all\":\[[^]]*\]" | grep -oE '"all":\["[^"]*"' | sed 's/"all":\["//;s/"//' | head -1)
		if [ "$NOW" = "DIRECT" ] && [ -n "$FIRST" ] && [ "$FIRST" != "DIRECT" ]; then
			curl -s -m 6 -X PUT -d "{\"name\":\"$FIRST\"}" "http://127.0.0.1:${db_port:-9999}/proxies/$E" >/dev/null 2>&1 && logger "策略组[$N] 从DIRECT切到 $FIRST"
		fi
	fi
	N={"🎥 NETFLIX"}; E="%F0%9F%8E%A5%20NETFLIX"
	if echo "$ALL" | grep -q "\"name\":\"$N\""; then
		NOW=$(echo "$ALL" | grep -oE "\"name\":\"$N\"[^}]*\"now\":\"[^\"]*\"" | grep -oE '"now":"[^"]*"' | sed 's/"now":"//;s/"//' | head -1)
		FIRST=$(echo "$ALL" | grep -oE "\"name\":\"$N\"[^}]*\"all\":\[[^]]*\]" | grep -oE '"all":\["[^"]*"' | sed 's/"all":\["//;s/"//' | head -1)
		if [ "$NOW" = "DIRECT" ] && [ -n "$FIRST" ] && [ "$FIRST" != "DIRECT" ]; then
			curl -s -m 6 -X PUT -d "{\"name\":\"$FIRST\"}" "http://127.0.0.1:${db_port:-9999}/proxies/$E" >/dev/null 2>&1 && logger "策略组[$N] 从DIRECT切到 $FIRST"
		fi
	fi
	N={"🎥 DisneyP"}; E="%F0%9F%8E%A5%20DisneyP"
	if echo "$ALL" | grep -q "\"name\":\"$N\""; then
		NOW=$(echo "$ALL" | grep -oE "\"name\":\"$N\"[^}]*\"now\":\"[^\"]*\"" | grep -oE '"now":"[^"]*"' | sed 's/"now":"//;s/"//' | head -1)
		FIRST=$(echo "$ALL" | grep -oE "\"name\":\"$N\"[^}]*\"all\":\[[^]]*\]" | grep -oE '"all":\["[^"]*"' | sed 's/"all":\["//;s/"//' | head -1)
		if [ "$NOW" = "DIRECT" ] && [ -n "$FIRST" ] && [ "$FIRST" != "DIRECT" ]; then
			curl -s -m 6 -X PUT -d "{\"name\":\"$FIRST\"}" "http://127.0.0.1:${db_port:-9999}/proxies/$E" >/dev/null 2>&1 && logger "策略组[$N] 从DIRECT切到 $FIRST"
		fi
	fi
	N={"🎥 流媒体解锁"}; E="%F0%9F%8E%A5%20%E6%B5%81%E5%AA%92%E4%BD%93%E8%A7%A3%E9%94%81"
	if echo "$ALL" | grep -q "\"name\":\"$N\""; then
		NOW=$(echo "$ALL" | grep -oE "\"name\":\"$N\"[^}]*\"now\":\"[^\"]*\"" | grep -oE '"now":"[^"]*"' | sed 's/"now":"//;s/"//' | head -1)
		FIRST=$(echo "$ALL" | grep -oE "\"name\":\"$N\"[^}]*\"all\":\[[^]]*\]" | grep -oE '"all":\["[^"]*"' | sed 's/"all":\["//;s/"//' | head -1)
		if [ "$NOW" = "DIRECT" ] && [ -n "$FIRST" ] && [ "$FIRST" != "DIRECT" ]; then
			curl -s -m 6 -X PUT -d "{\"name\":\"$FIRST\"}" "http://127.0.0.1:${db_port:-9999}/proxies/$E" >/dev/null 2>&1 && logger "策略组[$N] 从DIRECT切到 $FIRST"
		fi
	fi
	N={"📲 电报消息"}; E="%F0%9F%93%B2%20%E7%94%B5%E6%8A%A5%E6%B6%88%E6%81%AF"
	if echo "$ALL" | grep -q "\"name\":\"$N\""; then
		NOW=$(echo "$ALL" | grep -oE "\"name\":\"$N\"[^}]*\"now\":\"[^\"]*\"" | grep -oE '"now":"[^"]*"' | sed 's/"now":"//;s/"//' | head -1)
		FIRST=$(echo "$ALL" | grep -oE "\"name\":\"$N\"[^}]*\"all\":\[[^]]*\]" | grep -oE '"all":\["[^"]*"' | sed 's/"all":\["//;s/"//' | head -1)
		if [ "$NOW" = "DIRECT" ] && [ -n "$FIRST" ] && [ "$FIRST" != "DIRECT" ]; then
			curl -s -m 6 -X PUT -d "{\"name\":\"$FIRST\"}" "http://127.0.0.1:${db_port:-9999}/proxies/$E" >/dev/null 2>&1 && logger "策略组[$N] 从DIRECT切到 $FIRST"
		fi
	fi
	N={"🍎 苹果服务"}; E="%F0%9F%8D%8E%20%E8%8B%B9%E6%9E%9C%E6%9C%8D%E5%8A%A1"
	if echo "$ALL" | grep -q "\"name\":\"$N\""; then
		NOW=$(echo "$ALL" | grep -oE "\"name\":\"$N\"[^}]*\"now\":\"[^\"]*\"" | grep -oE '"now":"[^"]*"' | sed 's/"now":"//;s/"//' | head -1)
		FIRST=$(echo "$ALL" | grep -oE "\"name\":\"$N\"[^}]*\"all\":\[[^]]*\]" | grep -oE '"all":\["[^"]*"' | sed 's/"all":\["//;s/"//' | head -1)
		if [ "$NOW" = "DIRECT" ] && [ -n "$FIRST" ] && [ "$FIRST" != "DIRECT" ]; then
			curl -s -m 6 -X PUT -d "{\"name\":\"$FIRST\"}" "http://127.0.0.1:${db_port:-9999}/proxies/$E" >/dev/null 2>&1 && logger "策略组[$N] 从DIRECT切到 $FIRST"
		fi
	fi
	N={"Ⓜ️ 微软服务"}; E="%E2%93%82%EF%B8%8F%20%E5%BE%AE%E8%BD%AF%E6%9C%8D%E5%8A%A1"
	if echo "$ALL" | grep -q "\"name\":\"$N\""; then
		NOW=$(echo "$ALL" | grep -oE "\"name\":\"$N\"[^}]*\"now\":\"[^\"]*\"" | grep -oE '"now":"[^"]*"' | sed 's/"now":"//;s/"//' | head -1)
		FIRST=$(echo "$ALL" | grep -oE "\"name\":\"$N\"[^}]*\"all\":\[[^]]*\]" | grep -oE '"all":\["[^"]*"' | sed 's/"all":\["//;s/"//' | head -1)
		if [ "$NOW" = "DIRECT" ] && [ -n "$FIRST" ] && [ "$FIRST" != "DIRECT" ]; then
			curl -s -m 6 -X PUT -d "{\"name\":\"$FIRST\"}" "http://127.0.0.1:${db_port:-9999}/proxies/$E" >/dev/null 2>&1 && logger "策略组[$N] 从DIRECT切到 $FIRST"
		fi
	fi
	N={"🎮 外服游戏"}; E="%F0%9F%8E%AE%20%E5%A4%96%E6%9C%8D%E6%B8%B8%E6%88%8F"
	if echo "$ALL" | grep -q "\"name\":\"$N\""; then
		NOW=$(echo "$ALL" | grep -oE "\"name\":\"$N\"[^}]*\"now\":\"[^\"]*\"" | grep -oE '"now":"[^"]*"' | sed 's/"now":"//;s/"//' | head -1)
		FIRST=$(echo "$ALL" | grep -oE "\"name\":\"$N\"[^}]*\"all\":\[[^]]*\]" | grep -oE '"all":\["[^"]*"' | sed 's/"all":\["//;s/"//' | head -1)
		if [ "$NOW" = "DIRECT" ] && [ -n "$FIRST" ] && [ "$FIRST" != "DIRECT" ]; then
			curl -s -m 6 -X PUT -d "{\"name\":\"$FIRST\"}" "http://127.0.0.1:${db_port:-9999}/proxies/$E" >/dev/null 2>&1 && logger "策略组[$N] 从DIRECT切到 $FIRST"
		fi
	fi
	N={"🎮 游戏节点"}; E="%F0%9F%8E%AE%20%E6%B8%B8%E6%88%8F%E8%8A%82%E7%82%B9"
	if echo "$ALL" | grep -q "\"name\":\"$N\""; then
		NOW=$(echo "$ALL" | grep -oE "\"name\":\"$N\"[^}]*\"now\":\"[^\"]*\"" | grep -oE '"now":"[^"]*"' | sed 's/"now":"//;s/"//' | head -1)
		FIRST=$(echo "$ALL" | grep -oE "\"name\":\"$N\"[^}]*\"all\":\[[^]]*\]" | grep -oE '"all":\["[^"]*"' | sed 's/"all":\["//;s/"//' | head -1)
		if [ "$NOW" = "DIRECT" ] && [ -n "$FIRST" ] && [ "$FIRST" != "DIRECT" ]; then
			curl -s -m 6 -X PUT -d "{\"name\":\"$FIRST\"}" "http://127.0.0.1:${db_port:-9999}/proxies/$E" >/dev/null 2>&1 && logger "策略组[$N] 从DIRECT切到 $FIRST"
		fi
	fi
	N={"📺 巴哈姆特"}; E="%F0%9F%93%BA%20%E5%B7%B4%E5%93%88%E5%A7%86%E7%89%B9"
	if echo "$ALL" | grep -q "\"name\":\"$N\""; then
		NOW=$(echo "$ALL" | grep -oE "\"name\":\"$N\"[^}]*\"now\":\"[^\"]*\"" | grep -oE '"now":"[^"]*"' | sed 's/"now":"//;s/"//' | head -1)
		FIRST=$(echo "$ALL" | grep -oE "\"name\":\"$N\"[^}]*\"all\":\[[^]]*\]" | grep -oE '"all":\["[^"]*"' | sed 's/"all":\["//;s/"//' | head -1)
		if [ "$NOW" = "DIRECT" ] && [ -n "$FIRST" ] && [ "$FIRST" != "DIRECT" ]; then
			curl -s -m 6 -X PUT -d "{\"name\":\"$FIRST\"}" "http://127.0.0.1:${db_port:-9999}/proxies/$E" >/dev/null 2>&1 && logger "策略组[$N] 从DIRECT切到 $FIRST"
		fi
	fi
	N={"📺 哔哩海外"}; E="%F0%9F%93%BA%20%E5%93%94%E5%93%A9%E6%B5%B7%E5%A4%96"
	if echo "$ALL" | grep -q "\"name\":\"$N\""; then
		NOW=$(echo "$ALL" | grep -oE "\"name\":\"$N\"[^}]*\"now\":\"[^\"]*\"" | grep -oE '"now":"[^"]*"' | sed 's/"now":"//;s/"//' | head -1)
		FIRST=$(echo "$ALL" | grep -oE "\"name\":\"$N\"[^}]*\"all\":\[[^]]*\]" | grep -oE '"all":\["[^"]*"' | sed 's/"all":\["//;s/"//' | head -1)
		if [ "$NOW" = "DIRECT" ] && [ -n "$FIRST" ] && [ "$FIRST" != "DIRECT" ]; then
			curl -s -m 6 -X PUT -d "{\"name\":\"$FIRST\"}" "http://127.0.0.1:${db_port:-9999}/proxies/$E" >/dev/null 2>&1 && logger "策略组[$N] 从DIRECT切到 $FIRST"
		fi
	fi
	N={"🎶 网易音乐"}; E="%F0%9F%8E%B6%20%E7%BD%91%E6%98%93%E9%9F%B3%E4%B9%90"
	if echo "$ALL" | grep -q "\"name\":\"$N\""; then
		NOW=$(echo "$ALL" | grep -oE "\"name\":\"$N\"[^}]*\"now\":\"[^\"]*\"" | grep -oE '"now":"[^"]*"' | sed 's/"now":"//;s/"//' | head -1)
		FIRST=$(echo "$ALL" | grep -oE "\"name\":\"$N\"[^}]*\"all\":\[[^]]*\]" | grep -oE '"all":\["[^"]*"' | sed 's/"all":\["//;s/"//' | head -1)
		if [ "$NOW" = "DIRECT" ] && [ -n "$FIRST" ] && [ "$FIRST" != "DIRECT" ]; then
			curl -s -m 6 -X PUT -d "{\"name\":\"$FIRST\"}" "http://127.0.0.1:${db_port:-9999}/proxies/$E" >/dev/null 2>&1 && logger "策略组[$N] 从DIRECT切到 $FIRST"
		fi
	fi
fi
# ===== 规则完整性守护：内核在 + 劫持规则缺 + 代理已通 → 重建劫持规则（线路恢复自动补） =====
if pidof CrashCore >/dev/null 2>&1; then
	if ! iptables -t nat -S shellcrash 2>/dev/null | grep -q "REDIRECT --to-ports ${redir_port:-7892}"; then
		if curl -s -m 8 -x "http://127.0.0.1:${mix_port:-7890}" -o /dev/null http://www.gstatic.com/generate_204 2>/dev/null; then
			# 【2.4.19】本文件由 cron 裸跑，环境残缺（get_config.sh/logger.sh 见文件顶部已统一加载）；
			# 而原写法又是用【子进程】执行 fw_start.sh：cfg 变量没有 export，
			# 子进程里 firewall_mod/redir_mod/host_ipv4 全是空字符串，
			# fw_start.sh 第 97/98 行「=iptables / =nftables」两个分支都不成立 ⇒ 一条规则都不写。
			# 11.1 实测：自愈判定全部通过（core 在跑 / NEEDS_REBUILD / 代理通）而 nat、mangle 恒为 0。
			# 修法：改用 . 同进程 source fw_start.sh —— 与 afstart.sh 的调用方式对齐。
			[ -z "$firewall_area" ] && firewall_area=1	#【2.4.19】与 afstart.sh:12 对齐：cfg 无此键时兜底，否则 lan_proxy/local_proxy 推导为 false
			logger "劫持规则缺失但代理已通，自动重建防火墙规则"
			export CRASHDIR TMPDIR BINDIR 2>/dev/null
			SC_FW_SOURCED=1	#【2.4.19】被 source：守卫失败只 return 1，不 exit 掉 watchdog 后续逻辑（故意不 export）
			SC_FW_WD=1	#【2.4.19】告知 fw_start.sh 这是 watchdog 路径：连通性守卫只测 1 次（每分钟还会再来）
			. "$CRASHDIR"/starts/fw_start.sh >/dev/null 2>&1
		fi
	fi
fi

# 【2.4.19】用户已真停服（start.sh stop 写了 .sc_stopped 标记）：守护进程不重启服务。
# 放在 PIDFILE/LOCKDIR 之前，规则自愈段（上方 149-167 行）不受影响 —— 停服时内核已死，
# pidof 失败自愈段天然跳过；此标记只拦截"把已停掉的服务又拉起来"。
if [ -f "${TMPDIR:-/tmp/ShellCrash}/.sc_stopped" ]; then
	rm -rf "${TMPDIR:-/tmp/ShellCrash}/start_$1.lock" 2>/dev/null
	exit 0
fi
PIDFILE="/tmp/ShellCrash/$1.pid"
LOCKDIR="/tmp/ShellCrash/start_$1.lock"

[ -f "$CRASHDIR"/.start_error ] && [ ! -f /tmp/ShellCrash/crash_start_time ] && exit 1 #当启动失败后禁止开机自启动
# ===== 崩溃安全锁（2.4.4）：抢锁失败时区分「他人正在拉起」与「上次异常退出留下的陈旧锁」 =====
# 原逻辑是 mkdir 失败即 exit 1，而锁只在脚本正常跑到结尾时才被 rm；若拉起过程中进程被 kill、
# 或脚本中途断电，锁目录会永久残留，此后每分钟守护都在此空转退出，内核再也拉不起来
#（即：内核一旦意外退出就彻底失去自愈能力，只能人工清锁）。
# 现改为可抢占回收：陈旧锁（锁内记录的持有者进程已消失；或旧版遗留的空锁目录且对应进程已不在）予以清除后重建。
if mkdir "$LOCKDIR" 2>/dev/null; then
	echo $$ > "$LOCKDIR/.pid" 2>/dev/null
else
	_OLDPID="$(cat "$LOCKDIR/.pid" 2>/dev/null)"
	_lock_stale=0
	if [ -n "$_OLDPID" ] && [ "$_OLDPID" -eq "$_OLDPID" ] 2>/dev/null; then
		#锁内记录的持有者已消失 → 上次异常退出留下的陈旧锁
		kill -0 "$_OLDPID" 2>/dev/null || [ -d "/proc/$_OLDPID" ] || _lock_stale=1
	else
		#旧版本遗留的空锁目录：对应 pidfile 指向的进程已不在即视为陈旧
		_PID0="$(cat "$PIDFILE" 2>/dev/null)"
		_lock_stale=1
		if [ -n "$_PID0" ] && [ "$_PID0" -eq "$_PID0" ] 2>/dev/null; then
			if kill -0 "$_PID0" 2>/dev/null || [ -d "/proc/$_PID0" ]; then
				_lock_stale=0
				#兜底：锁目录超过 2 分钟未更新且目标进程不在 → 仍按陈旧锁回收
				[ -n "$(find "$LOCKDIR" -maxdepth 0 -mmin +2 2>/dev/null)" ] && _lock_stale=1
			fi
		fi
	fi
	if [ "$_lock_stale" = "1" ]; then
		rm -rf "$LOCKDIR" 2>/dev/null
		mkdir "$LOCKDIR" 2>/dev/null || exit 1
		echo $$ > "$LOCKDIR/.pid" 2>/dev/null
	else
		exit 1
	fi
fi

# ===== 2.4.7 内核日志运行期兜底 =====
# 2.4.4 引入的 512KB 轮转只在【启动内核时】检查一次，内核长跑时就再也不管了；
# 而日志位于 /tmp（tmpfs，占的是运行内存），实测繁忙网段可达 40MB/小时、约 40 小时写满 /tmp。
# 守护进程每分钟执行一次，这里补上运行期检查。
# 必须就地截断（: >）而不能 rm：内核进程持有该文件句柄时，rm 只是摘掉文件名，
# 被写的空间并不释放，而且 ls 再也看不到这个文件，等于日志变成看不见的内存黑洞。
_LOG_CAP="${TMPDIR:-/tmp/ShellCrash}/core_$1.log"
if [ -f "$_LOG_CAP" ]; then
	[ "$(wc -c <"$_LOG_CAP" 2>/dev/null || echo 0)" -gt 524288 ] && : >"$_LOG_CAP" 2>/dev/null
fi

if [ -f "$PIDFILE" ]; then
	PID="$(cat "$PIDFILE")"
	if [ -n "$PID" ] && [ "$PID" -eq "$PID" ] 2>/dev/null; then
		if kill -0 "$PID" 2>/dev/null || [ -d "/proc/$PID" ]; then
			rm -rf "$LOCKDIR" 2>/dev/null
			exit 0
		fi
	else
		rm -f "$PIDFILE"
	fi
fi

#如果没有进程则拉起
if [ "$1" = "shellcrash" ]; then
	"$CRASHDIR"/start.sh start
else
	[ -f "$CRASHDIR/starts/start_legacy.sh" ] && . "$CRASHDIR/starts/start_legacy.sh"
	killall bot_tg.sh 2>/dev/null
	start_legacy "$CRASHDIR/menus/bot_tg.sh" "$1"
fi

rm -rf "$LOCKDIR" 2>/dev/null
