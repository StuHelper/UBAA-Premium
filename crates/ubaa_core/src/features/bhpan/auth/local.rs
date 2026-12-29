//! `AnyShare` 独立账号使用云盘本域登录表单。学校 SSO 仍由上层原有登录入口负责。
use super::{CALLBACK, LOGIN, ORIGIN, cached_oauth_token, checked, parse};
use crate::{
    domain::SecretValue,
    error::{ErrorCode, ErrorKind, Result, UbaaError},
    features::http,
    ports::HttpRequest,
    runtime::ClientRuntime,
};
use base64::{Engine as _, engine::general_purpose::STANDARD};
use rsa::{Pkcs1v15Encrypt, PublicKey, pkcs8::DecodePublicKey};
use scraper::{Html, Selector};
use serde_json::{Value, json};
use url::Url;

const SIGN_IN: &str = "https://bhpan.buaa.edu.cn/oauth2/signin";
// 北航云盘独立登录页发布的密码加密公钥（SPKI）。
const FORM_KEY: &str = "MIIBIjANBgkqhkiG9w0BAQEFAAOCAQ8AMIIBCgKCAQEA4E+eiWRwffhRIPQYvlXUjf0b3HqCmosiCxbFCYI/gdfDBhrTUzbt3fL3o/gRQQBEPf69vhJMFH2ZMtaJM6ohE3yQef331liPVM0YvqMOgvoID+zDa1NIZFObSsjOKhvZtv9esO0REeiVEPKNc+Dp6il3x7TV9VKGEv0+iriNjqv7TGAexo2jVtLm50iVKTju2qmCDG83SnVHzsiNj70MiviqiLpgz72IxjF+xN4bRw8I5dD0GwwO8kDoJUGWgTds+VckCwdtZA65oui9Osk5t1a4pg6Xu9+HFcEuqwJTDxATvGAz1/YW0oUisjM0ObKTRDVSfnTYeaBsN6L+M+8gCwIDAQAB";

fn destination(raw: &str) -> Result<Url> {
    if raw.starts_with("//") || raw.contains('\\') {
        return Err(parse::invalid());
    }
    let url = if raw.starts_with('/') {
        checked(&format!("{ORIGIN}{raw}"))?
    } else {
        checked(raw)?
    };
    if url.origin().ascii_serialization() != ORIGIN {
        return Err(parse::invalid());
    }
    Ok(url)
}

async fn navigate(runtime: &mut ClientRuntime, start: &str, end: &str) -> Result<(Url, Vec<u8>)> {
    let mut url = destination(start)?;
    for _ in 0..20 {
        let response = runtime.request(HttpRequest::get(url.as_str())).await?;
        if response.final_url != url.as_str() {
            return Err(parse::invalid());
        }
        if http::is_redirect_status(response.status) {
            url = destination(
                response
                    .header_first("location")
                    .ok_or_else(parse::invalid)?,
            )?;
        } else if response.status == 200 && url.path() == end {
            return Ok((url, response.body));
        } else {
            return Err(parse::invalid());
        }
    }
    Err(parse::invalid())
}

fn form(page: &[u8], url: &Url, account: &str, password: &SecretValue) -> Result<Vec<u8>> {
    let html = Html::parse_document(std::str::from_utf8(page).map_err(|_| parse::invalid())?);
    let selector = Selector::parse("script#__NEXT_DATA__").map_err(|_| parse::invalid())?;
    let raw = html
        .select(&selector)
        .next()
        .ok_or_else(parse::invalid)?
        .inner_html();
    let data: Value = serde_json::from_str(&raw).map_err(|_| parse::invalid())?;
    let props = &data["props"]["pageProps"];
    let challenge = props["challenge"]
        .as_str()
        .filter(|s| !s.is_empty())
        .ok_or_else(parse::invalid)?;
    let csrf = props["csrftoken"]
        .as_str()
        .filter(|s| !s.is_empty())
        .ok_or_else(parse::invalid)?;
    let mut values = url.query_pairs().filter(|(k, _)| k == "login_challenge");
    if values.next().is_none_or(|(_, v)| v != challenge)
        || values.next().is_some()
        || props["device"].is_null()
    {
        return Err(parse::invalid());
    }
    let auth = &props["authconfig"];
    let captcha = &auth["vcode_login_config"];
    if (captcha["isenable"] == true && captcha["passwderrcnt"] == 0)
        || auth["dualfactor_auth_server_status"]
            .as_object()
            .is_some_and(|f| f.values().any(|v| v == true))
    {
        return Err(UbaaError::authentication_required("云盘登录需要人工验证"));
    }
    let der = STANDARD.decode(FORM_KEY).map_err(|_| parse::invalid())?;
    let key = PublicKey::from_public_key_der(&der).map_err(|_| parse::invalid())?;
    let encrypted = key
        .encrypt(
            &mut rand::rng(),
            Pkcs1v15Encrypt,
            password.expose_secret().as_bytes(),
        )
        .map_err(|_| UbaaError::invalid_input("云盘登录输入无效"))?;
    serde_json::to_vec(&json!({
        "account":account, "password":STANDARD.encode(encrypted), "remember":false,
        "challenge":challenge, "_csrf":csrf, "device":props["device"],
        "vcode":{"id":"","content":""},
        "dualfactorauthinfo":{"validcode":{"vcode":""},"OTP":{"OTP":""}}
    }))
    .map_err(|_| parse::invalid())
}

pub(crate) async fn login_local(
    runtime: &mut ClientRuntime,
    account: &str,
    password: &SecretValue,
) -> Result<SecretValue> {
    if account.trim().is_empty() || password.expose_secret().is_empty() {
        return Err(UbaaError::invalid_input("缺少云盘账号或密码"));
    }
    let (url, page) = navigate(runtime, LOGIN, "/oauth2/signin").await?;
    let request = HttpRequest::post(SIGN_IN, form(&page, &url, account, password)?)
        .with_header("Content-Type", "application/json");
    let response = runtime.request_non_idempotent(request).await?;
    if response.final_url != SIGN_IN {
        return Err(parse::invalid());
    }
    if matches!(response.status, 400 | 401 | 403) {
        return Err(UbaaError::new(
            ErrorCode::PermissionDenied,
            ErrorKind::Authentication,
            false,
            "北航云盘拒绝本次登录",
        ));
    }
    if response.status != 200 {
        return Err(UbaaError::upstream_changed("北航云盘登录响应异常"));
    }
    let result: Value = serde_json::from_slice(&response.body).map_err(|_| parse::invalid())?;
    let redirect = result["redirect"].as_str().ok_or_else(parse::invalid)?;
    navigate(runtime, redirect, CALLBACK).await?;
    cached_oauth_token(runtime)?
        .ok_or_else(|| UbaaError::authentication_required("北航云盘没有返回有效授权"))
}
