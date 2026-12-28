//! 航财通仅支持直连。付款码仅向当前账号的展示页交付图片。
use super::{
    client::{BridgeClient, BridgeError},
    mirrors::{CampusCardPayCode, CampusCardPayment, CampusCardTrades},
};

impl BridgeClient {
    /// 获取本人校园卡付款码。图片仅供前台即时显示。
    ///
    /// # Errors
    /// 账号、卡片归属或付款码无法核对。
    pub async fn campus_card_pay_code(&self) -> Result<CampusCardPayCode, BridgeError> {
        self.current_client()?
            .campus_card_pay_code()
            .await
            .map(|r| r.data)
            .map_err(BridgeError::from_routed)
    }

    /// 分页读取本人的近期校园卡流水。
    ///
    /// # Errors
    /// 账号不可用、查询范围无效或流水无法核对。
    pub async fn campus_card_trades(
        &self,
        days: u32,
        page: u32,
    ) -> Result<CampusCardTrades, BridgeError> {
        self.current_client()?
            .campus_card_trades(days, page)
            .await
            .map(|r| r.data)
            .map_err(BridgeError::from_routed)
    }

    /// 读取本人校园卡余额，单位为分。
    ///
    /// # Errors
    /// 账号不可用或余额无法核对。
    pub async fn campus_card_balance(&self) -> Result<u32, BridgeError> {
        self.current_client()?
            .campus_card_balance()
            .await
            .map(|r| r.data)
            .map_err(BridgeError::from_routed)
    }

    /// 读取本人已绑定的钱包银行代码。
    ///
    /// # Errors
    /// 账号不可用或钱包信息无法核对。
    pub async fn campus_card_wallets(&self) -> Result<Vec<String>, BridgeError> {
        self.current_client()?
            .campus_card_wallets()
            .await
            .map(|r| r.data)
            .map_err(BridgeError::from_routed)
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
            .map(|r| r.data)
            .map_err(BridgeError::from_routed)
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
        let invalid = client.campus_card_trades(7, 0).await.unwrap_err();
        assert_eq!(invalid.code, BridgeErrorCode::InvalidInput);
        let error = client
            .campus_card_recharge(0, "icbc".into())
            .await
            .unwrap_err();
        assert_eq!(error.code, BridgeErrorCode::InvalidInput);
        assert!(error.resolved_route.is_none());
        client.dispose().await.unwrap();
        assert_eq!(
            client.campus_card_pay_code().await.unwrap_err().code,
            BridgeErrorCode::ClientDisposed
        );
        assert_eq!(
            client.campus_card_wallets().await.unwrap_err().code,
            BridgeErrorCode::ClientDisposed
        );
    }
}
