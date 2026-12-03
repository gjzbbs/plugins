
#
put_save() { #推送面板选择
    [ -z "$3" ] && request_type=PUT || request_type=$3
    if curl --version >/dev/null 2>&1; then
        curl -sS -X "$request_type" -H "Authorization: Bearer $secret" -H "Content-Type:application/json" "$1" -d "$2" >/dev/null
    elif wget --version >/dev/null 2>&1; then
        wget -q --method="$request_type" --header="Authorization: Bearer $secret" --header="Content-Type:application/json" --body-data="$2" "$1" >/dev/null
    fi
}
web_restore() { #还原面板选择
	#【2.4.13】原实现静默后台、无回读校验、无日志，也不等面板数据就绪：内核 API 刚起时 /proxies 里可能
	#还没有 Selector，逐条 PATCH 全打在空气里，面板选择就悄悄丢了(afstart 里是 `web_restore &`，报错被
	#> /dev/null 2>&1 吞掉)。此处恢复 2.1.14 的"在 web_restore 内部自带等待"写法：先等面板出现
	#Selector(最多20秒)，再逐条推送 + 回读校验，失败重试一次，成功/失败都写 ShellCrash.log。
	#get_save 由 web_save.sh 提供；正常路径(start.sh → afstart)已经引入过，缺了才补引入(该文件只定义函数，无副作用)
	command -v get_save >/dev/null 2>&1 || . "$CRASHDIR"/libs/web_save.sh
	ws_try=0
	ws_ready=0
	while [ "$ws_try" -lt 20 ]; do
		if get_save "http://127.0.0.1:${db_port}/proxies" | grep -aq '"Selector"'; then
			ws_ready=1
			break
		fi
		ws_try=$((ws_try + 1))
		sleep 1
	done
	[ "$ws_ready" != "1" ] && echo "$(date "+%G-%m-%d_%H:%M:%S")~等待面板数据就绪超时(20秒)，仍尝试按 configs/web_save 还原" >>"$TMPDIR"/ShellCrash.log
	num=$(cat "$CRASHDIR"/configs/web_save | wc -l)
	ok=0
	fail=0
	i=1
	while [ "$i" -le "$num" ]; do
		group_name=$(awk -F ',' 'NR=="'${i}'" {print $1}' "$CRASHDIR"/configs/web_save | sed 's/ /%20/g')
		now_name=$(awk -F ',' 'NR=="'${i}'" {print $2}' "$CRASHDIR"/configs/web_save)
		try=1
		while [ "$try" -le 2 ]; do
			put_save "http://127.0.0.1:${db_port}/proxies/${group_name}" "{\"name\":\"${now_name}\"}"
			#【2.4.13】单组查询真机返回的是缩进 JSON（"now": "X"），列表接口才是紧凑 JSON，
			#所以这里取出 now 字段的值再比较，不直接匹配字面串（否则回读恒判失败）
			now_got=$(get_save "http://127.0.0.1:${db_port}/proxies/${group_name}" | grep -aoE '"now"[[:space:]]*:[[:space:]]*"[^"]*"' | head -1 | sed 's/^"now"[[:space:]]*:[[:space:]]*"//; s/"$//')
			if [ "$now_got" = "$now_name" ]; then
				ok=$((ok + 1))
				break
			fi
			try=$((try + 1))
			if [ "$try" -le 2 ]; then
				echo "$(date "+%G-%m-%d_%H:%M:%S")~面板选择还原未生效，2秒后重试1次：${group_name} -> ${now_name}" >>"$TMPDIR"/ShellCrash.log
				sleep 2
			else
				fail=$((fail + 1))
				echo "$(date "+%G-%m-%d_%H:%M:%S")~面板选择还原失败(重试后仍未生效，该组可能已改名或不存在)：${group_name} -> ${now_name}" >>"$TMPDIR"/ShellCrash.log
			fi
		done
		i=$((i + 1))
	done
	if [ "$fail" = "0" ]; then
		echo "$(date "+%G-%m-%d_%H:%M:%S")~面板选择已还原：成功 ${ok}/${num} 项" >>"$TMPDIR"/ShellCrash.log
	else
		echo "$(date "+%G-%m-%d_%H:%M:%S")~面板选择已还原：成功 ${ok}/${num} 项，失败 ${fail} 项" >>"$TMPDIR"/ShellCrash.log
	fi
	return 0
}
