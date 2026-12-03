
get_ecs_address() {
    for f in /tmp/resolv.conf.auto /tmp/resolv.conf /tmp/resolv.conf.d/resolv.conf.auto; do
        [ -f "$f" ] || continue
		#【2.4.15】nameserver 是「DNS 服务器地址」，并不是出口公网 IP。
		#旧代码把 wan 段里的多条 nameserver 拼起来（printf "%s "），随后 ${ip%.*}.0/24
		#会拼出 '1.1.1.1 8.8.8.8.0/24' 这种非法前缀，sing-box 1.12+ 直接 FATAL 起不来；
		#而只取其中一条虽然能拼出合法前缀，却是拿 DNS 服务器当出口 IP，语义是错的。
		#所以这里只在「恰好一条」时才采用，多条就跳过、继续走下面的公网查询。
		ns=$(grep -A1 "^# Interface wan$" "$f" | grep nameserver | awk '{print $2}')
		[ "$(echo "$ns" | wc -l)" = 1 ] || continue
        ip="$ns"
        [ -n "$ip" ] && return
    done
	. "$CRASHDIR"/libs/web_get_lite.sh
	for web in http://members.3322.org/dyndns/getip http://4.ipw.cn http://ipinfo.io/ip; do
		ip=$(web_get_lite "$web" 0)
		[ -n "$ip" ] && return
	done
}
get_ecs_address

#【2.4.15】把 $ip 规整成「单个合法 IPv4」再拼网段。原来的两处取值都可能拿到非法的串：
#① resolv.conf 路径在旧版里用 printf "%s " 拼接，wan 段有多条 nameserver 时会得到 "1.1.1.1 8.8.8.8 "；
#   （已在上面的取址处收紧成「只取单条」，这里再兜一层形态校验）
#② 公网查询站的返回常带前导/尾随空行或 HTML 残片（站点挂掉时尤其明显）。
#   正常返回就是「单独一个字段」；一行里出现多个字段（如 '1.1.1.1 8.8.8.8'）说明站点没给出
#   确定的答案，任取一个字段都会得到错误前缀，因此只认 NF==1 的行。
#${ip%.*}.0/24 一旦拼出非法前缀，sing-box 就会因 dns.client_subnet 的 FATAL 起不来，
#所以这里做一次形态校验，不合法就当作「没取到」，交给上层的守卫去跳过 ECS。
ecs_ip=$(echo "$ip" | tr -d '\r' | awk 'NF==1{print $1; exit}')
echo "$ecs_ip" | awk -F. 'NF==4 && $1 ~ /^[0-9]+$/ && $2 ~ /^[0-9]+$/ && $3 ~ /^[0-9]+$/ && $4 ~ /^[0-9]+$/ && $1 < 256 && $2 < 256 && $3 < 256 && $4 < 256 { exit 0 } { exit 1 }' \
    || ecs_ip=''
[ -n "$ecs_ip" ] && ecs_address="${ecs_ip%.*}.0/24"
