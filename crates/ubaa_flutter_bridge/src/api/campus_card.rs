//! 航财通仅支持直连。只公开本人余额、银行代码和已核对的付款状态。
use super::{
    client::{BridgeClient, BridgeError},
    mirrors::{CampusCardPayment, ConnectionMode},
};

fn direct_error(error: ubaa_core::facade::UbaaError) -> BridgeError {
    BridgeError::from_core(error, Some(ConnectionMode::Direct))
}

impl BridgeClient {
    /// 读取本人校园卡余额，单位为分。
    ///
    /// # Errors
    /// 账号不可用或余额无法核对。
    pub async fn campus_card_balance(&self) -> Result<u32, BridgeError> {
        self.current_client()?
            .campus_card_balance()
            .await
            .map_err(direct_error)
    }

    /// 读取本人已绑定的钱包银行代码。
    ///
    /// # Errors
    /// 账号不可用或钱包信息无法核对。
    pub async fn campus_card_wallets(&self) -> Result<Vec<String>, BridgeError> {
        self.current_client()?
            .campus_card_wallets()
            .await
            .map_err(direct_error)
    }

    /// 提交一次用户确认的充值。金额单位为分。
    ///
    /// # Errors
    /// 输入无效、钱包不可用或交易失败。结果不明返回 `OutcomeUnknown`，禁止自动重发。
    pub async fn campus_card_recharge(
        &self,
        cents: u32,
        wallet: String,
    ) -> Result<CampusCardPayment, BridgeError> {
        self.current_client()?
            .campus_card_recharge(cents, &wallet)
            .await
            .map_err(direct_error)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::api::client::BridgeErrorCode;

    #[tokio::test]
    async fn campus_card_rejects_invalid_payment_and_revoked_reads() {
        let dir = ubaa_test_support::test_temp_dir("bridge-campus-card").unwrap();
        let client = BridgeClient::open(dir.to_string_lossy().into_owned()).unwrap();
        let error = client
            .campus_card_recharge(0, "icbc".into())
            .await
            .unwrap_err();
        assert_eq!(error.code, BridgeErrorCode::InvalidInput);
        assert_eq!(error.resolved_route, Some(ConnectionMode::Direct));
        client.dispose().await.unwrap();
        assert_eq!(
            client.campus_card_wallets().await.unwrap_err().code,
            BridgeErrorCode::ClientDisposed
        );
    }
}
