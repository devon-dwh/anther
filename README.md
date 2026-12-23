# Aether — 极简原生 macOS 代理工具

基于原生 **Swift 6 + SwiftUI + AppKit**（零 WebView、零 Electron、零第三方 Swift 包依赖）打造的轻量 macOS 代理客户端，专为低内存、低功耗与 AI 防封号双通道场景设计。

## 核心亮点

- **原生轻量与丝滑渲染**：
  - 物理内存常驻仅约 **40–60 MB**（约为 Electron/Tauri 壳的 1/4–1/5）。
  - **纯 GPU CoreAnimation 动效**：实时流量波形（`CAShapeLayer` + `CAGradientLayer`）与速率/连接数滚动（`CATextLayer` + `CABasicAnimation`）完全绕过 SwiftUI 软渲染与布局重算，支持纵轴指数平滑缩放与零流量自动停表。
  - **全场景可见性休眠**：主窗口关闭、最小化、**被全屏窗口遮挡或切换 Space** 时，自动切断实时流量流、内核日志流、波形计时器与连接轮询；系统休眠/唤醒自动挂起与恢复。
  - **纯 Swift BSD Unix Socket 客户端**：通过独立并发 `DispatchQueue` 直连 `AF_UNIX` 通信 Mihomo 内核（不阻塞 Swift 协作线程池），支持流式 Chunked 解码与断流指数退避自愈。
- **双通道 AI 防封号体验**：
  - **反重力 · AI 通道**默认使用 `fallback` 故障转移策略（仅节点失联才切换，避免 `url-test` 延迟波动触发 Claude / OpenAI / Google 跳 IP 风控），未匹配到美区/家宽节点时主动标黄预警。
  - **日常海外通道** + **国内直连**自动分流，支持在连接页右键秒加自定义规则（真 `inet_pton` IPv4/IPv6 CIDR 校验与测算）并热重载生效；热重载保留直连/内网/SSH 会话，不误杀现有直连连接。
  - 实时显示 **TUN / 严格路由 / 域名嗅探 / 禁 IPv6** 4 项防护状态。
  - 内置一键 **出口 IP 纯净度 + Claude 出口一致性 + AI 连通性矩阵**（Claude / OpenAI / Gemini / Antigravity）检测与 **IP 飘移守护**，非 TUN 模式自动绑定内核 `mixed-port` 确保探测结果真实可靠。
- **多模式引擎与安全边界**：
  - **独立 Root TUN 守护服务**：仅允许安装应用内置的 `Aether.app/Contents/Helpers/mihomo`，运行时通过 `SAFE_PATHS` 环境变量锁死文件读写边界，控制套接字目录（`/var/run/aether`）权限 `0700`、套接字 `0600` 归属当前用户，支持启动日志轮转（`> 10 MB`）与一键干净卸载。
  - **免密系统代理独立模式**：Socket 隔离于用户私有目录 `~/Library/Application Support/Aether/run/mihomo.sock`（`0700`）；通过默认路由动态识别活跃物理网卡（支持有线网、USB-C 网卡与 Wi-Fi），并具备异常崩溃重启后的**孤儿系统代理自动清理**能力。
  - **外部内核接管保护**：接管外部 Clash Verge / Mihomo 内核时，覆写运行态配置前强制弹窗确认并自动留存配置快照备份。
  - **安全订阅解析**：默认要求 `https://` 加密订阅与 10 MB 安全上限，调用 macOS 系统内置 `/usr/bin/ruby` 时严格使用 `YAML.safe_load`（禁止任意对象反序列化）。
- **原生自动升级**：
  - 直连 GitHub Releases API，强制经过 **HTTPS 仓库白名单重定向校验 + CryptoKit SHA-256 校验 + 非空代码签名 `TeamIdentifier` 强一致校验 + 原子替换失败自动回滚**（无证书 Ad-hoc 构建自动禁用原地自替换）。

## 首次安装与使用说明

1. 从 [GitHub Releases](https://github.com/devon-dwh/anther/releases) 下载最新版 `Aether-*.dmg` 或 `Aether-*.zip`，将 `Aether.app` 拖入 `/Applications`。
2. **未公证个人构建放行指引**：由于当前发布包使用个人开发者签名（尚未接入 Apple Notarization 公证），首次从网络下载后双击打开若遇到 macOS 提示“无法验证开发者”或“已损坏，无法打开”，可在终端执行以下两条命令校验并放行：
   ```bash
   # 可选：核对下载的 ZIP 与对应 .sha256 文件一致
   shasum -a 256 -c Aether-*.zip.sha256

   # 移除下载隔离标记后正常打开
   xattr -dr com.apple.quarantine /Applications/Aether.app
   open /Applications/Aether.app
   ```
3. **退出语义说明**：
   - 在**独立 TUN 守护模式**下，从菜单栏退出 Aether 仅关闭界面（底层 `com.jisoo.aether.daemon` 仍在后台维持系统级分流）；如需彻底停止，请在「内核与订阅」页点击卸载守护服务，或将模式切换为「直连」。
   - 在**免密独立模式**下，退出 Aether 会同步停止内核并自动恢复系统代理设置。
4. **运行环境与系统依赖**：
   - 系统要求：macOS 14.0+（Apple Silicon `arm64` 构建）。
   - 配置生成阶段调用 macOS 系统内置 `/usr/bin/ruby` 执行 `YAML.safe_load` 安全解析；应用本身无任何第三方 Swift Package 依赖。

## 构建、测试与打包发布

```bash
# 运行单元测试（CIDR 匹配、规则清洗、YAML 安全加载、更新白名单校验）
swift test

# 构建并签名 Aether.app（需本机存在 mihomo 二进制，否则自动中止）
chmod +x scripts/build-app.sh scripts/package-release.sh
./scripts/build-app.sh
open dist/Aether.app

# 打包发布产物（ZIP + SHA-256 + DMG）
./scripts/package-release.sh
```

## 开源协议与第三方组件声明

- **本项目协议**：Aether 源代码基于 **GNU General Public License v3.0（GPL-3.0）** 开源发布，完整协议条款请参阅仓库根目录的 [LICENSE](LICENSE)。
- **内置第三方开源组件**：
  - **Mihomo 内核**（打包位于 `Aether.app/Contents/Helpers/mihomo`）：来自 [MetaCubeX/mihomo](https://github.com/MetaCubeX/mihomo)，遵循 **GPL-3.0** 许可证。
  - **规则数据集**（运行时按需拉取至本地 `ruleset/` 目录）：来自 [MetaCubeX/meta-rules-dat](https://github.com/MetaCubeX/meta-rules-dat)，遵循上游对应开源协议。
