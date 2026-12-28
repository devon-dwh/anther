import SwiftUI
import AppKit

// MARK: - Sanitized Runtime YAML Viewer Sheet

struct SanitizedConfigViewerSheet: View {
    @Environment(\.dismiss) private var dismiss
    let yamlText: String

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("当前生效配置（已自动脱敏）")
                        .font(.system(size: 15.5, weight: .bold, design: .rounded))
                    Text("已隐藏节点密码、UUID、密钥与订阅链接")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("复制") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(yamlText, forType: .string)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                Button("关闭") { dismiss() }
                    .buttonStyle(.borderedProminent)
                    .tint(AetherTheme.emerald)
                    .controlSize(.small)
            }

            Divider()

            ScrollView([.vertical, .horizontal]) {
                Text(yamlText)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.primary)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
            }
            .background(RoundedRectangle(cornerRadius: 10).fill(AetherTheme.cardFill))
        }
        .padding(18)
        .frame(width: 640, height: 480)
    }
}

// MARK: - Privacy & Service Transparency Modal

struct PrivacyAndTermsSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("隐私与服务说明")
                    .font(.system(size: 16, weight: .bold, design: .rounded))
                Spacer()
                Button("完成") { dismiss() }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    section(
                        "本地运行与零数据上传",
                        "Aether 为纯本地运行的 macOS 客户端，不收集、不上传任何浏览记录、订阅链接或个人隐私数据。所有配置文件与规则集均保存在本机应用目录中，守护服务配置以 600 权限保护。"
                    )
                    section(
                        "开源内核与权限范围",
                        "底层网络转发主力基于开源 Mihomo 内核（GPL-3.0，内置于 Aether.app/Contents/Helpers/mihomo）。启用独立 TUN 时，系统会通过标准 macOS LaunchDaemon（/Library/LaunchDaemons/com.jisoo.aether.daemon.plist）安装经 SHA-256 校验的内核，并以 SAFE_PATHS 限制其读写边界。控制套接字目录（/var/run/aether）权限 0700、套接字权限 0600 仅限当前登录用户访问，不开放任何公网控制端口。"
                    )
                    section(
                        "双通道防封号机制",
                        "反重力（Antigravity）及相关 AI 工具（Claude、Codex、ChatGPT、Gemini 的桌面端、CLI 与网页端及 Google 认证域名）默认采用手动锁定单节点策略（杜绝短时抖动引发双跳 IP 风控），同时默认不将无关的 Google 全家桶大流量塞入 AI 家宽通道。后台自动检测默认仅核对 IPPure 等独立出口接口，不主动探测 claude.ai；其他海外流量经由日常规则通道转发，中国大陆与局域网直连，默认阻断 IPv6、DoH/DoT 旁路与海外 UDP 443（QUIC）。"
                    )
                    section(
                        "节能与休眠策略",
                        "当主窗口与菜单栏小窗全部关闭、最小化或被其他窗口完全遮挡时，Aether 会自动停止实时流量流、日志流、核心动画与连接轮询，后台不产生定时唤醒；系统休眠与唤醒时自动挂起与恢复连接。随时可在「内核与订阅」页面一键卸载守护服务，不留系统残留。"
                    )
                    section(
                        "透明自动升级",
                        "若开启自动检查更新，Aether 仅定期访问 GitHub Releases API 查询版本号，不上传任何设备标识或使用数据。所有更新包均强制经过 HTTPS 仓库白名单、SHA-256 完整性与非空代码签名 Team ID 强一致校验（Ad-hoc 构建不执行原地替换），替换失败自动回滚。"
                    )
                }
                .padding(.vertical, 4)
            }
        }
        .padding(20)
        .frame(width: 480, height: 390)
    }

    private func section(_ title: String, _ body: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title)
                .font(.system(size: 13, weight: .semibold))
            Text(body)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .lineSpacing(3.5)
        }
    }
}
