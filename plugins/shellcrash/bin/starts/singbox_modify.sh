#!/bin/ash
# Copyright (C) Juewuy

 #修饰singbox配置文件
parse_singbox_dns() { #dns转换
    first_dns=$(echo "$1" | cut -d',' -f1 | cut -d' ' -f1)
    type=""
    server=""
    port=""
    case "$first_dns" in
        *://*)
            type="${first_dns%%://*}"
            tmp="${first_dns#*://}"
            ;;
        *)
            type="udp"
            tmp="$first_dns"
            ;;
    esac
    case "$tmp" in
        \[*\]*)
            server="${tmp%%]*}"
            server="${server#[}"
            port="${tmp#*\]}"
            port="${port#:}"
            ;;
        *)
            server="${tmp%%[:/]*}"
            port="${tmp#*:}"
            [ "$port" = "$tmp" ] && port=""
            ;;
    esac
    if [ -z "$port" ]; then
        case "$type" in
            udp|tcp) port=53 ;;
            doh|https) port=443 ;;
            dot|tls) port=853 ;;
            *) port=53 ;;
        esac
    fi
    # 输出
	echo '"type": "'"$type"'", "server": "'"$server"'", "server_port": '"$port"','
}
modify_json() {
    #【sing-box 1.12+ 兼容】旧格式 tun(inbound inet4_address/inet6_address)就地转换(幂等)，
    # 否则 CrashCore format/check 会 FATAL，导致校验失败→退回基础配置→内核不监听 mix_port→断网
    grep -q '"inet4_address"\|"inet6_address"' "$core_config" 2>/dev/null && {
        sed -i 's/"inet4_address" *: *"\([^"]*\)"/"address": ["\1"]/g; s/"inet6_address" *: *"\([^"]*\)"/"address": ["\1"]/g' "$core_config" 2>/dev/null
    }
    #提取配置文件以获得outbounds.json,providers.json及route.json
    "$TMPDIR"/CrashCore format -c $core_config >"$TMPDIR"/format.json
    echo '{' >"$TMPDIR"/jsons/outbounds.json
    echo '{' >"$TMPDIR"/jsons/route.json
    cat "$TMPDIR"/format.json | sed -n '/"outbounds":/,/^  "[a-z]/p' | sed '$d' >>"$TMPDIR"/jsons/outbounds.json
    [ "$crashcore" = "singboxr" ] && {
        echo '{' >"$TMPDIR"/jsons/providers.json
        cat "$TMPDIR"/format.json | sed -n '/^  "providers":/,/^  "[a-z]/p' | sed '$d' >>"$TMPDIR"/jsons/providers.json
    }
    cat "$TMPDIR"/format.json | sed -n '/"route":/,/^\(  "[a-z]\|}\)/p' | sed '$d' >>"$TMPDIR"/jsons/route.json
    #【上游方案】清理PASS规则：转换模板常引用不存在的策略组"PASS"，直接把引用改为 DIRECT，
    # 不产生空的 direct 补丁组(空组会引发 dns detour FATAL)。
    sed -i 's/"PASS"/"DIRECT"/g' "$TMPDIR"/jsons/outbounds.json "$TMPDIR"/jsons/route.json
    #生成endpoints.json
	[ "$ts_service" = ON ] || [ "$wg_service" = ON ] && [ "$zip_type" != upx ] && {
		. "$CRASHDIR"/configs/gateway.cfg
		. "$CRASHDIR"/libs/sb_endpoints.sh
	}
	#生成log.json
    #2.4.7：默认级别由 info 降为 warn。info 会对【每条连接】打 3 行日志，
    #实测在繁忙网段达 40MB/小时；而 /tmp 是 tmpfs（占 RAM），不设上限会写满整机内存。
    #崩溃/异常一定在 warn 及以上，取证能力不受影响；需要完整日志仍可用 start.sh debug <level>
    cat >"$TMPDIR"/jsons/log.json <<EOF
{ "log": { "level": "warn", "timestamp": true } }
EOF
    #生成add_hosts.json
    if [ "$hosts_opt" != "OFF" ]; then #本机hosts
        [ -s /data/etc/custom_hosts ] && custom_hosts='"/data/etc/custom_hosts",'
        #NTP劫持
        cat >"$TMPDIR"/jsons/add_hosts.json <<EOF
{
  "dns": {
    "servers": [
      {
        "type": "hosts",
        "tag": "hosts",
        "path": [
          $custom_hosts
          "$HOME/.hosts",
		  "/etc/hosts"
        ],
        "predefined": {
          "localhost": [
            "127.0.0.1",
            "::1"
          ],
          "time.android.com": "203.107.6.88",
          "time.facebook.com": "203.107.6.88"
        }
      }
	],
    "rules": [
      {
        "ip_accept_any": true,
        "server": "hosts"
      }
	]}
}
EOF
    fi
    #生成dns.json
    [ "$ipv6_dns" != "OFF" ] && strategy='prefer_ipv4' || strategy='ipv4_only'
    #获取detour出口
    #【上游方案】自动选择 urltest -> 任意 urltest -> 任意 selector -> DIRECT。
    # 末级 DIRECT 保证存在且是合法出口(不能引用不保证存在的组如 GLOBAL/自动选择，
    # 否则 dns_proxy 会 FATAL "detour not found" 或 "empty direct")。
    auto_detour=$(grep -E '"type": "urltest"' -A 1 "$TMPDIR"/jsons/outbounds.json | grep '自动' | head -n 1 | sed 's/^[[:space:]]*"tag": //;s/,$//')
    [ -z "$auto_detour" ] && auto_detour=$(grep -E '"type": "urltest"' -A 1 "$TMPDIR"/jsons/outbounds.json | grep '"tag":' | head -n 1 | sed 's/^[[:space:]]*"tag": //;s/,$//')
    [ -z "$auto_detour" ] && auto_detour=$(grep -E '"type": "selector"' -A 1 "$TMPDIR"/jsons/outbounds.json | grep '"tag":' | head -n 1 | sed 's/^[[:space:]]*"tag": //;s/,$//')
    [ -z "$auto_detour" ] && auto_detour='"DIRECT"'
	#ecs优化
	[ "$ecs_subnet" = ON ] && {
		. "$CRASHDIR"/libs/get_ecsip.sh
		#【2.4.15】ECS 网段取不到时必须整个跳过，不能把空串写进 client_subnet：
		#sing-box 1.12+ 对空 CIDR 直接 FATAL（dns.client_subnet: netip.ParsePrefix(""): no '/'），
		#表现是「订阅更新后服务启动失败」，且 watchdog 每次拉起都再死一次，代理全天断。
		#Clash 分支（clash_modify.sh）本来就有这个守卫，sing-box 这条路漏了，此处对齐。
		if [ -n "$ecs_address" ]; then
			client_subnet='"client_subnet": "'"$ecs_address"'",'
		else
			client_subnet=''
			logger "自动获取ecs网段失败！已跳过 ECS 优化（不影响启动）"
		fi
	}
    #根据dns模式生成
    [ "$dns_mod" = "redir_host" ] && {
        global_dns=dns_proxy
        direct_dns='{ "inbound": [ "dns-in" ], "server": "dns_direct" }'
    }
    [ "$dns_mod" = "fake-ip" ] || [ "$dns_mod" = "mix" ] && {
        global_dns=dns_fakeip
        fake_ip_filter_domain=$(cat ${CRASHDIR}/configs/fake_ip_filter ${CRASHDIR}/configs/fake_ip_filter.list 2>/dev/null | grep -Ev '#|\*|\+|Mijia' | sed '/^\s*$/d' | awk '{printf "\"%s\", ",$1}' | sed 's/, $//')
        fake_ip_filter_suffix=$(cat ${CRASHDIR}/configs/fake_ip_filter ${CRASHDIR}/configs/fake_ip_filter.list 2>/dev/null | grep -v '.\*' | grep -E '\*|\+' | sed 's/^[*+]\.//' | awk '{printf "\"%s\", ",$1}' | sed 's/, $//')
        fake_ip_filter_regex=$(cat ${CRASHDIR}/configs/fake_ip_filter ${CRASHDIR}/configs/fake_ip_filter.list 2>/dev/null | grep '.\*' | sed 's/\./\\\\./g' | sed 's/\*/.\*/' | sed 's/^+/.\+/' | awk '{printf "\"%s\", ",$1}' | sed 's/, $//')
        [ -n "$fake_ip_filter_domain" ] && fake_ip_filter_domain="{ \"domain\": [$fake_ip_filter_domain], \"server\": \"dns_direct\" },"
        [ -n "$fake_ip_filter_suffix" ] && fake_ip_filter_suffix="{ \"domain_suffix\": [$fake_ip_filter_suffix], \"server\": \"dns_direct\" },"
        [ -n "$fake_ip_filter_regex" ] && fake_ip_filter_regex="{ \"domain_regex\": [$fake_ip_filter_regex], \"server\": \"dns_direct\" },"
        proxy_dns='{ "query_type": ["A", "AAAA"], "server": "dns_fakeip", "strategy": "'"$strategy"'", "rewrite_ttl": 1 }'
        #mix模式插入fakeip过滤规则
        [ "$dns_mod" = "mix" ] && direct_dns='{ "rule_set": ["cn"], "server": "dns_direct" },'
    }
    [ "$dns_mod" = "route" ] && {
        global_dns=dns_proxy
        direct_dns='{ "rule_set": ["cn"], "server": "dns_direct" }'
    }
    #防泄露设置
    [ "$dns_protect" = "OFF" ] && sed -i 's/"server": "dns_proxy"/"server": "dns_direct"/g' "$TMPDIR"/jsons/route.json
    #生成add_rule_set.json
    [ "$dns_mod" = "mix" ] || [ "$dns_mod" = "route" ] && ! grep -Eq '"tag" *:[[:space:]]*"cn"' "$CRASHDIR"/jsons/*.json && {
		[ "$crashcore" = "singboxr" ] && srs_path='"path": "./ruleset/cn.srs",'
        cat >"$TMPDIR"/jsons/add_rule_set.json <<EOF
{
  "route": {
    "rule_set": [
      {
        "tag": "cn",
        "type": "remote",
        "format": "binary",
        $srs_path
        "url": "https://testingcf.jsdelivr.net/gh/DustinWin/ruleset_geodata@sing-box-ruleset/cn.srs",
        "download_detour": "DIRECT"
      }
    ]
  }
}
EOF
}
    cat >"$TMPDIR"/jsons/dns.json <<EOF
{
  "dns": {
    "servers": [
      {
        "tag": "dns_proxy",
        $(parse_singbox_dns "$dns_fallback")
		"routing_mark": $routing_mark,
		"detour": $auto_detour,
        "domain_resolver": "dns_resolver"
      },
      {
        "tag": "dns_direct",
        $(parse_singbox_dns "$dns_nameserver")
		"routing_mark": $routing_mark,
        "domain_resolver": "dns_resolver"
      },
      {
        "tag": "dns_fakeip",
        "type": "fakeip",
        "inet4_range": "28.0.0.0/8",
        "inet6_range": "fc00::/16"
      },
      {
        "tag": "dns_resolver",
        $(parse_singbox_dns "$dns_resolver")
		"routing_mark": $routing_mark
      }
    ],
    "rules": [
      { "clash_mode": "Direct", "server": "dns_direct", "strategy": "$strategy" },
      { "domain_suffix": ["services.googleapis.cn"], "server": "dns_fakeip", "strategy": "$strategy", "rewrite_ttl": 1 },
      $fake_ip_filter_domain
      $fake_ip_filter_suffix
      $fake_ip_filter_regex
	  { "clash_mode": "Global", "query_type": ["A", "AAAA"], "server": "$global_dns", "strategy": "$strategy", "rewrite_ttl": 1 },
      $direct_dns
	  $proxy_dns
    ],
    "final": "dns_proxy",
	"strategy": "$strategy",
    "independent_cache": true,
	$client_subnet
    "reverse_mapping": true
  }
}
EOF
    #生成add_route.json
    #域名嗅探配置
    [ "$sniffer" != OFF ] && sniffer_set='{ "action": "sniff", "timeout": "500ms" },'
	[ "$ts_service" = ON ] && tailscale_set='{ "inbound": [ "ts-ep" ], "port": 53, "action": "hijack-dns" },'
    cat >"$TMPDIR"/jsons/add_route.json <<EOF
{
  "route": {
	"default_domain_resolver": "dns_resolver",
    "default_mark": $routing_mark,
	"rules": [
	  { "inbound": [ "dns-in" ], "action": "hijack-dns" },
	  $tailscale_set
	  $sniffer_set
      { "clash_mode": "Direct" , "outbound": "DIRECT" },
      { "clash_mode": "Global" , "outbound": "GLOBAL" }
	]
  }
}
EOF
    #生成certificate.json
    cat >"$TMPDIR"/jsons/certificate.json <<EOF
{
  "certificate": {
    "store": "mozilla"
  }
}
EOF
    #生成inbounds.json
    [ -n "$authentication" ] && {
        username=$(echo $authentication | awk -F ':' '{print $1}') #混合端口账号密码
        password=$(echo $authentication | awk -F ':' '{print $2}')
        userpass='"users": [{ "username": "'$username'", "password": "'$password'" }], '
    }
    cat >"$TMPDIR"/jsons/inbounds.json <<EOF
{
  "inbounds": [
    {
      "type": "mixed",
      "tag": "mixed-in",
      "listen": "::",
      $userpass
      "listen_port": $mix_port
    },
    {
      "type": "direct",
      "tag": "dns-in",
      "listen": "::",
      "listen_port": $dns_port
    },
    {
      "type": "redirect",
      "tag": "redirect-in",
      "listen": "::",
      "listen_port": $redir_port
    },
    {
      "type": "tproxy",
      "tag": "tproxy-in",
      "listen": "::",
      "listen_port": $tproxy_port
    }
  ]
}
EOF
    #inbounds.json添加自定义入站
	[ "$vms_service" = ON ] || [ "$sss_service" = ON ] && {
		. "$CRASHDIR"/configs/gateway.cfg
		. "$CRASHDIR"/libs/sb_inbounds.sh
	}
    if [ "$redir_mod" = "混合模式" -o "$redir_mod" = "Tun模式" ]; then
        [ "ipv6_redir" = 'ON' ] && ipv6_address='"fe80::e5c5:2469:d09b:609a/64",'
        cat >>"$TMPDIR"/jsons/tun.json <<EOF
{
  "inbounds": [
    {
      "type": "tun",
      "tag": "tun-in",
      "interface_name": "utun",
      "address": [
        $ipv6_address
        "28.0.0.1/30"
      ],
      "auto_route": false,
      "stack": "system"
    }
  ]
}
EOF
    fi
    #生成add_outbounds.json
    grep -qE '"tag": "DIRECT"' "$TMPDIR"/jsons/outbounds.json || add_direct='{ "tag": "DIRECT", "type": "direct" }'
    grep -qE '"tag": "REJECT"' "$TMPDIR"/jsons/outbounds.json || add_reject='{ "tag": "REJECT", "type": "block" }'
    grep -qE '"tag": "GLOBAL"' "$TMPDIR"/jsons/outbounds.json || {
        auto_proxies=$(grep -E '"type": "(selector|urltest)"' -A 1 "$TMPDIR"/jsons/outbounds.json | grep '"tag":' | sed 's/^[[:space:]]*"tag": //;$ s/,$//')
        #【兜底】提取不到策略组也生成 GLOBAL(仅 DIRECT)，保证面板全局模式可用
        [ -n "$auto_proxies" ] || auto_proxies='"DIRECT"'
        add_global='{ "tag": "GLOBAL", "type": "selector", "outbounds": ['"$auto_proxies"', "DIRECT"]}'
    }
    # 注：sing-box 的 selector 没有 now 配置字段(API 的 now 是运行时状态)，切勿插入；
    # 默认选中 outbounds[0]，转换输出 GLOBAL 的 outbounds[0] 为 DIRECT，仅影响全局模式(规则模式不受影响)。
    #【修复】add_miss 由 jq 静态差集+下方校验循环双重补全；这里提供统一的写入函数。
    _write_add_outbounds() {
        _parts=""
        for _p in "$add_direct" "$add_reject" "$add_global" "$add_miss"; do
            [ -n "$_p" ] || continue
            [ -n "$_parts" ] && _parts="$_parts,"
            _parts="$_parts$_p"
        done
        cat >"$TMPDIR"/jsons/add_outbounds.json <<EOF
{
  "outbounds": [ $_parts ]
}
EOF
    }
    _write_add_outbounds
    #【修复】转换输出可能引用缺失的策略组(如 glados 模板的 "PASS")，sing-box 启动会
    # FATAL "dependency[X] not found for outbound[Y]"。用 jq 做精确差集补全：
    # 定义集(outbounds+add_outbounds 的 tag) vs 引用集(selector/urltest 的 outbounds、
    # detour、route 的 outbound/final)，缺失的补 direct。jq 正确处理含空格/中文/emoji 的 tag；
    # 无 jq 时跳过(由下方校验循环兜底)。
    _JQ="$CRASHDIR/jq"
    #【修复】启动链(PATH 可能不含 /usr/bin)里 sort/grep 找不到会导致 jq 管道静默失败，
    # 用 command -v 解析绝对路径，找不到再回退常见路径。
    _SORT=$(command -v sort 2>/dev/null); [ -n "$_SORT" ] || _SORT=/usr/bin/sort
    _GREP=$(command -v grep 2>/dev/null); [ -n "$_GREP" ] || _GREP=/bin/grep
    if [ -x "$_JQ" ] && [ -s "$TMPDIR"/jsons/outbounds.json ]; then
        #【修复】modify_json 提取的分片是未闭合 JSON(组装段才补})，jq 直接解析会失败。
        # 用临时副本补 } 后解析，不污染原分片。
        _out_full="$TMPDIR"/outbounds_full.json
        _route_full="$TMPDIR"/route_full.json
        #【安全闭合】提取产物尾行是 "  ],"(带逗号, 因后面还有 route 等键)，直接补 } 会成
        # "],\n}" 导致 JSON 语法错误。先去尾行逗号，再在缺 } 时补 }。
        cp "$TMPDIR"/jsons/outbounds.json "$_out_full"
        sed -i '$ s/,$//' "$_out_full"
        [ "$(tail -n 1 "$_out_full" 2>/dev/null)" = "}" ] || echo '}' >>"$_out_full"
        cp "$TMPDIR"/jsons/route.json "$_route_full"
        sed -i '$ s/,$//' "$_route_full"
        [ "$(tail -n 1 "$_route_full" 2>/dev/null)" = "}" ] || echo '}' >>"$_route_full"
        "$_JQ" -r '.outbounds[].tag' "$_out_full" "$TMPDIR"/jsons/add_outbounds.json 2>/dev/null | "$_SORT" -u >"$TMPDIR"/defined.tags
        "$_JQ" -r '.outbounds[] | select(.type=="selector" or .type=="urltest") | .outbounds[]?' "$_out_full" 2>/dev/null | "$_SORT" -u >"$TMPDIR"/refs.tags
        "$_JQ" -r '.outbounds[] | .detour?' "$_out_full" 2>/dev/null | "$_GREP" -v '^null$' >>"$TMPDIR"/refs.tags
        if [ -s "$TMPDIR"/jsons/route.json ]; then
            "$_JQ" -r '.route.rules[]? | .outbound? // empty' "$_route_full" 2>/dev/null >>"$TMPDIR"/refs.tags
            "$_JQ" -r '.route.final? // empty' "$_route_full" 2>/dev/null >>"$TMPDIR"/refs.tags
        fi
        "$_SORT" -u "$TMPDIR"/refs.tags -o "$TMPDIR"/refs.tags
        "$_GREP" -Fxv -f "$TMPDIR"/defined.tags "$TMPDIR"/refs.tags >"$TMPDIR"/missing.tags
        while IFS= read -r _t; do
            case "$_t" in DIRECT|REJECT|GLOBAL|"") continue ;; esac
            add_miss="${add_miss:+$add_miss,}"'{ "tag": "'$_t'", "type": "direct" }'
            logger "自动补全缺失策略组: $_t -> direct" 32
        done <"$TMPDIR"/missing.tags
        [ -n "$add_miss" ] && _write_add_outbounds
        rm -f "$_out_full" "$_route_full"
    fi
    #生成experimental.json
    cat >"$TMPDIR"/jsons/experimental.json <<EOF
{
  "experimental": {
    "clash_api": {
      "external_controller": "0.0.0.0:$db_port",
      "external_ui": "ui",
	  "external_ui_download_url": "$external_ui_url",
      "secret": "$secret",
      "default_mode": "Rule"
    }
  }
}
EOF
    #生成自定义规则文件
    [ -n "$(grep -Ev ^# "$CRASHDIR"/yamls/rules.yaml 2>/dev/null)" ] && {
        cat "$CRASHDIR"/yamls/rules.yaml |
            sed '/#.*/d' |
            sed 's/,no-resolve//g' |
            grep -oE '\-.*,.*,.*' |
            sed 's/- DOMAIN-SUFFIX,/{ "domain_suffix": [ "/g' |
            sed 's/- DOMAIN-KEYWORD,/{ "domain_keyword": [ "/g' |
            sed 's/- IP-CIDR,/{ "ip_cidr": [ "/g' |
            sed 's/- SRC-IP-CIDR,/{ "._ip_cidr": [ "/g' |
            sed 's/- DST-PORT,/{ "port": [ "/g' |
            sed 's/- SRC-PORT,/{ "._port": [ "/g' |
            sed 's/- GEOIP,/{ "geoip": [ "/g' |
            sed 's/- GEOSITE,/{ "geosite": [ "/g' |
            sed 's/- IP-CIDR6,/{ "ip_cidr": [ "/g' |
            sed 's/- DOMAIN,/{ "domain": [ "/g' |
            sed 's/- PROCESS-NAME,/{ "process_name": [ "/g' |
            sed 's/,/" ], "outbound": "/g' |
            sed 's/$/" },/g' |
            sed '1i\{ "route": { "rules": [ ' |
            sed '$s/,$/ ] } }/' >"$TMPDIR"/jsons/cust_add_rules.json
        [ ! -s "$TMPDIR"/jsons/cust_add_rules.json ] && rm -rf "$TMPDIR"/jsons/cust_add_rules.json
    }
    #清理route.json中的process_name规则以及"auto_detect_interface"
    sed -i '/"process_name": \[/,/],$/d' "$TMPDIR"/jsons/route.json
    sed -i '/"process_name": "[^"]*",/d' "$TMPDIR"/jsons/route.json
    sed -i 's/"auto_detect_interface": true/"auto_detect_interface": false/g' "$TMPDIR"/jsons/route.json
    #跳过本地tls证书验证
    if [ "$skip_cert" != "OFF" ]; then
        sed -i 's/"insecure": false/"insecure": true/' "$TMPDIR"/jsons/outbounds.json "$TMPDIR"/jsons/providers.json 2>/dev/null
    else
        sed -i 's/"insecure": true/"insecure": false/' "$TMPDIR"/jsons/outbounds.json "$TMPDIR"/jsons/providers.json 2>/dev/null
    fi
    #判断可用并修饰outbounds&providers&route.json结尾
    for file in outbounds providers route; do
        if [ -n "$(grep ${file} "$TMPDIR"/jsons/${file}.json 2>/dev/null)" ]; then
            sed -i 's/^  },$/  }/; s/^  ],$/  ]/' "$TMPDIR"/jsons/${file}.json
            echo '}' >>"$TMPDIR"/jsons/${file}.json
        else
            rm -rf "$TMPDIR"/jsons/${file}.json
        fi
    done
    #加载自定义配置文件
    mkdir -p "$TMPDIR"/jsons_base
    #以下为覆盖脚本的自定义文件
    for char in log dns ntp certificate experimental; do
        [ -s "$CRASHDIR"/jsons/${char}.json ] && {
            ln -sf "$CRASHDIR"/jsons/${char}.json "$TMPDIR"/jsons/cust_${char}.json
            mv -f "$TMPDIR"/jsons/${char}.json "$TMPDIR"/jsons_base #如果重复则临时备份
        }
    done
    #以下为增量添加的自定义文件
    for char in others endpoints inbounds outbounds providers route services; do
        [ -s "$CRASHDIR"/jsons/${char}.json ] && {
            ln -sf "$CRASHDIR"/jsons/${char}.json "$TMPDIR"/jsons/cust_${char}.json
        }
    done
    #测试自定义配置文件(循环补全缺失依赖, 最多6轮)
    _tries=0
    while [ "$_tries" -lt 6 ]; do
        _tries=$((_tries + 1))
        if error=$("$TMPDIR"/CrashCore check -D "$BINDIR" -C "$TMPDIR"/jsons 2>&1); then
            break
        fi
        # 提取缺失依赖 tag：dependency[X] not found（sing-box 1.13 精确报错，无需解析 JSON）
        _miss2=$(echo "$error" | grep -oE 'dependency\[[^]]*\] not found' | sed 's/dependency\[//; s/\] not found//' | sort -u | tr '\n' ' ')
        [ -z "$_miss2" ] && break
        _new=""
        for _t in $_miss2; do
            # 已存在定义则跳过(避免重复 tag)
            if grep -qE "\"tag\" *: *\"$_t\"" "$TMPDIR"/jsons/*.json 2>/dev/null; then
                continue
            fi
            _new="${_new:+$_new,}"'{ "tag": "'$_t'", "type": "direct" }'
            logger "自动补全缺失策略组: $_t -> direct" 32
        done
        [ -z "$_new" ] && break
        add_miss="${add_miss:+$add_miss,}$_new"
        _write_add_outbounds
    done
    if [ "$_tries" -ge 6 ]; then
        echo $error
        error_file=$(echo $error | grep -Eo 'cust.*\.json' | sed 's/cust_//g')
        [ "$error_file" = 'add_rules.json' ] && error_file="$CRASHDIR"/yamls/rules.yaml自定义规则 || error_file="$CRASHDIR"/jsons/$error_file
        logger "自定义配置文件校验失败，请检查【${error_file}】文件！" 31
        #【断网防御】不再退回基础配置假运行：基础配置不监听 mix_port，
        # 若照常启动会被 afstart 判定"成功"并写劫持规则 → 全网断流。改为直接中止启动。
        logger "已中止启动以避免内核假运行导致断网！错误详情：$(echo $error | head -c 300)" 31
        rm -rf "$TMPDIR"/jsons/cust_*
        return 1
    fi
    #清理缓存
    rm -rf "$TMPDIR"/*.json
    rm -rf "$TMPDIR"/jsons_base
    return 0
}
