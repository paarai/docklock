# DockLock GitHub 与 Pages 上线报告

## 已上线

- 产品网页：[https://docklock.greencat.cc/](https://docklock.greencat.cc/)
- 公开仓库：[paarai/docklock](https://github.com/paarai/docklock)
- 正式版本：[v1.2.0 Release](https://github.com/paarai/docklock/releases/tag/v1.2.0)
- 直接下载：[DockLock-1.2.0.zip](https://github.com/paarai/docklock/releases/latest/download/DockLock-1.2.0.zip)

当前正式下载为 Apple Silicon（arm64），已签名、公证、装订；并非 Mac App Store 上架。

## 域名与 HTTPS

在 Cloudflare 仅新增 DockLock 相关记录，没有更改其他域名记录：

| 类型 | greencat.cc 区域内名称 | 内容 | 代理/TTL |
|---|---|---|---|
| CNAME | docklock | paarai.github.io | DNS only / 自动 |
| TXT | _github-pages-challenge-paarai.docklock | e8744c080a8a90fd87be1d684945e5 | 自动 |

TXT 是公开的 DNS 所有权验证信息，不是密码；应保留，以维持 GitHub Pages 域名验证。

GitHub 个人账户 Pages 已显示“Successfully verified docklock.greencat.cc”。仓库 Pages 配置为自定义域名 docklock.greencat.cc、证书 approved、https_enforced=true。证书签发交由 GitHub 管理；不要打开 Cloudflare 代理或删除验证 TXT 而不重新检查配置。

## 上线验证证据

- Cloudflare 权威 DNS 与 1.1.1.1 均返回 CNAME 与正确 TXT 值。
- HTTPS 首页返回 HTTP 200，证书校验没有关闭或跳过。
- HTTP 首页返回 301，Location 为 https://docklock.greencat.cc/。
- 线上 HTML、CSS、图标与本地发布源逐字节一致。
- 通过匿名公开下载链接获取 ZIP，SHA-256 与已公证正式包一致：
  `79febb2c2fc5e07de5b5ebd4316d8470d1cc814d2953fbe26dd6f81a68a4c45d`。
- GitHub Release 为非草稿、非预发布，ZIP 与 SHA256SUMS 两个附件均为 uploaded。
- Pages 部署工作流成功；桌面浏览器实测页面展示正常。
- HTML 锚点、资源引用、替代文本、跳过导航、减少动画与无跟踪脚本检查通过。响应式样式已实现；没有宣称全部手机型号都经过实机测试。

## 源码与安全

原项目 Git 历史包含私钥和构建产物，因此没有直接推送原历史。新公开仓库由检查后的干净源码快照创建：不含证书私钥、公证凭据、原始 Git 历史、构建目录、备份及临时截图。远程递归文件清单复查通过。

公开源码移除了开发机帮助文件绝对路径和本机开发团队默认配置；用户自行构建应使用自己的签名与公证配置。当前公开提交身份使用 GitHub noreply 邮箱。

公开镜像位于 [本机安全发布副本](<../build/github-public/docklock/>)，原项目未提交改动和历史仍保留。原项目仓库不可直接整体推送，以免公开其历史私钥。

## 网页与后续维护

- 网页：[HTML](<../site/index.html>)、[样式](<../site/style.css>)、[图标](<../site/favicon.svg>)。
- 部署：[Pages 工作流](<../.github/workflows/pages.yml>)，上传静态网页目录并部署到 GitHub Pages。
- 域名：[CNAME](<../site/CNAME>)。
- 公开说明：[公开 README 源](<../README-public.md>)；不上传本机私有验收与账号配置说明。

后续应在公开仓库的干净克隆中修改网页并推送 main，GitHub Actions 会自动部署。示例：

```bash
git clone https://github.com/paarai/docklock.git
```

下载链接目前指向 latest release 下固定命名的 v1.2.0 ZIP。发布后续版本时，应同时更新网页与 README 的版本、附件名和校验和，避免链接失效。

GitHub 普通 Git HTTPS 推送曾遇到网络超时，已通过 GitHub API 发布相同的检查内容；Pages 域名验证的浏览器提交也曾遇到连接关闭，用户手动完成添加后，已由本次操作完成 TXT、Verify、绑定和 HTTPS 验证。
