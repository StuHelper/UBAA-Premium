# 校园卡充值与付款码

本页供开发者核对航财通（`cc-pay.cn`）的校园卡充值、[付款码与交易流水](#2026-12-29-校园卡付款码与交易流水)协议。

## 当前规则

首页低余额提示沿用[门户校园账户指标](campus.md#逐操作协议)的路线。充值页通过航财通读取本人余额和钱包，Pass、Mall 和 Cashier 三个主机均只走 Direct。即使门户选择 WebVPN，校园卡操作也只恢复当前账号的 Direct SSO 会话。显式固定 WebVPN 的诊断客户端不能执行这些操作。

Premium 有两个充值入口。充值页需要在确认框中核对金额和钱包。首页快捷充值仅在用户保存快捷设置后启用，按钮标明金额，点击即按预设钱包付款，不再弹窗。设置时会提示扣款及关闭旧单的条件。只有本次在线取得的北京校园卡余额低于阈值才显示此按钮，余额过期、更新中、读取失败或识别为杭州时均不显示。低余额本身不触发扣款。

Android 11 及以上设备可在「校园卡 → 充值 → 支付设置」按账号开启强生物验证。设备支持且当前账号尚未选择时，从首页付款按钮、校园服务或余额提醒打开校园卡，都会先在原页面弹出引导。选择「暂不开启」或通过系统验证开启保护，保存成功后才进入校园卡。关闭弹窗、取消验证或保存失败时留在原页面，下次进入时再次引导。

总开关默认关闭。开启后默认保护充值和付款码。关闭「出示付款码前验证」需要系统验证，重新开启总开关时恢复默认保护。首页快捷充值跳过验证的选项独立控制，默认关闭。更改验证开关也需验证。启用后，修改快捷充值金额时先编辑，完成输入并通过验证后才保存。默认钱包、提醒金额和首页快捷充值总开关无需验证，关闭首页快捷充值时清除跳过验证偏好。取消、失败或无法读取设置时不发起充值，验证通过后才写入本次待核对标记。其他平台不接入生物验证。

充值金额以分传入 Core。建单前核对当前学工号、充值项目和所选钱包。建单与扣款分别通过单发通道提交，只有明确的旧订单冲突允许再提交一次 `choice=close-old`。成功以同一商城订单的支付状态为准。收银台返回 `wait_payer_pay` 时才允许进入扣款步骤。返回 `success` 时，在核对同一交易、金额、项目和回链后只查商城订单，不再请求扣款。收银台与商城状态矛盾或无法确认时返回 `OutcomeUnknown`。待同步或结果未知时，用户须先在航财通交费记录中核对原单。

## 逐操作协议（2026-11-13）

冻结旧版 `1f4b8f8412272b6a423d4ad92b396e3db721e6f3` 和 buaa-api `a63712fa2ae0a6c8066197063ddee98e3a6b5b81` 都没有航财通、钱包、充值或订单协议。下表各业务操作九列对两个冻结来源均不适用。通用 CAS 对照旧版 `LocalConnectionAuth.kt`、`CasParser.kt`、`CasParserTest.kt`，及 buaa-api `src/api/sso/auth.rs`、`src/store/{cookies,cred}.rs`，支付功能复用 Core 的学校会话，不保存或提交密码。

证据来自当时的 Direct 浏览器操作、商城和收银台脚本及脱敏只读响应。Pass 指 `https://pass.cc-pay.cn`，Mall 指 `https://mall.cc-pay.cn`，Cashier 指 `https://cashier.cc-pay.cn`。普通商城请求接受 JSON 并附 `t`。收银台脚本使用 `version: v2`、JSON Accept 和 `_t==<毫秒>`。未见额外加密或签名。仅认可固定 HTTPS 来源与明确的跳转目的，禁止自动跟随支付跳转。

| 操作 | CAS/service | 跳转/最终 URL | Cookie、会话 | 方法和参数 | 头/正文 | 加密/签名 | DTO | 并发/缓存/重试 | 错误与产品含义 |
|---|---|---|---|---|---|---|---|---|---|
| 商城会话 | SSO `/login`，service=`https://pass.cc-pay.cn/login` | CAS 回调接收 ticket；浏览器最终落在 Mall `/`，未记录已认证请求的中间状态。Pass 登录地址也可能返回 HTML 外壳 | 复用 UBAA Direct SSO，业务 Cookie 用隔离容器并按域匹配 | GET | 导航，无正文 | 既有 SSO | 以随后的受保护 JSON 请求判定认证，HTML 本身不作为成功依据 | 有限跳转、单账号 | 业务失效不等于全局退出 |
| 充值项目 | 商城会话 | Mall `/api/payment_items` | 商城 | GET `pageSize=-1` | 商城 JSON | 无 | `type=200,success=true,data.data[]`，按 `code=buaa_campus_card_recharge` 和 `isActive=true` 取唯一有效 `id` | 在线动态取 ID | 没有有效项目时不写入 |
| 本人身份 | 同上 | Mall `/api/bill/note/feeInfo` | 商城 | GET `fromType=campus_card_fee` | 商城 JSON | 无 | `data.realName,stuNo` 字符串；仅用于本人订单 | 每次写入前读取 | 缺失或账号不匹配时停止 |
| 充值页余额 | 同上 | Pass `/api/campus_card/balance` | 航财通账户会话 | GET `stuNo=<当前已认证学工号>` | JSON Accept、`t` 时间戳 | 无 | `data.balance` 为元的十进制字符串；金额外的字段不跨出 Core | 进入或刷新充值页、付款后读取；首页刷新不访问此接口 | 失败显示未知，不用零值或门户缓存代替 |
| 已绑钱包设置 | 同上 | Pass `/api/bound_ec_tokens` | 航财通账户会话 | GET，无业务参数 | JSON Accept、`t` 时间戳 | 无 | `data[]` 中的 `nickName` 是账户页显示用银行代码，只投影 `isDeleted=false` 记录的该字段 | 页面按需读取；设置只保存选定银行代码 | 空数组表示无绑定，其他字段不保留 |
| 支付资格 | 同上 | Cashier `/api/pay_ways` | 收银台 | GET `payScene=`、`goodsId=<充值项目 id>`；实测无订单号可读 | 收银台 JSON | 无 | `data.ecCode` 银行代码数组；`data.normal` 中 `name=ecpay_token` 的字符串 `id` | 建单前校验所选钱包仍可用 | 不自动换钱包 |
| 建单与冲突 | 同上 | Mall `/api/payment` → `data.cashierUrl`（Cashier `/cashier?id=…`） | 商城 | POST JSON `targetId=mall_id,targetType=mall,money,itemId,feeInfo,fromType=campus_card_fee,choice=""`；`feeInfo` 是 `{stuNo,realName}` 的 JSON 字符串 | JSON UTF-8，金额以元的十进制 JSON 数字发送 | 无 | `type=200` 表示可前往收银台；`type=406,sub_type=4060003` 为旧单仍开着；`4060002` 为其他订单冲突 | 用户发起后最多一次 `choice=close-old`；其它情况不重放 | 不关闭其它订单；超时或意外响应先查交费记录 |
| 核对交易 | 同上 | Cashier `/transaction` | 收银台 | GET `id` | 收银台 JSON | 无 | `data.id,goodsId,money,currency,status,targetOrderId,returnUrl`；实测 `wait_payer_pay` 与 `success`，币种 `CNY`；回链为 Mall `/transaction_result?billId=…` | 扣款前核对交易，写后允许只读回读 | 商品、金额、状态不符时不扣款 |
| 数币扣款 | 同上 | Cashier `/transaction/pay` | 收银台 | GET `id,payWayId,phoneNumber=,ecCode`；虽为 GET，属于写入 | 收银台 JSON | 无 | 前端见 `success` 后开始核对商城结果 | 串行、单次、禁止传输或应用自动重放 | 响应不明确先回读同一单；状态仍不明时提示核对 |
| 支付结果 | 同上 | Mall `/api/check_pay_result/by_sys` | 商城 | GET `billId` | 商城 JSON | 无 | `data.id,note.feeInfo.paymentItemId,transactionId,money,fromType,status`；`1` 成功、`2` 已支付待同步、`0` 未支付、`3` 已关闭 | 有界只读回查，核对同一订单 | 状态 2 单独呈现；不得用余额涨幅推断付款结果 |

原始记录中，用户本人在收银台确认了一笔 0.10 元，Mall 显示支付成功。两个 1 元测试中的第二次建单复现 `4060003` 对应的冲突弹窗，未扣款。用户确认 UBAA 在这类冲突中选“关闭旧订单，创建新订单”。这些浏览器记录没有验证 UBAA 发出的真实写请求和 WebVPN 下的航财通链路。

## 专项记录

### 2026-12-29 校园卡付款码与交易流水

**使用现有 Direct CAS 会话即可查询本人校园卡、获取付款码和读取交易流水。** [Core 的校园卡门面](../../../crates/ubaa_core/src/facade/campus_card/mod.rs)复用[航财通登录流程](../../../crates/ubaa_core/src/features/campus_card/mod.rs)，无需微信小程序登录或抓包中的 Cookie。每次操作使用独立的业务 Cookie 容器。本次未实际消费。航财通按既有规则仅支持直连，未走 WebVPN。

#### 入口与请求

下表的编号来自 Android 微信小程序的 Reqable 抓包，截至 `#759`。Pass 指 `https://pass.cc-pay.cn`，Mall 指 `https://mall.cc-pay.cn`。除 CAS 导航外，表中请求均未观察到重定向。

小程序请求带 `Content-Type: application/json` 和独立的 `charset: utf-8` 请求头，GET 无正文。卡列表和取码的 CAS 实测也使用这两个请求头。下列小程序请求均未附加充值页面使用的 `t` 参数。

| 操作 | 认证入口与会话 | 方法、主机与路径 | 请求参数与编码 | 成功响应 | 错误与验证范围 |
|---|---|---|---|---|---|
| CAS 登录 | 仅复制学校 SSO 所需的 Cookie 到隔离容器 | GET `https://sso.buaa.edu.cn/login` | 查询参数 `service=https://pass.cc-pay.cn/login`。Pass `/login` 接收 CAS `ticket`，后续跳转检查沿用上文商城会话规则 | 以随后卡列表返回本人记录确认业务会话 | 登录页返回 HTTP 200 不足以确认取码权限。操作结束后丢弃航财通 Cookie |
| 微信小程序登录 | `#183`、`#706` 请求未带 Cookie，响应设置 Cookie，后续请求带 Cookie | GET Pass `/api/wx_user/info` | 查询参数 `loginCode` | `data.openId`、`data.sessionId` 为字符串。响应还含个人资料 | 仅观察小程序。Cookie 值已遮蔽，无法确认其与 `sessionId` 的对应关系 |
| 本人卡列表 | CAS 实测和小程序 `#184` | GET Pass `/api/campus_cards` | 无查询参数 | `data.data[]` 每项的 `schoolName`、`stuNo`、`cardNo`、`stuName`、`sfId` 均为字符串 | CAS 实测仅接受与已核实学工号匹配的唯一一项。无匹配或匹配不唯一时停止 |
| 获取付款码 | 沿用核对卡列表的同一会话 | POST Pass `/api/campus_card/pay_code` | 无查询参数。UTF-8 JSON 正文见下文 | `data.paycode`、`data.code_img`、`data.balance` 均为字符串 | `#703` 返回 HTTP 200、`success=false`、`type=401`，未返回付款码 |
| 交易流水 | CAS 实测和小程序 `#752`，携带 Cookie | GET Mall `/api/campus_card/trades` | 查询参数 `stuNo`、`minTsCreation`、`maxTsCreation`、`tradeType=all`、`pageSize=5`、`pageNum` 从 1 开始 | `data.data[]` 每项的 `date`、`merName`、`txName` 为字符串，`amount`、`balance` 为整数分 | `count` 可能为 0 且有记录。按下文规则判断能否继续查询 |
| 小程序余额 | 小程序 `#755`，携带 Cookie | GET Pass `/api/campus_card/balance` | 仅查询参数 `stuNo` | `data` 中的 `balance`、`unclaimedAmount`、`status`、`statusText` 均为字符串 | 仅观察到一次。充值页的带时间戳请求仍按上文处理 |

小程序成功响应均为 HTTP 200、`success=true`、`type=200`。卡列表与流水的分页字段 `data.count`、`data.pageSize`、`data.pageNum` 均为数值。样本未见额外的请求签名或加密参数。除取码外，未观察到上述查询的定时轮询或失败重试，无法据此确定缓存期限和并发限制。

#### 取码正文与二维码

取码正文的五个值都是字符串。`idserial` 和 `devcode` 均取本人卡记录中的 `stuNo`，保留原字符串。`appcode` 和 `schoolcode` 为本次北航样本值。请求中的 `type` 是空字符串，响应顶层的 `type` 是数值状态码。

```json
{
  "idserial": "<本人 stuNo>",
  "devcode": "<本人 stuNo>",
  "appcode": "3",
  "schoolcode": "10051",
  "type": ""
}
```

`code_img` 是以 `data:image/png;base64,` 开头的 PNG 数据 URI。实测二维码承载 122 字节的二进制数据，逐字节转为大写十六进制后恰好等于 244 个字符的 `paycode`。展示时可直接使用原图。核对时用 `rqrr::Grid::decode_to` 读取字节，等解码成功后再比较。`Grid::decode()` 会尝试转换为 UTF-8 文本，本次保存的样本在这一步返回 `EncodingError`。

- **小程序抓包。** 48 次取码请求中 47 次业务成功。对截至 `#738` 的 38 组成功响应使用 ZXing-C++ 逐组解码，全部与同一响应的 `paycode` 一致。
- **Direct CAS 实测。** 同一会话在北京时间 06:32:38、06:32:53、06:33:08 各取码一次。三张图片均为 500 × 500 像素、版本 7 的二维码。每个 `paycode` 只与同次响应的二维码匹配，三次码值互不相同。

#### 金额与流水分页

- **金额单位。** 取码响应的 `balance` 是以分为单位的数字字符串。小程序 `#750`、`#757` 的值与 `#752` 最新一笔流水的 `balance` 相同，均等于 `#755` 独立余额接口返回的元数乘 100。Direct 实测也确认流水余额与独立余额换算结果一致。样本中相邻两笔的余额差绝对值与较新一笔的 `amount` 绝对值一致。展示金额保留上游符号，交易类型取 `txName`，不根据符号推断收支。`merName` 可为空字符串。
- **时间范围。** 小程序样本查询连续 7 个北京时间自然日。Core 按含今天的近 7、30 或 90 天查询，起止时刻分别取首日 00:00:00.000 和末日 23:59:59.999，转为以 `Z` 结尾、带毫秒的 UTC 时间字符串。三种范围均已通过 Direct CAS 读取。流水的 `date` 按上游 `YYYY-MM-DD HH:mm:ss` 原样显示。
- **分页。** Direct 实测近 7 天第一页 4 条、第二页为空，近 90 天前两页各 5 条且内容不同。这些响应的 `count` 均为 0。Core 校验 `pageNum` 和 `pageSize`，本页满 5 条时允许继续请求，少于 5 条时结束。加载更多时若跨过北京时间午夜，改为读取新日期范围的第一页。追加空页或加载更多失败时保留已显示的记录。没有可用的流水 ID，不按同一时间或金额去重。

#### 刷新与支付状态

小程序持续展示付款码时约每 15 秒取码一次。仅凭刷新间隔无法确定付款码有效期或旧码失效时间。

小程序 `#703` 返回业务状态 `type=401` 后，依次出现微信登录 `#706` 和成功取码 `#707`。CAS 实测未遇到该错误。应用遇到航财通业务 401 时提示手动重试，不要求退出学校账号。验证程序串行取码，每次只发送一次，未自动重放请求。

小程序抓包只出现一次交易流水查询和一次余额查询，未发现独立的支付状态轮询。另一个站点 `m.icw.buaa.edu.cn` 的校园卡网页约每 3 秒调用一次 `/card/virtualcard/queryOrderStatus`，该接口属于网页流程。尚无证据表明航财通小程序会在消费成功后立即刷新付款码。要确认触发条件，需核对实际消费前后的请求顺序和业务响应。

首页付款码按钮、校园服务和页签切换共用同一取码入口。支付设置未读完或读取失败时不取码。启用付款码验证时，每次进入或从后台返回都先调用系统验证。取消、失败或验证能力不可用时保持锁定。同一次展示期间刷新无需重复验证。

付款码页可见时取码，成功后约 15 秒自动刷新，也可手动刷新。同一账号的页面串行取码，重开页面不复用上次请求的结果。自动刷新失败后清除旧码，等待手动重试。切换页面、进入后台或账号变化时清码停刷，迟到结果不再展示。取码时间为收到响应时的设备时间。付款码和流水均不写入持久缓存。

付款码、二维码图片及解码字节均按支付凭据处理。协议记录、日志和诊断不得包含这些内容、登录材料或个人资料。

### 2026-12-29 充值开放时段

北京时间 04:00:27，经授权使用测试账号直连读取商城 `/api/payment_items`。唯一启用的校园卡充值项目在 `dailyOpenPeriod` 中返回一个时段，起点为 `04:00:00:000`，终点为 `23:00:00:000`。这是当次配置，尚未验证是否包含两个端点。本次仅做只读查询，未建单或付款。

### 2026-12-28 迁移到 Premium 2.4.0

移植沿用旧版 Premium 的航财通实现和本页逐操作记录。

- 每次操作单独复制学校 SSO 所需的 Cookie，航财通 Cookie 随操作结束丢弃。业务认证失败保留学校主会话。脱敏诊断遮蔽学工号、余额、钱包、订单标识和支付链接。
- 同一客户端的并发充值直接拒绝。首个写请求发送前可由 `CommandExecutor` 恢复主会话。子运行时把整笔操作的发送状态传回执行器，防止建单后因认证失效重放。扣款虽使用 GET，也只发送一次。
- 扣款后只读核对同一笔订单，首次立即查询，仅在未支付或短暂网络错误时继续，最多查询三次。订单身份不符、认证失效或最终仍无法核对时返回不可重试的 `OutcomeUnknown`。支付成功、待同步或结果未知时使门户账户指标缓存失效。
- [合成协议测试](../../../crates/ubaa_core/src/features/campus_card/tests.rs)和[客户端测试](../../../crates/ubaa_core/src/facade/campus_card/tests.rs)覆盖金额、账号、路由、Cookie、冲突、写入中断和核对结果。

### 付款保护与诊断复核

沿用上表已观察到的两种收银台状态和商城回执。合成测试覆盖已支付时跳过扣款、商城与交易不符、临时服务错误后只读核对，以及 HTTP 403、429 与异常响应的安全诊断。通用网页工具不得访问三个支付主机，也不得跟随跳转进入这些地址。

付款前按账号写入待核对标记。标记不含交易号和付款参数。付款中途重连仍须等待原请求结束，重启后若标记尚在，须明确核对后才能再次付款。完整报告的遮蔽范围见[本地诊断手册](../../runbooks/local-diagnostics.md)。

维护者已在 Android 手动验证过迁移版充值，未记录当时的门户连接路线。本次修复使用合成数据，尚未用真实账号验证。获授权后可分别在直连环境和门户走 WebVPN 的环境核对首页提示、余额与钱包。航财通请求均须直连。每笔真实充值另需维护者明确授权具体操作、目标、路线与时间。
