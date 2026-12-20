## DockLock 1.3.4 — 缓存的分类清理

可重建缓存的清理界面不再逐目录平铺，主表先只显示两个大类：**普通缓存**（系统/包缓存、浏览器缓存、Xcode DerivedData）和**开发工具缓存**（npm、uv、pip、Gradle、Homebrew 等包管理与构建工具缓存）。

- 每类显示当前总大小与分类复选框，勾选即可整体选择该分类下的缓存根目录；部分选择显示混合态。
- 点三角才展开具体缓存位置、类型、文件数和大小；不展开也能按大类选择。
- 打开窗口、预览、展开与选择都不会自动删除；删除仍需确认框默认取消并主动勾选不可恢复提示。
- 白名单、排除项（废纸篓、Xcode Archives、DeviceSupport、模拟器设备、文稿、Git 历史、Containers、个人应用数据）和逐根目录身份校验保持不变。详见 [磁盘清理说明](https://github.com/paarai/docklock/blob/main/docs/disk-cleanup.md)。

---

## DockLock 1.3.3 — 开发者缓存清理

新增“开发者缓存（可重建）”：从菜单或控制中心打开，先预览，再显式确认后永久删除包管理器缓存、浏览器/系统缓存和 Xcode DerivedData。保留废纸篓、Xcode Archives、DeviceSupport、模拟器设备、文稿、Git 历史、Containers 和个人应用数据。确认默认取消，且必须勾选不可恢复提示；不自动安装定时任务。详细边界见 [磁盘清理说明](https://github.com/paarai/docklock/blob/main/docs/disk-cleanup.md)。

---

## DockLock 1.2.1 — Apple Silicon

把 macOS Dock 固定在你选择的显示器上，并减少长时间 AI Agent 桌面任务被空闲息屏打断。

### 新增：原生应用中英双语

- 菜单、状态提示、对话框和帮助现在支持 **英文与简体中文**。
- 在 **“语言 / Language”** 菜单选择 **“跟随系统（Follow System）”、English 或 简体中文**。选择保存在本机，立即生效，无需重启应用。

### 保留的功能

- 选择 Dock 所在显示器，自动管理主屏锁定与副屏边缘保护。
- 可选 **“防止自动锁屏”**：保持屏幕唤醒，不移动鼠标；设置会保存，关闭或退出后释放保持唤醒请求。
- 菜单栏支持开机自启。[中文官网](https://docklock.greencat.cc/)与 [English website](https://docklock.greencat.cc/en/)继续提供浅色/深色主题，并在浏览器本机保存偏好。

### 下载与安装

1. 下载并打开 **[DockLock-1.2.1.dmg](https://github.com/paarai/docklock/releases/latest/download/DockLock-1.2.1.dmg)**。
2. 把 **DockLock.app** 拖到 **Applications（应用程序）**，推出磁盘镜像后启动应用。
3. 从菜单栏选择目标显示器。副屏边缘保护及自动挪动 Dock 如有提示，需要授予辅助功能权限。

也可使用 **[DockLock-1.2.1.zip](https://github.com/paarai/docklock/releases/latest/download/DockLock-1.2.1.zip)** 备用包。当前下载仅为 **Apple Silicon（arm64）**；编译最低目标为 macOS 13.0，但并非所有系统版本或硬件均已实测兼容。

正式应用使用 **Developer ID 签名与 Hardened Runtime**；应用和 DMG 均通过 **Apple 公证并装订票据**。无需关闭 Gatekeeper 或其他系统安全功能。

### 权限与边界

保持唤醒不会绕过手动锁屏、合盖休眠或组织安全策略，也不能解锁电脑。Agent 所需权限仍需单独授权。不同 macOS 版本的屏保和自动锁屏行为可能不同；屏幕常亮会增加耗电。

此产品为站外分发，不是 Mac App Store 应用。部分 Dock 控制依赖未记载接口，Apple 公证不保证长期兼容性。

### 校验下载

使用 Release 附件中的 **[SHA256SUMS.txt](https://github.com/paarai/docklock/releases/latest/download/SHA256SUMS.txt)** 校验 DMG 或 ZIP。校验值随最终发布附件提供。
