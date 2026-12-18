# DockLock v1.2.1：双语 App 发布与公证凭据排查

## 本机与正式产物

- 双语原生 App 支持跟随系统、English、简体中文；菜单、状态、对话框、帮助翻译，偏好持久化，无需重启。
- 新版 App 和 DMG 均已 Developer ID 签名、Apple 公证 Accepted、装订票据，签名和 Gatekeeper 检查通过。App 使用 Hardened Runtime。
- [正式 App 与 ZIP](<../build/dist/release-20261210-203011-1654/DockLock-1.2.1.zip>)；[App 发布状态](<../build/dist/release-20261210-203011-1654/release-status.json>)。
- App Submission ID：`183ff9e4-29c7-4f26-96d7-0f43e8d508a4`。
- [正式 DMG](<../build/installers/release-20261210-203129-2180/DockLock-1.2.1.dmg>)；[镜像发布状态](<../build/installers/release-20261210-203129-2180/installer-status.json>)；[Apple 镜像公证日志](<../build/installers/release-20261210-203129-2180/notarization-log.json>)。
- DMG Submission ID：`6649e005-9374-45db-a617-18e285669f1d`。
- 已备份并替换 [本机安装版](</Applications/DockLock.app>)，正在运行 v1.2.1。二进制与已公证源逐字节一致。
- [旧版备份](<../build/backups/pre-bilingual-20261210-203252-2640/DockLock.app>)保留，未清除用户偏好。

```text
614cbfadb864d4e75f1fd28a47a436ca0b45249328dfeecde0751a1255a97203  DockLock-1.2.1.dmg
935585fe5a2d3454b0860ddd3acdee75b3ff6df44d38792d98beb50bbfc5cfa7  DockLock-1.2.1.zip
```

## 验证证据与边界

- [ZIP 验证脚本](<../Tests/VerifyDistribution.sh>)：最终归档元数据、SHA-256、安全归档路径、解压后的签名、公证票据及 Gatekeeper 全部通过。
- [DMG 验证脚本](<../Tests/VerifyDMG.sh>)：状态/哈希、镜像签名与票据、只读挂载、Applications 快捷方式、双语安装说明、完整 App bundle 与源一致、复制后 Gatekeeper 全部通过。随机挂载点已正常推出。
- [双语资源与菜单测试](<../Tests/VerifyLocalization.sh>)：28 键集合、实际 Bundle 查找、语言解析、无效偏好回退、独立 suite 持久化、真实 AppKit 菜单 English → 中文 → English 和勾选全部通过。安全公开副本重跑也通过。
- [实际安装版语言测试](<../Tests/InstalledLocalizationTests.swift>)：Accessibility 实际选择 English / 简体中文，菜单文本与勾选正确；每种语言真实退出/重启后保持，最终恢复初始「跟随系统」。原有保持唤醒设置未被切换。
- 初期安装版 AX 测试两次未通过：旧菜单跟踪状态和异步菜单动作未完成时读到了陈旧文本。测试改为取消旧菜单、等动作处理完成、重开后读取，最终完整测试 exit code 0。未将早期失败轮次记为通过；App 源码未因该测试问题改动。
- [原保持唤醒安装版回归测试](<../Tests/InstalledAppTests.swift>)最终 exit code 0：菜单开关、勾选、唯一显示断言、跨定时刷新、退出释放、开启及关闭状态跨重启保持均通过，最后恢复测试前的开启状态。修正测试里残留的中文限定断言，使中英文菜单都能验证；该修正不改变 App 二进制。
- [网页主题测试](<../Tests/WebsiteThemeTests.cjs>)通过；[渲染报告](<../build/website-render.ioare1zu/render-results.json>)中英文 × 浅/深 × 1440px/320px 共 8 组合全部通过，无横向溢出。已检查英文浅色桌面和中文深色窄屏截图。
- 保留既有 Engines/HIDEventPoster 编译警告；本轮未改动 Dock/保持唤醒核心算法。未测试全部 macOS/硬件或手动锁屏/合盖等会打断用户会话的场景。

## 凭据为何此前不能用

### 已证实

1. 2026-12-10 16:28 的[失败日志](<../build/dist/release-20261210-162811-53864/notarization-stderr-1.2.1.log>)为 `No Keychain password item found for profile: DockLockNotary`，工具 exit code 69，未取得提交 ID。
2. 这属于本机配置/钥匙串查找失败，不能据此认定 Apple 拒绝了密码、密码过期或公证审核不通过。
3. 用户重新保存配置后，终端和本会话默认 `notarytool history --keychain-profile DockLockNotary` 均成功；随后 App 与 DMG 公证均通过。
4. 当前可复现：在项目目录和用户主目录中，默认查找均 exit 0；显式添加 `--keychain /Users/hungki/Library/Keychains/login.keychain-db` 均 exit 69、报同样的找不到配置。
5. 因此，工作目录不是当前差异的原因；默认查找与显式登录钥匙串文件不是等价读取路径。之前显式指定登录钥匙串仍失败，不能证明配置在所有存储域都不存在。
6. 已安装 notarytool 手册说明 `--sync` 使用 iCloud / Local Items，与显式 `--keychain` 互斥。这与观察一致，但没有证据证明用户当时使用了 `--sync`，不将其当作已确定根因。

### 尚不能证明

- 原来可用的默认查找为什么在下午失效。原项的存储/访问状态和昨天、今天保存时的选项未留存，重新保存后无法从当前状态还原。
- 日志中窄范围可见 `SecItemCopyMatching` 与晚间 `SecItemUpdate` 活动，但没有配置名、存储域或完整结果，不足以证明旧项被删除、哪个程序删除了它、或它保存在哪个域。
- 未读取、输出、上传密码、私钥或完整钥匙串内容，也未修改钥匙串搜索列表或解锁状态。

### 防止重复踩坑

- 继续使用当前已成功的默认查找，不把强制指定 login 钥匙串当成修复。
- [App 发布脚本](<../build_dist.sh>)和 [DMG 脚本](<../build_dmg.sh>)已增加构建前 `notarytool history` 预检查；失败时准确提示“无法读取或验证配置”，不误报密码过期。
- 在公开安全副本注入随机不存在的配置名，验证脚本 exit 1 并在构建前停止、没有新增 release 目录，没有更改凭据。
- 凭据只需保存一次；每个实际新 App/DMG 需重新公证。今后若查找再次失败，先保留时间、用户、工具路径、配置名及保存/读取选项的诊断，再决定是否重新保存。

## 仓库与网站

- 公开源代码只使用安全副本，排除证书、私钥、备份和构建产物；保留旧 v1.2.0 Release。
- [发布源码提交](https://github.com/paarai/docklock/commit/a775f56a9358b3bc131d052f610cd5c9684b6a17)已发布，v1.2.1 标签指向同一提交；[GitHub Pages 部署](https://github.com/paarai/docklock/actions/runs/48548747490)为 success。
- [保持唤醒测试双语断言修正](https://github.com/paarai/docklock/commit/74d516893d97e4f396498a1ebb9c7fef05f9f34f)作为独立后续提交发布，main 已同步；仅改测试，不改 App 二进制、网站或已发布标签。
- [公开 Release](https://github.com/paarai/docklock/releases/tag/v1.2.1)、[DMG](https://github.com/paarai/docklock/releases/download/v1.2.1/DockLock-1.2.1.dmg)、[ZIP](https://github.com/paarai/docklock/releases/download/v1.2.1/DockLock-1.2.1.zip)和 [SHA256SUMS](https://github.com/paarai/docklock/releases/download/v1.2.1/SHA256SUMS.txt)均已公开，旧 v1.2.0 保留。
- 实际重新下载公开 DMG/ZIP/校验表，哈希与正式源一致；公开 ZIP 中六个双语资源逐字节与源码一致。公开下载 DMG 的票据、签名和 Gatekeeper 再次通过。
- [中文官网](https://docklock.greencat.cc/)、[英文官网](https://docklock.greencat.cc/en/)及线上 app.js/style.css/favicon.svg 已逐字节核验与审查源一致；[线上核验 JSON](<../build/verification/online-v1.2.1.sSip1a/online-verification.json>)。
