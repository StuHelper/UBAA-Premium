//! 航财通校园卡余额、付款码、交易流水与充值。业务 Cookie 仅在单次操作内有效。

use crate::auth::tree::SubsystemKind;
use crate::cache::CacheQuery;
use crate::domain::ConnectionMode;
pub use crate::domain::{CampusCardPayCode, CampusCardPayment, CampusCardTrade, CampusCardTrades};
use crate::error::{ErrorCode, ErrorKind, Result, UbaaError};
use crate::features::campus_card as wire;
use crate::runtime::ClientRuntime;

use super::command_executor::{WriteCacheEffect, WriteCommandSpec};
use super::{
    AccountFence, UbaaClient,
    routing::{read_with_fallback, routed_error},
    types::{Operation, RoutedError, RoutedResult},
};

async fn session(parent: &ClientRuntime) -> Result<ClientRuntime> {
    parent.check_authentication_scope()?;
    parent.ensure_session_revision()?;
    if !parent.has_local_session() || parent.account_name().is_none() {
        return Err(wire::auth_required());
    }
    let mut runtime = parent.fork_with_cookie_filter(|cookie| {
        matches!(
            cookie.domain.trim_start_matches('.'),
            "sso.buaa.edu.cn" | "buaa.edu.cn"
        )
    });
    wire::login(&mut runtime).await?;
    Ok(runtime)
}

// 航财通拒绝了本次业务会话。下次手动请求会重新走 CAS，不要求退出学校账号。
fn card_session_error(mut failure: RoutedError) -> RoutedError {
    let error = &mut failure.error;
    if error.is_business_authentication() {
        error.code = ErrorCode::BusinessUnavailable;
        error.kind = ErrorKind::Upstream;
        error.message = "航财通会话已失效，请重新获取".into();
        failure.error = failure
            .error
            .with_diagnostic("authentication", "campus_card_session_expired");
    }
    failure
}

impl UbaaClient {
    async fn campus_card_read<T>(
        &self,
        read: impl AsyncFn(ClientRuntime) -> Result<T>,
    ) -> RoutedResult<T> {
        let scope = self.account_fence();
        let route = self.resolve_operation(Operation::CampusCard).await?;
        if route.resolution.mode != ConnectionMode::Direct {
            return Err(routed_error(
                UbaaError::business_unavailable("航财通校园卡仅支持直连")
                    .with_diagnostic("route", "pinned_route_mismatch"),
                route.resolution,
            ));
        }
        let (route, result) = read_with_fallback!(self, route, {
            AccountFence::check_delivery(scope.as_ref())?;
            let runtime = session(&self.runtime_for(route.mode)).await?;
            read(runtime).await
        });
        AccountFence::check_delivery(scope.as_ref()).map_err(|e| routed_error(e, route))?;
        self.finish_routed(route, result)
    }

    /// 读取本人已绑定的有效钱包银行代码。
    ///
    /// # Errors
    /// 账号不可用、请求失败或钱包信息无法核对。
    pub async fn campus_card_wallets(&self) -> RoutedResult<Vec<String>> {
        self.campus_card_read(wire::bound_wallets).await
    }

    /// 读取航财通校园卡余额，单位为分。
    ///
    /// # Errors
    /// 账号不可用、请求失败或余额无法核对。
    pub async fn campus_card_balance(&self) -> RoutedResult<u32> {
        self.campus_card_read(wire::balance).await
    }

    /// 核对本人卡后单次获取付款码，不缓存或自动重发。
    ///
    /// # Errors
    /// 会话无效、无法唯一确定本人卡、请求失败或付款码响应异常。
    pub async fn campus_card_pay_code(&self) -> RoutedResult<CampusCardPayCode> {
        let scope = self.account_fence();
        let prepared = self
            .campus_card_read(wire::prepare_pay_code)
            .await
            .map_err(card_session_error)?;
        // 只有登录和查卡允许恢复主会话。取码必须在 read_with_fallback! 之外单发。
        let result = wire::pay_code(prepared.data).await;
        AccountFence::check_delivery(scope.as_ref())
            .map_err(|e| routed_error(e, prepared.resolution))?;
        self.finish_routed(prepared.resolution, result)
            .map_err(card_session_error)
    }

    /// 查询含今天在内最近 7、30 或 90 个北京时间自然日的流水，每页 5 笔。
    ///
    /// # Errors
    /// 查询天数不支持、页码小于 1、账号不可用、请求失败或流水无法核对。
    pub async fn campus_card_trades(&self, days: u32, page: u32) -> RoutedResult<CampusCardTrades> {
        if !matches!(days, 7 | 30 | 90) || page == 0 {
            return Err(RoutedError::unresolved(
                UbaaError::invalid_input("请选择近 7、30 或 90 天，页码从 1 开始")
                    .with_diagnostic("preflight", "invalid_trade_query"),
            ));
        }
        self.campus_card_read(move |runtime| wire::trades(runtime, days, page))
            .await
            .map_err(card_session_error)
    }

    /// 提交一次已确认的校园卡充值。
    ///
    /// # Errors
    /// 输入无效、会话过期、订单冲突或交易无法核对。
    pub async fn campus_card_recharge(
        &self,
        cents: u32,
        wallet: &str,
    ) -> RoutedResult<CampusCardPayment> {
        if cents == 0 || !wire::valid_identifier(wallet) {
            return Err(RoutedError::unresolved(
                UbaaError::invalid_input("充值金额或数币钱包无效")
                    .with_diagnostic("preflight", "invalid_payment_input"),
            ));
        }
        // 重复点击直接拒绝，不能排队执行第二笔。
        let _payment = self
            .auth_tree
            .subsystem_gate(SubsystemKind::CampusCard)
            .try_lock()
            .ok_or_else(|| {
                RoutedError::unresolved(
                    UbaaError::new(
                        ErrorCode::BusinessUnavailable,
                        crate::error::ErrorKind::Upstream,
                        false,
                        "正在处理上一笔校园卡充值",
                    )
                    .with_diagnostic("preflight", "payment_in_progress"),
                )
            })?;
        let scope = self.account_fence();
        let owner = self
            .expected_route_owner()
            .or_else(|| self.direct_state.account_name());
        self.execute_command_write_classified(
            WriteCommandSpec {
                target: Operation::CampusCard,
                subsystem: None,
                impacts: vec![],
                extra_queries: vec![CacheQuery::CampusMetrics],
                singleflight_domains: &[],
                resource_name: "campus",
            },
            Some(ConnectionMode::Direct),
            |parent| {
                let wallet = wallet.to_owned();
                let scope = scope.clone();
                let owner = owner.clone();
                Box::pin(async move {
                    AccountFence::check_delivery(scope.as_ref())?;
                    if owner.as_ref().is_some_and(|expected| {
                        parent.shared.verified_owner_matches(expected) == Some(false)
                    }) {
                        return Err(wire::account_mismatch());
                    }
                    let mut runtime = session(parent).await?;
                    let result = wire::recharge(&mut runtime, cents, &wallet).await;
                    // fork 只共享会话。即使后续验单失败，执行器也必须看到已经发送的建单或扣款。
                    parent.ctx.non_idempotent_boundary_crossed |= runtime.has_sent_write();
                    result
                })
            },
            |result, _| match result {
                Ok(_) => WriteCacheEffect::Invalidate,
                Err(e) if e.code == ErrorCode::OutcomeUnknown => WriteCacheEffect::Reconcile,
                Err(_) => WriteCacheEffect::Preserve,
            },
        )
        .await
    }
}

#[cfg(all(test, feature = "test-support"))]
mod tests;
