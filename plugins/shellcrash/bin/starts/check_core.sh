
. "$CRASHDIR"/libs/check_target.sh
. "$CRASHDIR"/libs/core_tools.sh
. "$CRASHDIR"/configs/command.env

check_core() { #检查及下载内核文件
    [ -n "$(find --help 2>&1 | grep -o size)" ] && find_para=' -size +2000'             #find命令兼容
	[ -z "$(find "$TMPDIR"/CrashCore $find_para 2>/dev/null)" ] && core_find
    #【iKuai 自愈】chroot 内 /tmp 是独立 tmpfs，宿主 /tmp/ShellCrash/CrashCore 看不见；
    # 若 chroot 内无内核但插件 bin 自带 CrashCore.tar.gz，先解包进 chroot 的 $TMPDIR
    [ -z "$(find "$TMPDIR"/CrashCore 2>/dev/null)" ] && [ -f "$CRASHDIR"/CrashCore.tar.gz ] && {
        logger "chroot 内未找到内核，从插件目录解包 CrashCore.tar.gz" 33
        mkdir -p "$TMPDIR"
        tar -zxf "$CRASHDIR"/CrashCore.tar.gz -C "$TMPDIR" 2>/dev/null
        [ -d "$TMPDIR"/CrashCore ] && { mv -f "$TMPDIR"/CrashCore/* "$TMPDIR"/ 2>/dev/null; rm -rf "$TMPDIR"/CrashCore; }
    }
    #【2.4.17 内核持久化】确保 TMPDIR/CrashCore 类型与 cfg 的 crashcore 匹配：
    # 13.1 的 bin 是 tmpfs，用户换过的 meta 内核重启后丢失，只剩包内随附 sing-box，
    # 与 cfg 遗留 crashcore=meta 不匹配 → clash 分支校验必失败。这里按类型恢复/下载。
    core_ensure_match || logger "内核类型匹配失败，请检查内核设置！" 31
    [ ! -f "$TMPDIR"/CrashCore ] && {
        logger "未找到【$crashcore】核心，正在下载！" 33
        [ -z "$cpucore" ] && . "$CRASHDIR"/libs/check_cpucore.sh && check_cpucore
        [ -z "$cpucore" ] && logger 找不到设备的CPU信息，请手动指定处理器架构类型！ 31 && exit 1
        core_webget || logger "核心下载失败，请重新运行或更换安装源！" 31
    }
    [ "$start_old" != "ON" ] && [ "$(cat /proc/1/comm)" = "systemd" ] && restorecon -RF "$CRASHDIR" 2>/dev/null #修复SELinux权限问题
    return 0
}
