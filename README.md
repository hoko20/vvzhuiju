# 追剧 iOS（vvzhuiju）

基于 4K追剧 的源插件协议重写的 iOS 26+ 客户端：SwiftUI + AVPlayer + JavaScriptCore，无第三方依赖。

## 安装

CI 每次推 `main` 都会构建未签名 IPA，并更新到：

```
https://github.com/hoko20/vvzhuiju/releases/download/ios-latest/Zhuiju-unsigned.ipa
```

用 iSign / Gnoix / SideStore 等工具自签安装。Bundle ID `com.hoko20.vvzhuiju`，最低 iOS 26.0。

## 已实现

- 首页分类、单源搜索 + 全源并行搜索、详情多线路、选集、自动连播
- 播放器：AVPlayer（HLS / MP4）、倍速 0.5–2x、手势（双击暂停、左右滑进度、上下滑亮度/音量、长按 2x）、全屏旋转、线路探活、起播失败自动换线
- 直播：内置 2676 个频道，栏目分组、频道搜索、多线路选择（仅 m3u8/mp4，FLV/RTMP 会提示不支持）
- 弹幕：橘汁接口，Canvas 滚动渲染，开关会记住
- 下载：MP4 分片续传；HLS 分片并发 + AES-128 解密（保存为 `.ts`）
- 收藏、观看记录、继续观看、搜索历史、诊断日志
- 源：4K追剧 `config/plugins` 原样导入（manifest + JS 解析 + 宿主注入 AES/RSA/HMAC/hex/base64/XML/签名钩子），也可直接添加 MacCMS 采集站或导入 `sites[]` 订阅
- 投屏：DLNA 发现 + AVTransport（仅直链 MP4）

## 源配置怎么用

默认地址是 4K追剧 的 `config/plugins/index.json`（走 ghproxy → gh-proxy → raw 三级镜像），
启动时后台刷新，成功后写入本地缓存；拉取失败继续用缓存。

- 换源：首页顶部源名胶囊 / 「我的 → 数据源」
- 改配置地址：「我的 → 数据源 → 在线配置地址」
- 加采集站：「我的 → 数据源 → 添加 MacCMS 采集站」，填站点根地址即可
- 导入订阅：「我的 → 导入源配置」，支持 Gnoix 风格的 `sites[]`（`type: api`）；`type: js` 是 Gnoix 的 spider 规范，本客户端不执行
- 需要代理的 4 个源：云影 / 极速追剧 / 4K影视 / 低调影视，需要 iPhone 当前 Wi-Fi 配置了代理（iOS 会在系统层面走代理）

## 构建

```bash
brew install xcodegen
xcodegen generate
open Zhuiju.xcodeproj
```

CI：`.github/workflows/build.yml`（macos-26 + Xcode 26，未签名 IPA，发布到 `ios-latest` Release）。
单元测试：MD5/HMAC、AES 已知向量、XML→JSON、JS 宿主桥、真实 index.json 的 24 个启用源校验。

## 已知限制

- 只支持 iOS 26.0+（使用了 iOS 26 原生 SwiftUI / Liquid Glass）
- 直播的 FLV / RTMP 线路 AVPlayer 不支持；频道有 m3u8 线路可用
- HLS 下载保存为 `.ts`，fMP4（`EXT-X-MAP`）分片暂不支持；下载没有后台传输
- 投屏依赖 SSDP 组播，部分设备/网络可能发现不到；只支持直链 MP4
- 源站接口随时可能失效；配置更新依赖 4K追剧 仓库与镜像可达

## 说明

本项目不含任何视频内容，不托管、不转码，仅作为播放器外壳聚合公开的第三方接口。代码仅供技术学习与交流。