use serde_json::{Value, json};
use url::Url;

use super::decimal::{Scale, scaled};
use crate::domain::CampusCardPayment;
use crate::error::{AuthReason, ErrorCode, ErrorKind, Result, UbaaError};
use crate::ports::{HttpRequest, HttpResponse, same_url};
use crate::runtime::ClientRuntime;

mod card;
pub(crate) use card::{pay_code, prepare_pay_code, trades};

const MALL: &str = "https://mall.cc-pay.cn";
const CASHIER: &str = "https://cashier.cc-pay.cn";
const PASS_ORIGIN: &str = "https://pass.cc-pay.cn";
const PASS: &str = "https://pass.cc-pay.cn/login";
const KIND: &str = "campus_card_fee";

#[track_caller]
pub(crate) fn auth_required() -> UbaaError {
    UbaaError::authentication_required("航财通需要有效的学校 SSO 会话，请重新登录后再试")
        .with_diagnostic("authentication", "sso_required")
}

#[track_caller]
pub(crate) fn account_mismatch() -> UbaaError {
    UbaaError::authentication_required("航财通身份与当前账号不一致")
        .with_auth_reason(AuthReason::IdentityMismatch)
}

#[track_caller]
fn invalid(reason: &'static str) -> UbaaError {
    UbaaError::upstream_changed("航财通返回了无法核对的校园卡信息").with_diagnostic("parse", reason)
}

#[track_caller]
fn unavailable(reason: &'static str, message: &'static str) -> UbaaError {
    UbaaError::new(
        ErrorCode::BusinessUnavailable,
        ErrorKind::Upstream,
        false,
        message,
    )
    .with_diagnostic("response", reason)
}

const BILL_DELAYS: [u64; 3] = [0, 500, 1_000];
const UNKNOWN_MESSAGE: &str = "充值结果待核对。请先在航财通交费记录核对，避免重复付款";

fn checkout_error(error: UbaaError) -> UbaaError {
    if error.code == ErrorCode::BusinessUnavailable {
        error
    } else {
        unknown(error)
    }
}

fn unknown(error: UbaaError) -> UbaaError {
    error.with_write_outcome_unknown(UNKNOWN_MESSAGE)
}

fn yuan_cents(raw: &str) -> Option<u32> {
    if raw.starts_with('-') || raw.ends_with('.') {
        return None;
    }
    u32::try_from(scaled(raw, Scale::Cents).ok()?).ok()
}

fn amount(value: &Value) -> Option<u32> {
    if let Some(s) = value.as_str() {
        yuan_cents(s)
    } else {
        yuan_cents(&value.as_number()?.to_string())
    }
}

fn endpoint(origin: &str, path: &str) -> Result<Url> {
    Url::parse(&format!("{origin}{path}")).map_err(|_| invalid("endpoint_invalid"))
}

fn trusted(url: &Url, host: &str, path: &str) -> bool {
    url.scheme() == "https"
        && url.host_str() == Some(host)
        && url.port().is_none()
        && url.path() == path
        && url.username().is_empty()
        && url.password().is_none()
        && url.fragment().is_none()
}

fn single_parameter(url: &Url, key: &str) -> Option<String> {
    let mut pairs = url.query_pairs();
    let (name, value) = pairs.next()?;
    (name == key && !value.is_empty() && value.len() <= 512 && pairs.next().is_none())
        .then(|| value.into_owned())
}

async fn navigate(runtime: &mut ClientRuntime, url: &Url) -> Result<HttpResponse> {
    let response = runtime
        .request_with_pre_send_check(
            HttpRequest::get(url.as_str()),
            ClientRuntime::ensure_session_revision,
        )
        .await?;
    runtime.ensure_session_revision()?;
    if !same_url(url.as_str(), &response.final_url) {
        return Err(invalid("redirect_target_invalid"));
    }
    Ok(response)
}

pub(crate) async fn login(runtime: &mut ClientRuntime) -> Result<()> {
    let mut sso =
        Url::parse(crate::upstream::SSO_LOGIN_URL).map_err(|_| invalid("endpoint_invalid"))?;
    sso.query_pairs_mut().append_pair("service", PASS);
    let callback = redirect(&navigate(runtime, &sso).await?)?;
    if !trusted(&callback, "pass.cc-pay.cn", "/login")
        || single_parameter(&callback, "ticket").is_none()
    {
        return Err(invalid("redirect_target_invalid"));
    }
    let response = navigate(runtime, &callback).await?;
    // 登录地址可能只返回 HTML 外壳，后续受保护接口仍须验证认证状态。
    if response.status == 200 {
        return Ok(());
    }
    let home = redirect(&response).map_err(UbaaError::with_business_authentication)?;
    if !trusted(&home, "mall.cc-pay.cn", "/") || home.query().is_some() {
        return Err(invalid("redirect_target_invalid"));
    }
    let response = navigate(runtime, &home).await?;
    if response.status != 200 {
        return Err(
            super::http::http_status_error(&response, "航财通").with_business_authentication()
        );
    }
    Ok(())
}

fn redirect(response: &HttpResponse) -> Result<Url> {
    if response.status == 200 || response.status == 401 {
        return Err(auth_required().with_response(&response.body, Some(response.status)));
    }
    if !super::http::is_redirect_status(response.status) {
        return Err(super::http::http_status_error(response, "航财通"));
    }
    super::http::response_redirect_url(response, crate::domain::ConnectionMode::Direct, false)
        .map_err(|_| {
            invalid("redirect_target_invalid")
                .with_diagnostic("redirect", "redirect_target_invalid")
        })
}

fn api_url(
    runtime: &ClientRuntime,
    origin: &str,
    path: &str,
    params: &[(&str, &str)],
) -> Result<Url> {
    let mut url = endpoint(origin, path)?;
    let t = runtime
        .now()
        .duration_since(std::time::UNIX_EPOCH)
        .map_err(|_| {
            UbaaError::invalid_input("请检查设备时间")
                .with_diagnostic("request", "timestamp_invalid")
        })?
        .as_millis();
    let mut q = url.query_pairs_mut();
    if origin == CASHIER {
        q.append_pair("_t", &format!("={t}"));
    } else {
        q.append_pair("t", &t.to_string());
    }
    q.extend_pairs(params);
    drop(q);
    Ok(url)
}

fn api_headers(request: HttpRequest, cashier: bool) -> HttpRequest {
    let request = request.with_header("Accept", "application/json");
    if cashier {
        request.with_header("version", "v2")
    } else {
        request
    }
}

fn parse_response<T>(
    response: &HttpResponse,
    expected: &str,
    parse: impl FnOnce(&Value) -> Result<T>,
) -> Result<T> {
    let status = response.status;
    let body = &response.body;
    if !same_url(&response.final_url, expected) {
        return Err(invalid("response_url_mismatch").with_http_status(status));
    }
    if status == 401 {
        return Err(auth_required()
            .with_business_authentication()
            .with_response(body, Some(status)));
    }
    if !matches!(status, 200 | 406) {
        return Err(super::http::http_status_error(response, "航财通"));
    }
    let v: Value = serde_json::from_slice(body).map_err(|error| {
        UbaaError::json_error(&error, "航财通响应不是有效的 JSON", body).with_http_status(status)
    })?;
    let result = if status == 406 && v["type"].as_u64() != Some(406) {
        Err(invalid("conflict_response_invalid"))
    } else if v["type"].as_u64() == Some(401) {
        Err(auth_required().with_business_authentication())
    } else {
        parse(&v)
    };
    // 仅在失败时投影状态、长度、响应类别与类型信息，禁止携带支付正文。
    result.map_err(|e| e.with_business_response(body, Some(status), "type"))
}

fn data(v: &Value) -> Result<&Value> {
    if v["type"].as_u64() == Some(200) && v["success"].as_bool() == Some(true) {
        return v.get("data").ok_or_else(|| invalid("data_missing"));
    }
    Err(invalid("envelope_invalid"))
}

async fn read<T>(
    runtime: &mut ClientRuntime,
    origin: &str,
    path: &str,
    params: &[(&str, &str)],
    parse: impl FnOnce(&Value) -> Result<T>,
) -> Result<T> {
    let url = api_url(runtime, origin, path, params)?;
    let request = api_headers(HttpRequest::get(url.as_str()), origin == CASHIER);
    read_data(runtime, request, parse).await
}

async fn read_data<T>(
    runtime: &mut ClientRuntime,
    request: HttpRequest,
    parse: impl FnOnce(&Value) -> Result<T>,
) -> Result<T> {
    let url = request.url.clone();
    let response = runtime
        .request_with_pre_send_check(request, ClientRuntime::ensure_session_revision)
        .await?;
    runtime.ensure_session_revision()?;
    parse_response(&response, &url, |v| parse(data(v)?))
}

pub(crate) fn valid_identifier(s: &str) -> bool {
    !s.is_empty()
        && s.len() <= 128
        && s.bytes()
            .all(|b| b.is_ascii_alphanumeric() || matches!(b, b'-' | b'_'))
}

#[track_caller]
fn identifier(v: &Value) -> Result<&str> {
    match v.as_str().filter(|s| valid_identifier(s)) {
        Some(value) => Ok(value),
        None => Err(invalid("identifier_invalid")),
    }
}

fn item(result: &Value) -> Result<String> {
    let mut matches = result["data"]
        .as_array()
        .ok_or_else(|| invalid("items_invalid"))?
        .iter()
        .filter(|r| {
            r["code"]
                .as_str()
                .is_some_and(|v| v.eq_ignore_ascii_case("buaa_campus_card_recharge"))
                && r["isActive"].as_bool() == Some(true)
        });
    let item = matches
        .next()
        .ok_or_else(|| unavailable("item_unavailable", "航财通当前没有可用的校园卡充值项目"))?;
    if matches.next().is_some() {
        return Err(invalid("item_ambiguous"));
    }
    Ok(identifier(&item["id"])?.to_owned())
}

pub(crate) async fn balance(mut runtime: ClientRuntime) -> Result<u32> {
    let student = runtime.account_name().ok_or_else(auth_required)?;
    read(
        &mut runtime,
        PASS_ORIGIN,
        "/api/campus_card/balance",
        &[("stuNo", &student)],
        |result| {
            let raw = result["balance"].as_str().ok_or_else(|| {
                invalid("balance_invalid").with_json_field(
                    "balance",
                    "string",
                    result.get("balance"),
                )
            })?;
            yuan_cents(raw).ok_or_else(|| invalid("balance_amount_invalid"))
        },
    )
    .await
}

pub(crate) async fn bound_wallets(mut runtime: ClientRuntime) -> Result<Vec<String>> {
    read(
        &mut runtime,
        PASS_ORIGIN,
        "/api/bound_ec_tokens",
        &[],
        wallet_codes,
    )
    .await
}

fn wallet_codes(result: &Value) -> Result<Vec<String>> {
    let mut codes = Vec::new();
    for row in result
        .as_array()
        .ok_or_else(|| invalid("wallet_list_invalid"))?
    {
        match row["isDeleted"].as_bool() {
            Some(true) => continue,
            Some(false) => {}
            None => return Err(invalid("wallet_state_invalid")),
        }
        let code = identifier(&row["nickName"])?;
        if !codes.iter().any(|existing| existing == code) {
            codes.push(code.to_owned());
        }
    }
    Ok(codes)
}

fn pay_way(result: &Value, wallet: &str) -> Result<String> {
    let codes = result["ecCode"].as_array().ok_or_else(|| {
        invalid("wallet_codes_invalid").with_json_field("ecCode", "array", result.get("ecCode"))
    })?;
    let mut available = false;
    for code in codes {
        available |= identifier(code)? == wallet;
    }
    let mut tokens = result["normal"]
        .as_array()
        .ok_or_else(|| invalid("pay_ways_invalid"))?
        .iter()
        .filter(|v| v["name"].as_str() == Some("ecpay_token"));
    let pay_way = tokens
        .next()
        .map(|v| identifier(&v["id"]).map(str::to_owned))
        .transpose()?;
    if tokens.next().is_some() {
        return Err(invalid("pay_way_ambiguous"));
    }
    pay_way
        .filter(|_| available)
        .ok_or_else(|| unavailable("wallet_unavailable", "选中的数币钱包已不可用，请重新选择"))
}

enum Order {
    Checkout(String),
    ReplaceOld,
}

fn order_response(v: &Value) -> Result<Order> {
    match (v["type"].as_u64(), v["sub_type"].as_u64()) {
        (Some(200), _) => {
            let url = Url::parse(
                data(v)?["cashierUrl"]
                    .as_str()
                    .ok_or_else(|| invalid("cashier_url_missing"))?,
            )
            .map_err(|_| invalid("cashier_url_invalid"))?;
            if !trusted(&url, "cashier.cc-pay.cn", "/cashier") {
                return Err(invalid("redirect_target_invalid"));
            }
            let id =
                single_parameter(&url, "id").ok_or_else(|| invalid("transaction_id_missing"))?;
            if !valid_identifier(&id) {
                return Err(invalid("transaction_id_invalid"));
            }
            Ok(Order::Checkout(id))
        }
        (Some(406), Some(4_060_003)) => Ok(Order::ReplaceOld),
        (Some(406), Some(4_060_002)) => Err(unavailable(
            "order_conflict",
            "航财通有其他待支付订单，请到交费记录处理后再试",
        )),
        _ => Err(invalid("order_response_invalid")),
    }
}

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
enum BillOutcome {
    Paid,
    Syncing,
    Pending,
    Closed,
}

fn bill_outcome(v: &Value, bill: &str, item: &str, tx: &str, cents: u32) -> Result<BillOutcome> {
    if v["id"].as_str() != Some(bill)
        || v["note"]["feeInfo"]["paymentItemId"].as_str() != Some(item)
        || v["transactionId"].as_str() != Some(tx)
        || v["fromType"].as_str() != Some(KIND)
        || amount(&v["money"]) != Some(cents)
    {
        return Err(invalid("bill_mismatch"));
    }
    match v["status"].as_str() {
        Some("0") => Ok(BillOutcome::Pending),
        Some("1") => Ok(BillOutcome::Paid),
        Some("2") => Ok(BillOutcome::Syncing),
        Some("3") => Ok(BillOutcome::Closed),
        _ => Err(invalid("bill_status_invalid")),
    }
}

async fn write<T>(
    runtime: &mut ClientRuntime,
    request: HttpRequest,
    parse: impl FnOnce(&Value) -> Result<T>,
) -> Result<T> {
    let url = request.url.clone();
    let (response, sent) = runtime
        .request_non_idempotent_with_send_state(request)
        .await;
    let response = response.map_err(|error| if sent { unknown(error) } else { error })?;
    runtime.ensure_session_revision().map_err(unknown)?;
    parse_response(&response, &url, parse).map_err(checkout_error)
}

async fn create(
    runtime: &mut ClientRuntime,
    item: &str,
    cents: u32,
    identity: &Value,
) -> Result<String> {
    let url = api_url(runtime, MALL, "/api/payment", &[])?;
    let money = serde_json::from_str::<Value>(&format!("{}.{:02}", cents / 100, cents % 100))
        .map_err(|_| invalid("payment_amount_invalid"))?;
    for choice in ["", "close-old"] {
        let body = json!({"targetId":"mall_id","targetType":"mall","money":money,"itemId":item,
            "feeInfo":identity.to_string(),"fromType":KIND,"choice":choice});
        let request = api_headers(
            HttpRequest::post(url.as_str(), body.to_string().into_bytes()),
            false,
        )
        .with_header("Content-Type", "application/json;charset=UTF-8");
        match write(runtime, request, order_response).await? {
            Order::Checkout(id) => return Ok(id),
            Order::ReplaceOld if choice.is_empty() => {}
            Order::ReplaceOld => break,
        }
    }
    Err(unavailable(
        "old_order_still_open",
        "航财通仍有待支付订单，请到交费记录处理后再试",
    ))
}

enum Checkout {
    AwaitingPayment(String),
    AlreadyPaid(String),
}

fn verify_checkout(details: &Value, tx: &str, item: &str, cents: u32) -> Result<Checkout> {
    let status = details["status"].as_str();
    if details["id"].as_str() != Some(tx)
        || details["goodsId"].as_str() != Some(item)
        || amount(&details["money"]) != Some(cents)
        || details["currency"].as_str() != Some("CNY")
    {
        return Err(if status == Some("wait_payer_pay") {
            unavailable(
                "checkout_mismatch",
                "航财通订单的金额或项目无法核对，未发起扣款",
            )
        } else {
            invalid("checkout_mismatch")
        });
    }
    let url = details["returnUrl"]
        .as_str()
        .and_then(|s| Url::parse(s).ok())
        .filter(|url| trusted(url, "mall.cc-pay.cn", "/transaction_result"))
        .ok_or_else(|| invalid("return_url_invalid"))?;
    let bill = single_parameter(&url, "billId")
        .filter(|bill| valid_identifier(bill) && details["targetOrderId"].as_str() == Some(bill))
        .ok_or_else(|| invalid("bill_id_mismatch"))?;
    match status {
        Some("wait_payer_pay") => Ok(Checkout::AwaitingPayment(bill)),
        Some("success") => Ok(Checkout::AlreadyPaid(bill)),
        _ => Err(invalid("checkout_status_unknown")),
    }
}

fn identity(info: &Value, account: Option<&str>) -> Result<Value> {
    let student = info["stuNo"]
        .as_str()
        .filter(|v| !v.trim().is_empty())
        .ok_or_else(|| invalid("student_number_invalid"))?;
    let name = info["realName"]
        .as_str()
        .filter(|v| !v.trim().is_empty())
        .ok_or_else(|| invalid("real_name_invalid"))?;
    if Some(student) != account {
        return Err(account_mismatch());
    }
    Ok(json!({"stuNo":student,"realName":name}))
}

pub(crate) async fn recharge(
    runtime: &mut ClientRuntime,
    cents: u32,
    wallet: &str,
) -> Result<CampusCardPayment> {
    let item = read(
        runtime,
        MALL,
        "/api/payment_items",
        &[("pageSize", "-1")],
        item,
    )
    .await?;
    let item = item.as_str();
    let account = runtime.account_name();
    let identity = read(
        runtime,
        MALL,
        "/api/bill/note/feeInfo",
        &[("fromType", KIND)],
        |data| identity(data, account.as_deref()),
    )
    .await?;
    let pay_way = read(
        runtime,
        CASHIER,
        "/api/pay_ways",
        &[("payScene", ""), ("goodsId", item)],
        |data| pay_way(data, wallet),
    )
    .await?;
    let tx = create(runtime, item, cents, &identity).await?;
    let checkout = read(runtime, CASHIER, "/transaction", &[("id", &tx)], |data| {
        verify_checkout(data, &tx, item, cents)
    })
    .await
    .map_err(checkout_error)?;

    let mut payment_failure = None;
    let already_paid = matches!(checkout, Checkout::AlreadyPaid(_));
    let bill = match checkout {
        Checkout::AlreadyPaid(bill) => bill,
        Checkout::AwaitingPayment(bill) => {
            let url = api_url(
                runtime,
                CASHIER,
                "/transaction/pay",
                &[
                    ("id", &tx),
                    ("payWayId", &pay_way),
                    ("phoneNumber", ""),
                    ("ecCode", wallet),
                ],
            )?;
            // 收银台应答丢失时只回查同一商城订单，不重发扣款。
            if let Err(error) = write(
                runtime,
                api_headers(HttpRequest::get(url.as_str()), true),
                |_| Ok(()),
            )
            .await
            {
                if error.code != ErrorCode::OutcomeUnknown {
                    return Err(error);
                }
                payment_failure = Some(error);
            }
            bill
        }
    };
    for (i, delay) in BILL_DELAYS.into_iter().enumerate() {
        if delay != 0 {
            tokio::time::sleep(std::time::Duration::from_millis(delay)).await;
        }
        let result = read(
            runtime,
            MALL,
            "/api/check_pay_result/by_sys",
            &[("billId", &bill)],
            |data| bill_outcome(data, &bill, item, &tx, cents),
        )
        .await;
        match result {
            Ok(BillOutcome::Paid) => return Ok(CampusCardPayment::Paid),
            Ok(BillOutcome::Syncing) => return Ok(CampusCardPayment::Syncing),
            Ok(BillOutcome::Closed) if already_paid => {
                return Err(unknown(invalid("checkout_bill_status_conflict")));
            }
            Ok(BillOutcome::Closed) => return Err(unavailable("bill_closed", "航财通订单已关闭")),
            Ok(BillOutcome::Pending) => {}
            Err(error) if i + 1 < BILL_DELAYS.len() && error.is_transient_transport_error() => {}
            Err(error) => return Err(unknown(error)),
        }
    }
    // 商城仍未同步时优先报告扣款时的实际错误，不用轮询状态替换原始原因。
    Err(payment_failure.unwrap_or_else(|| {
        UbaaError::outcome_unknown(UNKNOWN_MESSAGE).with_diagnostic("confirmation", "bill_pending")
    }))
}

#[cfg(test)]
mod tests;
