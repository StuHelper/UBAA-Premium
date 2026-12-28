# 校园卡充值

本页供维护校园卡充值的开发者核对航财通协议、请求边界和付款回执。

## 当前规则

首页低余额提示沿用[门户校园账户指标](campus.md#逐操作协议)的路线。充值页通过航财通读取本人余额和钱包，Pass、Mall 和 Cashier 三个主机均只走 Direct。即使门户选择 WebVPN，校园卡操作也只恢复当前账号的 Direct SSO 会话。显式固定 WebVPN 的诊断客户端不能执行这些操作。

Premium 有两个付款入口。充值页需要在确认框中核对金额和钱包。首页快捷充值仅在用户保存快捷设置后启用，按钮标明金额，点击即按预设钱包付款，不再弹窗。设置时会提示扣款及关闭旧单的条件。只有本次在线取得的北京校园卡余额低于阈值才显示此按钮，余额过期、更新中、读取失败或识别为杭州时均不显示。低余额本身不触发扣款。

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
