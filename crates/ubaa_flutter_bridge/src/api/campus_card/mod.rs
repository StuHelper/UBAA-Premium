//! 校园卡充值的宿主投影。

use crate::api::client::{BridgeClient, BridgeConnectionMode, BridgeError, catch_panic};
use ubaa_core::facade::campus_card::CampusCardPayment;

pub enum BridgeCampusCardPayment {
    Paid,
    Syncing,
    NeedsReview,
}

impl BridgeClient {
    /// 读取航财通校园卡余额，单位为分。
    ///
    /// # Errors
    /// 账号不可用、请求失败或余额无法核对。
    pub async fn campus_card_balance(&self) -> Result<u32, BridgeError> {
        let client = self.current_client()?;
        catch_panic(async move { client.campus_card_balance().await.map_err(direct_error) }).await
    }

    /// 读取本人已绑定的有效钱包银行代码。
    ///
    /// # Errors
    /// 账号不可用、请求失败或钱包信息无法核对。
    pub async fn campus_card_wallets(&self) -> Result<Vec<String>, BridgeError> {
        let client = self.current_client()?;
        catch_panic(async move { client.campus_card_wallets().await.map_err(direct_error) }).await
    }

    /// 提交一次已确认的校园卡充值。
    ///
    /// # Errors
    /// 输入无效、会话过期、订单冲突或交易无法核对。
    pub async fn campus_card_recharge(
        &self,
        cents: u32,
        wallet: String,
    ) -> Result<BridgeCampusCardPayment, BridgeError> {
        let client = self.current_client()?;
        catch_panic(
            async move { payment_result(client.campus_card_recharge(cents, &wallet).await) },
        )
        .await
    }
}

fn payment_result(
    result: Result<CampusCardPayment, ubaa_core::facade::UbaaError>,
) -> Result<BridgeCampusCardPayment, BridgeError> {
    // 普通写入通用映射将未知结果折叠为上游不可用。充值必须保留手动核对语义。
    match result {
        Ok(CampusCardPayment::Paid) => Ok(BridgeCampusCardPayment::Paid),
        Ok(CampusCardPayment::Syncing) => Ok(BridgeCampusCardPayment::Syncing),
        Err(error) if error.code == ubaa_core::facade::ErrorCode::OutcomeUnknown => {
            Ok(BridgeCampusCardPayment::NeedsReview)
        }
        Err(error) => Err(direct_error(error)),
    }
}

fn direct_error(error: ubaa_core::facade::UbaaError) -> BridgeError {
    BridgeError::from_core(error, Some(BridgeConnectionMode::Direct))
}

#[cfg(test)]
mod tests;
