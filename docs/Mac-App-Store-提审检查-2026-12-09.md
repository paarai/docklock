# Mac App Store 提审检查

检查日期：2026-12-09。对象：当前 DockLock（含新增防自动锁屏功能）。

## 结论：当前不具备提审条件

功能运行通过、代码签名有效、Apple 公证及 Mac App Store 审核是不同检查。本次没有上传或提交 Mac App Store 审核。后续 Apple 公证使用用户在本机配置的钥匙串凭据,未切换或修改开发者账号。

当前 Dock 锁定核心依赖非公开接口和沙盒受限行为，不能仅更换证书或增加沙盒 entitlement 就认定符合提审标准。没有证明可完整保留核心功能的公开、沙盒兼容替代实现。

**后续发行决定与状态**：用户选择保留完整功能、站外分发。1.2.0 已通过 Developer ID + Hardened Runtime 签名、Apple 公证、装订和 Gatekeeper 验证，见 [站外发布状态](<站外发布状态-1.2.0.md>)。这不改变本报告的 Mac App Store 不满足结论；未提交 Mac App Store。

## 官方依据

- [App Review Guidelines](https://developer.apple.com/app-store/review/guidelines/)：2.4.5(i) 要求 Mac App Store 应用适当沙盒化；2.5.1 要求只使用公开 API 并用于预期用途；2.5.9 涉及改变原生 UI 行为的风险。
- [App Sandbox](https://developer.apple.com/documentation/security/app-sandbox)：Mac App Store macOS 应用必须启用 App Sandbox。
- [Protecting user data with App Sandbox](https://developer.apple.com/documentation/security/protecting-user-data-with-app-sandbox)：其他应用偏好访问/修改、终止其他运行应用及辅助应用 Accessibility 用途受沙盒限制。
- [Mac distribution signing](https://developer.apple.com/documentation/xcode/creating-distribution-signed-code-for-the-mac) 与 [packaging](https://developer.apple.com/documentation/xcode/packaging-mac-software-for-distribution)：App Store 分发签名与 Developer ID 站外分发不同。

最终批准由 Apple 决定；上述不构成过审保证。

## 核心阻碍

| 项目 | 现状与证据 | 结论 |
|---|---|---|
| 非公开 CoreDock API | [DockState.swift:82–105](<../Sources/DockState.swift#L82-L105>) 通过 dlopen/dlsym 调用 CoreDockGetRect | MAS 产物必须移除；公开 fallback 不会消除私有调用问题 |
| 未启用应用沙盒 | 未发现 .entitlements；[Xcode 配置](<../DockLock.xcodeproj/project.pbxproj#L251-L299>) 无 App Sandbox 配置；产物无沙盒 entitlement | 必須创建并实测真正沙盒版本；构建脚本沙盒不等于 App Sandbox |
| Dock 未记载偏好 | [DockState.swift:30–61](<../Sources/DockState.swift#L30-L61>) 改写 com.apple.dock/allow-display-switching | 其他应用偏好访问受限，未记载行为不属于稳定公开控制接口 |
| 终止系统 Dock | [AppDelegate.swift:248–255](<../Sources/AppDelegate.swift#L248-L255>) 调用 killall Dock | 沙盒受限行为，不能作为当前 MAS 核心控制机制 |
| 主动输入钳制 | [Engines.swift:50–64](<../Sources/Engines.swift#L50-L64>) 创建主动 HID tap，[113–117](<../Sources/Engines.swift#L113-L117>) 改写事件 | tap API 本身公开，但当前用途的沙盒兼容与审核接受性没有证据；监听型 tap 不等价 |
| 弃用 IOHID 输入注入 | [HIDEventPoster.swift](<../Sources/HIDEventPoster.swift>) 动态取得 IOHIDPostEvent，并使用 IOHIDSystem user client | IOHIDPostEvent 是公开头文件中已弃用 API，不应误报为私有；但沙盒及用途仍高风险 |
| 非公开锁屏检测 | [AppDelegate.swift:68–94](<../Sources/AppDelegate.swift#L68-L94>) 非公开锁屏通知及 CGSSessionScreenIsLocked | MAS 版需移除并重新设计；不能以改名/动态加载规避审查 |

## 可修的工程与发布问题

1. 初审发现 Bundle ID 和版本来源不一致；用户确认站外分发后，已将 [Info.plist](<../Info.plist#L11-L22>) 和 [Xcode 项目](<../DockLock.xcodeproj/project.pbxproj#L267-L295>) 统一为 com.docklock.app / 1.2.0。后续版本仍需递增 build number。
2. 已将最低系统版本统一为 13.0，脚本产物 Mach-O 的 minos 已核验为 13.0。当前实测产物为 arm64，不能据此宣称所有 macOS 13+ 机器均已兼容验证。
3. 当前产物使用 Developer ID Application 签名；本机检查仅找到 Apple Development 与 Developer ID 身份，未找到 App Store 分发身份。不得将当前 ZIP 当成 MAS 提审包。
4. [build_dist.sh](<../build_dist.sh>) 是 Developer ID + notarytool 公证站外分发流程，不是 App Store Connect 上传/审核流程。
5. 需自包含的帮助资源；[帮助 fallback](<../Sources/AppDelegate.swift#L512-L517>) 为开发机绝对路径。Xcode 构建未明确打包根目录 README。
6. 初审发现的旧“自检”和签名说明不一致，已在 [README](<../README.md>) 修正；已新增站外发布流程及未公证包警告。
7. 应提供应用内和 App Store Connect 隐私政策链接、支持 URL、准确的 App Privacy 声明，解释本地偏好及输入处理；准备截图、描述、年龄分级、审核说明和多显示器复现步骤。
8. 未发现 PrivacyInfo.xcprivacy；应按最终平台/SDK与所用 API 核查适用规则，不能将其他平台的 required-reason 强制要求直接判作原生 macOS 的确定拒收项。
9. 保持唤醒的 IOPM API 为公开 API，最有希望保留。但应准确定位为保持屏幕唤醒，说明耗电及策略限制，避免“永不锁屏”保证。

## 验证边界

- 已安装新版到 [/Applications/DockLock.app](</Applications/DockLock.app>)，已确认单实例从该路径运行，二进制与构建产物一致，签名验证通过。
- 替换前备份：[旧版备份](<../build/backups/DockLock-before-keep-awake-20261209-224754.app>)。
- 电源断言集成测试已经通过：开启、重复开启、定时刷新、关闭、重启服务、非活跃会话检查、析构释放。见 [测试](<../Tests/KeepAwakeTests.swift>) 与 [QA](<../QA.md>)。
- 实际安装版完整 Accessibility 菜单/重启测试通过（exit code 0）：新增菜单项、开启/勾选、唯一显示断言、跨 15 秒定时刷新、退出释放、重启恢复开启、关闭释放、重启保持关闭。见 [安装版测试](<../Tests/InstalledAppTests.swift>)；测试后保持应用运行并恢复关闭状态。
- 自动化早期出现编译参数、菜单跟踪 AX 超时以及偏好读取时序问题；已修正测试方法，早期失败轮次不作为通过证据。最终持久化以真实退出/重启后的菜单及断言验证，而非依赖 defaults CLI 或即时磁盘落盘。
- 未触发真实锁屏、合盖或休眠，不将这些场景列为通过；尚需干净账号、权限拒绝、当前发行系统、多显示器、耗电/长时间运行测试。

## 需要产品决策

### A. 保留 Dock 锁定功能，站外发布

继续 Developer ID + Hardened Runtime + Apple 公证路线，完善测试和可靠性。公证不是 Mac App Store 审核，也不保证非公开接口的长期稳定性。

### B. 必须上 Mac App Store

创建独立 MAS 沙盒 target/版本，移除上述核心 Dock 控制依赖，优先保留公开 IOPM 的保持唤醒功能；重新定位产品、补齐测试和资料后，再执行 Xcode Archive/Validate 和 App Store Connect 流程。此路线会改变核心功能，必须由用户确认。

### C. 必须保留 Dock 锁定且上 Mac App Store

先开发最小沙盒可行性原型并向 Apple DTS/App Review 咨询主动 tap 的可行性和用途。当前没有可证明的实现与批准依据，不能承诺只补工程设置即可满足。

不建议先上传一个已知存在硬性问题的构建碰碰运气，也不应为审核隐藏功能后再开启。
