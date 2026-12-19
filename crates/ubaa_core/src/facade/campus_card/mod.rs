//! 校园卡充值的宿主合同。仅在 Direct 复用已有学校会话。

use crate::domain::ConnectionMode;
use crate::error::{Result, UbaaError};
use crate::features::campus_card::{self as wire, BillOutcome};
use crate::runtime::ClientRuntime;

use super::{UbaaClient, routing::read_with_fallback, types::Operation};

#[derive(Clone, Copy)]
pub enum CampusCardPayment {
    Paid,
    Syncing,
}

impl UbaaClient {
    async fn campus_card_route(&self) -> Result<crate::connection::RouteResolution> {
        let route = self
            .resolve_operation(Operation::CampusCard)
            .await
            .map_err(|e| e.error)?;
        if route.mode != ConnectionMode::Direct {
            return Err(UbaaError::business_unavailable("校园卡充值仅支持直连"));
        }
        Ok(route)
    }

    async fn campus_card_session(&self) -> Result<ClientRuntime> {
        let parent = self.runtime_for(ConnectionMode::Direct);
        parent.ensure_primary_client()?;
        parent.ensure_session_revision()?;
        parent.check_authentication_scope()?;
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

    /// 读取本人已绑定的有效钱包银行代码。
    ///
    /// # Errors
    /// 账号不可用、请求失败或钱包信息无法核对。
    pub async fn campus_card_wallets(&self) -> Result<Vec<String>> {
        let route = self.campus_card_route().await?;
        let (_, result) = read_with_fallback!(self, route, Operation::CampusCard => {
            let mut runtime = self.campus_card_session().await?;
            wire::bound_wallets(&mut runtime).await
        });
        result
    }

    /// 读取航财通校园卡余额，单位为分。
    ///
    /// # Errors
    /// 账号不可用、请求失败或余额无法核对。
    pub async fn campus_card_balance(&self) -> Result<u32> {
        let route = self.campus_card_route().await?;
        let (_, result) = read_with_fallback!(self, route, Operation::CampusCard => {
            let mut runtime = self.campus_card_session().await?;
            wire::balance(&mut runtime).await
        });
        result
    }

    /// 提交一次已确认的校园卡充值。
    ///
    /// # Errors
    /// 输入无效、会话过期、订单冲突或交易无法核对。
    pub async fn campus_card_recharge(
        &self,
        cents: u32,
        wallet: &str,
    ) -> Result<CampusCardPayment> {
        if cents == 0
            || wallet.is_empty()
            || wallet.len() > 128
            || !wallet
                .bytes()
                .all(|b| b.is_ascii_alphanumeric() || matches!(b, b'-' | b'_'))
        {
            return Err(UbaaError::invalid_input("充值金额或数币钱包无效"));
        }
        // 不排队执行重复点击，写入全程不进入只读恢复或路线回退。
        let _payment = self
            .campus_card_payment
            .try_lock()
            .map_err(|_| UbaaError::business_unavailable("正在处理上一笔校园卡充值"))?;
        let route = self.campus_card_route().await?;
        self.ensure_route_owner(route.mode).await?;
        let mut runtime = self.campus_card_session().await?;
        let item = wire::item(&mut runtime).await?;
        match wire::recharge(&mut runtime, &item, cents, wallet).await? {
            BillOutcome::Paid => Ok(CampusCardPayment::Paid),
            BillOutcome::Syncing => Ok(CampusCardPayment::Syncing),
            BillOutcome::Pending | BillOutcome::Closed => {
                unreachable!("未支付订单不会作为成功返回")
            }
        }
    }
}

#[cfg(all(test, feature = "test-contract"))]
mod tests;
