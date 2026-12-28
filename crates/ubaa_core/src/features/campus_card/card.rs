//! 航财通付款码与流水使用独立的 JSON 请求头，不附加充值页的时间戳。

use base64::{Engine as _, engine::general_purpose::STANDARD};
use chrono::{DateTime, Days, NaiveDateTime, NaiveTime, SecondsFormat, TimeDelta, Utc};
use image::{ImageFormat, ImageReader, Limits};
use serde_json::{Value, json};

use super::{
    MALL, PASS_ORIGIN, account_mismatch, auth_required, data, endpoint, invalid, parse_response,
    read_data,
};
use crate::domain::{CampusCardPayCode, CampusCardTrade, CampusCardTrades};
use crate::error::{Result, UbaaError};
use crate::ports::HttpRequest;
use crate::runtime::ClientRuntime;
use crate::time::shanghai_now;

const PAGE_SIZE: usize = 5;

fn json_headers(request: HttpRequest) -> HttpRequest {
    request
        .with_header("Content-Type", "application/json")
        .with_header("charset", "utf-8")
}

/// 取码只能消费本次查卡使用的隔离会话。
pub(crate) struct VerifiedCard {
    runtime: ClientRuntime,
    student_id: String,
    name: String,
}

fn card_name(list: &Value, student_id: &str) -> Result<String> {
    let rows = list["data"]
        .as_array()
        .ok_or_else(|| invalid("card_list_invalid"))?;
    let mut matched = None;
    for row in rows {
        let owner = row["stuNo"]
            .as_str()
            .filter(|s| !s.trim().is_empty())
            .ok_or_else(|| invalid("student_number_invalid"))?;
        if owner == student_id && matched.replace(row).is_some() {
            return Err(invalid("card_ambiguous"));
        }
    }
    let card = matched.ok_or_else(account_mismatch)?;
    card["stuName"]
        .as_str()
        .filter(|s| !s.trim().is_empty())
        .map(str::to_owned)
        .ok_or_else(|| invalid("card_name_invalid"))
}

pub(crate) async fn prepare_pay_code(mut runtime: ClientRuntime) -> Result<VerifiedCard> {
    let student_id = runtime.verified_school_id().ok_or_else(auth_required)?;
    let url = endpoint(PASS_ORIGIN, "/api/campus_cards")?;
    let name = read_data(
        &mut runtime,
        json_headers(HttpRequest::get(url.as_str())),
        |list| card_name(list, &student_id),
    )
    .await?;
    Ok(VerifiedCard {
        runtime,
        student_id,
        name,
    })
}

fn code_png(value: &Value) -> Result<Vec<u8>> {
    let png = value
        .as_str()
        .and_then(|s| s.strip_prefix("data:image/png;base64,"))
        .and_then(|s| STANDARD.decode(s).ok())
        .ok_or_else(|| invalid("pay_code_image_invalid"))?;
    // 限制解码开销，确认能显示后交付原图，不重编码或提取码值。
    let mut limits = Limits::default();
    limits.max_image_width = Some(4096);
    limits.max_image_height = Some(4096);
    limits.max_alloc = Some(64 * 1024 * 1024);
    let mut reader = ImageReader::with_format(std::io::Cursor::new(&png), ImageFormat::Png);
    reader.limits(limits);
    reader
        .decode()
        .map_err(|_| invalid("pay_code_image_invalid"))?;
    Ok(png)
}

pub(crate) async fn pay_code(card: VerifiedCard) -> Result<CampusCardPayCode> {
    let VerifiedCard {
        mut runtime,
        student_id,
        name,
    } = card;
    let url = endpoint(PASS_ORIGIN, "/api/campus_card/pay_code")?;
    let body = json!({
        "idserial": student_id, "devcode": student_id, "appcode": "3", "schoolcode": "10051", "type": ""
    });
    let request = json_headers(HttpRequest::post(
        url.as_str(),
        body.to_string().into_bytes(),
    ));
    let response = runtime.request_non_idempotent(request).await?;
    let fetched_at = DateTime::<Utc>::from(runtime.now()).timestamp_millis();
    runtime.ensure_session_revision()?;
    let result = parse_response(&response, url.as_str(), |v| {
        let data = data(v)?;
        let balance_cents = data["balance"]
            .as_str()
            .filter(|s| s.bytes().all(|b| b.is_ascii_digit()))
            .and_then(|s| s.parse().ok())
            .ok_or_else(|| invalid("pay_code_balance_invalid"))?;
        Ok(CampusCardPayCode {
            name,
            student_id,
            balance_cents,
            image_png: code_png(&data["code_img"])?,
            fetched_at,
        })
    });
    runtime.check_authentication_scope()?;
    result.map_err(|mut error| {
        error.retryable = false;
        error
    })
}

fn trade(row: &Value) -> Result<CampusCardTrade> {
    let date = row["date"]
        .as_str()
        .filter(|s| s.len() == 19 && NaiveDateTime::parse_from_str(s, "%Y-%m-%d %H:%M:%S").is_ok())
        .ok_or_else(|| invalid("trade_date_invalid"))?;
    Ok(CampusCardTrade {
        date: date.to_owned(),
        merchant: row["merName"]
            .as_str()
            .ok_or_else(|| invalid("trade_merchant_invalid"))?
            .to_owned(),
        kind: row["txName"]
            .as_str()
            .ok_or_else(|| invalid("trade_kind_invalid"))?
            .to_owned(),
        amount_cents: row["amount"]
            .as_i64()
            .ok_or_else(|| invalid("trade_amount_invalid"))?,
        balance_cents: row["balance"]
            .as_i64()
            .ok_or_else(|| invalid("trade_balance_invalid"))?,
    })
}

fn trade_page(data: &Value, page: u32) -> Result<CampusCardTrades> {
    if data["pageNum"] != page || data["pageSize"] != PAGE_SIZE {
        return Err(invalid("trade_page_mismatch"));
    }
    let rows = data["data"]
        .as_array()
        .filter(|rows| rows.len() <= PAGE_SIZE)
        .ok_or_else(|| invalid("trade_list_invalid"))?;
    Ok(CampusCardTrades {
        items: rows.iter().map(trade).collect::<Result<_>>()?,
        // 实测有流水时 count 也会返回 0，只按本页条数决定是否可继续查询。
        has_more: rows.len() == PAGE_SIZE,
    })
}

pub(crate) async fn trades(
    mut runtime: ClientRuntime,
    days: u32,
    page: u32,
) -> Result<CampusCardTrades> {
    let student_id = runtime.verified_school_id().ok_or_else(auth_required)?;
    let today = shanghai_now(runtime.now())
        .with_time(NaiveTime::MIN)
        .single()
        .ok_or_else(|| UbaaError::invalid_input("请检查设备时间"))?;
    let tomorrow = today.to_utc() + Days::new(1);
    let start = tomorrow - Days::new(u64::from(days));
    let end = tomorrow - TimeDelta::milliseconds(1);
    let mut url = endpoint(MALL, "/api/campus_card/trades")?;
    url.query_pairs_mut()
        .append_pair("stuNo", &student_id)
        .append_pair(
            "minTsCreation",
            &start.to_rfc3339_opts(SecondsFormat::Millis, true),
        )
        .append_pair(
            "maxTsCreation",
            &end.to_rfc3339_opts(SecondsFormat::Millis, true),
        )
        .append_pair("tradeType", "all")
        .append_pair("pageSize", &PAGE_SIZE.to_string())
        .append_pair("pageNum", &page.to_string());
    read_data(
        &mut runtime,
        json_headers(HttpRequest::get(url.as_str())),
        |data| trade_page(data, page),
    )
    .await
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn malformed_trade_rows_or_unexpected_pages_must_not_look_like_a_complete_history() {
        let page = json!({"pageNum":1, "pageSize":5, "count":0, "data":[{
            "date":"2024-02-29 23:59:59", "merName":"", "txName":"消费",
            "amount":123, "balance":2806
        }]});
        assert!(trade_page(&page, 1).is_ok());
        assert!(trade_page(&page, 2).is_err());
        for (key, bad) in [
            ("date", json!("2024-02-30 12:34:56")),
            ("merName", Value::Null),
            ("txName", json!(4)),
            ("amount", json!(1.23)),
            ("balance", json!("2806")),
        ] {
            let mut broken = page.clone();
            broken["data"][0][key] = bad;
            assert!(trade_page(&broken, 1).is_err());
        }
    }

    #[test]
    fn only_png_data_uris_are_accepted() {
        for value in [
            "https://example.invalid/code.png",
            "data:image/jpeg;base64,AA==",
            "data:image/png;base64,!",
            "data:image/png;base64,iVBORw0KGgo=",
        ] {
            assert!(code_png(&json!(value)).is_err());
        }
    }
}
