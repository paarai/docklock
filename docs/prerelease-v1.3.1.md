# DockLock 1.3.1 — Tiered Disk Cleanup / 四级磁盘清理预发布版

**Pre-release for validation, not a fully qualified stable release. Stable v1.2.1 and website default downloads remain unchanged. This release is not Latest.**

## Changes

- Four risk levels and a visible risk column: routine logs, low-risk caches, user-approved downloads, excluded high-risk data.
- Default preview includes levels 1–2; no files are preselected. Routine-only scope is available.
- Adds conservative home-relative Xcode DerivedData, simulator cache and selected tool/package cache roots. Close apps and builds first; rebuilding or downloading may be required.
- Level 3 previews only old top-level Downloads installers/archives after opt-in. Each file must be checked individually; bulk selection excludes this level. Move confirmation includes a distinct risk/backup warning; the core rejects level 3 moves without explicit consent.
- Level 4 data is never scanned or moved: app data, documents/photos, container/VM volumes, simulator devices, Xcode archives/device support, system data, keys and existing Trash contents.
- Keeps non-symlink traversal, metadata/ancestor revalidation, exclusive renames, cancellation and a recovery manifest in Trash. No permanent deletion, no administrator access, no automatic Trash emptying.

## Validation and limits

Isolated fixture regression covers scope/tier policy, consent rejection, all allowed cache roots, recovery manifests, changed files, symlink/ancestor replacement, cancellation and bounded scans. Real AppKit tests cover bilingual controls, scope changes and safe-default confirmation dialogs. Tests do not clean actual user caches or Trash.

Old timestamps are not proof a file is unused. Package-manager hard links are skipped. POSIX metadata comparison and rename are not one atomic operation; unexpected concurrent same-user changes can require manual recovery. Moving to Trash does not free storage until you manually empty it after review. This also permanently deletes other Trash contents.

Real installed-app TCC, real-cache moves/restores, cross-volume behavior, physical Dock/HID, lock/sleep/lid and hot-plug scenarios are not fully qualified. Some Dock controls use undocumented macOS interfaces; notarization does not guarantee their behavior.

Downloads are Apple Silicon **arm64** only; compilation minimum macOS **13.0**, not a claim that all macOS 13+ configurations have been tested. App and DMG use Developer ID signing, Apple notarization and stapled tickets. Do not disable Gatekeeper. Back up and quit the existing app before replacing it; Accessibility may need to be granted again. This publication does not automatically replace the maintainer's installed app or change its settings.

---

## 中文

**供验证的预发布版，不是完整实机验收后的稳定版；保留 v1.2.1 和官网默认下载，不标记 Latest。**

- 一级日常旧日志；二级低风险缓存；三级需逐项同意的下载文件；四级高风险内容排除。
- 默认扫描一、二级且不勾选；可切换仅一级。新增 Xcode DerivedData、模拟器缓存及指定包管理/工具缓存；先关闭应用和构建，可能重建或重新下载。
- 三级仅旧下载安装包/压缩包，先授权预览、逐项选择、再确认风险与备份；批量选择不含三级，核心无明确同意则拒绝移动。
- 四级无扫描删除入口；不处理应用数据、文档照片、容器/虚拟机卷、模拟器设备、Xcode 归档与设备支持、密钥、系统数据或原废纸篓。
- 保留移动前后身份与祖先校验、排他移动和恢复清单；不永久删除、不提权、不自动清空废纸篓。

隔离测试与双语 AppKit 控件测试不操作真实缓存/废纸篓。旧文件不保证闲置，硬链接跳过；任意恶意同用户并发不能完全防止，异常需按清单手动恢复。移入废纸篓不直接释放空间，清空前检查其中全部内容。

真实权限、缓存移动恢复、跨卷及多屏/锁屏/睡眠场景尚未完整验收。仅 Apple Silicon arm64，最低编译目标 macOS 13.0；App 和 DMG 分别签名公证装订，无需关闭系统安全。试用前备份并退出旧版，必要时重新授予辅助功能权限。本次不会自动替换本机安装版或改变偏好。
