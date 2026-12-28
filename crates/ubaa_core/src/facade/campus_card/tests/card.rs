use base64::{Engine as _, engine::general_purpose::STANDARD};

use super::*;

const CARDS: &str = "https://pass.cc-pay.cn/api/campus_cards";
const TRADES: &str = "https://mall.cc-pay.cn/api/campus_card/trades?stuNo=fixture-account&minTsCreation=2023-11-08T16%3A00%3A00.000Z&maxTsCreation=2023-11-15T15%3A59%3A59.999Z&tradeType=all&pageSize=5&pageNum=1";

fn verified_card() -> Vec<ExpectedRequest> {
    let mut steps = login().to_vec();
    steps.push(success(
        CARDS,
        &json!({"data":[
            {"stuNo":"another","stuName":"Another"},
            {"stuNo":"fixture-account","stuName":"Fixture Name","cardNo":"private-card"}
        ]}),
    ));
    steps
}

fn code_response(png: &[u8], balance: &str) -> ExpectedRequest {
    success(
        PAY_CODE,
        &json!({
            "balance": balance, "paycode": "private-value",
            "code_img": format!("data:image/png;base64,{}", STANDARD.encode(png)),
        }),
    )
}

fn fixture_png() -> Vec<u8> {
    let mut png = std::io::Cursor::new(Vec::new());
    image::DynamicImage::new_luma8(8, 8)
        .write_to(&mut png, image::ImageFormat::Png)
        .unwrap();
    png.into_inner()
}

fn check_headers(request: &HttpRequest) {
    assert_eq!(request.headers["Cookie"], "card=isolated");
    assert_eq!(request.headers["Content-Type"], "application/json");
    assert_eq!(request.headers["charset"], "utf-8");
    if request.method == HttpMethod::Get {
        assert_eq!(request.body.len(), 0);
    }
}

#[tokio::test]
async fn pay_code_uses_only_the_matching_card_and_a_new_session_on_each_call() {
    let png = fixture_png();
    let mut steps = Vec::new();
    for balance in ["2806", "0"] {
        steps.extend(verified_card());
        steps.push(code_response(&png, balance));
    }
    let mock = MockTransport::new(steps);
    let (_root, client) = setup(mock.clone());
    client.routing.record_webvpn_fallback("it.buaa.edu.cn");
    set_test_clock(
        &client,
        UNIX_EPOCH + Duration::from_millis(1_700_000_000_321),
    );
    for balance in [2806, 0] {
        let reply = client.campus_card_pay_code().await.unwrap();
        assert_eq!(reply.resolution.mode, ConnectionMode::Direct);
        let code = reply.data;
        assert_eq!(code.student_id, "fixture-account");
        assert_eq!(code.name, "Fixture Name");
        assert_eq!(code.image_png, png);
        assert_eq!(code.balance_cents, balance);
        assert_eq!(code.fetched_at, 1_700_000_000_321);
        let debug = format!("{code:?}");
        for sensitive in ["fixture-account", "Fixture Name", "2806", "137, 80, 78, 71"] {
            assert!(!debug.contains(sensitive));
        }
    }
    mock.assert_exhausted().unwrap();
    assert_eq!(mock.write_requests().unwrap().len(), 2);
    for calls in mock.requests().unwrap().as_chunks::<4>().0 {
        assert!(!calls[1].headers.contains_key("Cookie"));
        check_headers(&calls[2]);
        check_headers(&calls[3]);
        let body: Value = serde_json::from_slice(&calls[3].body).unwrap();
        assert_eq!(
            body,
            json!({
                "idserial":"fixture-account", "devcode":"fixture-account", "appcode":"3",
                "schoolcode":"10051", "type":""
            })
        );
    }
    let mut parent = client.runtime_for(ConnectionMode::Direct);
    assert!(parent.cookie_value("card", PAY_CODE).unwrap().is_none());
}

#[tokio::test]
async fn refuses_missing_ambiguous_or_incomplete_cards_before_post() {
    let own = json!({"stuNo":"fixture-account","stuName":"Fixture"});
    for rows in [
        json!([]),
        json!([{"stuNo":"different","stuName":"Other"}]),
        json!([own, own]),
        json!([own, {"stuNo":null}]),
        json!([{"stuNo":"fixture-account","stuName":"  "}]),
    ] {
        let mut steps = login().to_vec();
        steps.push(success(CARDS, &json!({"data":rows})));
        let mock = MockTransport::new(steps);
        let (_root, client) = setup(mock.clone());
        let error = client.campus_card_pay_code().await.unwrap_err().error;
        assert!(error.is_identity_mismatch() || error.code == ErrorCode::UpstreamChanged);
        assert_eq!(mock.requests().unwrap().len(), 3);
        assert_eq!(mock.write_requests().unwrap().len(), 0);
        assert_eq!(client.active_routes(), [ConnectionMode::Direct]);
    }
}

#[tokio::test]
async fn lost_pay_code_responses_never_trigger_reauthentication_or_replay() {
    for (interruption, expected) in [
        (
            Interruption::AuthenticationAfterDelivery,
            ErrorCode::AuthenticationRequired,
        ),
        (Interruption::LostResponse, ErrorCode::Timeout),
    ] {
        let mut steps = verified_card();
        steps.push(code_response(&fixture_png(), "2806"));
        let mock = MockTransport::new(steps);
        let (_root, client) = setup(Interrupted {
            mock: mock.clone(),
            at: PAY_CODE,
            interruption,
        });
        let error = client.campus_card_pay_code().await.unwrap_err().error;
        assert_eq!(error.code, expected);
        assert!(!error.retryable);
        assert_eq!(mock.requests().unwrap().len(), 4);
        assert_eq!(mock.write_requests().unwrap().len(), 1);
    }
}

#[tokio::test]
async fn rejected_pass_callback_is_local_to_card_and_never_sends_a_code_request() {
    for payment in [true, false] {
        let mock = MockTransport::new([
            redirect(CALLBACK),
            ExpectedRequest::new(
                HttpMethod::Get,
                CALLBACK,
                HttpResponse::new(401, CALLBACK, vec![]),
            ),
        ]);
        let (_root, client) = setup(mock.clone());
        let error = if payment {
            client.campus_card_pay_code().await.unwrap_err().error
        } else {
            client.campus_card_trades(7, 1).await.unwrap_err().error
        };
        assert_eq!(error.code, ErrorCode::BusinessUnavailable);
        assert_eq!(
            error.diagnostic().reason.as_deref(),
            Some("campus_card_session_expired")
        );
        assert_eq!(client.active_routes(), [ConnectionMode::Direct]);
        assert_eq!(mock.write_requests().unwrap().len(), 0);
        mock.assert_exhausted().unwrap();
    }
}

#[tokio::test]
async fn invalid_or_expired_code_responses_fail_without_leaking_the_body_or_reauthenticating() {
    for (reply, code) in [
        (
            response(PAY_CODE, &json!({"type":401,"success":false})),
            ErrorCode::BusinessUnavailable,
        ),
        (
            code_response(b"private-image", "0"),
            ErrorCode::UpstreamChanged,
        ),
        (
            code_response(&fixture_png(), "28.06"),
            ErrorCode::UpstreamChanged,
        ),
        (
            ExpectedRequest::new(
                HttpMethod::Post,
                PAY_CODE,
                HttpResponse::new(503, PAY_CODE, b"private-details".to_vec()),
            ),
            ErrorCode::UpstreamUnavailable,
        ),
    ] {
        let mut steps = verified_card();
        steps.push(reply);
        let mock = MockTransport::new(steps);
        let (_root, client) = setup(mock.clone());
        let error = client.campus_card_pay_code().await.unwrap_err().error;
        assert_eq!(error.code, code);
        if code == ErrorCode::BusinessUnavailable {
            assert_eq!(
                error.diagnostic().reason.as_deref(),
                Some("campus_card_session_expired")
            );
        }
        assert!(!error.permits_primary_reauth());
        assert!(!error.retryable);
        assert!(!error.diagnostic().to_json().unwrap().contains("private-"));
        assert_eq!(mock.requests().unwrap().len(), 4);
        assert_eq!(mock.write_requests().unwrap().len(), 1);
        assert_eq!(client.active_routes(), [ConnectionMode::Direct]);
    }
}

fn trade_page(page: u32, rows: &[Value]) -> Value {
    json!({"count":0, "pageNum":page, "pageSize":5, "data":rows})
}

#[tokio::test]
async fn trades_use_verified_school_id_beijing_days_and_requested_page_even_when_count_is_zero() {
    let row = json!({"date":"2023-11-15 00:12:34","merName":"Fixture Shop","txName":"消费","amount":123,"balance":2806});
    let mut other = row.clone();
    other["merName"] = json!("");
    other["amount"] = json!(-123);
    other["balance"] = json!(-100);
    let mut steps = Vec::new();
    for (url, rows) in [
        (TRADES.to_owned(), trade_page(1, &vec![row.clone(); 5])),
        (
            TRADES.replace("pageNum=1", "pageNum=2"),
            trade_page(2, &[row, other]),
        ),
        (
            TRADES.replace("2023-11-08", "2023-10-16"),
            trade_page(1, &[]),
        ),
        (
            TRADES.replace("2023-11-08", "2023-08-17"),
            trade_page(1, &[]),
        ),
    ] {
        steps.extend(login());
        steps.push(success(&url, &rows));
    }
    let mock = MockTransport::new(steps);
    let (_root, client) = setup(mock.clone());
    let first = client.campus_card_trades(7, 1).await.unwrap().data;
    assert!(first.has_more);
    assert_eq!(first.items.len(), 5);
    assert_eq!(mock.requests().unwrap().len(), 3);
    let second = client.campus_card_trades(7, 2).await.unwrap().data;
    assert!(!second.has_more);
    assert_eq!(second.items.len(), 2);
    assert_eq!(second.items[0].date, "2023-11-15 00:12:34");
    assert_eq!(second.items[0].kind, "消费");
    assert_eq!(second.items[0].merchant, "Fixture Shop");
    assert_eq!(second.items[0].amount_cents, 123);
    assert_eq!(second.items[0].balance_cents, 2806);
    assert_eq!(second.items[1].merchant, "");
    assert_eq!(second.items[1].amount_cents, -123);
    assert_eq!(second.items[1].balance_cents, -100);
    let debug = format!("{second:?} {:?}", second.items[0]);
    for sensitive in ["2023-11-15", "Fixture Shop", "2806", "消费"] {
        assert!(!debug.contains(sensitive));
    }
    for days in [30, 90] {
        let empty = client.campus_card_trades(days, 1).await.unwrap().data;
        assert_eq!(empty.items.len(), 0);
        assert!(!empty.has_more);
    }
    mock.assert_exhausted().unwrap();
    for calls in mock.requests().unwrap().as_chunks::<3>().0 {
        check_headers(&calls[2]);
    }
    assert_eq!(mock.write_requests().unwrap().len(), 0);
}

#[tokio::test]
async fn invalid_ranges_and_other_accounts_never_contact_the_card_service() {
    let (_root, client) = setup(PanicTransport);
    for (days, page) in [(0, 1), (8, 1), (90, 0)] {
        let error = client.campus_card_trades(days, page).await.unwrap_err();
        assert_eq!(error.error.code, ErrorCode::InvalidInput);
        assert!(error.resolution.is_none());
    }
    // 身份冲突会清理原路线会话，分别用独立客户端验证两个入口。
    for pay_code in [true, false] {
        let (_root, client) = setup(PanicTransport);
        client.bind_account_fence_with_diagnostics(
            Some(AccountFence::new(1)),
            Some("different".into()),
        );
        let error = if pay_code {
            client.campus_card_pay_code().await.unwrap_err().error
        } else {
            client.campus_card_trades(7, 1).await.unwrap_err().error
        };
        assert!(error.is_identity_mismatch());
    }
}

#[tokio::test]
async fn revoking_the_account_stops_at_the_current_request_and_discards_late_results() {
    for at in [CARDS, PAY_CODE, TRADES] {
        let mut steps = if at == TRADES {
            login().to_vec()
        } else {
            verified_card()
        };
        if at == PAY_CODE {
            steps.push(code_response(&fixture_png(), "2806"));
        } else if at == TRADES {
            steps.push(success(TRADES, &trade_page(1, &[])));
        }
        let expected = steps.len();
        let mock = MockTransport::new(steps);
        let scope = AccountFence::new(1);
        let (_root, client) = setup(Interrupted {
            mock: mock.clone(),
            at,
            interruption: Interruption::RevokeAfterDelivery(scope.clone()),
        });
        client.bind_account_fence_with_diagnostics(Some(scope), Some("fixture-login".into()));
        let error = if at == TRADES {
            client.campus_card_trades(7, 1).await.unwrap_err().error
        } else {
            client.campus_card_pay_code().await.unwrap_err().error
        };
        assert!(error.is_shared_account_conflict());
        assert_eq!(mock.requests().unwrap().len(), expected);
        mock.assert_exhausted().unwrap();
    }
}
