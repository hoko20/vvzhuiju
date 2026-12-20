# 追剧 iOS（vvzhuiju）

基于 4K追剧 的源插件协议重写的 iOS 26+ 客户端（SwiftUI，无第三方依赖）。

## 能力

- 首页分类 / 搜索（单源 + 全源并行）/ 详情多线路 / 选集 / 播放
- 4K追剧 `config/plugins` 原样导入：manifest 请求模板 + JS 解析（JavaScriptCore）+ 宿主加密（AES / RSA / HMAC / hex / base64 / XML）
- 也支持直接添加 MacCMS 采集站（只填接口地址）
- 直播、收藏、历史、下载、弹幕、投屏（按平台能力逐步对齐）

## 构建

仅 iOS 26.0+（使用 iOS 26 原生 SwiftUI 组件与 Liquid Glass）。

```bash
brew install xcodegen
xcodegen generate
open Zhuiju.xcodeproj
```

CI：推 `main` 自动出未签名 IPA（见 `.github/workflows/build.yml`）。

## 源配置

默认从 4K追剧 的 `config/plugins/index.json` 拉取（`ghproxy.net` → `gh-proxy.com` → raw 三级镜像），
本地缓存后离线可用。也可在「我的 → 数据源 → 添加」里加 MacCMS 站，或导入 `sites[]` 订阅 JSON。

## 说明

本项目不含任何视频内容，不托管、不转码，仅作为播放器外壳聚合公开的第三方接口。