//! Update notices for builds of this fork.
//!
//! Fork Build tags its releases `fork-<version>-<run>.<attempt>` and exports the tag as `TAG_NAME`
//! while compiling. Builds carrying such a tag look for a newer "latest" release of the fork
//! instead of asking RustDesk's server. All other builds keep the upstream behaviour.

use super::{clear_software_update_url, SOFTWARE_UPDATE_URL};
use hbb_common::{bail, get_version_number, ResultType};

const LATEST_RELEASE_API: &str =
    "https://api.github.com/repos/harrickeyh/rustdesk/releases/latest";
const RELEASE_TAG_PAGE: &str = "https://github.com/harrickeyh/rustdesk/releases/tag/";

/// Version, run number and attempt. Later builds compare greater.
pub(super) type BuildOrder = (i64, u64, u64);

fn parse_tag(tag: &str) -> Option<BuildOrder> {
    let (version, build) = tag.strip_prefix("fork-")?.split_once('-')?;
    let is_version = version.split('.').count() == 3
        && version
            .split('.')
            .all(|part| !part.is_empty() && part.chars().all(|c| c.is_ascii_digit()));
    if !is_version {
        return None;
    }
    let (run, attempt) = build.split_once('.')?;
    Some((
        get_version_number(version),
        run.parse().ok()?,
        attempt.parse().ok()?,
    ))
}

/// The build this app came from, or `None` if it is not a fork release.
pub(super) fn current_build() -> Option<BuildOrder> {
    parse_tag(option_env!("TAG_NAME")?)
}

pub(super) async fn check(current: BuildOrder) -> ResultType<()> {
    let client =
        crate::hbbs_http::create_http_client_async_with_url_strict(LATEST_RELEASE_API).await?;
    // GitHub rejects requests without a user agent.
    let response = client
        .get(LATEST_RELEASE_API)
        .header("User-Agent", "rustdesk")
        .send()
        .await?;
    let status = response.status();
    if status.as_u16() == 404 {
        // No release has been marked as latest yet.
        clear_software_update_url();
        return Ok(());
    }
    if !status.is_success() {
        bail!("Fork update check failed with HTTP status: {status}");
    }
    let release: serde_json::Value = serde_json::from_slice(&response.bytes().await?)?;
    let tag = release["tag_name"].as_str().unwrap_or_default();
    let Some(latest) = parse_tag(tag) else {
        bail!("Unexpected fork release tag: {tag}");
    };
    if latest <= current {
        clear_software_update_url();
        return Ok(());
    }
    let url = format!("{RELEASE_TAG_PAGE}{tag}");
    #[cfg(feature = "flutter")]
    {
        let event = serde_json::json!({"name": "check_software_update_finish", "url": &url});
        let _ = crate::flutter::push_global_event(
            crate::flutter::APP_TYPE_MAIN,
            event.to_string(),
        );
    }
    *SOFTWARE_UPDATE_URL.lock().unwrap() = url;
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::parse_tag;

    #[test]
    fn orders_fork_builds() {
        let current = parse_tag("fork-1.5.5-9.1").unwrap();
        for newer in [
            "fork-1.5.5-9.2",
            "fork-1.5.5-10.1",
            "fork-1.5.6-11.1",
            "fork-1.10.0-12.1",
        ] {
            assert!(parse_tag(newer).unwrap() > current, "{newer}");
        }
        assert!(parse_tag("fork-1.5.5-8.3").unwrap() < current);
        for other in [
            "",
            "nightly",
            "1.5.5",
            "fork-1.5.5",
            "fork-1.5-2.1",
            "fork-1.5.5-2",
            "fork-a.b.c-1.1",
            "fork-1.5.5-2.1/x",
        ] {
            assert!(parse_tag(other).is_none(), "{other}");
        }
    }
}
