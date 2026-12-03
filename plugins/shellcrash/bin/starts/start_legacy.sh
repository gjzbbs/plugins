
. "$CRASHDIR"/libs/check_cmd.sh

start_legacy(){	
	ckcmd nohup && _nohup=nohup
	#2.4.4 内核日志落盘：原先 stdout/stderr 全部丢弃到 /dev/null，内核异常退出后无任何痕迹可查
	#（sing-box 的 log.json 未设 output，错误只走 stderr，故必须单独接住 stderr）
	_BASEDIR="${TMPDIR:-/tmp/ShellCrash}"
	if [ -d "$_BASEDIR" ]; then
		_LOG="$_BASEDIR/core_$2.log"
		#超过 512KB 自动清理，避免 tmpfs 被日志撑满
		#2.4.7：原先用 rm -f。内核已持有该文件 fd 时，rm 只是 unlink——
		#空间【不会】释放（inode 还被写着的进程占着），且 ls 再也看不到这个文件，
		#等于日志变成看不见的内存黑洞。必须就地截断（: >）保住 inode。
		[ -f "$_LOG" ] && [ "$(wc -c <"$_LOG" 2>/dev/null || echo 0)" -gt 524288 ] && : >"$_LOG"
	else
		_LOG=/dev/null #目录不存在则退回原行为，绝不因日志重定向失败而影响内核启动
	fi
	if ckcmd su && grep -q 'shellcrash:x:0:7890' /etc/passwd;then
		su shellcrash -c "$_nohup $1 >/dev/null 2>>\"$_LOG\" & echo \$! > /tmp/ShellCrash/$2.pid"
	elif ckcmd setsid; then
        $_nohup setsid $1 >/dev/null 2>>"$_LOG" &
        echo $! > "/tmp/ShellCrash/$2.pid"
	else
		$_nohup $1 >/dev/null 2>>"$_LOG" &
		echo $! > "/tmp/ShellCrash/$2.pid"
	fi
}
