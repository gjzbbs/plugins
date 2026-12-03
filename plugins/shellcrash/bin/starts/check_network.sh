#!/bin/ash
# Copyright (C) Juewuy

check_network() { #检查是否联网
    # 【iKuai 修复】精简环境 ping 可能不可用/受限(即使 HTTP 正常)，用 HTTP 兜底
    for text in 223.5.5.5 1.2.4.8; do
        ping -c 3 -W 1 $text >/dev/null 2>&1 && return 0
    done
    # HTTP 兜底：能访问国内/订阅站点即视为联网
    curl -s -m 5 -o /dev/null http://www.baidu.com 2>/dev/null && return 0
    curl -s -m 5 -o /dev/null https://update.glados-config.com/ 2>/dev/null && return 0
    logger "当前设备无法连接网络，已停止启动！" 33
    exit 1
}
