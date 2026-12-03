
# 【2.4.18 面板与数据文件持久化】适配 bin 目录在 tmpfs 的设备（爱快 11.1/13.1 实测：
#   11.1: /etc/disk/plugins/plugins/shellcrash/bin 与 /tmp/iktmp/plugins/shellcrash/bin
#   同一 inode、device=18（tmpfs）；重启即清、从 ipk 重新解包。两类东西因此每次重启都没了：
#   1) 本地面板：菜单「更新-9-4」把面板装进 $CRASHDIR/ui，但 9_upgrade.sh 的 dbdir()
#      `rm -rf "$BINDIR"/ui` 会把 install.sh 建的持久区软链一并删掉 → 面板落进 tmpfs
#      → 重启后只剩包内自带的默认面板（11.1 实测 20:52 重启后 bin/ui 回到包内默认，
#      用户装的 yacd 只剩 tmpfs 里那份）。
#   2) 数据文件：ruleset/cn.mrs、Country.mmdb、GeoSite.dat 等都是 check_geo 运行时
#      下载到 BINDIR（同样是 tmpfs）→ 每次开机重新联网下载（日志
#      `20:53:04~未找到ruleset/cn.mrs文件，正在下载！`）。
# 解法：装完/下完立刻快照到 sda5 持久区（/etc/log/ikuai/plugin-data/shellcrash/data），
#       开机/启动前能补就补；面板快照带 .db_type 标记，无标记=用户从没装过面板→什么都不做
#       （行为与旧版完全一致）。bin 持久的老设备（12.1 等）：快照/恢复均幂等覆盖，行为不变。
#
# 依赖：busybox stat -c %Y（11.1 实测可用）；stat 缺失时退化为"每次都写"，幂等无副作用。

[ -n "$data_persist_loaded" ] && return 0
data_persist_loaded=1

DP_ROOT=/etc/log/ikuai/plugin-data/shellcrash/data

dp_dir() { # 输出持久数据目录；不可用返回 1
	[ -d /etc/log/ikuai/plugin-data/shellcrash ] || return 1
	mkdir -p "$DP_ROOT" 2>/dev/null || return 1
	echo "$DP_ROOT"
}

dp_mtime() { # $1=文件 → echo 秒级 mtime；stat 不可用则空
	stat -c %Y "$1" 2>/dev/null
}

dp_rel() { # 把 BINDIR 下的相对路径转成持久区路径（父目录建好）
	_P=$(dp_dir) || return 1
	_m=${1#/}
	_d="$_P/$_m"
	mkdir -p "${_d%/*}" 2>/dev/null || return 1
	echo "$_d"
}

dp_save() { # $1=BINDIR 下的相对路径（如 ruleset/cn.mrs）→ 成功 0
	[ -n "$1" ] || return 1
	_s="$BINDIR/${1#/}"
	[ -s "$_s" ] || return 1
	_d=$(dp_rel "$1") || return 1
	# 源不比目标新就跳过（stat 不可用时两个 mtime 都空 → 不跳过、幂等重写）
	_ts=$(dp_mtime "$_s"); _td=$(dp_mtime "$_d")
	if [ -n "$_ts" ] && [ -n "$_td" ] && [ "$_ts" -le "$_td" ]; then
		return 0
	fi
	cp -f "$_s" "$_d" 2>/dev/null || return 1
	return 0
}

dp_restore() { # $1=BINDIR 下的相对路径 → 目标缺失/为空时从持久区补回；成功 0
	_s="$BINDIR/${1#/}"
	[ -s "$_s" ] && return 0
	_d=$(dp_rel "$1") || return 1
	[ -s "$_d" ] || return 1
	mkdir -p "${_s%/*}" 2>/dev/null || return 1
	cp -f "$_d" "$_s" 2>/dev/null || return 1
	return 0
}

# ---- 面板 ----

ui_snapshot() { # 把 $CRASHDIR/ui 现存内容存到持久区并打 .db_type 标记 → 成功 0
	_d=$(dp_dir) || return 1
	[ -s "$CRASHDIR"/ui/index.html ] || return 1
	mkdir -p "$_d/ui" 2>/dev/null || return 1
	cp -rf "$CRASHDIR"/ui/. "$_d/ui/" 2>/dev/null || return 1
	echo "${db_type:-custom}" >"$_d/ui/.db_type" 2>/dev/null
	return 0
}

ui_restore() { # 有标记且当前面板与快照不一致 → 用快照覆盖 → 成功 0
	_d=$(dp_dir) || return 1
	[ -s "$_d/ui/.db_type" ] || return 1
	[ -s "$_d/ui/index.html" ] || return 1
	cmp -s "$_d/ui/index.html" "$CRASHDIR"/ui/index.html 2>/dev/null && return 0
	cp -rf "$_d/ui/." "$CRASHDIR"/ui/ 2>/dev/null || return 1
	[ -n "$TMPDIR" ] && echo "$(date "+%G-%m-%d_%H:%M:%S")~已从持久区恢复本地面板（tmpfs bin 重启丢失自愈）" >>"$TMPDIR"/ShellCrash.log
	return 0
}

ui_reset_dir() { # 装新面板前清空旧面板：软链只清内容（保住持久区软链），真目录整目录删
	if [ -L "$CRASHDIR"/ui ]; then
		find "$CRASHDIR"/ui/ -mindepth 1 -maxdepth 1 -exec rm -rf {} \; 2>/dev/null
		mkdir -p "$CRASHDIR"/ui 2>/dev/null
	else
		rm -rf "$CRASHDIR"/ui 2>/dev/null
		mkdir -p "$CRASHDIR"/ui 2>/dev/null
	fi
	return 0
}

ui_uninstall() { # 卸载本地面板：内容/软链/持久区目标/快照一次清干净，防止重启后面板复活
	ui_reset_dir                       # 清空内容（软链目标或真目录）
	rm -f "$CRASHDIR"/ui 2>/dev/null   # 拆掉软链本身（真目录已被 ui_reset_dir 整删）
	[ "$BINDIR" != "$CRASHDIR" ] && rm -rf "$BINDIR"/ui 2>/dev/null
	_d=$(dp_dir) || return 0           # 快照与 .db_type 一并删：无标记 → ui_restore 不再动作
	rm -rf "$_d/ui" 2>/dev/null
	mkdir -p "$CRASHDIR"/ui 2>/dev/null
	return 0
}
