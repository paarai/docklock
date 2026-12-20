# Disk Cleanup / 磁盘清理

This cleanup feature is part of the v1.3.2 source and stable distribution.

## Preview, choose, confirm

Open **Disk Cleanup…**, select a risk scope, then click **Scan**. Opening the window does not scan or move files. Candidates must be ordinary, current-user-owned, and not modified or accessed for at least 30 days. Nothing is preselected. Changing scope clears the preview.

| Level | Scope | Selection and confirmation |
|---|---|---|
| 1 · Routine | Ordinary old logs under `Library/Logs` | Default review candidate; still needs confirmation, never automatic deletion |
| 2 · Low risk | `Library/Caches`, Xcode DerivedData, CoreSimulator Caches, `.cache/uv`, `.cache/pip`, `.cache/yarn`, `.cache/codex-runtimes`, `.cache/ms-playwright`, `.npm/_cacache`, `Library/pnpm/store` | Default scan includes levels 1–2, initially unchecked; warn about rebuilding/downloading and close builds/apps |
| 3 · User approval | Top-level old Downloads files with extensions `dmg`, `pkg`, `zip`, `tar`, `gz`, `tgz`, `7z` | Preview opt-in, individual checking, and a separate move risk confirmation; bulk selection only selects levels 1–2 |
| 4 · Excluded | Documents/photos/app data, Docker/Colima volumes, simulator Devices, Xcode Archives/DeviceSupport, certificates/keys, system data and existing Trash | No scan or move action; specialist tools and backups required |

Close related apps first, review paths and sizes, and check only files you want to move. Old timestamps do not prove a file is unused. **Move to Trash** opens a second confirmation with **Cancel** as the default. Changed or unsafe files are skipped; permission failures and scan limits are reported instead of bypassed. Scanning and moving can be cancelled; completed moves are not undone.

Downloads subdirectories, Application Support, system folders, packages, symbolic/hard links, locked files, key/database files and other users' files are excluded. No administrator privileges or automatic Full Disk Access requests are used. This release does not clean arbitrary `/tmp` files, Maven/Gradle repositories, Docker data or simulator devices. A user's risk acceptance never bypasses the allowlist or identity checks.

## Recovery and actual disk space

Moved files are retained in a `DockLock-<batch>` folder inside Trash, preserving home-relative paths and a JSON manifest. Use **Open Recovery Folder** to inspect it. Quit related apps before manually restoring the original paths; check for conflicts rather than overwriting regenerated files. Finder **Put Back** support is not assumed. Original parent folders are not removed.

**Moving to Trash does not free disk space.** After reviewing all Trash contents, manually empty it in Finder if you want to permanently release storage. This also deletes other files in Trash. Listed file sizes do not guarantee reclaimable space; APFS snapshots and compression can affect the result.

The engine uses non-symlink directory traversal, identity snapshots, exclusive renames and a manifest written before moving. Files and directory chains are rechecked after moving. POSIX does not offer atomic metadata-compare-and-rename: arbitrary malicious same-user concurrent changes cannot be fully prevented. If an unexpected file or ancestor change cannot be safely reversed without overwriting, the manifest records an unverified result and any observed destination path for manual recovery. Do not treat this as an unconditional data-safety guarantee.

Automated tests use isolated temporary fixtures and real AppKit controls. They do not establish every installed-app TCC, real-cache, cross-volume, physical Dock, lock, sleep or hot-plug scenario.

---

## 中文说明

此清理功能属于 v1.3.2 正式源码与分发内容。

在菜单打开 **磁盘清理…**，选择风险范围后扫描。默认不扫描、不勾选。一级是旧普通日志；二级是用户缓存、Xcode DerivedData、模拟器缓存及指定包管理/工具缓存，可能重建或重新下载；默认范围为一、二级。三级仅下载目录顶层的旧安装包和压缩包，先授权预览、逐项勾选、再确认没有唯一数据或已有备份，批量选择不包含三级。四级为文档、照片、应用数据、Docker/Colima 卷、模拟器设备、Xcode 归档/设备支持、证书私钥、系统和原废纸篓内容，不提供扫描删除入口。

所有候选均为当前用户所有、30 天未修改访问的普通文件，链接、锁定文件、数据库/密钥文件及程序包排除。切换范围清空预览；不处理任意 `/tmp`、Maven/Gradle 依赖仓库或下载子目录。用户同意不绕过安全校验。

请先关闭相关应用，检查路径和文件大小；旧文件不一定已停用。勾选后点击 **移入废纸篓** 还需再次确认，默认 **取消**。变化或不安全的文件会跳过；权限和上限明确报告，不提权。取消会停止后续处理，不撤销已完成移动。

恢复目录保留相对路径和 JSON 清单，不删除原父目录，不依赖 Finder「放回原处」。恢复前退出相关应用并检查冲突，不要直接覆盖新生成的文件。

**移入废纸篓本身不释放空间**；检查废纸篓中的全部内容后，再由你在 Finder 手动清空，这也会永久删除其中其他文件。文件大小不是保证可释放的容量。任意恶意同用户并发修改不能绝对防止；异常未验证移动需按清单中的原路径和已观察到的目的路径手动核查。隔离测试不等于全部真实缓存、权限、多屏、锁屏及睡眠场景验收。

## 开发者缓存清理（v1.3.2+）

单独的 **开发者缓存（可重建）** 入口只做显式操作：先点 **预览开发者缓存**，默认不选中任何项；选中后点 **永久删除所选缓存…**，确认框默认 **取消**，必须主动勾选不可恢复提示才能执行。

- 扫描后主表按用户能理解的方式只显示两个**分类汇总行**：**普通缓存**（系统/包缓存、浏览器缓存、Xcode DerivedData）和**开发工具缓存**（npm/yarn/uv/pip/poetry/Codex runtime/Playwright/Maven/Gradle/Homebrew/SwiftPM 等）。每行显示分类总大小与分类复选框；勾选即选中该类全部已扫描的缓存根目录，部分选中显示混合态，再点可取消整类。
- 每个分类默认折叠；点三角才显示具体缓存根目录、类型、文件数和大小。路径过长时中间省略，完整路径在 tooltip 中。不展开也能直接按类选择。

白名单来自实际 `cleanup-disk.sh` 中验证过可释放空间、且可重建的类别：npm/yarn/uv/pip/poetry/Codex runtime/Playwright/Maven/Gradle 缓存，Homebrew/SwiftPM/GeoServices 系统包缓存，Chrome/Firefox/Edge 缓存，以及 Xcode DerivedData。仅缓存根目录进入预览；符号链接、硬链接、非当前用户文件、包含非常规条目的目录不会进入清单。

明确排除：废纸篓、Xcode Archives、DeviceSupport、模拟器设备、Documents、Git 历史、Containers、Downloads、个人应用数据。删除不进入废纸篓且不可撤销；不会安装 launchd 定时任务。扫描大小不是释放容量保证，APFS 回收可能有延迟。测试使用隔离临时 home，不清理真实用户缓存。
