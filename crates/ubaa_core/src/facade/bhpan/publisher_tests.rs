//! 使用脱敏的云盘独立登录响应验证发布工具的认证与传输边界。
use super::*;

const LOGIN: &str =
    "https://bhpan.buaa.edu.cn/anyshare/oauth2/login?redirect=%2Fanyshare%2Fzh-cn%2Fportal";
const PAGE: &str = "https://bhpan.buaa.edu.cn/oauth2/signin?login_challenge=sample";
const POST: &str = "https://bhpan.buaa.edu.cn/oauth2/signin";
const CALLBACK: &str = "https://bhpan.buaa.edu.cn/anyshare/oauth2/login/callback";
const FORM: &str = r#"<script type="application/json" id="__NEXT_DATA__">{"props":{"pageProps":{"challenge":"sample","csrftoken":"form-fixture","device":{"type":"fixture"},"authconfig":{}}}}</script>"#;

fn response(script: &Script, url: &'static str, status: u16, headers: &[(&str, &str)], body: &str) {
    let mut response = HttpResponse::new(status, url, body.as_bytes().to_vec());
    for &(k, v) in headers {
        response.headers.insert(k.into(), vec![v.into()]);
    }
    script.push_step(Step {
        method: if url == POST {
            HttpMethod::Post
        } else {
            HttpMethod::Get
        },
        path: url,
        token: None,
        secondary: None,
        body: None,
        response: Ok(response),
    });
}

fn publisher(script: &Script, form: &str) -> (UbaaClient, ubaa_test_support::TestTempDir) {
    response(script, LOGIN, 302, &[("Location", PAGE)], "");
    response(script, PAGE, 200, &[], form);
    let root = ubaa_test_support::test_temp_dir("publisher").unwrap();
    let client = UbaaClient::with_routing(
        script.clone(),
        Script::default(),
        FileSessionStore::new(&root).unwrap(),
        Some(ConnectionMode::Direct),
        TestProbe::Never,
    )
    .unwrap();
    (client, root)
}

#[tokio::test]
async fn 独立登录在无学校会话时使用云盘个人库且授权失效不走统一认证() {
    let script = Script::default();
    let (client, _dir) = publisher(&script, FORM);
    response(&script, POST, 200, &[], r#"{"redirect":"/oauth2/auth"}"#);
    response(
        &script,
        "https://bhpan.buaa.edu.cn/oauth2/auth",
        303,
        &[("Location", CALLBACK)],
        "",
    );
    response(
        &script,
        CALLBACK,
        200,
        &[(
            "Set-Cookie",
            "client.oauth2_token=personal-fixture; Path=/; Secure",
        )],
        "",
    );
    script.add(
        HttpMethod::Get,
        "/api/efast/v1/owned-doc-lib",
        None,
        br#"[{"id":"gns://fixture/target","name":"root"}]"#,
    );
    client
        .login_bhpan_publisher("synthetic", &SecretValue::new("fixture-password"))
        .await
        .unwrap();
    assert_eq!(client.active_routes(), []);
    let root = client.bhpan_personal_root().await.unwrap().items.remove(0);
    script.add(
        HttpMethod::Post,
        "/api/efast/v1/dir/create",
        Some(json!({"docid":"gns://fixture/target","name":"UBAA-Premium","ondup":1})),
        br#"{"docid":"gns://fixture/folder"}"#,
    );
    client
        .bhpan_execute_write(BhpanWriteIntent::CreateFolder {
            parent: root.handle.clone(),
            name: "UBAA-Premium".into(),
        })
        .await
        .unwrap();
    script.add(
        HttpMethod::Get,
        "/api/efast/v1/folders/gns%3A%2F%2Ffixture%2Ftarget/sub_objects?limit=1000",
        None,
        b"",
    );
    script.status(401);
    assert!(client.bhpan_list_complete(&root.handle).await.is_err());
    assert!(client.bhpan_personal_root().await.is_err());
    assert_eq!(client.active_routes(), []);
    script.done();
    let calls = script.calls.lock().unwrap();
    assert!(
        calls
            .iter()
            .all(|r| r.url.starts_with("https://bhpan.buaa.edu.cn/"))
    );
    let data: serde_json::Value = serde_json::from_slice(&calls[2].body).unwrap();
    assert_eq!(data["account"], "synthetic");
    assert_eq!(data["remember"], false);
    assert_eq!(data["_csrf"], "form-fixture");
    assert_eq!(data["device"]["type"], "fixture");
    assert_ne!(data["password"], "fixture-password");
}

#[tokio::test]
async fn 异源回调或登录拒绝不再发送请求() {
    for (status, body) in [
        (200, r#"{"redirect":"https://example.invalid/oauth2/auth"}"#),
        (200, r#"{"redirect":"//bhpan.buaa.edu.cn/oauth2/auth"}"#),
        (401, r#"{"error":"synthetic"}"#),
    ] {
        let script = Script::default();
        let (client, _dir) = publisher(&script, FORM);
        response(&script, POST, status, &[], body);
        assert!(
            client
                .login_bhpan_publisher("synthetic", &SecretValue::new("fixture"))
                .await
                .is_err()
        );
        script.done();
        assert_eq!(script.calls.lock().unwrap().len(), 3);
    }
}

#[tokio::test]
async fn 页面挑战不符或需要交互时不提交密码() {
    for page in [
        FORM.replace("sample", "unrelated"),
        FORM.replace(
            "\"authconfig\":{}",
            r#""authconfig":{"vcode_login_config":{"isenable":true,"passwderrcnt":0}}"#,
        ),
        FORM.replace(
            "\"authconfig\":{}",
            r#""authconfig":{"dualfactor_auth_server_status":{"otp":true}}"#,
        ),
    ] {
        let script = Script::default();
        let (client, _dir) = publisher(&script, &page);
        assert!(
            client
                .login_bhpan_publisher("synthetic", &SecretValue::new("fixture"))
                .await
                .is_err()
        );
        script.done();
        assert_eq!(script.calls.lock().unwrap().len(), 2);
    }
}
