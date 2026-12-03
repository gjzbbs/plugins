
#
get_save() { #获取面板信息
    if curl --version >/dev/null 2>&1; then
        curl -s -H "Authorization: Bearer ${secret}" -H "Content-Type:application/json" "$1"
    elif [ -n "$(wget --help 2>&1 | grep '\-\-method')" ]; then
        wget -q --header="Authorization: Bearer ${secret}" --header="Content-Type:application/json" -O - "$1"
    fi
}
sc_log_once() { #同一原因不重复刷屏：日志里最后一条(去掉时间戳)与本条相同则跳过
	sc_last=$(tail -n 1 "$TMPDIR"/ShellCrash.log 2>/dev/null | sed 's/^[^~]*~//')
	[ "$sc_last" = "$1" ] && return 0
	echo "$(date "+%G-%m-%d_%H:%M:%S")~$1" >>"$TMPDIR"/ShellCrash.log
}
web_save() { #最小化保存面板节点选择
    #使用get_save获取面板节点设置
	#【2.4.13】官方1.9.4 在收尾处用 `> "$CRASHDIR/configs/$file"` 清理空采样，会把面板选择存档清成
	#0字节；而开机窗口(start_delay 期间内核未起)与内核已退出时 API 必无响应、采样必为空 ⇒ 存档被清，
	#此后 afstart 的 [ -s configs/web_save ] 不成立、永不还原，面板选择全部回落到组首项。
	#2.1.14 无该截断分支(只在 -s 为真时写盘)。此处改为：先把原始响应落盘，只有"真的拿到面板数据"才
	#允许改动存档；能解析出 Selector 才允许执行"用户确实没有自定义选择"的清理，其余一律保留原存档。
	#清理上一次运行可能残留的临时取样文件(这三个文件只由本函数使用)，避免旧取样混进本次判断
	rm -f "$TMPDIR"/web_save "$TMPDIR"/web_proxies "$TMPDIR"/web_proxies_raw
	get_save "http://127.0.0.1:${db_port}/proxies" >"$TMPDIR"/web_proxies_raw
	if [ ! -s "$TMPDIR"/web_proxies_raw ]; then
		[ -s "$CRASHDIR/configs/web_save" ] && sc_log_once "面板节点选择采样失败(Clash API 无响应，内核可能尚未就绪)，保留 configs/web_save 原存档不做覆盖"
		rm -f "$TMPDIR"/web_proxies_raw
		return 0
	fi
	sed 's/{}//g' "$TMPDIR"/web_proxies_raw | sed 's/:{/\
/g'| grep -aE '"Selector"' >"$TMPDIR"/web_proxies
	rm -f "$TMPDIR"/web_proxies_raw
    [ -s "$TMPDIR"/web_proxies ] && while read line; do
        def=$(echo $line | grep -oE '"all".*",' | awk -F "[\"]" '{print $4}')
        now=$(echo $line | grep -oE '"now".*",' | awk -F "[\"]" '{print $4}')
        [ "$def" != "$now" ] && {
            name=$(echo $line | grep -oE '"name".*",' | awk -F "[\"]" '{print $4}')
            echo "${name},${now}" >>"$TMPDIR"/web_save
        }
    done <"$TMPDIR"/web_proxies
    #对比文件，如果有变动则写入磁盘，否则清除缓存
    for file in web_save; do
        if [ -s "$TMPDIR/$file" ]; then
            . "$CRASHDIR"/libs/compare.sh && compare "$TMPDIR/$file" "$CRASHDIR/configs/$file"
            [ "$?" = 0 ] && rm -f "$TMPDIR/$file" || mv -f "$TMPDIR/$file" "$CRASHDIR/configs/$file"
		elif [ -s "$TMPDIR"/web_proxies ]; then
			> "$CRASHDIR/configs/$file" #取样到 Selector 且确无自定义选择时才清空旧存档(保留官方语义)
		elif [ -s "$CRASHDIR/configs/$file" ]; then
			sc_log_once "面板节点选择取样未拿到 Selector(内核可能仍在初始化)，保留 configs/web_save 原存档不做覆盖"
        fi
    done
	rm -f "$TMPDIR"/web_proxies
}
