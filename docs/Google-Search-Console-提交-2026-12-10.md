# Google Search Console：所有权验证与站点地图提交

## 已完成的操作

- 用户明确确认使用浏览器当前登录的 Google 账号验证并提交 `https://docklock.greencat.cc/`，未操作其他账号或整个父域名。
- 从 Google 的真实验证界面下载 HTML 验证文件，检查原始内容后原样部署：[验证文件](<../site/google0d90ea5a7b263b6f.html>)。
- [公开验证文件](https://docklock.greencat.cc/google0d90ea5a7b263b6f.html) HTTP 200，字节与 Google 下载原件一致；[仓库提交](https://github.com/paarai/docklock/commit/ef67f34d589557a6362c30337634d5e5cda3900f)和 [Pages 部署](https://github.com/paarai/docklock/actions/runs/48559947315)成功。
- Google 所有权验证完成，设置页明确显示 **“您是经过验证的所有者”**。未改 DNS，未读取账号密码、Cookie 或登录令牌。
- 在该资源的真实站点地图表单输入 `sitemap.xml` 并提交；Google 返回 **“已成功提交站点地图”**，创建了一条 `/sitemap.xml` 记录。
- 本轮只提交一次站点地图，没有删除或重复提交。验证文件会保留，以维持所有权验证。

## 当前 Google 抓取状态：尚未成功

刷新后，Google 当前记录仍显示：

| 字段 | Google 当前值 |
|---|---|
| 站点地图 | `/sitemap.xml` |
| 类型 | 未知 |
| 提交日期 | 2026年12月10日 |
| 上次读取时间（列表） | 空 |
| 状态 | 无法抓取 |
| 已发现的网页 | 0 |
| 已发现的视频 | 0 |

详情页显示“无法读取此站点地图”。[保存的 Google 后台记录](<../build/verification/gsc-submission.jma9ippn/google-submission-status.json>)。

**这证明提交请求已成功接收，但不证明 Google 抓取或页面收录成功。** 不将初始失败记录写成抓取成功，也不保证它会在特定时间自行恢复。

## 已排查的源站情况

- [sitemap.xml](https://docklock.greencat.cc/sitemap.xml)：公开 HTTP 200，无重定向，MIME 为 `application/xml`，UTF-8 XML 可解析，包含中文首页和 `/en/` 两个规范网址。
- [robots.txt](https://docklock.greencat.cc/robots.txt)：公开 HTTP 200，MIME 为 `text/plain`，`User-agent: * / Allow: /`，声明了正确的 Sitemap URL。
- 用 Googlebot User-Agent 的普通公开请求也能取得相同内容；这不等于真实 Google 抓取网络已经成功。
- Google 设置页当时仍显示“无 robots.txt 文件”“尚无任何数据”。该后台状态与源站公开可访问的事实不同，不能据此声称源站文件不存在。
- 现有证据不足以确定 Google 当前无法抓取的具体内部原因，因此没有擅自删除合法 XML、修改 DNS、关闭安全功能或反复提交。

## 查看与后续

- [Search Console 站点地图记录](https://search.google.com/search-console/sitemaps?resource_id=https%3A%2F%2Fdocklock.greencat.cc%2F)
- [资源设置 / 所有权验证](https://search.google.com/search-console/settings?resource_id=https%3A%2F%2Fdocklock.greencat.cc%2F)

Google 的提交确认说明会定期处理该站点地图。后续应查看是否转为成功及发现页数；如果持续失败，再依据新的具体错误排查 Google 抓取链路。当前没有设置自动重试或定时任务。

本轮不改 App、版本、下载附件或原有 SEO 元数据。发布过程第一次 API 请求失败，远端未变；检查连接与配额正常后，改为复用远端已有 Git 对象，只上传新增验证内容，完整树哈希校验和部署均通过。没有将失败的首轮发布计为成功。
