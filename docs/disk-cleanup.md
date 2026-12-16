# Disk Cleanup / 磁盘清理

This feature is in v1.3.0 development source. It does not change the stable v1.2.1 download or mark a new GitHub Release as Latest.

## Preview, choose, confirm

Open **Disk Cleanup…** from the DockLock menu, then click **Scan**. Opening the window does not start a scan or move files. The scanner only examines ordinary, current-user-owned files in `~/Library/Caches` and conservative log filenames in `~/Library/Logs`, not modified or accessed for at least 30 days. Nothing is preselected.

Close related apps first, review paths and sizes, and check only files you want to move. Old timestamps do not prove a file is unused. **Move to Trash** opens a second confirmation with **Cancel** as the default. Changed or unsafe files are skipped; permission failures and scan limits are reported instead of bypassed. Scanning and moving can be cancelled; completed moves are not undone.

Documents, Downloads, Application Support, system folders, packages, symbolic links, hard links and files owned by other users are excluded. No administrator privileges or automatic Full Disk Access requests are used.

## Recovery and actual disk space

Moved files are retained in a `DockLock-<batch>` folder inside Trash, preserving home-relative paths and a JSON manifest. Use **Open Recovery Folder** to inspect it. Quit related apps before manually restoring the original paths; check for conflicts rather than overwriting regenerated files. Finder **Put Back** support is not assumed. Original parent folders are not removed.

**Moving to Trash does not free disk space.** After reviewing all Trash contents, manually empty it in Finder if you want to permanently release storage. This also deletes other files in Trash. Listed file sizes do not guarantee reclaimable space; APFS snapshots and compression can affect the result.

The engine uses non-symlink directory traversal, identity snapshots, exclusive renames and a manifest written before moving. Files and directory chains are rechecked after moving. POSIX does not offer atomic metadata-compare-and-rename: arbitrary malicious same-user concurrent changes cannot be fully prevented. If an unexpected file or ancestor change cannot be safely reversed without overwriting, the manifest records an unverified result and any observed destination path for manual recovery. Do not treat this as an unconditional data-safety guarantee.

Automated tests use isolated temporary fixtures and real AppKit controls. They do not establish every installed-app TCC, real-cache, cross-volume, physical Dock, lock, sleep or hot-plug scenario.

---

## 中文说明

此功能属于 v1.3.0 开发源码；稳定版 v1.2.1 下载不变，不自动创建或升级 GitHub Release。

在菜单打开 **磁盘清理…**，再点击 **扫描**。默认不扫描、不勾选。只预览当前用户缓存目录和保守日志命名中至少 30 天未修改、未访问的普通文件；不扫描文档、下载、Application Support、系统目录、程序包、链接、硬链接或其他用户文件。

请先关闭相关应用，检查路径和文件大小；旧文件不一定已停用。勾选后点击 **移入废纸篓** 还需再次确认，默认 **取消**。变化或不安全的文件会跳过；权限和上限明确报告，不提权。取消会停止后续处理，不撤销已完成移动。

恢复目录保留相对路径和 JSON 清单，不删除原父目录，不依赖 Finder「放回原处」。恢复前退出相关应用并检查冲突，不要直接覆盖新生成的文件。

**移入废纸篓本身不释放空间**；检查废纸篓中的全部内容后，再由你在 Finder 手动清空，这也会永久删除其中其他文件。文件大小不是保证可释放的容量。任意恶意同用户并发修改不能绝对防止；异常未验证移动需按清单中的原路径和已观察到的目的路径手动核查。隔离测试不等于全部真实缓存、权限、多屏、锁屏及睡眠场景验收。
