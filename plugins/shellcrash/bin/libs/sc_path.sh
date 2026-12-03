# 统一补全 PATH（爱快专用）
#
# 背景：
#   1) 爱快插件框架的 /etc/ikcommon 第 5 行把 PATH 钉死成
#      '/usr/bin:/bin:/usr/sbin:/sbin'，插件的 service.sh / install.sh 以及
#      chrootmgt 自己（shebang 是 #!/bin/bash /etc/ikcommon）都继承这个精简 PATH；
#   2) chrootmgt run 进的是 build_chroot 按固定名单拷出来的精简 chroot，
#      其 /etc/profile 又把 PATH 重设成 /bin:/sbin:/usr/bin:/usr/sbin，
#      插件自带的 bin/ 目录（tr 垫片、ttyd、CrashCore 等）根本不在里面。
#   结果就是：凡是依赖 "$PATH 里有插件 bin" 或依赖继承环境的功能都会静默失效
#   （ip6tables / sysctl / modprobe / gzip / base64 / xargs 等在 chroot 内不存在）。
#
# 因此所有入口脚本都 source 本文件，显式把插件 bin 与标准目录补进 PATH，
# 不再依赖调用方（面板 RPC、crond、ttyd、手动 chroot 登录）传进来的值。

[ -n "$CRASHDIR" ] || CRASHDIR=$(cd "$(dirname "$0")" 2>/dev/null && pwd)
PATH="$CRASHDIR:/bin:/sbin:/usr/bin:/usr/sbin${PATH:+:$PATH}"
export PATH
