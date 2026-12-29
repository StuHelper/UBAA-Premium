//! 通过 Core facade 分发普通版发布目录或 Premium 已公开的签名 APK。
use serde::Deserialize;
use std::{collections::BTreeMap, env, fs, path::Path};
use ubaa_core::facade::{
    BhpanItem, BhpanItemKind, BhpanRootKind, BhpanWriteIntent, ConnectionMode, DualLoginInput,
    ErrorCode, InteractiveRouteResult, InteractiveRouteState, SecretValue, UbaaClient,
};

use ubaa_core::facade::bhpan::BhpanTransfer;

mod premium;
mod state;

type Result<T> = std::result::Result<T, Box<dyn std::error::Error>>;
#[derive(Deserialize)]
struct Asset {
    name: String,
    size: u64,
}
#[derive(Deserialize)]
struct Manifest {
    version: String,
    build: String,
    assets: Vec<Asset>,
}

fn save(path: &Path, state: &BTreeMap<String, String>) -> Result<()> {
    let pending = path.with_extension("pending");
    fs::write(&pending, serde_json::to_vec(state)?)?;
    fs::rename(pending, path)?;
    Ok(())
}
async fn folder(
    client: &UbaaClient,
    parent: &BhpanItem,
    name: &str,
    state: &mut BTreeMap<String, String>,
    path: &Path,
) -> Result<BhpanItem> {
    let key = format!("directory/{name}");
    let matches: Vec<_> = client
        .bhpan_list_complete(&parent.handle)
        .await?
        .into_iter()
        .filter(|item| item.name == name)
        .collect();
    if matches.len() == 1 && matches[0].kind == BhpanItemKind::Folder {
        state.insert(key, "complete".into());
        save(path, state)?;
        return Ok(matches[0].clone());
    }
    if !matches.is_empty() || state.get(&key).is_some_and(|value| value != "failed") {
        return Err("目录创建结果待核对，停止重复写入".into());
    }
    state.insert(key.clone(), "pending".into());
    save(path, state)?;
    match client
        .bhpan_execute_write(BhpanWriteIntent::CreateFolder {
            parent: parent.handle.clone(),
            name: name.into(),
        })
        .await
    {
        Ok(_) => {
            state.insert(key, "complete".into());
            save(path, state)?;
        }
        Err(error) => {
            state.insert(
                key,
                if matches!(error.code, ErrorCode::Timeout | ErrorCode::NetworkError) {
                    "unknown"
                } else {
                    "failed"
                }
                .into(),
            );
            save(path, state)?;
            return Err(error.into());
        }
    }
    let items = client.bhpan_list_complete(&parent.handle).await?;
    let mut entries = items.into_iter().filter(|item| item.name == name);
    match (entries.next(), entries.next()) {
        (Some(item), None) if item.kind == BhpanItemKind::Folder => Ok(item),
        _ => Err("创建后无法唯一确认发布目录".into()),
    }
}

fn check_direct(routes: &[InteractiveRouteResult], submitting: bool) -> Result<()> {
    let route = routes
        .iter()
        .find(|r| r.route == ConnectionMode::Direct)
        .ok_or("缺少 Direct 认证结果")?;
    match route.state {
        InteractiveRouteState::Ready => Ok(()),
        InteractiveRouteState::Prepared | InteractiveRouteState::CaptchaRequired if !submitting => {
            Ok(())
        }
        InteractiveRouteState::CaptchaRequired => {
            eprintln!("学校统一认证需要人工验证码");
            Err("需要人工验证".into())
        }
        _ => {
            if let Some(error) = &route.error {
                eprintln!("Direct 认证未就绪，状态码 {:?}", error.code);
            }
            Err("Direct 认证未就绪".into())
        }
    }
}

async fn login(client: &UbaaClient, username: String, password: SecretValue) -> Result<()> {
    let login = client.interactive_login_cancellation().begin(&username)?;
    println!("准备 Direct 登录");
    let prepared = client.prepare_quiet_login_for(&login).await?;
    check_direct(&prepared.routes, false)?;
    let outcome = client
        .submit_quiet_login(&login, DualLoginInput { username, password })
        .await?;
    // 静默提交成功返回时也可能停在验证码或拒绝状态。先接纳就绪路线，再建立云盘会话。
    check_direct(&outcome.routes, true)?;
    client
        .continue_interactive_login(&login, ConnectionMode::Direct, false)
        .await?;
    println!("Direct 登录已确认，进入云盘认证");
    client.bhpan_login().await?;
    println!("云盘认证完成");
    Ok(())
}

#[test]
fn 未就绪的直连不能进入云盘即使另一路线成功() {
    let route = |route, state| InteractiveRouteResult {
        route,
        state,
        challenge: None,
        valid_for_millis: 0,
        frame: None,
        error: None,
    };
    for state in [
        InteractiveRouteState::Prepared,
        InteractiveRouteState::CaptchaRequired,
        InteractiveRouteState::Failed,
        InteractiveRouteState::Ready,
    ] {
        let routes = [
            route(ConnectionMode::WebVpn, InteractiveRouteState::Ready),
            route(ConnectionMode::Direct, state),
        ];
        assert_eq!(
            check_direct(&routes, false).is_ok(),
            state != InteractiveRouteState::Failed
        );
        assert_eq!(
            check_direct(&routes, true).is_ok(),
            state == InteractiveRouteState::Ready
        );
    }
}

async fn authenticate(client: &UbaaClient) -> Result<BhpanItem> {
    login(
        client,
        env::var("UBAA_TEST_USERNAME").map_err(|_| "无法读取 UBAA_TEST_USERNAME")?,
        SecretValue::new(
            env::var("UBAA_TEST_PASSWORD").map_err(|_| "无法读取 UBAA_TEST_PASSWORD")?,
        ),
    )
    .await?;
    let target = env::var("UBAA_BHPAN_TARGET").map_err(|_| "无法读取 UBAA_BHPAN_TARGET")?;
    println!("读取个人授权目录");
    let roots = client.bhpan_roots(BhpanRootKind::All).await?;
    let mut parents = roots.items;
    let parent = loop {
        let mut matches = Vec::new();
        for item in parents {
            let locator = client.bhpan_item_locator(&item.handle)?;
            if target == locator || target.starts_with(&(locator.clone() + "/")) {
                matches.push((item, locator));
            }
        }
        if matches.len() != 1 {
            return Err("无法从个人授权目录唯一定位发布分享".into());
        }
        let (item, locator) = matches.remove(0);
        if locator == target {
            break item;
        }
        parents = client.bhpan_list(&item.handle).await?.items;
    };
    Ok(parent)
}
async fn run() -> Result<()> {
    let directory = env::args().nth(1).ok_or("缺少发布目录")?;
    let inspect = directory == "--inspect";
    let base = env::var("UBAA_PUBLISH_STATE").unwrap_or_else(|_| "/var/lib/ubaa/bhpan".into());
    fs::create_dir_all(&base)?;
    let client = UbaaClient::open_with_route_pin(
        Path::new(&base).join("session"),
        Some(ConnectionMode::Direct),
    )?;
    let parent = authenticate(&client).await?;
    if inspect {
        println!("Direct 登录成功，已定位可写授权的现有发布目录");
        return Ok(());
    }
    let directory = Path::new(&directory);
    let manifest: Manifest = serde_json::from_slice(&fs::read(directory.join("release.json"))?)?;
    UbaaClient::validate_bhpan_name(&manifest.version)?;
    if !manifest.build.bytes().all(|byte| byte.is_ascii_digit()) {
        return Err("无效构建号".into());
    }
    let state_path = Path::new(&base).join(format!("{}-{}.json", manifest.version, manifest.build));
    let mut state = if state_path.exists() {
        serde_json::from_slice(&fs::read(&state_path)?)?
    } else {
        BTreeMap::new()
    };
    let version = folder(
        &client,
        &parent,
        &format!("v{}", manifest.version),
        &mut state,
        &state_path,
    )
    .await?;
    let build = folder(&client, &version, &manifest.build, &mut state, &state_path).await?;
    let mut assets = manifest.assets;
    assets.push(Asset {
        name: "release.json".into(),
        size: fs::metadata(directory.join("release.json"))?.len(),
    });
    upload_assets(&client, directory, &build, assets, &mut state, &state_path).await?;
    Ok(())
}
async fn upload_assets(
    client: &UbaaClient,
    directory: &Path,
    build: &BhpanItem,
    assets: Vec<Asset>,
    state: &mut BTreeMap<String, String>,
    state_path: &Path,
) -> Result<()> {
    for asset in assets {
        let expected_size = i64::try_from(asset.size)?;
        UbaaClient::validate_bhpan_name(&asset.name)?;
        let existing = client
            .bhpan_list(&build.handle)
            .await?
            .items
            .into_iter()
            .find(|item| item.name == asset.name);
        let previous = state.get(&asset.name).map(String::as_str);
        if state::skip(
            previous,
            existing.as_ref().map_or(state::Existing::Missing, |item| {
                item.bytes
                    .map_or(state::Existing::Folder, state::Existing::File)
            }),
            expected_size,
        )? {
            continue;
        }
        state.insert(asset.name.clone(), "pending".into());
        save(state_path, state)?;
        match client
            .bhpan_upload_file(
                &build.handle,
                directory.join(&asset.name),
                &asset.name,
                BhpanTransfer::new(),
            )
            .await
        {
            Ok(_) => {
                state.insert(asset.name.clone(), "complete".into());
                save(state_path, state)?;
            }
            Err(error) => {
                state.insert(
                    asset.name.clone(),
                    if matches!(error.code, ErrorCode::Timeout | ErrorCode::NetworkError) {
                        "unknown"
                    } else {
                        "failed"
                    }
                    .into(),
                );
                save(state_path, state)?;
                return Err(error.into());
            }
        }
        let verified = client
            .bhpan_list(&build.handle)
            .await?
            .items
            .into_iter()
            .any(|item| item.name == asset.name && item.bytes == Some(expected_size));
        if !verified {
            return Err("云盘上传后文件长度核对失败".into());
        }
        println!("云盘文件已核对：{}", asset.name);
    }
    Ok(())
}
fn failure_message(error: &(dyn std::error::Error + 'static)) -> String {
    if let Some(core) = error.downcast_ref::<ubaa_core::facade::UbaaError>() {
        format!(
            "{:?} ({:?})：{}，诊断：{:?}",
            core.code,
            core.kind,
            core.message,
            core.diagnostic()
        )
    } else {
        error.to_string()
    }
}

#[test]
fn 发布失败保留本地原因和公开诊断() {
    let message = failure_message(&ubaa_core::facade::UbaaError::invalid_input("发布目录无效"));
    for part in [
        "InvalidInput",
        "Input",
        "发布目录无效",
        "tools/bhpan_publish/src/main.rs:",
    ] {
        assert!(message.contains(part));
    }
    assert_eq!(
        failure_message(&std::io::Error::other("文件不可读")),
        "文件不可读"
    );
}

#[tokio::main]
async fn main() {
    if env::args().nth(1).as_deref() == Some("--premium-apk") {
        // 托管 Runner 的日志对外可见，不回显账号、临时授权、远端对象名或认证响应。
        if let Err(stage) = premium::run().await {
            eprintln!("Premium 云盘分发未完成：{stage}。请先核对个人云盘，再决定是否重跑该作业。");
            std::process::exit(1);
        }
        return;
    }
    if let Err(error) = run().await {
        eprintln!("云盘发布失败：{}", failure_message(error.as_ref()));
        std::process::exit(1);
    }
}
