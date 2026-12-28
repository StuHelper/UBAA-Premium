use std::time::{Duration, UNIX_EPOCH};

use serde_json::{Value, json};
use ubaa_test_support::{TestTempDir, test_temp_dir};

use super::*;
use crate::domain::ReadonlyFeature;
use crate::facade::testing::{
    ExpectedRequest, FileSessionStore, HttpMethod, HttpRequest, HttpResponse, HttpTransport,
    MockTransport, PanicTransport, TestProbe, set_test_clock,
};
use crate::facade::{CoreEvent, NetworkState};

mod card;

const SSO: &str = "https://sso.buaa.edu.cn/login?service=https%3A%2F%2Fpass.cc-pay.cn%2Flogin";
const CALLBACK: &str = "https://pass.cc-pay.cn/login?ticket=ST-fixture";
const BALANCE: &str =
    "https://pass.cc-pay.cn/api/campus_card/balance?t=1700000000000&stuNo=fixture-account";
const WALLETS: &str = "https://pass.cc-pay.cn/api/bound_ec_tokens?t=1700000000000";
const PAY_CODE: &str = "https://pass.cc-pay.cn/api/campus_card/pay_code";
const ITEMS: &str = "https://mall.cc-pay.cn/api/payment_items?t=1700000000000&pageSize=-1";
const FEE: &str =
    "https://mall.cc-pay.cn/api/bill/note/feeInfo?t=1700000000000&fromType=campus_card_fee";
const WAYS: &str =
    "https://cashier.cc-pay.cn/api/pay_ways?_t=%3D1700000000000&payScene=&goodsId=item";
const CREATE: &str = "https://mall.cc-pay.cn/api/payment?t=1700000000000";
const CHECKOUT: &str = "https://cashier.cc-pay.cn/transaction?_t=%3D1700000000000&id=transaction";
const PAY: &str = "https://cashier.cc-pay.cn/transaction/pay?_t=%3D1700000000000&id=transaction&payWayId=token-channel&phoneNumber=&ecCode=icbc";
const BILL: &str = "https://mall.cc-pay.cn/api/check_pay_result/by_sys?t=1700000000000&billId=bill";

fn setup(transport: impl HttpTransport + 'static) -> (TestTempDir, UbaaClient) {
    let root = test_temp_dir("campus_card").unwrap();
    let client = UbaaClient::with_routing(
        transport,
        PanicTransport,
        FileSessionStore::new(&root).unwrap(),
        None,
        TestProbe::Fixed(NetworkState::OffCampus),
    )
    .unwrap();
    set_test_clock(&client, UNIX_EPOCH + Duration::from_secs(1_700_000_000));
    let mut rt = client.runtime_for(ConnectionMode::Direct);
    rt.set_scoped_cookie("sso=school; Path=/; Secure", SSO)
        .unwrap();
    rt.refresh_authentication(&mut || {}).unwrap();
    rt.confirm_route_identity(&crate::domain::UserProfile {
        school_id: Some("fixture-account".into()),
        username: Some("fixture-login".into()),
        ..Default::default()
    });
    client.remember_account_username("fixture-login");
    (root, client)
}

fn redirect(location: &str) -> ExpectedRequest {
    let mut reply = HttpResponse::new(302, SSO, vec![]);
    reply
        .headers
        .insert("location".into(), vec![location.to_owned()]);
    ExpectedRequest::new(HttpMethod::Get, SSO, reply)
}

fn login() -> [ExpectedRequest; 2] {
    let mut pass = HttpResponse::new(200, CALLBACK, b"synthetic HTML shell".to_vec());
    pass.headers.insert(
        "Set-Cookie".into(),
        vec!["card=isolated; Domain=cc-pay.cn; Path=/; Secure".into()],
    );
    [
        redirect(CALLBACK),
        ExpectedRequest::new(HttpMethod::Get, CALLBACK, pass),
    ]
}

fn response(url: &str, data: &Value) -> ExpectedRequest {
    let method = if matches!(url, CREATE | PAY_CODE) {
        HttpMethod::Post
    } else {
        HttpMethod::Get
    };
    ExpectedRequest::new(
        method,
        url,
        HttpResponse::new(200, url, data.to_string().into_bytes()),
    )
}

fn success(url: &str, data: &Value) -> ExpectedRequest {
    response(url, &json!({"type":200,"success":true,"data":data}))
}

fn preflight() -> Vec<ExpectedRequest> {
    let mut steps = login().to_vec();
    steps.extend([
        success(
            ITEMS,
            &json!({"data":[{"code":"buaa_campus_card_recharge","isActive":true,"id":"item"}]}),
        ),
        success(
            FEE,
            &json!({"stuNo":"fixture-account","realName":"Fixture"}),
        ),
        success(
            WAYS,
            &json!({"normal":[{"name":"ecpay_token","id":"token-channel"}],"ecCode":["icbc"]}),
        ),
    ]);
    steps
}

fn created() -> ExpectedRequest {
    success(
        CREATE,
        &json!({"cashierUrl":"https://cashier.cc-pay.cn/cashier?id=transaction"}),
    )
}

fn checkout(money: &str) -> ExpectedRequest {
    checkout_with_status(money, "wait_payer_pay")
}

fn checkout_with_status(money: &str, status: &str) -> ExpectedRequest {
    success(
        CHECKOUT,
        &json!({"id":"transaction","goodsId":"item","money":money,"currency":"CNY",
        "status":status,"targetOrderId":"bill",
        "returnUrl":"https://mall.cc-pay.cn/transaction_result?billId=bill"}),
    )
}

fn bill(status: &str) -> ExpectedRequest {
    success(
        BILL,
        &json!({"id":"bill","transactionId":"transaction","money":"0.1","fromType":"campus_card_fee",
        "status":status,"note":{"feeInfo":{"paymentItemId":"item"}}}),
    )
}

#[tokio::test]
async fn campus_card_remains_direct_when_portal_prefers_webvpn() {
    let (_root, client) = setup(PanicTransport);
    client.routing.record_webvpn_fallback("it.buaa.edu.cn");
    for (operation, mode) in [
        (Operation::CampusCard, ConnectionMode::Direct),
        (
            Operation::Feature(ReadonlyFeature::Portal),
            ConnectionMode::WebVpn,
        ),
    ] {
        let route = client.resolve_recovery_operation(operation).await.unwrap();
        assert_eq!(route.mode, mode);
    }
    crate::facade::testing::set_route_pin(&client, Some(ConnectionMode::WebVpn));
    let blocked = client.campus_card_wallets().await.unwrap_err();
    assert_eq!(blocked.resolution.unwrap().mode, ConnectionMode::WebVpn);
    assert!(client.campus_card_pay_code().await.is_err());
    assert!(client.campus_card_trades(7, 1).await.is_err());
    assert!(client.campus_card_recharge(10, "icbc").await.is_err());
    crate::facade::testing::set_route_pin(&client, None);
    client.direct_state.clear_memory();
    let failure = client.campus_card_recharge(10, "icbc").await.unwrap_err();
    assert_eq!(failure.error.code, ErrorCode::AuthenticationRequired);
}

#[tokio::test]
async fn reads_isolate_cookies_and_return_only_balance_and_active_wallet_codes() {
    let mut steps = login().to_vec();
    steps.push(success(
        BALANCE,
        &json!({"balance":"28.06","unclaimedAmount":"3.1"}),
    ));
    steps.extend(login());
    steps.push(success(
        WALLETS,
        &json!([
            {"nickName":"icbc","isDeleted":false,"id":"fixture-only"},
            {"nickName":"ccb","isDeleted":true},
            {"nickName":"icbc","isDeleted":false}
        ]),
    ));
    let mock = MockTransport::new(steps);
    let (_root, client) = setup(mock.clone());
    let mut parent = client.runtime_for(ConnectionMode::Direct);
    parent
        .set_scoped_cookie("card=stale; Domain=cc-pay.cn; Path=/; Secure", CALLBACK)
        .unwrap();
    assert_eq!(client.campus_card_balance().await.unwrap().data, 2806);
    assert_eq!(client.campus_card_wallets().await.unwrap().data, ["icbc"]);
    mock.assert_exhausted().unwrap();
    for calls in mock.requests().unwrap().as_chunks::<3>().0 {
        assert_eq!(calls[0].headers["Cookie"], "sso=school");
        assert!(!calls[1].headers.contains_key("Cookie"));
        assert_eq!(calls[2].headers["Cookie"], "card=isolated");
    }
    assert_eq!(
        parent.cookie_value("card", CALLBACK).unwrap().as_deref(),
        Some("stale")
    );
}

#[tokio::test]
async fn invalid_redirect_and_expired_business_session_stop_at_the_expected_host() {
    let mut steps = vec![redirect(
        "https://pass.cc-pay.cn.example.invalid/login?ticket=ST-fixture",
    )];
    steps.extend(login());
    steps.push(response(WALLETS, &json!({"type":401,"success":false})));
    let mock = MockTransport::new(steps);
    let (_root, client) = setup(mock.clone());
    assert_eq!(
        client.campus_card_wallets().await.unwrap_err().error.code,
        ErrorCode::UpstreamChanged
    );
    let error = client.campus_card_wallets().await.unwrap_err();
    assert!(error.error.is_business_authentication());
    assert_eq!(mock.requests().unwrap().len(), 4);
    assert_eq!(client.active_routes(), [ConnectionMode::Direct]);
}

#[tokio::test]
async fn rejects_bad_input_and_duplicate_payments_before_requests() {
    let (_root, client) = setup(PanicTransport);
    for (cents, wallet) in [(0, "icbc"), (1, ""), (1, "invalid&wallet")] {
        assert_eq!(
            client
                .campus_card_recharge(cents, wallet)
                .await
                .unwrap_err()
                .error
                .code,
            ErrorCode::InvalidInput
        );
    }
    let _busy = client
        .auth_tree
        .subsystem_gate(SubsystemKind::CampusCard)
        .lock()
        .await;
    let failure = client
        .clone_shared_handle()
        .campus_card_recharge(10, "icbc")
        .await
        .unwrap_err();
    assert_eq!(failure.error.code, ErrorCode::BusinessUnavailable);
    assert!(failure.resolution.is_none());
}

#[tokio::test]
async fn mismatched_identity_or_wallet_stops_before_creating_an_order() {
    let mut steps = preflight();
    steps.truncate(3);
    steps.push(success(FEE, &json!({"stuNo":"other","realName":"Fixture"})));
    steps.extend(preflight());
    let mock = MockTransport::new(steps);
    let (_root, client) = setup(mock.clone());
    assert!(
        client
            .campus_card_recharge(10, "icbc")
            .await
            .unwrap_err()
            .error
            .is_identity_mismatch()
    );
    assert_eq!(
        client
            .campus_card_recharge(10, "ccb")
            .await
            .unwrap_err()
            .error
            .code,
        ErrorCode::BusinessUnavailable
    );
    mock.assert_exhausted().unwrap();
    assert_eq!(mock.write_requests().unwrap().len(), 0);
}

#[tokio::test]
async fn only_explicit_old_order_conflict_allows_one_replacement() {
    let mut steps = preflight();
    steps.extend([
        response(CREATE, &json!({"type":406,"sub_type":4_060_003})),
        created(),
        checkout("0.10"),
        response(PAY, &json!({"type":401})),
        bill("2"),
    ]);
    let mock = MockTransport::new(steps);
    let (_root, client) = setup(mock.clone());
    let mut events = client.subscribe_events();
    assert_eq!(
        client.campus_card_recharge(10, "icbc").await.unwrap().data,
        CampusCardPayment::Syncing
    );
    assert!(
        matches!(events.try_recv(), Some(CoreEvent::ResourceUpdated { resource, .. }) if resource == "campus")
    );
    mock.assert_exhausted().unwrap();
    let writes = mock.write_requests().unwrap();
    assert_eq!(writes.len(), 3);
    for (request, choice) in writes.iter().zip(["", "close-old"]) {
        assert_eq!(request.url, CREATE);
        let body: Value = serde_json::from_slice(&request.body).unwrap();
        assert_eq!(body["choice"], choice);
        assert_eq!(body["money"].as_number().unwrap().to_string(), "0.10");
        assert_eq!(body["itemId"], "item");
        let identity: Value = serde_json::from_str(body["feeInfo"].as_str().unwrap()).unwrap();
        assert_eq!(
            identity,
            json!({"stuNo":"fixture-account","realName":"Fixture"})
        );
    }
    assert_eq!(writes[2].url, PAY);
    assert_eq!(writes[2].method, HttpMethod::Get);
    assert_eq!(writes[2].headers["version"], "v2");
    assert_eq!(writes[2].headers["Cookie"], "card=isolated");
}

#[tokio::test]
async fn repeated_conflict_other_conflict_and_wrong_amount_never_reach_payment() {
    let conflict = response(CREATE, &json!({"type":406,"sub_type":4_060_003}));
    for (extra, writes) in [
        (vec![conflict.clone(), conflict], 2),
        (
            vec![response(CREATE, &json!({"type":406,"sub_type":4_060_002}))],
            1,
        ),
        (vec![created(), checkout("0.11")], 1),
    ] {
        let mut steps = preflight();
        steps.extend(extra);
        let expected = steps.len();
        let mock = MockTransport::new(steps);
        let (_root, client) = setup(mock.clone());
        assert_eq!(
            client
                .campus_card_recharge(10, "icbc")
                .await
                .unwrap_err()
                .error
                .code,
            ErrorCode::BusinessUnavailable
        );
        assert_eq!(mock.requests().unwrap().len(), expected);
        assert_eq!(mock.write_requests().unwrap().len(), writes);
    }
}

enum Interruption {
    LostResponse,
    AuthenticationBeforeDelivery,
    AuthenticationAfterDelivery,
    RevokeAfterDelivery(AccountFence),
}

struct Interrupted {
    mock: MockTransport,
    at: &'static str,
    interruption: Interruption,
}

#[async_trait::async_trait]
impl HttpTransport for Interrupted {
    async fn execute(&self, request: HttpRequest) -> Result<HttpResponse> {
        let revoke = request.url == self.at;
        let reply = self.mock.execute(request).await?;
        if revoke && let Interruption::RevokeAfterDelivery(scope) = &self.interruption {
            scope.revoke();
        }
        Ok(reply)
    }

    async fn execute_write_checked(
        &self,
        request: HttpRequest,
        permit: &crate::ports::WritePermit<'_>,
    ) -> Result<HttpResponse> {
        if request.url != self.at {
            return self.mock.execute_write_checked(request, permit).await;
        }
        if matches!(
            self.interruption,
            Interruption::AuthenticationBeforeDelivery
        ) {
            return Err(UbaaError::authentication_required("合成写前认证失败"));
        }
        let reply = self.mock.execute_write_checked(request, permit).await?;
        if matches!(self.interruption, Interruption::AuthenticationAfterDelivery) {
            return Err(UbaaError::authentication_required("合成写后认证失败"));
        }
        if let Interruption::RevokeAfterDelivery(scope) = &self.interruption {
            scope.revoke();
            return Ok(reply);
        }
        Err(UbaaError::new(
            ErrorCode::Timeout,
            crate::error::ErrorKind::Network,
            true,
            "合成写后超时",
        ))
    }
}

#[tokio::test]
async fn sent_order_blocks_reauthentication_even_when_charge_was_not_sent() {
    let mut steps = preflight();
    steps.extend([created(), checkout("0.1")]);
    let expected = steps.len();
    let mock = MockTransport::new(steps);
    let (_root, client) = setup(Interrupted {
        mock: mock.clone(),
        at: PAY,
        interruption: Interruption::AuthenticationBeforeDelivery,
    });
    let error = client
        .campus_card_recharge(10, "icbc")
        .await
        .unwrap_err()
        .error;
    assert_eq!(error.code, ErrorCode::AuthenticationRequired);
    assert_eq!(
        mock.requests().unwrap().len(),
        expected,
        "建单后不得重新验票"
    );
    assert_eq!(mock.write_requests().unwrap().len(), 1);
}

#[tokio::test]
async fn lost_create_or_authentication_failure_after_create_never_replays() {
    for (at, extra) in [
        (CREATE, vec![created()]),
        (
            PAY,
            vec![created(), response(CHECKOUT, &json!({"type":401}))],
        ),
    ] {
        let mut steps = preflight();
        steps.extend(extra);
        let expected = steps.len();
        let mock = MockTransport::new(steps);
        let (_root, client) = setup(Interrupted {
            mock: mock.clone(),
            at,
            interruption: Interruption::LostResponse,
        });
        let error = client
            .campus_card_recharge(10, "icbc")
            .await
            .unwrap_err()
            .error;
        assert_eq!(error.code, ErrorCode::OutcomeUnknown);
        assert!(!error.retryable);
        assert_eq!(mock.requests().unwrap().len(), expected);
        assert_eq!(mock.write_requests().unwrap().len(), 1);
    }
}

#[tokio::test]
async fn lost_get_charge_response_allows_only_readback_of_the_same_order() {
    for (reply, expected) in [
        (bill("1"), Ok(CampusCardPayment::Paid)),
        (
            response(BILL, &json!({"type":401})),
            Err(ErrorCode::OutcomeUnknown),
        ),
    ] {
        let mut steps = preflight();
        steps.extend([
            created(),
            checkout("0.10"),
            response(PAY, &json!({})),
            reply,
        ]);
        let count = steps.len();
        let mock = MockTransport::new(steps);
        let (_root, client) = setup(Interrupted {
            mock: mock.clone(),
            at: PAY,
            interruption: Interruption::LostResponse,
        });
        assert_eq!(
            client
                .campus_card_recharge(10, "icbc")
                .await
                .map(|r| r.data)
                .map_err(|e| e.error.code),
            expected
        );
        assert_eq!(mock.requests().unwrap().len(), count);
        assert_eq!(mock.write_requests().unwrap().len(), 2);
    }
}

#[tokio::test]
async fn revoking_the_account_after_create_prevents_charge_and_replay() {
    let scope = AccountFence::new(1);
    let mut steps = preflight();
    steps.push(created());
    let count = steps.len();
    let mock = MockTransport::new(steps);
    let (_root, client) = setup(Interrupted {
        mock: mock.clone(),
        at: CREATE,
        interruption: Interruption::RevokeAfterDelivery(scope.clone()),
    });
    client.bind_account_fence_with_diagnostics(Some(scope), Some("fixture-account".into()));
    let error = client
        .campus_card_recharge(10, "icbc")
        .await
        .unwrap_err()
        .error;
    assert_eq!(error.code, ErrorCode::OutcomeUnknown);
    assert_eq!(mock.requests().unwrap().len(), count);
    assert_eq!(mock.write_requests().unwrap().len(), 1);
}

#[tokio::test]
async fn pending_order_exhausts_only_bounded_readbacks_and_requests_refresh() {
    let mut steps = preflight();
    steps.extend([
        created(),
        checkout("0.10"),
        success(PAY, &json!({})),
        bill("0"),
        bill("0"),
        bill("0"),
    ]);
    let count = steps.len();
    let mock = MockTransport::new(steps);
    let (_root, client) = setup(mock.clone());
    let mut events = client.subscribe_events();
    let error = client
        .campus_card_recharge(10, "icbc")
        .await
        .unwrap_err()
        .error;
    assert_eq!(error.code, ErrorCode::OutcomeUnknown);
    assert!(!error.retryable);
    mock.assert_exhausted().unwrap();
    assert_eq!(mock.requests().unwrap().len(), count);
    assert_eq!(mock.write_requests().unwrap().len(), 2);
    assert!(
        matches!(events.try_recv(), Some(CoreEvent::ResourceNeedsRefresh { resource, .. }) if resource == "campus")
    );
}

#[tokio::test]
async fn unknown_payment_retains_safe_response_diagnostics() {
    let mut steps = preflight();
    let body = br#"{"type":200,"data":{"cashierUrl":"private-checkout""#;
    steps.push(ExpectedRequest::new(
        HttpMethod::Post,
        CREATE,
        HttpResponse::new(502, CREATE, body.to_vec()),
    ));
    let mock = MockTransport::new(steps);
    let (_root, client) = setup(mock.clone());
    let error = client
        .campus_card_recharge(10, "icbc")
        .await
        .unwrap_err()
        .error;
    assert_eq!(error.code, ErrorCode::OutcomeUnknown);
    assert!(!error.retryable);
    let diagnostic = error.diagnostic();
    assert_eq!(diagnostic.status, Some(502));
    assert_eq!(diagnostic.response_bytes, Some(body.len() as u64));
    assert!(diagnostic.json_line.is_some());
    assert!(!diagnostic.to_json().unwrap().contains("private-"));
    assert_eq!(mock.write_requests().unwrap().len(), 1);
}

#[tokio::test]
async fn unknown_order_preserves_code_types_without_replaying_or_exporting_payment_details() {
    for (status, main, sub, kind, sub_kind) in [
        (200, json!(406), json!("4060003"), "number", "string"),
        (406, json!("406"), json!(4_060_003), "string", "number"),
    ] {
        let body = json!({
            "type":main, "sub_type":sub, "message":"private-message",
            "data":{"cashierUrl":"private-checkout"}
        });
        let mut steps = preflight();
        steps.push(ExpectedRequest::new(
            HttpMethod::Post,
            CREATE,
            HttpResponse::new(status, CREATE, body.to_string().into_bytes()),
        ));
        let mock = MockTransport::new(steps);
        let (_root, client) = setup(mock.clone());
        let error = client
            .campus_card_recharge(10, "icbc")
            .await
            .unwrap_err()
            .error;
        assert_eq!(error.code, ErrorCode::OutcomeUnknown);
        assert!(!error.retryable);
        assert_eq!(mock.write_requests().unwrap().len(), 1);
        let text = error.diagnostic().to_json().unwrap();
        assert!(!text.contains("private-"));
        let report = crate::error::ErrorDiagnostic::from_json(&text).unwrap();
        assert_eq!(report.status, Some(status));
        assert_eq!(report.upstream_code, Some(406));
        assert_eq!(report.json_types["type"], kind);
        assert_eq!(report.json_types["sub_type"], sub_kind);
        assert_eq!(report.upstream_sub_code, Some(4_060_003));
        assert!(!report.is_valid_for_telemetry());
    }
}

#[tokio::test]
async fn paid_checkout_only_reads_matching_bill_and_never_charges_again() {
    for (readback, expected) in [
        (bill("1"), Ok(CampusCardPayment::Paid)),
        (bill("2"), Ok(CampusCardPayment::Syncing)),
        (bill("3"), Err(ErrorCode::OutcomeUnknown)),
        (
            response(BILL, &json!({"type":401})),
            Err(ErrorCode::OutcomeUnknown),
        ),
        (
            success(BILL, &json!({"id":"wrong-bill","status":"1"})),
            Err(ErrorCode::OutcomeUnknown),
        ),
    ] {
        let mut steps = preflight();
        steps.extend([created(), checkout_with_status("0.10", "success"), readback]);
        let mock = MockTransport::new(steps);
        let (_root, client) = setup(mock.clone());
        let result = client.campus_card_recharge(10, "icbc").await;
        assert_eq!(result.map(|v| v.data).map_err(|e| e.error.code), expected);
        mock.assert_exhausted().unwrap();
        assert_eq!(mock.write_requests().unwrap().len(), 1);
    }
}

#[tokio::test]
async fn temporary_readback_failure_can_only_repeat_the_read() {
    let mut steps = preflight();
    steps.extend([
        created(),
        checkout("0.10"),
        success(PAY, &json!({})),
        ExpectedRequest::new(
            HttpMethod::Get,
            BILL,
            HttpResponse::new(503, BILL, b"busy".to_vec()),
        ),
        bill("1"),
    ]);
    let mock = MockTransport::new(steps);
    let (_root, client) = setup(mock.clone());
    assert_eq!(
        client.campus_card_recharge(10, "icbc").await.unwrap().data,
        CampusCardPayment::Paid
    );
    mock.assert_exhausted().unwrap();
    assert_eq!(mock.write_requests().unwrap().len(), 2);
}

#[tokio::test]
async fn card_failures_report_actual_route_and_safe_reason() {
    for (status, body, code, reason) in [
        (200, "{", ErrorCode::ParseError, "json_invalid"),
        (
            403,
            "private-details",
            ErrorCode::PermissionDenied,
            "http_forbidden",
        ),
        (
            429,
            "private-details",
            ErrorCode::UpstreamUnavailable,
            "http_rate_limited",
        ),
        (
            200,
            r#"{"type":200,"success":true,"data":{"balance":"private-balance"}}"#,
            ErrorCode::UpstreamChanged,
            "balance_amount_invalid",
        ),
    ] {
        let mut steps = login().to_vec();
        steps.push(ExpectedRequest::new(
            HttpMethod::Get,
            BALANCE,
            HttpResponse::new(status, BALANCE, body.as_bytes().to_vec()),
        ));
        let mock = MockTransport::new(steps);
        let (_root, client) = setup(mock.clone());
        let failure = client.campus_card_balance().await.unwrap_err();
        assert_eq!(failure.resolution.unwrap().mode, ConnectionMode::Direct);
        assert_eq!(failure.error.code, code);
        let diagnostic = failure.error.diagnostic();
        assert_eq!(diagnostic.reason.as_deref(), Some(reason));
        assert_eq!(diagnostic.status, Some(status));
        assert!(!diagnostic.to_json().unwrap().contains("private-"));
        mock.assert_exhausted().unwrap();
    }
}

#[tokio::test]
async fn malformed_identity_and_payment_eligibility_are_not_user_errors() {
    let mut steps = preflight();
    steps.truncate(3);
    steps.push(success(FEE, &json!({"stuNo":"  ","realName":"Fixture"})));
    let mut invalid_codes = preflight();
    invalid_codes.pop();
    invalid_codes.push(success(WAYS, &json!({"normal":[],"ecCode":null})));
    steps.extend(invalid_codes);
    let mock = MockTransport::new(steps);
    let (_root, client) = setup(mock.clone());
    for reason in ["student_number_invalid", "eccode_expected_array_got_null"] {
        let error = client
            .campus_card_recharge(10, "icbc")
            .await
            .unwrap_err()
            .error;
        assert_eq!(error.code, ErrorCode::UpstreamChanged);
        assert_eq!(error.diagnostic().reason.as_deref(), Some(reason));
        assert!(!error.is_identity_mismatch());
    }
    mock.assert_exhausted().unwrap();
    assert_eq!(mock.write_requests().unwrap().len(), 0);
}

#[tokio::test]
async fn pending_readbacks_retain_the_original_payment_failure() {
    let mut steps = preflight();
    steps.extend([
        created(),
        checkout("0.10"),
        ExpectedRequest::new(
            HttpMethod::Get,
            PAY,
            HttpResponse::new(502, PAY, b"private-detail".to_vec()),
        ),
        bill("0"),
        bill("0"),
        bill("0"),
    ]);
    let mock = MockTransport::new(steps);
    let (_root, client) = setup(mock.clone());
    let error = client
        .campus_card_recharge(10, "icbc")
        .await
        .unwrap_err()
        .error;
    assert_eq!(error.code, ErrorCode::OutcomeUnknown);
    assert!(!error.retryable);
    assert_eq!(error.diagnostic().status, Some(502));
    assert_eq!(
        error.diagnostic().reason.as_deref(),
        Some("http_server_error")
    );
    assert!(
        !error
            .diagnostic()
            .to_json()
            .unwrap()
            .contains("private-detail")
    );
    mock.assert_exhausted().unwrap();
    assert_eq!(mock.write_requests().unwrap().len(), 2);
}
