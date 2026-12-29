//! 只归档已发布的签名 APK。确认公开分享可下载且摘要一致后才对外通告。
use super::{BhpanItem, BhpanItemKind, BhpanTransfer, BhpanWriteIntent, SecretValue, UbaaClient};
use std::{collections::BTreeMap, env, fs, io::Write, path::Path};
use ubaa_core::facade::{
    BhpanPermission, BhpanShare, BhpanShareSettings, app_service::UpdateAsset,
};

type Result<T> = std::result::Result<T, &'static str>;
const ROOT: &str = "UBAA-Premium";
const NEVER: &str = "1970-01-01T08:00:00+08:00";

fn present(items: &[BhpanItem], name: &str, size: i64) -> Result<bool> {
    let mut matches = items.iter().filter(|item| item.name == name);
    match (matches.next(), matches.next()) {
        (None, None) => Ok(false),
        (Some(item), None) if item.kind == BhpanItemKind::File && item.bytes == Some(size) => {
            Ok(true)
        }
        _ => Err("同名条目不唯一、类型或长度不符，未覆盖"),
    }
}

fn read_only(share: &BhpanShare) -> bool {
    !share.password_required
        && share.limited_times == BhpanShareSettings::UNLIMITED_TIMES
        && share.permissions.len() == 2
        && share.permissions.contains(&BhpanPermission::Display)
        && share.permissions.contains(&BhpanPermission::Download)
        && share.item_kind == Some(BhpanItemKind::Folder)
}

// 首次公开前，目录中只能有本次正式包。禁止将已有的个人文件连带共享。
async fn only_release(client: &UbaaClient, root: &BhpanItem, asset: &UpdateAsset) -> Result<()> {
    let mut parent = root.clone();
    for name in &asset.bhpan.directory {
        let items = client
            .bhpan_list_complete(&parent.handle)
            .await
            .map_err(|_| "目录检查失败")?;
        let [item] = items.as_slice() else {
            return Err("目标包含其他内容，未公开");
        };
        if item.name != *name || item.kind != BhpanItemKind::Folder {
            return Err("目录不符，未公开");
        }
        parent = item.clone();
    }
    let files = client
        .bhpan_list_complete(&parent.handle)
        .await
        .map_err(|_| "文件检查失败")?;
    if files.len() != 1
        || !present(
            &files,
            &asset.name,
            i64::try_from(asset.size_bytes).map_err(|_| "无效长度")?,
        )?
    {
        return Err("目标包含其他文件，未公开");
    }
    Ok(())
}

async fn share_id(client: &UbaaClient, root: &BhpanItem, asset: &UpdateAsset) -> Result<String> {
    let records = client
        .bhpan_share_records(&root.handle)
        .await
        .map_err(|_| "分享记录读取失败")?;
    let share = match records.as_slice() {
        [existing] if read_only(existing) => existing,
        [] => {
            only_release(client, root, asset).await?;
            &client
                .bhpan_execute_write(BhpanWriteIntent::CreateShare {
                    item: root.handle.clone(),
                    settings: BhpanShareSettings {
                        title: ROOT.into(),
                        expires_at: NEVER.into(),
                        password: SecretValue::new(""),
                        keep_password: false,
                        limited_times: BhpanShareSettings::UNLIMITED_TIMES,
                        permissions: vec![BhpanPermission::Display, BhpanPermission::Download],
                    },
                })
                .await
                .map_err(|_| "创建分享未确认")?
                .share
                .ok_or("未取得分享回执")?
        }
        _ => return Err("已有分享不唯一或权限不符，未修改"),
    };
    let url = client
        .bhpan_share_link(&share.handle)
        .await
        .map_err(|_| "无法取得分享地址")?;
    url.strip_prefix("https://bhpan.buaa.edu.cn/link/")
        .map(str::to_owned)
        .ok_or("分享地址异常")
}

async fn publish(
    client: &UbaaClient,
    state: &Path,
    apk: &Path,
    asset: &UpdateAsset,
) -> Result<String> {
    let personal = client
        .bhpan_personal_root()
        .await
        .map_err(|_| "个人库读取失败")?
        .items
        .into_iter()
        .next()
        .ok_or("缺少个人库")?;
    let mut ledger = BTreeMap::new();
    let path = state.join("state.json");
    let root = super::folder(client, &personal, ROOT, &mut ledger, &path)
        .await
        .map_err(|_| "发布根目录无法确认")?;
    let mut parent = root.clone();
    for segment in &asset.bhpan.directory {
        parent = super::folder(client, &parent, segment, &mut ledger, &path)
            .await
            .map_err(|_| "版本目录无法确认")?;
    }
    let size = i64::try_from(asset.size_bytes).map_err(|_| "无效长度")?;
    let exists = async || {
        let items = client
            .bhpan_list_complete(&parent.handle)
            .await
            .map_err(|_| "发布目录读取失败")?;
        present(&items, &asset.name, size)
    };
    if exists().await? {
        // 分享尚未创建时也必须先确认同名文件是公开发布的原件。
        let current = client
            .bhpan_list_complete(&parent.handle)
            .await
            .map_err(|_| "读取同名文件失败")?;
        let item = current
            .iter()
            .find(|i| i.name == asset.name)
            .ok_or("待核对文件已变更")?;
        let copy = state.join("existing.apk");
        client
            .bhpan_download(
                std::slice::from_ref(&item.handle),
                &asset.name,
                copy.clone(),
                false,
                BhpanTransfer::new(),
            )
            .await
            .map_err(|_| "同名文件回读失败")?;
        if !asset
            .verify_file(&copy)
            .await
            .map_err(|_| "同名文件核对失败")?
        {
            return Err("同名文件内容不符，未覆盖或公开");
        }
    } else {
        client
            .bhpan_upload_file(
                &parent.handle,
                apk.to_owned(),
                &asset.name,
                BhpanTransfer::new(),
            )
            .await
            .map_err(|_| "上传结果未确认，未自动重试")?;
        if !exists().await? {
            return Err("上传后未找到文件");
        }
    }
    share_id(client, &root, asset).await
}

async fn connect() -> Result<(UbaaClient, std::path::PathBuf)> {
    let state = env::var_os("UBAA_PUBLISH_STATE")
        .map(std::path::PathBuf::from)
        .filter(|p| p.is_absolute() && p.is_dir())
        .ok_or("需要隔离的运行目录")?;
    let username = env::var("PREMIUM_BHPAN_USERNAME")
        .ok()
        .filter(|v| !v.trim().is_empty())
        .ok_or("未配置发布账号")?;
    let password = env::var("PREMIUM_BHPAN_PASSWORD")
        .ok()
        .filter(|v| !v.is_empty())
        .ok_or("未配置发布密码")?;
    let client = UbaaClient::open_bhpan_publisher(
        &state.join("session"),
        &username,
        SecretValue::new(password),
    )
    .await
    .map_err(|error| {
        eprintln!("北航云盘独立登录或个人库校验失败，错误码 {:?}", error.code);
        "未能建立云盘发布会话"
    })?;
    println!("已通过北航云盘独立账号认证并核对个人库");
    Ok((client, state))
}

pub(super) async fn inspect() -> Result<()> {
    let (client, _) = connect().await?;
    let personal = client
        .bhpan_personal_root()
        .await
        .map_err(|_| "个人库读取失败")?
        .items
        .into_iter()
        .next()
        .ok_or("缺少个人库")?;
    let entries = client
        .bhpan_list_complete(&personal.handle)
        .await
        .map_err(|_| "个人库列表读取失败")?;
    let mut matched = entries.iter().filter(|item| item.name == ROOT);
    match (matched.next(), matched.next()) {
        (None, None) => println!("个人库可读，发布目录尚未创建"),
        (Some(item), None) if item.kind == BhpanItemKind::Folder => {
            client
                .bhpan_list_complete(&item.handle)
                .await
                .map_err(|_| "发布目录不可读")?;
            println!("个人库及发布目录可读");
        }
        _ => return Err("发布目录名称冲突"),
    }
    Ok(())
}

pub(super) async fn run() -> Result<()> {
    let args: Vec<_> = env::args().skip(2).collect();
    let [tag, build, file, digest] = args.as_slice() else {
        return Err("缺少发布参数");
    };
    let apk = Path::new(file);
    let size = fs::symlink_metadata(apk)
        .ok()
        .filter(fs::Metadata::is_file)
        .ok_or("无效发布文件")?
        .len();
    let mut asset =
        UpdateAsset::premium(tag, build, "pending", size, digest).map_err(|_| "无效的发布信息")?;
    if apk.file_name().and_then(|v| v.to_str()) != Some(asset.name.as_str()) {
        return Err("发布包名不匹配");
    }
    if !asset.verify_file(apk).await.map_err(|_| "读取附件失败")? {
        return Err("附件内容与签名摘要不一致");
    }
    let output = env::var_os("GITHUB_OUTPUT").ok_or("缺少作业输出位置")?;
    let (client, state) = connect().await?;
    asset.bhpan.share_id = publish(&client, &state, apk, &asset).await?;
    drop(client);
    // 使用与客户端相同的无状态下载器，验证公开权限、目录解析、整包字节数和 SHA-256。
    let (_tx, cancel) = tokio::sync::watch::channel(false);
    asset
        .download_premium(&state.join("readback"), cancel, |_| {})
        .await
        .map_err(|_| "公开下载或完整性核对未通过")?;
    let mut out = fs::OpenOptions::new()
        .append(true)
        .open(output)
        .map_err(|_| "无法打开作业输出")?;
    writeln!(out, "share_id={}", asset.bhpan.share_id).map_err(|_| "无法写入作业结果")?;
    println!(
        "已通过公开分享回读并校验 {ROOT}/{}/{build}/{}",
        asset.bhpan.directory[0], asset.name
    );
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    use ubaa_core::facade::BhpanScope;

    #[test]
    fn 已有文件必须唯一且长度相等才可进入回读() {
        let mut item = BhpanItem {
            handle: "local".into(),
            name: "demo.apk".into(),
            kind: BhpanItemKind::File,
            bytes: Some(6),
            scope: BhpanScope::Personal,
            created_at: None,
            modified_at: None,
        };
        assert!(!present(&[], "demo.apk", 6).unwrap());
        assert!(present(std::slice::from_ref(&item), "demo.apk", 6).unwrap());
        assert!(present(std::slice::from_ref(&item), "demo.apk", 5).is_err());
        assert!(present(&[item.clone(), item.clone()], "demo.apk", 6).is_err());
        item.kind = BhpanItemKind::Folder;
        assert!(present(&[item], "demo.apk", 6).is_err());
    }

    #[test]
    fn 只复用无需密码的只读目录分享() {
        let mut share = BhpanShare {
            handle: "local".into(),
            title: ROOT.into(),
            item_kind: Some(BhpanItemKind::Folder),
            expires_at: NEVER.into(),
            password_required: false,
            limited_times: -1,
            permissions: vec![BhpanPermission::Download, BhpanPermission::Display],
            can_update: false,
        };
        assert!(read_only(&share));
        share.password_required = true;
        assert!(!read_only(&share));
        share.password_required = false;
        share.permissions.push(BhpanPermission::Modify);
        assert!(!read_only(&share));
    }
}
