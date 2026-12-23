# i短剧 iOS（只保留 iOS 端）

基于 [iDuanJu](https://github.com/my-name-is-alan/iDuanJu) 的 iOS 工程整理，移除了 Android / Windows / macOS / 共享层 / 原型 / 脚本等非 iOS 代码，只保留可以在 Xcode 里直接编译的 iOS 端。

> 原项目采用 **GPL-3.0**：本仓库保留 `LICENSE`、`THIRD_PARTY_NOTICES.md` 与必要的版权声明。按许可证要求，这些声明不能删除；改名的衍生版本也必须继续以 GPL-3.0 开源。

## 这个仓库有什么

- `STV/`：iOS App 源码（SwiftUI，iOS 16+）
- `Packages/QuickJS`：插件沙箱（QuickJS）
- `4k-sources/`：从 4K追剧 的 `config/plugins` 生成的 **24 个 `.idjplugin`**
- `4k-sources.zip`：上面 24 个插件的压缩包（方便传到手机）
- `4k-live/`：从 4K追剧 内置直播表（`assets/live_channels.json`，2676 个频道）导出的 M3U 频道表
- `tools/gen_k4_plugins.py`：4K追剧 manifest → idj1 插件的生成器
- `tools/gen_live_m3u.py`：4K追剧 直播表 → iOS 可导入的 M3U
- `tools/test_k4_plugins.mjs`：本地 Node 冒烟（crypto/codec/http mock，验证清单、解析、播放链路）
- `.github/workflows/build.yml`：推 `iduanju-ios` 分支自动出未签名 IPA

## 4K追剧 源怎么导入

1. 把 `4k-sources.zip` 传到 iPhone（AirDrop / 微信 / iCloud 都行），**不需要先解压**。
2. 打开 App →「我的」→「插件 / 片源管理」→ 右上角「+」→「从文件导入」。
3. 选中这个 zip：App 自己解压出 24 个 `.idjplugin`，弹出「安装插件（24 个）」确认页，一次装完。
   - 解压后多选 `.idjplugin` 逐个导入也可以，效果一样。
   - 压缩包里多套一层文件夹、带 `__MACOSX`、只想装其中几个，都能正确识别。
4. 回首页，顶部源栏会出现 `4K·光速资源`、`4K·看剧（多线路）`、`4K·橘汁` 等源。

## 直播源怎么导入

4K追剧 的直播是内置在 App 里的 2676 个频道，转插件时没有带过来，这里单独导出成 M3U：

- `4k-live/4K直播-iOS.m3u`：**2676 个频道**（含 FLV 与 http 直连，播放时走 libmpv/FFmpeg 或 AVPlayer 内核）
- `4k-live/4K直播-iOS-HLS精简.m3u`：**310 个**纯 HLS/MP4 频道（AVPlayer 原生内核就能放，最稳）

导入：插件 / 片源管理 →「+」→ 导入文件 → 选中 `.m3u`，会生成一个频道源，按 `group-title` 分组（央卫视 / 地方台 / 港澳台 / 影视 / 一起看 / 主播原创）。

全量 2676 个频道均已保留，其中 24 个需要专用 UA 的央视/卫视通过 `#EXTVLCOPT:http-user-agent` 透传。

生成器做的是格式转换，不内置任何片源：

- 4K 的 `index.json` 请求模板、`parseList/parseDetail/parseResolve/parseLines` 原脚本原样嵌入；
- 外层补 manifest 请求、签名钩子（AES/RSA/HMAC）、hex/base64 二进制通道、Cookie 挑战、备用域名、线路展开；
- 每个插件声明自己的 `permissions.http`（源站域名），播放/封面仍受宿主安全策略约束。

## 已知限制

- **播放地址只允许公网 HTTP(S)**：放行任意合法端口与公网 IP 直连（与桌面端一致），但仍拒绝内网/回环/CGNAT/组播地址、账号密码、签名/凭证参数；源站失效或防盗链仍可能导致个别频道无法播放。
- 封面 CDN 不在 `permissions.media` 时，宿主会弹一次域名授权。
- 4K 源脚本是第三方公开配置，站点失效、接口变更都可能让某个源不可用；`4k-sources/README.md` 有说明。
- 本仓库只保留 iOS 代码，原项目的 Android / 桌面 / 共享模块已移除；小说、漫画、音乐、Telegram、TVBox 等 iOS 功能仍保留。

## 构建

```bash
brew install xcodegen
xcodegen generate
open STV.xcodeproj
```

CI：推 `iduanju-ios` 分支，或手动 `workflow_dispatch`；产物发布到 Release `iduanju-latest` 的 `STV-unsigned.ipa`。

## 许可证

GPL-3.0，见 [`LICENSE`](LICENSE) 与 [`THIRD_PARTY_NOTICES.md`](THIRD_PARTY_NOTICES.md)。