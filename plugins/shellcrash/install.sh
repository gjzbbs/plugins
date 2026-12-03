#!/bin/bash
BASH_SOURCE=$0
INSTALL_DIR="$(cd "$(dirname "$0")" && pwd)"
# 爱快插件框架的 /etc/ikcommon 会把 PATH 钉成 '/usr/bin:/bin:/usr/sbin:/sbin'，
# 而 sysinit/cron 等调用点更精简；先补全标准目录，保证 jq/chrootmgt/sysctl 等找得到。
# （插件自带 bin 不在此前置：安装期用真实命令，避免垫片干扰解包/归正逻辑）
PATH="/bin:/sbin:/usr/bin:/usr/sbin:/usr/local/bin:/usr/local/sbin${PATH:+:$PATH}"
export PATH
PLUGIN_NAME="$(jq -r '.name' $INSTALL_DIR/html/metadata.json)"
chmod +x $INSTALL_DIR/script/*
. /etc/mnt/plugins/configs/config.sh

. /etc/release

debug() {
	debuglog=$( [ -s /tmp/debug_on ] && cat /tmp/debug_on || echo -n /tmp/debug.log )
    if [ "$1" = "clear" ]; then
        rm -f $debuglog && return
    fi

    if [ -f /tmp/debug_on ]; then
        TIME_STAMP=$(date +"%Y%m%d %H:%M:%S")
        echo "[$TIME_STAMP]: PL> $1" >>$debuglog
    fi
}

# ---------------------------------------------------------------------------
# chroot 环境变量写入（爱快 iKuaiPatch 插件框架适配）——直接写文件，不能用 set_profile
#
# 框架 /etc/ikcommon 末尾的 `Command $S0` 里有一句不加引号的 `local $@`：参数中
# 任何 "NAME=值" 形态的词都会被 local 当成【赋值】执行，于是
#     chrootmgt set_profile "export PATH=.../bin:\$PATH" "$PLUGIN_NAME"
# 先把 chrootmgt 自己的 PATH 改成字面量（实测 `chrootmgt run "echo PATH=FIXED"`
# 也会因 chroot 命令找不到而整条报废），随后到达 set_profile 的参数也已变成
# ("export" "PATH=..." "shellcrash")，落盘成
#     export   #pline-PATH=.../bin:$PATH
# ——整行被当成注释，PATH 从未生效；又因 set_profile 以 "^$1"(此时即 ^export) 去重，
# 紧随的 OLDPWD/CRASHDIR/alias 三行全被静默丢弃，crash 别名只剩残缺行。
# 结论：chrootmgt 的参数里绝不能出现 NAME=值；profile 由本函数自己写，
# 但保留 `   #pline-插件名` 行尾标记，使 chrootmgt clean_profile 仍能清理干净。
# ---------------------------------------------------------------------------
chroot_drop_profile_residue() { # $1=插件bin目录  只清不写：本插件旧行 + 被框架拆词写坏的残行
	[ -n "$1" ] || return 0
	CD=$(chrootmgt get_chroot_dir 2>/dev/null)
	PF="$CD/etc/profile"
	[ -f "$PF" ] || return 0
	sed -i "\#$1#d; /^alias   #pline-crash=/d; /^alias   #pline-shellcrash=/d" "$PF" 2>/dev/null
}

chroot_write_profile() { # $1=插件bin目录 $2=插件名
	[ -n "$1" ] && [ -n "$2" ] || return 0
	CD=$(chrootmgt get_chroot_dir 2>/dev/null)
	[ -n "$CD" ] || return 0
	PF="$CD/etc/profile"
	if [ ! -f "$PF" ]; then
		debug "chroot 尚未构建，跳过 profile 写入（下次开机会自动补）"
		return 0
	fi
	# 先清旧行（幂等，先清后写）
	chroot_drop_profile_residue "$1"
	{
		echo "export PATH=$1:\$PATH   #pline-$2"
		echo "export CRASHDIR=$1   #pline-$2"
		echo "export OLDPWD=$1   #pline-$2"
		echo "alias crash='sh $1/menu.sh'   #pline-$2"
		echo "alias shellcrash='sh $1/menu.sh'   #pline-$2"
	} >>"$PF"
	if [ "$(grep -c "#pline-$2" "$PF")" = "5" ]; then
		debug "chroot profile 环境变量已写入"
	else
		debug "chroot profile 写入异常，请检查 $PF"
	fi
}

# build_chroot 只按固定名单往 chroot 里拷命令，脚本用到的 tr/gzip/sysctl/modprobe/
# base64/xargs/readlink/ip6tables 等统统不在，功能便"部分不可用"。这里在插件 bin 目录
# 内按需生成垫片：仅当 chroot 内确实没有该命令、且本机 busybox 编译进了该 applet 才生成，
# 绝不覆盖真实命令与仓库自带垫片(bin/tr)。插件 bin 已前置进 PATH，故宿主/chroot 都可达。
chroot_make_cmd_shims() { # $1=插件bin目录
	SC_BIN="$1"
	[ -d "$SC_BIN" ] || return 0
	BB=/bin/busybox
	[ -x "$BB" ] || BB=$(command -v busybox 2>/dev/null)
	[ -n "$BB" ] || { debug "未发现 busybox，跳过 chroot 命令补位"; return 0; }
	APPLETS=$("$BB" --list 2>/dev/null)
	CD=$(chrootmgt get_chroot_dir 2>/dev/null)
	# 一次 chroot 探测拿全部缺失项；命令串刻意不含 * ? [ 等字符——框架转发会做 glob 展开
	SC_LIST="tr uniq expr base64 xargs readlink du gzip diff hostname sysctl modprobe crontab ip6tables logger timeout"
	MISS=$(chrootmgt run "for t in $SC_LIST; do command -v \$t >/dev/null 2>&1 || echo \$t; done" 2>/dev/null)
	[ -n "$MISS" ] || { debug "chroot 命令齐全，无需补位"; return 0; }
	for t in $MISS; do
		case "$t" in tr | uniq | expr | base64 | xargs | readlink | du | gzip | diff | hostname | sysctl | modprobe | crontab | ip6tables | logger | timeout) ;; *) continue ;; esac
		{ [ -e "$SC_BIN/$t" ] || [ -L "$SC_BIN/$t" ]; } && continue # 自带垫片/已补位过则不覆盖
		if [ "$t" = "ip6tables" ]; then
			# ip6tables 不是 busybox applet，但 build_chroot 拷进了 xtables 多功能体，
			# 宿主里的 ip6tables 本就是它的软链，这里等价派生出来。
			# 注意不能写死宿主路径：垫片可能在 chroot 内执行（chrootmgt run），
			# 宿主视角 /tmp/iktmp/chroot/... 在 chroot 内部不存在，必须按运行环境现查。
			cat >"$SC_BIN/$t" <<'EOF'
#!/bin/ash
# install.sh 自动生成：爱快 chroot 未链出 ip6tables，用 xtables 多功能体派生。
# 先在标准目录找真实 ip6tables（宿主执行时行为不变），再找 xtables 多功能体。
for d in /usr/bin /bin /usr/sbin /sbin; do
	[ -x "$d/ip6tables" ] && exec "$d/ip6tables" "$@"
done
for m in /usr/sbin/xtables-legacy-multi /sbin/xtables-legacy-multi /usr/bin/xtables-legacy-multi; do
	[ -x "$m" ] && exec "$m" ip6tables "$@"
done
echo "ip6tables: no xtables-legacy-multi found" >&2
exit 127
EOF
		else
			echo "$APPLETS" | grep -qx -- "$t" || continue # busybox 没这个 applet 就不生成
			cat >"$SC_BIN/$t" <<EOF
#!/bin/ash
# install.sh 自动生成：爱快 chroot 精简环境里没有 $t，用本机 busybox 的 $t applet 补位。
# 系统目录里有真实命令时优先用真实的（宿主执行同一脚本时行为不变）。
for d in /usr/bin /bin /usr/sbin /sbin; do
	[ -x "\$d/$t" ] && exec "\$d/$t" "\$@"
done
exec $BB $t "\$@"
EOF
		fi
		chmod 755 "$SC_BIN/$t" 2>/dev/null
		debug "已生成 chroot 缺失命令垫片: $t"
	done
}

# 【2.4.9 采纳 2.1.14 的 v2.1.9 修复】补齐 chroot 内缺失的 busybox applet。
# 上面 chroot_make_cmd_shims() 只在【插件自己的 bin 目录】里造垫片、靠 PATH 生效，覆盖不到
# chroot 内按绝对路径或其它 PATH 调用命令的场景。11.1 实测 chroot 内
# tr timeout gzip sysctl modprobe base64 xargs readlink ip6tables logger 全都 command -v 找不到
# （日志轮转、配置解压、内核模块加载、订阅 base64 解码都会用到），而 nc awk sed curl wget 在。
# 爱快 chroot 自带 /bin/busybox（实测 434,259 B），把 applet 逐个软链进去即可补齐。
# 只补【缺失】的：chroot 里已存在的命令一律不动，避免用 busybox 版覆盖真实实现。
install_link_chroot_applets()
{
	CD=$(chrootmgt get_chroot_dir 2>/dev/null)
	[ -n "$CD" ] || return 0
	[ -x "$CD/bin/busybox" ] || { debug "chroot 内无 busybox，跳过 applet 补齐"; return 0; }
	BB=/bin/busybox
	[ -x "$BB" ] || BB=$(command -v busybox 2>/dev/null)
	[ -n "$BB" ] || { debug "未发现 busybox，跳过 chroot applet 补齐"; return 0; }
	_n=0
	for app in $("$BB" --list 2>/dev/null); do
		[ -e "$CD/bin/$app" ] || [ -e "$CD/usr/bin/$app" ] || [ -e "$CD/sbin/$app" ] || [ -e "$CD/usr/sbin/$app" ] || {
			ln -sf /bin/busybox "$CD/bin/$app" 2>/dev/null && _n=$((_n + 1))
		}
	done
	debug "chroot busybox applet 补齐完成，新增 $_n 个软链"
	return 0
}

# 【2.4.8】补 chroot 内的插件数据挂载（详见 script/service.sh 的同名函数注释）
# 框架把 configs/<插件>/jsons 软链到 /etc/log/ikuai/plugin-data/<插件>/jsons（sda5），
# 但只把 configs/<插件> 这一层挂进 chroot，/etc/log 整层缺失 → chroot 内读不到
# config.json → 每次启动都判「未找到配置文件」并重新下载订阅。这里补一条 bind。
# 幂等；源目录不存在（框架未启用 plugin-data）时直接返回。
install_ensure_chroot_data()
{
	CD=$(chrootmgt get_chroot_dir 2>/dev/null)
	[ -n "$CD" ] || return 0
	_SRC=/etc/log/ikuai/plugin-data/$PLUGIN_NAME
	_DST=$CD/etc/log/ikuai/plugin-data/$PLUGIN_NAME
	[ -d "$_SRC/jsons" ] || return 0
	mkdir -p "$_DST" 2>/dev/null || return 0
	mount | grep -F " $_DST " >/dev/null 2>&1 && return 0
	if mount --bind "$_SRC" "$_DST" 2>/dev/null; then
		debug "chroot 插件数据可见性已修复(bind): $_DST"
	else
		debug "chroot 插件数据 bind 失败（不阻断安装）: $_DST"
	fi
	return 0
}

install()
{
	# 安装类型如下：
	# 1、new:新安装; 
	# 2、upgrade:保留配置更新; 
	# 3、reinstall:不保留配置更新; 
	# 4、boot:开机启动
	type=$1 
	rm -f /tmp/iktmp/plugins/shellcrash_installed

	# 【设备定制钩子】若数据盘存在 plugin_configs/patch_shellcrash.sh（本机局部定制的
	# 重放脚本，如出站绑卡、DNS 修复等），在安装/升级/开机各类型执行前重放一遍。
	# 不存在则无操作，不影响其它设备。此钩子使"商店升级覆盖 bin/ 定制"可开机自愈。
	for PPF in /etc/disk/*/plugin_configs/patch_shellcrash.sh; do
		[ -f "$PPF" ] && bash "$PPF" >>/tmp/ikpk_boot.log 2>&1
	done

	# Common 安装项
	rm -rf /usr/ikuai/www/plugins/$PLUGIN_NAME
	ln -sf $INSTALL_DIR/html /usr/ikuai/www/plugins/$PLUGIN_NAME
	ln -sf $INSTALL_DIR/script/service.sh /usr/ikuai/function/plugin_$PLUGIN_NAME
	ln -sf ./install.sh $INSTALL_DIR/uninstall.sh
	
	# ShellCrash专用安装项目
	debug "开始安装插件$PLUGIN_NAME， 安装类型为：$type"
	if [ "$type" = "upgrade" -o "$type" = "reinstall" ]; then
		debug "更新安装，先停止插件并清除临时目录"
		/usr/ikuai/function/plugin_$PLUGIN_NAME stop
		rm -rf /tmp/ShellCrash/
	fi
	
	if [ "$type" = "reinstall" ]; then
		debug "更新模式为重新安装，清除配置文件"
		rm -rf $EXT_PLUGIN_CONFIG_DIR/$PLUGIN_NAME
	fi

	if [ "$type" = "new" -o "$type" = "reinstall" ]; then
		debug "首次安装或重新安装，配置文件持久化处理"
		sed -i "s#^BINDIR=.*#BINDIR=$INSTALL_DIR/bin#g" $INSTALL_DIR/bin/configs/command.env
		mkdir -p $EXT_PLUGIN_CONFIG_DIR/$PLUGIN_NAME
		cp -rf $INSTALL_DIR/bin/configs $EXT_PLUGIN_CONFIG_DIR/$PLUGIN_NAME
	fi

	# 【upgrade 自愈】商店 upgrade 不清空持久配置（upgradetype=upgrade），但若持久目录
	# 已被误删/残缺（如手动卸载后重装、数据盘重建），ShellCrash.cfg/command.env 会缺核心键
	# （crashcore/dns_mod/hostdir/Url 等），内核将起不来。这里逐文件补回【缺失的】出厂模板，
	# 已有文件一律不动（保留用户订阅/端口/自启等定制），只补缺、不覆盖。
	if [ -d "$INSTALL_DIR/bin/configs" ]; then
		mkdir -p "$EXT_PLUGIN_CONFIG_DIR/$PLUGIN_NAME/configs"
		for f in "$INSTALL_DIR/bin/configs"/*; do
			[ -f "$f" ] || continue
			bn=$(basename "$f")
			case "$bn" in
			ShellCrash.cfg)
				# 核心配置文件：缺核心键即视为残缺，用出厂模板补齐【缺失的键】，
				# 已有行保留（用户定制不覆盖）；无文件则整份复制模板。
				dst="$EXT_PLUGIN_CONFIG_DIR/$PLUGIN_NAME/configs/$bn"
				if [ ! -f "$dst" ]; then
					cp -f "$f" "$dst"
					debug "补回缺失的配置文件: $bn"
				else
					# 只补【缺失的键】，且补的是出厂值(而不是空值)——补空值等于没补，内核仍起不来
					for key in $(grep -oE '^[a-zA-Z_][a-zA-Z0-9_]*' "$f"); do
						grep -qa "^$key=" "$dst" && continue
						printf '%s\n' "$(grep -am1 "^$key=" "$f")" >>"$dst"
						debug "cfg 补键: $key"
					done
					# 2.4.0 起 DNS 劫持开关改用 v2.1.14 的 dns_no 主键(未禁用=劫持开/已禁用=劫持关)：
					# 清掉 2.3.0 遗留的 dns_hijack 行，避免旧键(默认 OFF=劫持关闭)与新语义冲突
					sed -i '/^dns_hijack=/d' "$dst" 2>/dev/null
				fi
				;;
			*)
				[ -f "$dst" ] && continue
				cp -f "$f" "$dst"
				debug "补回缺失的配置文件: $bn"
				;;
			esac
		done
		# 清理历史版本(<=2.3.0)误写到父目录的同名配置副本：真正的配置在 configs/ 子目录，
		# 经 bin/configs 软链被 service.sh 与内核读取，父目录副本只会造成"两份配置"的困惑
		for __orphan in ShellCrash.cfg command.env mac servers.list clash_providers.list singbox_providers.list fake_ip_filter.list fallback_filter.list; do
			[ -f "$EXT_PLUGIN_CONFIG_DIR/$PLUGIN_NAME/configs/$__orphan" ] && rm -f "$EXT_PLUGIN_CONFIG_DIR/$PLUGIN_NAME/$__orphan"
		done
	fi

	debug "重建配置文件软连接"
	# 【2.4.9 采纳 2.1.14 的 v2.1.10 修复】先把包内真目录里的文件补进持久区，再删真目录，
	# 最后才建软链。原写法只 rm -rf 了 bin/configs，没管 ui/yamls/jsons：当它们是包内真目录时
	# `ln -sf` 不会替换目录，而是把软链建到目录【里面】。11.1 实测正是如此：bin/ui 成了 440K
	# 真目录，里面多出一个没用的 bin/ui/ui -> 持久区，而持久区 ui 只有 1.0K、包内默认面板
	# 从没种进去 → 面板打不开。补文件时一律不覆盖持久区已有文件（保住用户数据）。
	__seed() { # $1=包内目录 $2=持久目录
		[ -d "$1" ] && [ ! -L "$1" ] || return 0
		for __f in $(cd "$1" 2>/dev/null && find . -type f 2>/dev/null); do
			[ -f "$2/$__f" ] && continue
			mkdir -p "$2/$(dirname "$__f")" 2>/dev/null
			cp -f "$1/$__f" "$2/$__f" 2>/dev/null
		done
		return 0
	}
	mkdir -p $EXT_PLUGIN_CONFIG_DIR/$PLUGIN_NAME/yamls
	mkdir -p $EXT_PLUGIN_CONFIG_DIR/$PLUGIN_NAME/jsons
	mkdir -p $EXT_PLUGIN_CONFIG_DIR/$PLUGIN_NAME/ui
	__seed "$INSTALL_DIR/bin/ui" "$EXT_PLUGIN_CONFIG_DIR/$PLUGIN_NAME/ui"
	__seed "$INSTALL_DIR/bin/yamls" "$EXT_PLUGIN_CONFIG_DIR/$PLUGIN_NAME/yamls"
	__seed "$INSTALL_DIR/bin/jsons" "$EXT_PLUGIN_CONFIG_DIR/$PLUGIN_NAME/jsons"
	for __n in configs yamls jsons ui; do
		rm -rf "$INSTALL_DIR/bin/$__n" 2>/dev/null
		ln -sf "$EXT_PLUGIN_CONFIG_DIR/$PLUGIN_NAME/$__n" "$INSTALL_DIR/bin/$__n"
	done

	# 修正 command.env：BINDIR 必须指向插件 bin。老版本可能在 CRASHDIR 为空时被 init.sh
	# 写成空值（init.sh 只在文件不存在时才回填 TMPDIR/BINDIR，upgrade 路径又从不重写），
	# 导致 COMMAND 残缺（内核以 -D "" 启动）、check_core 找不到内核包、内核起不来。
	# 另：历史版本/旧模板可能把 COMMAND 写成 clash 语法（CrashCore -d/-f），与 sing-box
	# 内核不匹配（unknown shorthand flag: 'd'），此处检测到即强制重写为 sing-box 语法。
	# 直改持久化目标（readlink -f 解析软链），避免 sed -i 把 bin/configs 软链替换成真目录。
	ENVF=$(readlink -f $INSTALL_DIR/bin/configs)/command.env
	# 【2.4.17】COMMAND 不再无条件写 sing-box：13.1 上 cfg 可能是 crashcore=meta（clash 系），
	# 必须配 clash 语法（-d/-f），否则 meta 内核收到 sing-box 的 run 子命令会直接报错。
	# 按持久 cfg 的 crashcore 选择；cfg 缺失/未知时默认 sing-box（包内随附内核即 sing-box）。
	__crc=$(grep '^crashcore=' "$EXT_PLUGIN_CONFIG_DIR/$PLUGIN_NAME/configs/ShellCrash.cfg" 2>/dev/null | cut -d= -f2)
	case "$__crc" in
	*singbox*) __cmd='COMMAND="$TMPDIR/CrashCore run -D $BINDIR -C $TMPDIR/jsons"' ;;
	*) __cmd='COMMAND="$TMPDIR/CrashCore -d $BINDIR -f $TMPDIR/config.yaml"' ;;
	esac
	if [ -f "$ENVF" ]; then
		sed -i "s#^BINDIR=.*#BINDIR=$INSTALL_DIR/bin#g" "$ENVF"
		grep -q '^BINDIR=' "$ENVF" || echo "BINDIR=$INSTALL_DIR/bin" >>"$ENVF"
		grep -q '^TMPDIR=' "$ENVF" || echo "TMPDIR=/tmp/ShellCrash" >>"$ENVF"
		# COMMAND：缺失、或语法与 cfg 内核类型不符、或引用了旧内核名，一律按类型重写
		if echo "$__cmd" | grep -q 'run -D'; then
			if ! grep -q 'COMMAND=.*CrashCore run -D' "$ENVF"; then
				sed -i '/^COMMAND=/d' "$ENVF"
				echo "$__cmd" >>"$ENVF"
				debug "command.env COMMAND 已重写为 sing-box 语法"
			fi
		else
			if ! grep -q 'COMMAND=.*CrashCore -d' "$ENVF"; then
				sed -i '/^COMMAND=/d' "$ENVF"
				echo "$__cmd" >>"$ENVF"
				debug "command.env COMMAND 已重写为 clash 语法（cfg crashcore=$__crc）"
			fi
		fi
	else
		{
			echo "TMPDIR=/tmp/ShellCrash"
			echo "BINDIR=$INSTALL_DIR/bin"
			echo "$__cmd"
		} >"$ENVF"
	fi
	debug "已修正 command.env: BINDIR=$INSTALL_DIR/bin"

	# 添加ttyd
	if [ -f $INSTALL_DIR/bin/ttyd ]; then
		chmod +x $INSTALL_DIR/bin/ttyd
		ln -sf $INSTALL_DIR/bin/ttyd /usr/bin/ttyd
	fi

	# 归正 tr 垫片: 本机 busybox 若自带可用的 tr applet, 把 bin/tr 改写成 busybox 直通版,
	# 彻底规避旧 bash/awk 垫片"软链自识别"的无限 exec 死循环(会刷满 CPU、拖死插件市场 show/管理)。
	# 即便安装的是历史版本 ipk(带旧垫片), 解包后这里也会自愈; boot 类型每次开机同样执行。
	# tr 归正优先：tr 是 busybox 自带 applet，直通版最稳；若 busybox 无 tr 则保留 bin/tr 脚本垫片。
	BB=/bin/busybox; [ -x "$BB" ] || BB=$(command -v busybox 2>/dev/null)
	if [ -n "$BB" ] && printf 'ab' | "$BB" tr 'a-z' 'A-Z' 2>/dev/null | grep -q AB; then
		printf '#!/bin/ash\n# 自动归正(install.sh 生成): 本机 busybox 自带 tr applet, 直接调用\nexec %s tr "$@"\n' "$BB" > $INSTALL_DIR/bin/tr
		chmod 755 $INSTALL_DIR/bin/tr 2>/dev/null
		debug "bin/tr 已归正为 busybox tr 直通 ($BB tr)"
	fi

	# 执行脚本统一赋予执行权限（爱快busybox/chroot 缺 tr，垫片放在bin/tr，由 PATH 生效）
	chmod +x $INSTALL_DIR/bin/*.sh $INSTALL_DIR/bin/tr 2>/dev/null
	chmod +x $INSTALL_DIR/bin/menus/*.sh $INSTALL_DIR/bin/starts/*.sh $INSTALL_DIR/bin/libs/*.sh $INSTALL_DIR/bin/task/task.sh 2>/dev/null
	# /usr/bin/tr: 不存在则建链; 若已是指向其它 shellcrash 安装路径的失效软链则强制归位到本插件
	[ -e /usr/bin/tr ] && [ ! -L /usr/bin/tr ] || ln -sf $INSTALL_DIR/bin/tr /usr/bin/tr

	# 【chroot 缺 timeout 根治】start.sh 的 `timeout 2 ckcmd tr` 需要 timeout 命令，
	# 但 build_chroot 的固定拷贝名单不含 timeout，chroot 内该探测必然报 "timeout: not found"。
	# 复用 chroot_make_cmd_shims 的 busybox applet 补位机制：把 timeout 加入探测名单，
	# 仅当 chroot 内确实缺失且本机 busybox 编译了该 applet 时才生成 bin/timeout 垫片。
	# 历史版本 ipk 缺该垫片时，boot/升级重跑本段亦会自愈（幂等，不覆盖已有真命令）。

	# AP模式下启用IPV6, 这样才可以用IPV6的代理节点
	if [ "$CURRENT_APMODE" ]; then
		sysctl -w -q net.ipv6.conf.br-lan.disable_ipv6=0
		sysctl -w -q net.ipv6.conf.br-lan.autoconf=1
		sysctl -w -q net.ipv6.conf.br-lan.accept_ra=2
	fi

	chrootmgt mount_plugin "$PLUGIN_NAME"
	# 【2.4.8】mount_plugin 会重建 chroot 挂载，装完立刻补上数据层 bind
	install_ensure_chroot_data

	# profile 与命令补位：一律不走 chrootmgt set_profile（原因见文件头注释）
	SC_BIN="$EXT_PLUGIN_INSTALL_DIR/$PLUGIN_NAME/bin"
	chroot_write_profile "$SC_BIN" "$PLUGIN_NAME"
	# 交互命令 crash/shellcrash：除了 profile 里的 alias，再放一个随 PATH 生效的入口脚本，
	# 这样在非交互式 shell（如面板网页终端直接 exec）里也能用。
	printf '#!/bin/ash\n# install.sh 生成：走 PATH 查找，不依赖 profile 里的 alias\nexec sh %s/menu.sh "$@"\n' "$SC_BIN" >"$SC_BIN/crash"
	chmod 755 "$SC_BIN/crash" 2>/dev/null
	ln -sf crash "$SC_BIN/shellcrash" 2>/dev/null
	# 补齐 chroot 缺失命令（tr/gzip/sysctl/modprobe/base64/xargs/readlink/ip6tables...）
	chroot_make_cmd_shims "$SC_BIN"
	# 【2.4.9】再把 chroot 内缺失的 busybox applet 直接链进 chroot/bin，覆盖"靠 PATH 生效"
	# 覆盖不到的调用路径（详见函数注释）。必须放在 mount_plugin 之后，chroot 才是当前这份。
	install_link_chroot_applets



	# 自动启动插件
	if [ -f "$EXT_PLUGIN_CONFIG_DIR/$PLUGIN_NAME/autostart" ]; then

# 【开机死锁根治】watchdog/106/104 前置注册——必须赶在 start 之前，且注册在 RPC 之外的
		# 本引导路径里。上游 afstart.sh 只在"启动成功"之后才注册，而开机首启常因 WAN 未就绪/
		# start_delay 未到而失败 → afstart 不跑 → 无人重试 = 死锁。这里先注册好，启动失败也能被
		# crond 每分钟自动重试拉起。仅当存在 autostart 标记才注册：用户关了自启，watchdog 就不该
		# 违背意愿拉起服务。
		# 【2.4.9 重构，与 script/service.sh 的 ensure_shellcrash_crons 完全一致】只写
		# cron.d/shellcrash（权威存放点），再按 ikuai 的聚合方式重建 root 并 crontab 推送。
		# 2.4.5~2.4.8 是"直接往 root 末尾追加"，但实测 root == cat cron.d/*（各 23 行，
		# 只差本插件三行的位置），说明 root 只是 cron.d/* 的派生物，会被 ikuai 随时重建
		# （夜间聚合 / 框架 crond_commit / 内核内部 set_cron.sh 的 cronset）。写在副本上的行
		# 会被抹掉——2.4.8 装机时就丢了守护进程那一行。详见 script/service.sh 同名函数上方注释。
		WDLINE="* * * * * /bin/sh $SC_BIN/starts/start_legacy_wd.sh shellcrash #ShellCrash保守模式守护进程"
		SAVELINE="*/10 * * * * $SC_BIN/task/task.sh 106 运行时每10分钟自动保存面板配置"
		UPLINE="0 8 * * * $SC_BIN/task/task.sh 104 在每日的8点0分更新订阅并重启服务"
		mkdir -p /etc/crontabs/cron.d 2>/dev/null
		printf '%s\n%s\n%s\n' "$WDLINE" "$SAVELINE" "$UPLINE" >/etc/crontabs/cron.d/shellcrash
		chmod 644 /etc/crontabs/cron.d/shellcrash 2>/dev/null
		# 【2.4.6 关键修复】写完文件还必须 crontab 推一次，crond 才会真正加载这些行。
		# 实测(爱快 11.1, BusyBox v1.23.2 crond)：光往 /etc/crontabs/root 追加一行，crond
		# 并不理会——等 2 分钟打点文件始终没出现；紧接着 `crontab <file>`，同样的行 70 秒内
		# 就执行了，crond 进程号全程不变。BusyBox crontab 只写盘重载、不发信号，不会像
		# SIGHUP 那样把爱快的 crond 打死。空聚合保护：空则一律不推，避免清空爱快自己的任务。
		TMPC=/tmp/sc_cron_inst.$$
		cat /etc/crontabs/cron.d/* 2>/dev/null | grep -v '^$' >"$TMPC" 2>/dev/null
		[ -s "$TMPC" ] && crontab "$TMPC" 2>/dev/null
		rm -f "$TMPC"

		/usr/ikuai/function/plugin_$PLUGIN_NAME start
	fi
	debug "插件 $PLUGIN_NAME 安装完成"
	touch /tmp/iktmp/plugins/shellcrash_installed
}

__uninstall()
{
	# ShellCrash专用卸载项
	/usr/ikuai/function/plugin_$PLUGIN_NAME stop
	rm -rf /tmp/ShellCrash/
	rm -f /tmp/iktmp/plugins/shellcrash_installed

	# 【2.4.9 采纳 2.1.14 的 v2.1.11 修复】卸载要撤掉宿主 cron。原来 __uninstall 完全没清，
	# 卸载后 cron.d/shellcrash 残留，crond 仍每分钟去跑已被删除的插件路径；且下一次
	# ikuai 聚合 cron.d/* 时还会把这些死行带进 root。先删暂存文件，再按 ikuai 的聚合
	# 方式重建 root 并 crontab 推送（空聚合有保护，不会清掉爱快自己的任务）。
	rm -f /etc/crontabs/cron.d/shellcrash 2>/dev/null
	TMPC=/tmp/sc_cron_un.$$
	cat /etc/crontabs/cron.d/* 2>/dev/null | grep -v '^$' >"$TMPC" 2>/dev/null
	[ -s "$TMPC" ] && crontab "$TMPC" 2>/dev/null
	rm -f "$TMPC"

	chrootmgt umount_plugin "$PLUGIN_NAME"
	# 【2.4.8】撤掉数据层 bind，避免在 chroot 挂载表里留残留条目
	CD=$(chrootmgt get_chroot_dir 2>/dev/null)
	[ -n "$CD" ] && umount "$CD/etc/log/ikuai/plugin-data/$PLUGIN_NAME" 2>/dev/null
	chrootmgt clean_profile "$PLUGIN_NAME"
	# clean_profile 只能删带 #pline-$PLUGIN_NAME 标记的行，这里兜底清掉历史残行
	chroot_drop_profile_residue "$EXT_PLUGIN_INSTALL_DIR/$PLUGIN_NAME/bin"
	[ -L /usr/bin/tr ] && rm -f /usr/bin/tr

	# 通用卸载项
	rm -rf $INSTALL_DIR
	rm -rf /usr/ikuai/www/plugins/$PLUGIN_NAME
	rm -rf $EXT_PLUGIN_CONFIG_DIR/$PLUGIN_NAME
	rm -f $EXT_PLUGIN_IPK_DIR/$PLUGIN_NAME.ipk
	rm -f $EXT_PLUGIN_LOG_DIR/$PLUGIN_NAME.log
	rm -f /usr/ikuai/function/plugin_$PLUGIN_NAME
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
