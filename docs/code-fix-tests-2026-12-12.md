# DockLock 根因修复与测试报告

> 后续发布更新：用户选择公证预发布后，v1.2.2已完成App/DMG公证与GitHub预发布，稳定入口和本机安装版未更改，详见[预发布状态](<预发布状态-1.2.2-2026-12-12.md>)。本报告保留先前修复阶段及1.2.1隔离开发构建的历史验收，不把它误作新发布产物。

**完成日期：2026-12-12。范围：上一轮六项已证实问题及其同类场景。**

## 结论

已修复方向轴、两类光标生命周期、HID 有符号坐标、ZIP 前置校验、指南/CI 契约问题，并补齐取消/重复选屏事务和共享连接所有权。源码已落地，相关可运行完整自动化回归全部通过，最终隔离优化构建及严格签名验证通过。

**不等于已发布或当前安装版已生效。** 没有替换根目录开发 App 或正在运行的安装版，没有公证、上传、发布、改用户持久偏好或自动锁屏/睡眠。真实鼠标/HID 触发、锁屏/睡眠、热插拔和安装版跨重启仍需实机验收，不冒充已通过。

基线为[首次审核记录](<code-review-2026-12-11.md>)中未修复的工作区，Git 基线仍为 `cda198c`；没有重置、覆盖或提交用户原有未提交变更。

## 根因 → 修复 → 验证

| 问题 | 证实的最底层根因 | 实际修复 | 修复前 / 修复后证据 |
|---|---|---|---|
| F1 四方向钳制 | 左/右钳制线是 X，但执行改 deltaY/location.y；还会在部分场景逆向或放大 delta | [真实事件处理](<../Sources/Engines.swift#L94-L136>)按方向选轴，保留另一轴；只缩减向外 delta，首事件缺基准停止该轴，向内放行 | 保留原缺陷的接线版本19项中12失败；修后[引擎用例](<../Tests/EngineTests.swift>)19/19通过。left输出(24,500)/dx=-6，right输出(976,500)/dx=6。 |
| F2 挪屏补隐 | 初次+多轮 hide 增加全局计数，结束只释放一轮；CG display 参数不隔离计数 | [幂等光标所有权](<../Sources/CursorVisibility.swift>)；[挪屏获取](<../Sources/AppDelegate.swift#L480-L531>)同步且一次，删除多轮补隐；CG只获取一次并记成功 | 修前两屏+两轮补隐后NS=2/CG=4残留；修后重复获取/双所有者/释放用例证明不重复获取且最终为0。实机可见性不作为此探针结论。 |
| F3 引擎清理 | locked/outside/drag/stop/configure早退不unhide，异步hide可在stop后到达 | [stop/configure](<../Sources/Engines.swift#L28-L78>)与每个处理出口同步释放；取消异步可见性任务 | 修前locked/stop/晚到hide保持计数1；新套件逐条覆盖locked、outside、drag、stop、reconfigure、nil与正常出区，全部通过。 |
| F4 HID位置字段 | IOGPoint是SInt16，但用UInt16(clamping:)把负值变0，超界值符号翻转 | [packPoint](<../Sources/HIDEventPoster.swift#L29-L38>)先检查finite，再限制SInt16范围、保留二补码；[共用方向边缘](<../Sources/HIDEventPoster.swift#L79-L87>)用于HID与sweep | 原(-960,100)→(0,100)、(32768,100)→(-32768,100)；修后负坐标/极值/超界/小数/非有限/四边缘全部通过。只证明输入编码，不能说真实负坐标Dock注入已验收。 |
| F5 ZIP安全门 | Python优化移除assert；非布尔truthy字段也可能假通过 | [前置校验](<../Tests/VerifyDistribution.sh>)复用DMG显式require，严格True、stage/name/hash/路径/重复/可执行文件检查；后续系统验证保留 | [实际脚本段测试](<../Tests/DistributionValidationTests.py>)在原校验出现21个失败子项；修后13个方法全部通过，均覆盖普通与优化模式。未解压危险fixture，也未宣称绕过/验证全部Gatekeeper链路。 |
| F6 指南交付/测试冲突 | 首页强制2路，指南强制6路；缺入口、图片尺寸及项目JSON-LD契约；CI不跑指南 | [统一sitemap](<../site/sitemap.xml>)、首页子集+未知/重复拒绝、指南全6路；两首页入口/截图，四指南url与真实软件字段；[CI](<../.github/workflows/pages.yml>)四target门禁 | 原指南8方法中4失败、13子项；修后SEO10/10、指南8/8、[变异契约](<../Tests/WebsiteContractTests.py>)21/21，18负向变异仍被拒绝。 |

旧输入基线、四方向、向内移动、正常出区、单轮隐藏、相对HID路径、普通Python模式分别作为主动反证，未把局部缺陷扩写成所有场景必然失败。源码接缝与原缺陷先复现后修复，不靠删除断言取得绿灯。

## 同类场景与生命周期闭环

新增[事务协调器](<../Sources/DockMoveCoordinator.swift>)，在主线程只允许一个移动请求拥有光标/tap；取消信号用NSLock供后台读取。

```text
选屏 → 保存目标/原有总闸分支 → begin单一事务 → stop tap → hide一次
   → 等Dock就绪 → HID局部连接 → 移动/结果验证 → sweep兜底
   → 主线程恢复光标 → release隐藏 → finish事务 → apply最新状态
   → 有pending则执行最后一次选择；无pending且未取消失败才提示

重复选择 → 保留最后key + cancel旧事务 → 等旧资源清理 → 新事务
屏幕/方向/会话变化 → cancel，不在移动中apply重开tap
退出 → cancel + release隐藏 + stop引擎/保持唤醒
```

- [poll/apply](<../Sources/AppDelegate.swift#L238-L315>)在移动中不重开tap/重启Dock，方向/屏幕快照变化取消旧工作。
- [移动流程](<../Sources/AppDelegate.swift#L480-L531>)只在主线程读取AppKit屏幕快照；旧完成回调不能结束新事务；取消后不继续sweep或弹失败提示。
- [HID连接](<../Sources/HIDEventPoster.swift#L50-L73>)不再静态共享，每次调用局部连接配对defer关闭，所有post显式传入该连接；注入循环每轮检查取消。
- [保持唤醒暂停](<../Sources/AppDelegate.swift#L116-L120>)同时取消移动；正常退出释放资源。
- 保留原有无AX提示、HID→sweep→手动降级、Dock方向、登录项、语言、保持唤醒与持久键语义；不把退出保留用户设置当成清理bug。

## 完整测试执行结果

最终一键命令：

```bash
bash Tests/VerifyAll.sh --with-power
```

[完整逐项日志](<../build/fix-verification.SFpXXS/full-tests.log>)返回 exit 0；不是只选几个通过用例。所有具名失败在修前逐条读取；修后完整复跑，无未解释失败。

| 完整范围 | 结果 | 实际验证边界 |
|---|---|---|
| EngineTests | 19/19 | 真实生产processMouseEvent与CGEvent构造；注入光标计数stub，不tapCreate/post。 |
| HIDLifecycleTests | 19/19 | 实际packPoint/edgePoint/事务状态/线程安全取消；预先取消路径在系统连接前返回；不投递HID。 |
| DistributionValidationTests | 13/13 | 使用脚本实际嵌入Python及同一/usr/bin/python3；每类普通+优化；不调用ditto/codesign。 |
| WebsiteSEOTests | 10/10 | 两首页及统一sitemap子集/未知/重复/图谱/版本等。 |
| WebsiteGuidesTests | 8/8 | 四指南与两首页入口/图片/完整六路/图谱/下载。 |
| WebsiteContractTests | 21/21 | 18负向变异+正向/边界/CI控制，调用实际测试，不复制校验算法。 |
| LocalizationTests | 4组PASS | 28键、资源/格式/解析/独立suite/真实AppKit菜单生成；新增固定oracle防止落盘键文案误报与方向提示倒退。未点击安装版。 |
| WebsiteThemeTests | 全文件PASS | 双语主题/持久/跨标签事件/系统/降级逻辑；DOM mock不是实际多标签浏览器验收。 |
| KeepAwakeTests | 完整生命周期PASS | 真实IOPM+pmset，重复启动/关闭、15秒刷新、停止/重启/析构；activity断言加强为本PID唯一。测试退出释放自身断言，不改系统偏好。 |
| Shell/diff | 通过 | 三个构建和全部相关验证脚本语法，git diff--check。 |

共 **90个具名原生用例/Python测试方法通过**（38原生+52Python），另外双语分组、主题场景和真实电源生命周期通过；参数化子项不重复充当方法数量。

初期测试工具有一处Swift测试fixture类型可见性编译错误，修正接缝后才取得业务红灯；未把编译失败计为缺陷复现或成功。双语测试出现AppKit sandbox_extension诊断，但全部断言完成并返回0；没有重试绕过文件策略。

### 浏览器验证

```bash
PYTHONDONTWRITEBYTECODE=1 python3 Tests/RenderWebsite.py
```

将原工具扩展为六页面、正确提供图片和指南CSS；在隔离Chrome profile和临时loopback中运行，不使用既有用户profile。**六页面 × 浅/深 × 桌面1440px/实际320px iframe布局视口 = 24组全部通过**，检查theme/ARIA、全部图片成功解码显示、无横向溢出及源码hash不变。不是全部真实手机或浏览器验收。

[渲染指标及截图列表](<../build/website-render.23jzb9w7/render-results.json>)；实际查看了[英文浅色移动首页](<../build/website-render.23jzb9w7/en-home-light-mobile.png>)与[中文深色指南桌面页](<../build/website-render.23jzb9w7/zh-keep-mac-awake-dark-desktop.png>)，未以只生成截图代替断言。

## 最终隔离构建

最终开发应用：[隔离构建目录](<../build/review-final.k4PlOy/build.log>)。优化编译全部9个Swift源文件，无编译警告；Developer ID签名、deep/strict验证、Info lint、Mach-O检查及双语资源逐字节与源码对照通过。

- arm64，最低macOS 13.0，SDK 27.2，版本1.2.1、Bundle ID com.docklock.app。
- [签名证据](<../build/review-final.k4PlOy/signature.log>)、[Mach-O证据](<../build/review-final.k4PlOy/macho-build.txt>)。
- 所有删除/替换仅发生在已经校验的独立build目录；没有覆盖运行中的应用。
- **这不是已公证正式分发包，不继承旧ZIP/DMG公证结果。** 未运行发布脚本，不建议把此开发构建作为正式包分发。

## 多角度复审与测试质量

网站由独立代理实现/复审，主Agent逐项读最终源码并全量复跑。多个原生独立代理在启动后运行失败、无输出，按技能允许的兜底由主Agent分别执行功能、数据、接口、代码正确性、测试五角度串行复审。**不声称失败的代理给过“通过”结论。**

| 角度 / 维度 | 复核结果 |
|---|---|
| 功能 | 左右/上下/拖拽/locked放行与三级降级保留；重复选择清理后执行最后请求；真实Dock控制效果仍未做实机。 |
| 数据/生命周期 | 各光标owner幂等获取释放；旧session与pending清理；连接局部所有权；用户持久偏好不清除。 |
| 接口 | start/stop主入口保留；内部configure/process被真实路径调用；HID新增屏幕快照/取消参数所有调用点已更新；原ABI未擅自改变。 |
| 代码正确性 | 分支/状态/异常/资源/逆操作分别核对；没有新增未接线字段/方法；所有新工具搜索后确认无等价实现，复用CursorVisibility和原DMG的require模式。 |
| 覆盖A | 核心方向/首事件/零delta/斜向/向内/清理与事务有新增覆盖；现场输入及平台错误路径仍是明确缺口。 |
| 断言B | 核心测试曾抓到12失败；真实前置门抓到21失败；网站负变异不能假通过；活动按PID检查。 |
| 入参C | 正常/边界/负坐标/超界/非有限/空目标/单屏/重复组合覆盖；真实三种按钮状态由实际handle读取，测试以明确布尔接缝验证拖拽处理。 |
| 出参D | 位置、目标delta与另一轴、资源计数、取消/完成状态、归档拒绝和图谱/路由/实际图片检查；不把metadata PASS说成Gatekeeper全部通过。 |

## 仍待实机确认 / 未擅改的范围

1. 真实鼠标四方向保护、IOHID权限与跨系统行为，锁屏/睡眠/热插拔，以及安装版跨重启测试未执行；必须在批准的测试窗口验证。
2. 系统总闸仅启动加载：主屏同屏早退或首次只写键的“运行中加载态”、副屏重插恢复仍需系统证据。本次保留控制策略，不根据假设增加强制Dock重启；将状态文案改成“已设置系统总闸/System switch configured”，并同步[README](<../README.md#L9-L16>)与双语帮助，避免写盘即锁定的误导。
3. 旧Xcode Bundle ID/偏好/登录项/TCC迁移、MARKETING_VERSION与Info版本一致性不属于已证实源码缺陷，未擅自更改身份或发布版本。
4. CG/IOPM资源释放失败等平台错误只保留既有日志/降级与明确边界，不宣称已全面注入失败验证。
5. CI源码门禁已接线，未触发远端部署；本地网站通过不等于线上版本已经更新。

**交付：六项已证实问题已修复、可运行完整自动化测试通过；未发布、未安装到正在运行的应用；实机验收范围显式保留。**
