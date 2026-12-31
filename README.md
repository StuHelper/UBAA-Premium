<div align="center">

<img src="packages/ubaa_app/assets/icons/app_icon.png" width="112" alt="UBAA Premium 图标">

# UBAA Premium

**下载前请注意**　这是非官方第三方工具，会操作真实账号及资金。付款码可用于消费，点击首页快捷充值可能直接扣款。页面超时不代表付款失败，请先核对账单，避免重复付款。软件按现状提供，依法不得免除的责任不受影响。

[用户协议与风险承担声明](packages/ubaa_app/assets/legal/user-agreement.md) · [隐私政策](docs/site/tech/privacy-policy.md) · [许可与对应源码](#许可与对应源码)

[**下载 Android 增强版**](https://github.com/StuHelper/UBAA-Premium/releases/latest) · [发布 APK](https://github.com/StuHelper/UBAA-Premium/actions/workflows/premium-apk.yml) · [同步和签名说明](docs/runbooks/premium-android.md)

UBAA Premium 适用于采用 `arm64-v8a` 架构的 Android 设备。黑金图标的增强版可与普通版同时安装，两者的登录状态和本地数据相互独立。

从 2.4.2 起，正式版启动时会检查更新。发现新版后，应用可从北航云盘直接下载并校验安装包，再由你确认安装。也可以在「关于」中手动检查更新。

</div>

---

## 许可与对应源码

**Copyright © 2026 StuHelper**（Premium 自有新增内容）

UBAA Premium 为 UBAA 的修改版。自 2026 年 12 月 30 日引入本声明的提交起，Premium 整体以 [GNU AGPL 第 3 版](LICENSE)（`AGPL-3.0-only`）分发。你可以按许可证运行、复制、修改和再分发。软件不提供超出法律要求或明确书面承诺的担保。请同时阅读[第 7 条补充责任条款](LICENSE-ADDITIONAL.md)和[第三方声明](THIRD_PARTY_NOTICES.md)。上游及此前已按 MIT 分发的材料保留[原许可](docs/licenses/ubaa-upstream-MIT.txt)。

每个 [Premium Release](https://github.com/StuHelper/UBAA-Premium/releases) 的源码归档对应其标签。调试包请按所在 Actions 运行的提交获取源码。检出该提交可获得项目源码、依赖锁文件、构建脚本及[构建和安装说明](docs/runbooks/premium-android.md)。再分发构建产物时需按 AGPL 第 6 条同时提供或指明对应源码。修改本程序并让用户通过网络与修改版交互时，请按第 13 条向这些用户显著提供免费取得该版本对应源码的途径。

## 上游项目 [BUAASubnet/UBAA](https://github.com/BUAASubnet/UBAA)

以下功能介绍、其他平台下载和贡献指南来自普通版。

**智慧北航 Remake：北航学生的一站式校园助手**

课表、作业、成绩、选课、预约、日程、云盘、邮箱与校园助手，一个应用全部搞定。

[![最新版本](https://img.shields.io/github/v/release/BUAASubnet/UBAA?include_prereleases&label=%E7%89%88%E6%9C%AC&color=2f7cf6)](https://github.com/BUAASubnet/UBAA/releases)
[![下载量](https://img.shields.io/github/downloads/BUAASubnet/UBAA/total?label=%E4%B8%8B%E8%BD%BD&color=2fb67c)](https://github.com/BUAASubnet/UBAA/releases)
[![Stars](https://img.shields.io/github/stars/BUAASubnet/UBAA?style=flat&logo=github&label=Stars)](https://github.com/BUAASubnet/UBAA/stargazers)
[![许可证](https://img.shields.io/badge/license-AGPL--3.0--only-blue)](LICENSE)

![Rust](https://img.shields.io/badge/Rust-1.101.0-orange.svg?style=flat&logo=rust)
![Flutter](https://img.shields.io/badge/Flutter-3.50.4-blue.svg?style=flat&logo=flutter)
![Dart](https://img.shields.io/badge/Dart-3.14.4-0175C2.svg?style=flat&logo=dart)
![Platform](https://img.shields.io/badge/Platform-Android%20%7C%20iOS%20%7C%20HarmonyOS%20%7C%20Desktop-2fb67c.svg?style=flat)

[**下载安装与使用指南**](docs/README.md#用户) · [功能一览](#功能一览) · [问题反馈](https://github.com/BUAASubnet/UBAA/issues)

---

## 为什么选择 UBAA

- 📚 **一个入口**：不用在十几个学校系统之间来回切换，查课表、看作业截止、选博雅、收邮件、约座位都在同一个应用里，还能借助内置校园助手组合查询与确认代办。
- 📱 **全平台**：手机、平板、电脑都能用，覆盖 Android、iOS、HarmonyOS、Windows、macOS 和 Linux。
- 🌐 **校内校外都能连**：自动在直连和学校 WebVPN 之间选择，网络变化后自动恢复。
- 📴 **离线也能看**：打开就先显示上次的内容，没网时照样能看课表和成绩。
- 🔒 **校园数据由设备直接处理**：校园请求不经过 UBAA 服务器中转；勾选“记住密码”后，密码保存在系统安全存储里。

## 功能一览

| | 功能 | 你可以做什么 |
|---|---|---|
| 🤖 | **UBAA 校园助手** | 接入自配模型服务，组合查询课表、作业、成绩、邮箱与各类校园信息，支持图片/附件与联网检索，并在逐项确认后代办日程与校园事务 |
| 🗓️ | **日程与待办** | 课表、考试、作业截止和自建安排合在一条时间线里；支持重复规则、教学周、移动端系统日历单向同步、`.ics` 导出、云盘同步，以及 Android / iOS / HarmonyOS 桌面卡片 |
| 📖 | **学习** | 课程主页、课表、考试、成绩与 GPA、空教室、SPOC 作业与课件批量下载、课堂直录播及 PPT/逐字稿导出、希冀作业、智慧课堂签到、教学评教 |
| 🎓 | **博雅课程** | 浏览、筛选、选课、退选、上下课考勤与达标统计 |
| ✉️ | **校园邮箱** | 直连北航 Coremail 邮箱，支持客户端专用密码引导绑定、检索筛选、附件下载、别名发件、回复转发与草稿箱 |
| 🏛️ | **校园服务** | 图书馆座位预约与图书续借、云打印、北京/杭州研讨室预约、阳光打卡、iHome 诉求、随手拍报修、财务收入与报销查询、宿舍与电量查询、健康云体测 |
| ☁️ | **北航云盘** | 浏览和管理文件，上传、下载、分享与回收站；也可用来在多台设备间同步日程 |
| ⌨️ | **桌面命令与 MCP** | 独立运行的 `ubaa-cli` 支持在终端查询校园信息、办理校园业务与管理本机日程，并可通过本机 MCP 服务向客户端提供同等读写能力 |

每项功能的详细用法见[用户文档](docs/README.md#用户)中的功能总览。

## 快速开始

1. 在 [Releases](https://github.com/BUAASubnet/UBAA/releases) 下载对应平台的安装包。
2. 打开应用，用北航统一认证账号登录。应用会根据网络环境自动选择直连或学校 WebVPN，无需手动切换连接模式。
3. 登录后进入首页，所有功能都在底部导航（手机）或侧栏（电脑）里。

桌面版附带可独立运行的 `ubaa-cli` 命令，使用独立的资料目录与系统安全存储，也支持通过 `mcp serve` 为可信的本机 MCP 客户端提供与命令行相同的全部读写能力：

```bash
ubaa-cli auth login --username 你的学号 --password-stdin
ubaa-cli schedule terms
ubaa-cli --json grades list --term 2025-2026-1
ubaa-cli mcp serve
```

桌面命令与 MCP 的完整用法见[用户文档](docs/README.md#用户)中的功能总览。

## 隐私与安全

- 校园请求由设备直接发往学校系统或学校 WebVPN。校园业务缓存保存在本机并加密，不上传到 UBAA 服务器；主动使用北航云盘同步日程时，日程保存到自己的北航云盘。
- 勾选“记住密码”后，密码保存在设备的系统安全存储（如钥匙串）中；校园邮箱仅使用客户端专用密码并直连北航官方服务器，校园助手默认关闭，启用后直连你自配的模型服务且 API 密钥保存在系统安全存储中。
- Premium 正式版在你同意隐私政策后向 GitHub 查询最新发布，下载更新使用北航云盘公开分享，不携带学校账号和登录会话。可在设置中关闭自动预下载。

完整说明见[用户文档](docs/README.md#用户)中的隐私政策。发现安全问题请按[安全策略](SECURITY.md)私下报告。

## 技术栈

| 层 | 技术 |
|---|---|
| 校园协议与业务核心 | Rust：认证、直连/WebVPN、解析、加密缓存 |
| 跨语言桥接 | [flutter_rust_bridge](https://github.com/fzyzcjy/flutter_rust_bridge) |
| 界面 | Flutter + Dart，HarmonyOS 使用 OpenHarmony Flutter |
| 本地存储 | SQLite、系统安全存储 |
| 应用服务（更新、公告与产品改进统计） | Node.js（TypeScript）、PostgreSQL |
| 文档站 | [VitePress](https://vitepress.dev) |

## 参与开发

欢迎提交 Issue 和 Pull Request。日常开发在 `dev` 分支进行，`main` 是发布分支，旧版代码保存在 [`ubaa1`](https://github.com/BUAASubnet/UBAA/tree/ubaa1) 分支。

- 开发环境、架构和提交指南见[贡献者文档](docs/README.md#贡献者)。
- [行为准则](CODE_OF_CONDUCT.md)：社区行为与私下报告方式
- 协议依据、合同和运行手册见[维护者文档](docs/README.md#维护者)。

## Star History

<a href="https://star-history.com/#BUAASubnet/UBAA&Date">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="https://api.star-history.com/svg?repos=BUAASubnet/UBAA&type=Date&theme=dark">
    <img alt="Star History" src="https://api.star-history.com/svg?repos=BUAASubnet/UBAA&type=Date" width="600">
  </picture>
</a>

## 贡献者

<a href="https://github.com/BUAASubnet/UBAA/graphs/contributors">
  <img alt="贡献者" src="https://contrib.rocks/image?repo=BUAASubnet/UBAA">
</a>

## 致谢

UBAA 参考或使用了以下开源项目，感谢它们的作者：

- [fontlos/buaa-api](https://github.com/fontlos/buaa-api)：北航接口协议参考
- [CoolwindHF/Auto-BUAA-icw](https://github.com/CoolwindHF/Auto-BUAA-icw)：财务查询协议参考
- [sml2h3/ddddocr](https://github.com/sml2h3/ddddocr)：验证码识别模型

完整列表见[第三方声明](THIRD_PARTY_NOTICES.md)。

## 免责声明与许可

- **非官方定位**：UBAA 由学生开发者独立制作和维护，是开源第三方工具，与北京航空航天大学官方无任何从属、合作或利益关系。课表、成绩、考勤、预约及通知结果均以学校官方系统为准。
- **数据直连与隐私边界**：所有校园业务请求均由用户设备直连学校官方系统或学校 WebVPN，不经第三方服务器中转；UBAA 服务端不收集、不存储任何用户的学号原文、密码、登录凭证、课表、成绩等个人校园数据，本机缓存可随时手动清除。
- **考勤与合规使用**：UBAA 不提供任何“一键签到”“远程签到”、自动抢课或绕过学校认证与考勤核验的功能。应用内的签到二维码功能仅限本人在规定上课时间、身处授课教室内时使用；如在非上课时间或未到场情况下违规使用，由此引发的一切考勤异常及纪律后果均由使用者自行承担。
- **维护校园系统秩序**：本应用仅在用户主动操作时发起常规访问，不提供批量爬取、高频刷接口等可能影响校内服务稳定性的功能。请在遵守法律法规及校规校纪的前提下合规使用。
- **开源透明与配合整改**：本项目代码完全开源、公开可审计。如学校相关部门或老师对本项目的功能有任何异议或整改建议，欢迎随时联系维护者，我们将第一时间配合调整或下线相关功能。

上游 UBAA 的 [MIT 许可声明](docs/licenses/ubaa-upstream-MIT.txt)依原文保留。Premium 适用本页的[许可与对应源码](#许可与对应源码)说明。
