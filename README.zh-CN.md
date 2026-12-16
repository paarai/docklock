> **v1.3.1 预发布版 / pre-release：**新增四级风险分类及下载文件授权预览。稳定版 v1.2.1 下载不变，本次不是新的稳定版。[预发布说明](docs/prerelease-v1.3.1.md) · [清理与恢复说明](docs/disk-cleanup.md)。

# DockLock

[English](README.md) · [简体中文](README.zh-CN.md)

把 macOS 程序坞固定在你选择的显示器上。轻量菜单栏工具，支持可开关的保持唤醒功能，减少长时间 Agent 桌面操作被空闲息屏打断。

**官网：** https://docklock.greencat.cc

**下载：** [DMG 安装镜像（Apple Silicon）](https://github.com/paarai/docklock/releases/latest/download/DockLock-1.2.1.dmg) · [ZIP 备用下载](https://github.com/paarai/docklock/releases/latest/download/DockLock-1.2.1.zip)

**English website:** https://docklock.greencat.cc/en/

## 功能

- 选择显示器，将 Dock 固定到目标屏幕。
- 主屏锁定与副屏边缘保护由应用自动管理。
- 可选“防止自动锁屏”：保持屏幕唤醒，不移动鼠标；关闭或退出后释放保持唤醒请求。
- 可选登录时启动。
- 原生应用的菜单、状态、对话框和帮助支持英文与简体中文。在“语言 / Language”中选择“跟随系统（Follow System）”、English 或 简体中文；偏好保存在本机，立即生效，无需重启。

## 安装和使用

1. 下载并打开正式 DMG，将 DockLock.app 拖到 Applications（应用程序）快捷方式，复制完成后推出磁盘镜像。
2. 从应用程序启动，从菜单栏选择“锁定到”及目标显示器。
3. 副屏边缘保护及自动挪动 Dock 需要辅助功能权限；如有提示，请在系统设置 → 隐私与安全性 → 辅助功能中授权。

v1.2.1 正式包已完成 Developer ID 签名、Hardened Runtime、Apple 公证和票据装订，解压后的应用已通过 Gatekeeper 验证。无需关闭系统安全功能。

当前提供 **Apple Silicon（arm64）** 下载。编译最低目标为 macOS 13.0；这不代表所有 macOS 13+ 系统或硬件均已实测兼容。

## 更顺畅的 Agent 操作

在长时间 AI Agent 桌面任务开始前，可开启“防止自动锁屏”保持屏幕唤醒，减少空闲息屏带来的操作中断。Agent 所需的辅助功能、屏幕录制等权限仍需单独授权，DockLock 不会代为授予权限。

完成任务后请关闭保持唤醒；不应保持可访问状态时，请手动锁屏。此功能不会解锁电脑或绕过手动锁屏、合盖休眠与组织安全策略。

## 网页主题

中英文网页初次访问跟随系统外观，可用主题按钮切换浅色/深色模式。选择保存在本机浏览器，两种语言共享该偏好。

## 使用边界

- 保持唤醒不会绕过手动锁屏、合盖休眠或组织强制安全策略，也不能解锁已锁定的电脑。
- 保持屏幕亮起会增加耗电；离开电脑时请关闭此功能或手动锁屏。
- 副屏边缘保护会影响 Dock 方向边缘附近的鼠标可达范围，拖拽期间不执行钳制。
- 多显示器行为及部分未记载 Dock 接口可能随 macOS 更新改变；系统大版本升级后请重新验证。
- 此产品使用站外分发，不是 Mac App Store 应用。Apple 公证不等于 App Store 审核或长期兼容保证。

## 隐私

应用设置保存在本机。Dock 锁定所需的输入处理在本机完成，应用未实现网络分析、广告或遥测。网页不包含第三方跟踪脚本；下载由 GitHub 提供，GitHub 的服务政策独立适用。

## 从源码构建

### v1.3.1 分级磁盘清理（不在稳定版 v1.2.1 下载中）

**磁盘清理…**分为日常旧日志、低风险缓存、需逐项同意的旧下载安装包/压缩包，以及高风险排除项。仅处理 30 天未修改、未访问的普通文件；默认扫描一、二级，不默认勾选。三级先授权预览、逐项勾选、再确认风险；四级没有扫描删除操作。移动前重新核对文件，移入恢复目录并保留 JSON 清单。

文档、照片、应用数据、Docker/Colima 卷、模拟器设备、Xcode 归档/设备支持、系统数据、程序包、链接和密钥排除。不永久删除、不清空废纸篓、不提权。移入废纸篓不直接释放空间，检查后手动清空；先关闭相关应用和构建，旧文件不保证闲置。自动测试只使用隔离临时目录，稳定下载不变。[完整说明](docs/disk-cleanup.md)包含限制。

需要 Xcode Command Line Tools。默认构建本机架构：

```bash
./build.sh
```

产出为根目录 DockLock.app。优先使用本机 Developer ID 证书，无证书时使用 ad-hoc 签名。**自己重新构建的产物并不会继承发布版的公证。**

完整站外发布需你自己的开发者证书和本机钥匙串公证配置：

```bash
NOTARY_KEYCHAIN_PROFILE=YourNotaryProfile ./build_dist.sh
```

将已公证的应用制作成单独签名并公证的 DMG：

```bash
NOTARY_KEYCHAIN_PROFILE=YourNotaryProfile ./build_dmg.sh /absolute/path/DockLock.app
```

每次发布使用独立构建目录。只有签名、公证 Accepted、票据装订与 Gatekeeper 验证全部通过后，脚本才生成正式包。不要把证书、私钥、密码或本地公证配置提交到仓库。

## 网站部署

产品网页位于 `site/`，中文在 `/`，英文在 `/en/`；GitHub Actions 使用 GitHub Pages 部署静态文件。自定义域名为 `docklock.greencat.cc`，DNS CNAME 指向 `paarai.github.io`，应保留域名所有权 TXT 验证记录。

## 校验正式下载

使用 Release 附件中的 [SHA256SUMS.txt](https://github.com/paarai/docklock/releases/latest/download/SHA256SUMS.txt) 校验 DMG 或 ZIP。只使用正式签名并公证的发布附件。
