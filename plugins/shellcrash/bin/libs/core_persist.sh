
# 【2.4.17 内核持久化】适配 bin 目录在 tmpfs 的设备（爱快 13.1 实测：
#   /etc/disk/plugins/plugins/shellcrash/bin 是 tmpfs bind，重启即清、从 ipk 重新解包。
#   用户换过/下载过的内核（core_check/core_webget 写到 BINDIR 的 CrashCore.*）重启后丢失，
#   只剩包内随附的 sing-box → 与 cfg 遗留的 crashcore=meta 不匹配 → clash 分支校验必失败）。
# 解法：换核成功后把内核包按类型另存一份到 sda5 持久区（plugin-data），
#       启动/开机时按 cfg 的 crashcore 从持久区恢复匹配的内核，持久区没有再走下载。
# 11.1（bin 持久、cfg=singboxr）行为不变：save 无害，restore 因类型匹配直接跳过。

[ -n "$core_persist_loaded" ] && return 0
core_persist_loaded=1

core_persist_dir() { # 输出持久内核目录；不可用返回 1
	_PD=/etc/log/ikuai/plugin-data/shellcrash/cores
	[ -d /etc/log/ikuai/plugin-data/shellcrash ] || return 1
	mkdir -p "$_PD" 2>/dev/null || return 1
	echo "$_PD"
}

core_persist_save() { # $1=内核类型(crashcore 值) $2=内核包绝对路径 → 成功 0
	[ -n "$1" ] && [ -f "$2" ] || return 1
	_PD=$(core_persist_dir) || return 1
	# 保留原扩展名（tar.gz/gz/upx），restore 时 core_check 按后缀选解包方式。
	# 一律按 basename 判定：整条路径里若带点（如 /tmp/x.y/bin/CrashCore.gz）会取错后缀。
	# 注意 tar.gz 必须显式先判，`${2##*.}` 只能得到 gz —— 这正是恢复路径的旧 bug。
	case "${2##*/}" in
	*.tar.gz) _ext=tar.gz ;;
	*.gz) _ext=gz ;;
	*.upx) _ext=upx ;;
	*.*) _ext=${2##*/}; _ext=${_ext#*.} ;;
	*) _ext=bin ;;
	esac
	cp -f "$2" "$_PD/CrashCore.$1.$_ext" 2>/dev/null || return 1
	echo "$1" >"$_PD/.active" 2>/dev/null
	return 0
}

core_persist_restore() { # $1=内核类型 → 成功 echo 持久区内核包路径；无则 1
	[ -n "$1" ] || return 1
	_PD=$(core_persist_dir) || return 1
	# 按扩展名优先级显式取（tar.gz 优先）。不通配 glob：`CrashCore.meta.gz` 会排在
	# `CrashCore.meta.tar.gz` 之前，restore 时拿到 .gz 会让 core_unzip 走 gunzip 而非
	# tar 解包（内核包本体是 tar.gz），probe 失败 → 恢复形同虚设（本地回归 F 覆盖）。
	for _s in tar.gz gz upx; do
		[ -s "$_PD/CrashCore.$1.$_s" ] && { echo "$_PD/CrashCore.$1.$_s"; return 0; }
	done
	return 1
}

core_type_probe() { # $1=内核二进制 → echo singbox|meta；探测不出则 1
	[ -x "$1" ] || return 1
	_H=$("$1" -h 2>&1)
	echo "$_H" | grep -q 'sing-box' && { echo singbox; return 0; }
	echo "$_H" | grep -q '\-t' && { echo meta; return 0; }
	return 1
}

core_ensure_match() { # 让当前 TMPDIR/CrashCore 与 cfg 的 crashcore 匹配（类型层面）
	# 期望类型：cfg 含 singbox（或为空）→ sing-box；否则 → meta（mihomo/clash 系）
	case "$crashcore" in
	*singbox*|'') _want=singbox ;;
	*) _want=meta ;;
	esac
	# 当前 TMPDIR/CrashCore 已匹配则直接通过；无内核则先 core_find 解包 BINDIR
	if [ -f "$TMPDIR"/CrashCore ]; then
		[ "$(core_type_probe "$TMPDIR"/CrashCore)" = "$_want" ] && return 0
	else
		core_find
		[ -f "$TMPDIR"/CrashCore ] && [ "$(core_type_probe "$TMPDIR"/CrashCore)" = "$_want" ] && return 0
	fi
	# 当前内核缺失或类型不符：先持久区恢复（core_check 重写 COMMAND/crashcore/core_v 并落 BINDIR）
	_PKG=$(core_persist_restore "$crashcore")
	if [ -n "$_PKG" ]; then
		logger "从持久区恢复【$crashcore】内核（tmpfs bin 重启丢失自愈）" 33
		# 后缀必须精确识别：core_unzip 按文件名分流（tar.gz→tar -zxf / gz→gunzip /
		# upx→软链 / 其他→直接搬）。贪婪地取"最后一个点之后"会把 tar.gz 骗成 gz，
		# gunzip 出来的是内层 tar 归档而非内核二进制 → 探测失败、恢复必然失败（回归 F 覆盖）。
		case "$_PKG" in
		*.tar.gz) zip_type=tar.gz ;;
		*.gz) zip_type=gz ;;
		*.upx) zip_type=upx ;;
		*) zip_type='' ;;
		esac
		# core_check 会把 $1 mv 到 BINDIR，故先复制副本到 TMPDIR，避免持久区原件被移走
		if [ -n "$zip_type" ]; then
			cp -f "$_PKG" "$TMPDIR/Coretmp.$zip_type" 2>/dev/null && core_check "$TMPDIR/Coretmp.$zip_type" && return 0
		else
			cp -f "$_PKG" "$TMPDIR/Coretmp.raw" 2>/dev/null && core_check "$TMPDIR/Coretmp.raw" && return 0
		fi
		# 持久区这份不可用：留在原处（可能只是临时故障），继续走下载并覆盖它
		logger "持久区内核不可用，改用下载！" 31
	fi
	# 持久区没有/不可用 → 按 cfg 类型联网下载（core_webget 内部同样走 core_check）
	zip_type=''
	logger "未找到匹配的【$crashcore】内核，正在下载！" 33
	[ -z "$cpucore" ] && . "$CRASHDIR"/libs/check_cpucore.sh && check_cpucore
	[ -z "$cpucore" ] && logger 找不到设备的CPU信息，请手动指定处理器架构类型！ 31 && return 1
	core_webget && return 0
	return 1
}
