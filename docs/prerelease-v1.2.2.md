# DockLock 1.2.2 — Pre-release / 预发布版 (Apple Silicon)

**This is a pre-release for validation, not a fully qualified stable release.** Stable v1.2.1 and the website's stable download links remain unchanged. This release is not marked Latest.

## Fixes

- Correct left/right mouse-clamping coordinates and deltas; retain the other axis and avoid reversing or amplifying inward movement.
- Balance cursor-hide ownership across movement, stop, reconfiguration, dragging, and early-return paths. Remove repeated hide-count acquisition.
- Serialize Dock relocation ownership: cancel obsolete work, clean up before processing the last selected display, and keep each HID connection local to its request.
- Preserve signed 16-bit HID coordinates on displays with negative desktop coordinates.
- Make ZIP preflight validation effective with Python optimization enabled.
- Describe the main-display switch as configured rather than asserting that the running Dock has loaded a saved preference.

## Verification and limitations

Complete automated regression targets cover event processing, coordinate encoding, relocation state, cursor counters, ZIP validation, bilingual menu generation, and website contracts. Real IOPM assertion lifecycle and isolated browser render checks have also passed.

**Not yet validated on the new installed app:** physical-mouse/HID Dock locking, manual locking, sleep/lid behavior, display hot-plug, and installed-app restart workflows. Automated CGEvent tests do not prove physical Dock behavior. Some controls use undocumented macOS interfaces; notarization does not guarantee their behavior or future compatibility.

The main-display switch is read when Dock starts. Saving it is not evidence that the running Dock has loaded it. Keep-awake does not unlock a computer or bypass manual locks, sleep, or organization security policies.

## Download and install

- [DockLock-1.2.2.dmg](https://github.com/paarai/docklock/releases/download/v1.2.2/DockLock-1.2.2.dmg)
- [DockLock-1.2.2.zip](https://github.com/paarai/docklock/releases/download/v1.2.2/DockLock-1.2.2.zip)
- [SHA256SUMS.txt](https://github.com/paarai/docklock/releases/download/v1.2.2/SHA256SUMS.txt)

Downloads are Apple Silicon **arm64** only, with a compilation minimum of macOS **13.0**; not every macOS 13+ configuration has been tested. The app uses Developer ID signing and Hardened Runtime; both the app and DMG are separately notarized and stapled. No Gatekeeper/security disabling is required. This is direct distribution, not a Mac App Store release.

Back up your existing app before trying this pre-release. Accessibility may need to be granted again after replacing a rebuilt app. The publishing process did not replace the maintainer's running installed app or change its saved preferences.

---

## 中文说明

**这是供验证的预发布版，不是已完成全部实机验收的稳定版。** 保留稳定版 v1.2.1 和官网稳定下载入口，不标记 Latest。

### 修复

- 修正左右方向钳制的坐标轴与增量，保留另一轴，避免反向或放大向内移动。
- 光标隐藏改为成对、幂等的资源所有权，补齐停止、重建、拖拽及早退清理，移除重复隐藏计数。
- 挪屏一次只允许一个事务拥有光标/tap；取消旧请求、清理后处理最后一次选屏；HID 连接归属单次请求。
- 保留 HID 有符号16位坐标，支持负桌面坐标输入。
- ZIP 前置校验不再因 Python 优化模式跳过断言。
- 系统总闸状态准确显示为已设置，不把保存偏好冒充运行中的 Dock 已加载。

### 测试边界

事件处理、坐标编码、事务、光标计数、归档校验、双语菜单与网页完整自动化回归通过；真实 IOPM 断言生命周期及隔离浏览器渲染检查通过。

**新版安装应用尚未完成**真实鼠标/HID锁定、手动锁屏、睡眠/合盖、热插拔及安装版跨重启实机验证。CGEvent自动化不能证明真实Dock行为。部分控制依赖未记载macOS接口，Apple公证不保证其功能或长期兼容。

主屏总闸仅在Dock启动时读取，写入不等于运行中已加载。保持唤醒不会解锁电脑或绕过手动锁屏、睡眠与组织策略。

下载仅 **Apple Silicon arm64**，最低编译目标 macOS **13.0**，并非所有系统均已实测。App采用Developer ID与Hardened Runtime；App与DMG分别公证、装订票据，不需要关闭Gatekeeper。本次为站外分发，非Mac App Store上架。

试用前请自行备份安装版；替换重新构建的应用后可能需要重新授予辅助功能权限。本次发布过程未替换维护者正在运行的安装版，也未改动其保存偏好。
