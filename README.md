# gjzbbs/plugins — 个人分发分支（gh-pages）

本分支只承载 **subweb（订阅转换）** 一个插件的 ipk，供爱快（iKuai x86）安装/升级使用。
源码与构建脚本在仓库 `main` 分支的 `plugins/subweb/`，打包命令：

```bash
python build.py plugins build     # 产出 build/ipk/plugin-subweb-v<version>-Build<ts>.ipk
```

| 项 | 值 |
|---|---|
| 版本 | 3.2.5 |
| ipk | `ipk/plugin-subweb-v3.2.5-Build202612122119.ipk` |
| 原始下载 | https://raw.githubusercontent.com/gjzbbs/plugins/gh-pages/ipk/plugin-subweb-v3.2.5-Build202612122119.ipk |
| 页面下载 | https://gjzbbs.github.io/plugins/ipk/plugin-subweb-v3.2.5-Build202612122119.ipk |
| Release | https://github.com/gjzbbs/plugins/releases/tag/subweb-v3.2.5 |

安装：把 ipk 放到路由器 `/etc/mnt/plugins/subweb.ipk` 后重启（或在路由器上 `ipk` 安装），
面板入口 `/plugins/subweb/index.html`，内置 subconverter-ng 后端监听 25500。

3.2.5 修复：hy2 / tuic / anytls 节点用 `peer=` 写 SNI 时，转换后不带 `servername` 导致握手失败，
现统一按 `sni → servername → serverName → peer` 取值。
