use super::*;
use crate::api::client::BridgeErrorCode;
use ubaa_core::facade::UbaaError;

#[test]
fn campus_card_retains_unknown_payment_for_manual_review() {
    let result = payment_result(Err(UbaaError::outcome_unknown("合成结果待核对")));
    assert!(matches!(result, Ok(BridgeCampusCardPayment::NeedsReview)));
    let failure = payment_result(Err(UbaaError::invalid_input("合成金额错误")))
        .err()
        .unwrap();
    assert_eq!(failure.code, BridgeErrorCode::InvalidInput);
    assert_eq!(failure.resolved_route, Some(BridgeConnectionMode::Direct));
}

#[tokio::test]
async fn campus_card_rejects_invalid_input_and_disposed_client_offline() {
    let dir = ubaa_test_support::test_temp_dir("ubaa_flutter_bridge_campus_card").unwrap();
    let client = BridgeClient::open(dir.to_string_lossy().into_owned()).unwrap();
    let invalid = client
        .campus_card_recharge(0, "icbc".into())
        .await
        .err()
        .unwrap();
    assert_eq!(invalid.code, BridgeErrorCode::InvalidInput);
    assert!(client.dispose().await.is_ok());
    assert_eq!(
        client.campus_card_wallets().await.err().unwrap().code,
        BridgeErrorCode::ClientDisposed
    );
}
