# 4K追剧 源（i短剧 idj1 插件）

本目录由 `tools/gen_k4_plugins.py` 从 4K追剧 的 `config/plugins` 生成，每个 `.idjplugin` 对应一个源。
脚本只是解析器，网络请求由 i短剧 宿主发起；橘汁等源需要的 AES/RSA/HMAC 走宿主 `host.crypto`。

## 导入

1. 把整个目录拷到 iPhone（AirDrop / 文件 App 解压）。
2. 打开 i短剧 →「我的」→「插件 / 片源管理」→ 右上角「+」→「从文件导入」。
3. 多选全部 `.idjplugin` → 安装。
4. 回到首页，顶部源栏会出现「4K·xxx」的源。

## 限制

- 宿主只允许公网 HTTPS 443 的播放地址；http 或非 443 的线路会被拒绝（会提示换线）。
- 封面 CDN 如果不在 `permissions.media`，宿主会弹一次域名授权。
- 4K追剧 的脚本按原样嵌入，未做内容审核；请自行确认来源合法。
