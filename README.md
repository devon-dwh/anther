# Aether — 极简原生 macOS 代理工具

基于纯原生 **Swift 6 + SwiftUI + AppKit**（零 WebView、零 Electron、零第三方依赖）打造的超轻量 macOS 代理客户端，专为高性能、低功耗与 AI 防封号双通道场景设计。

## 核心亮点

- **极致轻量与低耗电**：
  - 物理内存常驻仅 ~20–30 MB（约为 Electron/Tauri 壳的 1/5）。
  - **可见性感知休眠**：菜单栏小窗与主窗口关闭时，自动切断实时流量流、内核日志流与连接轮询，后台 **0 唤醒、近 0% CPU**；打开瞬间恢复实时波形。
  - **纯 Swift BSD Unix Socket 直连**：直接通过 `AF_UNIX` 通信 Mihomo 内核，支持流式 Chunked 解码与断流指数退避自愈。
  - **macOS 睡眠/唤醒自愈**：原生监听系统休眠唤醒事件，自动挂起与恢复连接。
- **双通道 AI 防封号体验**：
  - **反重力 · AI 通道** + **日常海外通道** + **国内直连** 自动分流，支持在连接页右键秒加自定义域名/进程规则并热重载生效。
  - 实时显示 **TUN / 严格路由 / 域名嗅探 / 禁 IPv6** 4 项防护状态。
  - 内置一键 **出口 IP 纯净度 + Claude 出口一致性 + AI 连通性矩阵**（Claude / OpenAI / Gemini / Antigravity）检测与 **IP 飘移守护** 告警。
- **多模式引擎与透明守护**：
  - 支持 **独立 Root TUN LaunchDaemon**（`chmod 600` 权限保护 + 热重载持久化）、**免密系统代理独立模式**，以及 **接管本机 / 外部 Mihomo HTTP API**。
  - 原生 **开机自启**（`SMAppService`）、一键清空 Fake-IP/DNS 缓存、一键复制终端代理命令、内核实时日志流与节点延迟排序筛选。
- **零依赖原生自动升级**：
  - 直连 GitHub Releases API，内置 **HTTPS 白名单重定向校验 + CryptoKit SHA-256 强制校验 + 代码签名/Team ID 校验 + 原子替换自动回滚重启**。

## 构建与打包发布

```bash
# 构建 Aether.app
chmod +x scripts/build-app.sh scripts/package-release.sh
./scripts/build-app.sh
open dist/Aether.app

# 打包发布产物（ZIP + SHA-256 + DMG）
./scripts/package-release.sh
```
