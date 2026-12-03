urlencode() {
    LC_ALL=C
    # 有 hexdump 走 hexdump；爱快 busybox 缺 hexdump 时用 od(两列 hex) 兜底，
    # 保证 url 参数永远被正确百分号编码，转换服务器不再收到裸 &/= 而报 Invalid request
    if command -v hexdump >/dev/null 2>&1; then
        printf '%s' "$1" | hexdump -v -e '/1 "%02X\n"' \
        | while read -r hex; do
            case "$hex" in
                2D|2E|5F|7E|3[0-9]|4[1-9A-F]|5[0-9A]|6[1-9A-F]|7[0-9A-E])
                    printf "\\$(printf '%03o' "0x$hex")"
                    ;;
                *)
                    printf "%%%s" "$hex"
                    ;;
            esac
        done
    else
        printf '%s' "$1" | od -An -v -tx1 | awk '{for(i=1;i<=NF;i++) printf "%%%s", $i}'
    fi
}