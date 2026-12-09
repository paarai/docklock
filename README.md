# DockLock

把 macOS 程序坞固定在你选择的显示器上。轻量菜单栏工具，支持可开关的保持唤醒功能。

**官网：** https://docklock.greencat.cc

**下载：** [DockLock 1.2.0（Apple Silicon）](https://github.com/paarai/docklock/releases/latest/download/DockLock-1.2.0.zip)

## 功能

- 选择显示器，将 Dock 固定到目标屏幕。
- 主屏锁定与副屏边缘保护由应用自动管理。
- 可选“防止自动锁屏”：保持屏幕唤醒，不移动鼠标；关闭或退出后释放保持唤醒请求。
- 可选登录时启动。

## 安装和使用

1. 下载正式 ZIP，解压，将 DockLock 拖到“应用程序”。
2. 运行应用，从菜单栏选择“锁定到”及目标显示器。
3. 副屏边缘保护及自动挪动 Dock 需要辅助功能权限；如有提示，请在系统设置 → 隐私与安全性 → 辅助功能中授权。

v1.2.0 正式包已完成 Developer ID 签名、Hardened Runtime、Apple 公证和票据装订，解压后的应用已通过 Gatekeeper 验证。无需关闭系统安全功能。

当前提供 **Apple Silicon（arm64）** 下载。编译最低目标为 macOS 13.0；这不代表所有 macOS 13+ 系统或硬件均已实测兼容。

## 使用边界

- 保持唤醒不会绕过手动锁屏、合盖休眠或组织强制安全策略，也不能解锁已锁定的电脑。
- 保持屏幕亮起会增加耗电；离开电脑时请关闭此功能或手动锁屏。
- 副屏边缘保护会影响 Dock 方向边缘附近的鼠标可达范围，拖拽期间不执行钳制。
- 多显示器行为及部分未记载 Dock 接口可能随 macOS 更新改变；系统大版本升级后请重新验证。
- 此产品使用站外分发，不是 Mac App Store 应用。Apple 公证不等于 App Store 审核或长期兼容保证。

## 隐私

应用设置保存在本机。Dock 锁定所需的输入处理在本机完成，应用未实现网络分析、广告或遥测。网页不包含第三方跟踪脚本；下载由 GitHub 提供，GitHub 的服务政策独立适用。

## 从源码构建

需要 Xcode Command Line Tools。默认构建本机架构：

```bash
./build.sh
```

产出为根目录 DockLock.app。优先使用本机 Developer ID 证书，无证书时使用 ad-hoc 签名。**自己重新构建的产物并不会继承发布版的公证。**

完整站外发布需你自己的开发者证书和本机钥匙串公证配置：

```bash
NOTARY_KEYCHAIN_PROFILE=YourNotaryProfile ./build_dist.sh
```

每次发布使用独立构建目录。只有签名、公证 Accepted、票据装订与 Gatekeeper 验证全部通过后，脚本才生成正式 ZIP。不要把证书、私钥、密码或本地公证配置提交到仓库。

## 网站部署

产品网页位于 `site/`，GitHub Actions 使用 GitHub Pages 部署静态文件。自定义域名为 `docklock.greencat.cc`，DNS CNAME 指向 `paarai.github.io`。

## 校验正式下载

v1.2.0 正式 ZIP 的 SHA-256：

```text
79febb2c2fc5e07de5b5ebd4316d8470d1cc814d2953fbe26dd6f81a68a4c45d
```
