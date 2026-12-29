//! Premium 只向固定的 GitHub 仓库读取公开发布信息。应用服务、统计与学校会话均不参与。
use super::{
    AppService, Error, Surface, UpdateAsset, UpdateBhpanSource, valid_digest, valid_release,
};
use crate::app_service::{
    AppBootstrapView, AppUpdateCheckError as Check, AppUpdateStatus, AppUpdateView,
    version::compare_versions,
};
use serde::Deserialize;
use std::time::Duration;

const LATEST: &str = "https://api.github.com/repos/StuHelper/UBAA-Premium/releases/latest";
const MARKER: &str = "<!-- premium-bhpan-v1:";

#[derive(Deserialize)]
struct Release {
    tag_name: String,
    draft: bool,
    prerelease: bool,
    body: String,
    assets: Vec<Asset>,
}

#[derive(Deserialize)]
struct Asset {
    name: String,
    size: u64,
    digest: String,
    state: String,
}

impl UpdateAsset {
    /// 发布工具与应用使用同一套标签、构建号、目录及文件名约定。
    ///
    /// # Errors
    /// 拒绝非正式版本、非法分享标识、构建号、长度或摘要。
    pub fn premium(
        tag: &str,
        build: &str,
        share_id: &str,
        size: u64,
        sha256: &str,
    ) -> Result<Self, Error> {
        let suffix = tag.strip_prefix('v').ok_or(Error::ManifestUnavailable)?;
        let version = if let Some((v, revision)) = suffix.split_once("-r") {
            if revision.starts_with('0')
                || revision.is_empty()
                || !revision.bytes().all(|c| c.is_ascii_digit())
            {
                return Err(Error::ManifestUnavailable);
            }
            v
        } else {
            suffix
        };
        let bhpan = UpdateBhpanSource {
            share_id: share_id.into(),
            directory: vec![format!("v{version}"), build.into()],
        };
        if !valid_release(version, build, &bhpan)
            || build.starts_with('0')
            || !matches!(build.parse::<u32>(), Ok(1..=2_100_000_000))
            || !valid_digest(sha256)
            || !(1..=u64::from(u32::MAX)).contains(&size)
        {
            return Err(Error::ManifestUnavailable);
        }
        Ok(Self {
            version: version.into(),
            build: build.into(),
            name: format!("UBAA-Premium-{suffix}-arm64-v8a.apk"),
            size_bytes: size,
            sha256: sha256.into(),
            bhpan,
            mirror_url: String::new(),
        })
    }
}

fn parse(bytes: &[u8]) -> Result<UpdateAsset, Check> {
    let release: Release = serde_json::from_slice(bytes).map_err(|_| Check::InvalidResponse)?;
    let [file] = release.assets.as_slice() else {
        return Err(Check::InvalidResponse);
    };
    let mut markers = release
        .body
        .lines()
        .filter_map(|line| line.strip_prefix(MARKER));
    let (build, id) = markers
        .next()
        .and_then(|s| s.strip_suffix(" -->"))
        .and_then(|s| s.split_once(':'))
        .ok_or(Check::InvalidResponse)?;
    if markers.next().is_some() || release.draft || release.prerelease || file.state != "uploaded" {
        return Err(Check::InvalidResponse);
    }
    let digest = file
        .digest
        .strip_prefix("sha256:")
        .ok_or(Check::InvalidResponse)?;
    let asset = UpdateAsset::premium(&release.tag_name, build, id, file.size, digest)
        .map_err(|_| Check::InvalidResponse)?;
    if file.name != asset.name {
        return Err(Check::InvalidResponse);
    }
    Ok(asset)
}

async fn latest() -> Result<UpdateAsset, Check> {
    let mut response = reqwest::Client::builder()
        .https_only(true)
        .redirect(reqwest::redirect::Policy::none())
        .timeout(Duration::from_secs(12))
        .user_agent("UBAA-Premium")
        .build()
        .map_err(|_| Check::Unavailable)?
        .get(LATEST)
        .send()
        .await
        .map_err(|_| Check::Network)?;
    if response.status() != 200 {
        return Err(Check::HttpStatus(response.status().as_u16()));
    }
    let mut body = Vec::new();
    while let Some(chunk) = response.chunk().await.map_err(|_| Check::Network)? {
        if body.len() + chunk.len() > 512 * 1024 {
            return Err(Check::InvalidResponse);
        }
        body.extend_from_slice(&chunk);
    }
    parse(&body)
}

fn view(current: &str, asset: &UpdateAsset) -> AppUpdateView {
    let latest = format!("{}+{}", asset.version, asset.build);
    let newer = current.split_once('+').is_some_and(|(_, n)| {
        asset.build.parse::<u32>().ok() > n.parse::<u32>().ok()
            && compare_versions(&latest, current).is_gt()
    });
    AppUpdateView {
        status: if newer {
            AppUpdateStatus::UpdateAvailable
        } else {
            AppUpdateStatus::UpToDate
        },
        latest_version: Some(latest),
        min_supported_version: None,
        url: None,
        release_notes: None,
        gate_active: false,
        available_dismissed: false,
        first_seen_at_ms: None,
    }
}

impl AppService {
    pub(crate) fn premium_view(&self) -> AppBootstrapView {
        let update = self
            .config
            .premium_version
            .as_deref()
            .filter(|_| self.surface == Surface::Gui && self.host_privacy_accepted())
            .and_then(|current| {
                self.premium_asset
                    .lock()
                    .ok()?
                    .as_ref()
                    .map(|a| view(current, a))
            });
        AppBootstrapView {
            update,
            announcements: vec![],
        }
    }

    pub(crate) async fn check_premium(&self) -> Result<AppBootstrapView, Check> {
        if self.surface != Surface::Gui || !self.host_privacy_accepted() {
            return Err(Check::Unconsented);
        }
        let asset = latest().await?;
        *self
            .premium_asset
            .lock()
            .map_err(|_| Check::StorageUnavailable)? = Some(asset);
        Ok(self.premium_view())
    }

    pub(super) fn selected_premium(&self) -> Result<UpdateAsset, Error> {
        let current = self
            .config
            .premium_version
            .as_deref()
            .ok_or(Error::Unavailable)?;
        if self.surface != Surface::Gui || !self.host_privacy_accepted() {
            return Err(Error::Unconsented);
        }
        self.premium_asset
            .lock()
            .map_err(|_| Error::Unavailable)?
            .as_ref()
            .filter(|asset| view(current, asset).status == AppUpdateStatus::UpdateAvailable)
            .cloned()
            .ok_or(Error::AssetNotFound)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::app_service::{AppServiceConfig, Platform};
    use serde_json::json;

    fn published() -> serde_json::Value {
        json!({
            "tag_name":"v2.4.2-r1","draft":false,"prerelease":false,
            "body":"更新说明\r\n<!-- premium-bhpan-v1:2421:demo -->\r\n",
            "assets":[{"name":"UBAA-Premium-2.4.2-r1-arm64-v8a.apk","size":6,
                "state":"uploaded","digest":format!("sha256:{}", "ab".repeat(32))}]
        })
    }

    #[test]
    fn 修订号沿用版本目录并按安卓构建号升级() {
        let a = parse(published().to_string().as_bytes()).unwrap();
        assert_eq!(a.bhpan.directory, ["v2.4.2", "2421"]);
        assert_eq!(a.bhpan.share_id, "demo");
        assert_eq!(a.mirror_url, "");
        for current in ["2.4.1+2410", "2.4.2+2420"] {
            assert_eq!(view(current, &a).status, AppUpdateStatus::UpdateAvailable);
        }
        for current in ["2.4.2+2421", "2.4.2+2422", "2.5.0+2419", "2.4.1+2422"] {
            assert_eq!(view(current, &a).status, AppUpdateStatus::UpToDate);
        }
    }

    #[test]
    fn 未确认云盘或附件不匹配时拒绝更新() {
        for (field, value) in [
            ("/draft", json!(true)),
            ("/prerelease", json!(true)),
            ("/body", json!("说明")),
            ("/body", json!("<!-- premium-bhpan-v1:2421:../x -->")),
            (
                "/body",
                json!("<!-- premium-bhpan-v1:2421:a -->\n<!-- premium-bhpan-v1:2421:b -->"),
            ),
            ("/assets/0/state", json!("new")),
            ("/assets/0/size", json!(0)),
            ("/assets/0/digest", json!("sha256:00")),
            ("/assets/0/name", json!("UBAA-2.4.2-android-arm64-v8a.apk")),
            ("/tag_name", json!("v2.4.2-r2")),
        ] {
            let mut data = published();
            *data.pointer_mut(field).unwrap() = value;
            assert!(parse(data.to_string().as_bytes()).is_err(), "{field}");
        }
    }

    #[tokio::test]
    async fn 独立更新遵守隐私门控且不启用普通版服务() {
        let dir = ubaa_test_support::test_temp_dir("premium_update").unwrap();
        let config = AppServiceConfig::from_build(
            None,
            Some("premium"),
            Some("2.4.2+2420"),
            Platform::Android,
            true,
        );
        let app = AppService::open(&dir, config, Surface::Gui, 31)
            .unwrap()
            .with_pending_host_privacy();
        assert!(app.endpoint().is_none());
        assert_eq!(
            app.check_update_now().await.unwrap_err(),
            Check::Unconsented
        );
        let a = parse(published().to_string().as_bytes()).unwrap();
        *app.premium_asset.lock().unwrap() = Some(a.clone());
        assert!(app.bootstrap_view().unwrap().update.is_none());
        assert_eq!(
            app.fetch_update_asset(&["arm64-v8a".into()]).await,
            Err(Error::Unconsented)
        );
        app.allow_host_privacy();
        let snapshot = app.snapshot().unwrap();
        assert!(!snapshot.can_telemetry());
        assert!(!snapshot.available);
        assert_eq!(
            app.bootstrap_view().unwrap().update.unwrap().status,
            AppUpdateStatus::UpdateAvailable
        );
        assert_eq!(
            app.fetch_update_asset(&["x86_64".into()]).await,
            Err(Error::AssetNotFound)
        );
        assert_eq!(
            app.fetch_update_asset(&["arm64-v8a".into()]).await.unwrap(),
            Some(a)
        );
    }
}
