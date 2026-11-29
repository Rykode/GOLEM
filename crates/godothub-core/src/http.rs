use std::sync::OnceLock;
use std::time::Duration;

pub fn client() -> Result<reqwest::Client, String> {
    static CLIENT: OnceLock<Result<reqwest::Client, String>> = OnceLock::new();
    CLIENT
        .get_or_init(|| {
            reqwest::Client::builder()
                .user_agent(format!("godot-hub/{}", crate::app_version()))
                .connect_timeout(Duration::from_secs(30))
                // Per read, not for the whole request, so a long download is fine while a server
                // that stops sending fails after a minute instead of leaving a spinner forever.
                .read_timeout(Duration::from_secs(60))
                .gzip(true)
                .build()
                .map_err(|e| e.to_string())
        })
        .clone()
}
