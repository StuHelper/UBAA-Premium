use super::{BillOutcome, Order, bill_outcome, order_response, yuan_cents};
use serde_json::json;

#[test]
fn amounts_are_exact_and_invalid_precision_is_rejected() {
    assert_eq!(yuan_cents("0.1"), Some(10));
    assert_eq!(yuan_cents("100.01"), Some(10_001));
    assert_eq!(yuan_cents("42949672.95"), Some(u32::MAX));
    assert_eq!(yuan_cents("0.00"), Some(0));
    for raw in ["", "1.", "-0", "+1", "0.001", "1e2", "42949672.96"] {
        assert_eq!(yuan_cents(raw), None);
    }
}

#[test]
fn only_explicit_old_order_conflict_can_trigger_replacement() {
    assert!(matches!(
        order_response(&json!({"type":406,"sub_type":4_060_003})),
        Ok(Order::ReplaceOld)
    ));
    assert!(order_response(&json!({"type":406,"sub_type":4_060_002})).is_err());
    assert!(order_response(&json!({"type":500,"sub_type":4_060_003})).is_err());
    assert!(
        order_response(&json!({"type":200,"success":true,"data":{
            "cashierUrl":"https://cashier.cc-pay.cn.example.invalid/cashier?id=fixture"
        }}))
        .is_err()
    );
}

#[test]
fn payment_requires_matching_bill_transaction_amount_and_product() {
    let mut response = json!({"id":"bill","itemId":"other-id","transactionId":"transaction",
        "money":"0.10","fromType":"campus_card_fee","status":"2",
        "note":{"feeInfo":{"paymentItemId":"item"}}});
    assert_eq!(
        bill_outcome(&response, "bill", "item", "transaction", 10),
        Ok(BillOutcome::Syncing)
    );
    response["status"] = json!("1");
    assert_eq!(
        bill_outcome(&response, "bill", "item", "transaction", 10),
        Ok(BillOutcome::Paid)
    );
    assert!(bill_outcome(&response, "bill", "item", "another-order", 10).is_err());
    assert!(bill_outcome(&response, "bill", "item", "transaction", 100).is_err());
    assert!(bill_outcome(&response, "bill", "other-id", "transaction", 10).is_err());
    assert!(bill_outcome(&response, "other", "item", "transaction", 10).is_err());
}
