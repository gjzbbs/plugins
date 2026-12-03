
if [ "$start_old" != "ON" ] && ckcmd journalctl; then
	journalctl -u shellcrash >"$TMPDIR"/core_test.log
else
	PID=$(pidof CrashCore) && [ -n "$PID" ] && kill -9 "$PID" >/dev/null 2>&1
	${COMMAND} >"$TMPDIR"/core_test.log 2>&1 &
	sleep 2
	kill $! >/dev/null 2>&1
fi
touch "$CRASHDIR"/.start_error #标记启动失败，防止自启
error=$(cat "$TMPDIR"/core_test.log | grep -iEo 'error.*=.*|.*ERROR.*|.*FATAL.*')
logger "服务启动失败！请查看报错信息！详细信息请查看$TMPDIR/core_test.log" 33
logger "$error" 31
# 【2.4.16】这里必须带 SC_PRE_START=1：本次 stop 是"启动失败后的收尾"，不是用户真的要停
# 服务。不带时走的是 start.sh:81-85 的真停服分支，会把 start_legacy_wd.sh 守护行和
# "运行时每10分钟保存"行从 /etc/crontabs/root 里滤掉 —— 也就是说【启动失败处理器亲手拆掉
# 了唯一能把它救回来的守护进程】，之后只能等次日 00:00 ikuai 用 cron.d/* 重新聚合。
# 11.1 2026-10-02 08:00 起的全天不代理正是这条：核心因 dns.json 里空的 client_subnet
# 起不来 → afstart 走失败分支 → 这里一次真停服 → 守护行没了 → 劫持规则的自愈逻辑
# （start_legacy_wd.sh 第137行起）永远等不到触发者，nat 表里 shellcrash 链一直缺着。
# 带上 SC_PRE_START=1 后 stop_firewall 照旧执行（启动失败时本就不该留着劫持规则把流量
# 打进黑洞），只是保留定时任务，把重试交给每分钟一次的 watchdog。
SC_PRE_START=1 "$CRASHDIR"/start.sh stop
