//! Pull request and CI status of a branch, read from GitHub or GitLab with the account the user signed in with.
//!
//! The status is decoration, so nothing here is ever shown as an error. A lookup ends one of three ways: an answer, a
//! lasting "nothing there" (no account, unknown host, 404, no pull request: `Ok(None)` / state `none`), or a passing
//! problem (offline, rate limit, host error, a half-read answer). A passing problem keeps the last known answer, and
//! only when there is none the entry points return `Err`, so the caller keeps whatever it shows. A branch is asked about
//! at most once per [`MIN_POLL_SECS`], and unchanged answers are revalidated with ETags. Tokens only go into an
//! `Authorization` header, never a URL, a log line, an error or a cache key.

use crate::git_auth::{self, RemoteHost};
use crate::AppHandle;
use serde::{Deserialize, Serialize};
use serde_json::Value;
use std::collections::HashMap;
use std::fmt;
use std::future::Future;
use std::hash::{Hash, Hasher};
use std::sync::Mutex;
use std::time::Duration;

/// A branch is never asked about more often than this, whatever the caller does.
pub const MIN_POLL_SECS: i64 = 60;
/// After a rate limit the host is left alone for longer: this long when the host does not say how long.
const RATE_LIMIT_BACKOFF_SECS: i64 = 300;
/// A host that asks for a longer pause than this is still asked again after it.
const RATE_LIMIT_MAX_SECS: i64 = 900;
const PAGE_SIZE: usize = 100;
const MAX_PAGES: usize = 10;
const CACHE_LIMIT: usize = 512;
const HTTP_TIMEOUT: Duration = Duration::from_secs(10);

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum PrState {
    Open,
    Merged,
    Closed,
    Draft,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum PrReview {
    Approved,
    ChangesRequested,
    Pending,
    None,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct PrInfo {
    pub number: u32,
    pub title: String,
    pub url: String,
    pub state: PrState,
    pub review: PrReview,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum CheckState {
    Success,
    Failure,
    Pending,
    None,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct ChecksSummary {
    pub state: CheckState,
    pub passed: u32,
    pub failed: u32,
    pub pending: u32,
    pub url: String,
}

impl ChecksSummary {
    fn none() -> Self {
        ChecksSummary {
            state: CheckState::None,
            passed: 0,
            failed: 0,
            pending: 0,
            url: String::new(),
        }
    }

    fn from_counts(passed: u32, failed: u32, pending: u32, url: String) -> Self {
        let state = if failed > 0 {
            CheckState::Failure
        } else if pending > 0 {
            CheckState::Pending
        } else if passed > 0 {
            CheckState::Success
        } else {
            CheckState::None
        };
        ChecksSummary {
            state,
            passed,
            failed,
            pending,
            url,
        }
    }
}

// ---------------------------------------------------------------------------------------------------------------
// HTTP seam

pub struct HttpRequest {
    pub url: String,
    pub token: String,
    pub etag: Option<String>,
}

pub struct HttpResponse {
    pub status: u16,
    pub body: String,
    pub etag: Option<String>,
    /// 429, or a 403 that says the quota is used up.
    pub rate_limited: bool,
    /// How long the host asked to wait (`Retry-After`, or the quota's reset time minus now), in seconds.
    pub retry_after: Option<i64>,
}

/// Seconds to leave the host alone when this response is a rate limit, None when it is not one. `Retry-After` wins over
/// the reset time of the quota; with neither the default applies. Never more than [`RATE_LIMIT_MAX_SECS`].
pub(crate) fn rate_limit_wait(
    status: u16,
    remaining_zero: bool,
    retry_after: Option<&str>,
    reset_epoch: Option<&str>,
    body: &str,
    now: i64,
) -> Option<i64> {
    let retry = retry_after.and_then(|v| v.trim().parse::<i64>().ok());
    let limited = status == 429
        || (status == 403
            && (remaining_zero
                || retry.is_some()
                || body.to_ascii_lowercase().contains("rate limit")));
    if !limited {
        return None;
    }
    let wait = retry
        .or_else(|| {
            reset_epoch
                .and_then(|v| v.trim().parse::<i64>().ok())
                .map(|at| at - now)
        })
        .unwrap_or(RATE_LIMIT_BACKOFF_SECS);
    Some(wait.clamp(1, RATE_LIMIT_MAX_SECS))
}

async fn http_get(req: HttpRequest) -> Result<HttpResponse, String> {
    let client = crate::http::client()?;
    let mut builder = client
        .get(&req.url)
        .timeout(HTTP_TIMEOUT)
        .header("Accept", "application/vnd.github+json")
        .header("Authorization", format!("Bearer {}", req.token));
    if let Some(etag) = &req.etag {
        builder = builder.header("If-None-Match", etag);
    }
    // Reqwest errors can carry the url; it holds no secret, but the message is dropped anyway: callers only need "failed".
    let resp = builder
        .send()
        .await
        .map_err(|_| "request failed".to_string())?;
    let status = resp.status().as_u16();
    let header = |name: &str| {
        resp.headers()
            .get(name)
            .and_then(|v| v.to_str().ok())
            .map(str::to_string)
    };
    let etag = header("etag");
    let remaining_zero = header("x-ratelimit-remaining")
        .or_else(|| header("ratelimit-remaining"))
        .as_deref()
        == Some("0");
    let retry_after = header("retry-after");
    let reset = header("x-ratelimit-reset").or_else(|| header("ratelimit-reset"));
    let body = resp
        .text()
        .await
        .map_err(|_| "request failed".to_string())?;
    let wait = rate_limit_wait(
        status,
        remaining_zero,
        retry_after.as_deref(),
        reset.as_deref(),
        &body,
        now_secs(),
    );
    Ok(HttpResponse {
        status,
        body,
        etag,
        rate_limited: wait.is_some(),
        retry_after: wait,
    })
}

// ---------------------------------------------------------------------------------------------------------------
// Caches (process wide, keyed by what is asked, so two sidebars asking the same thing share one answer)

/// One cached answer. A failed lookup does not erase what was known: the last good answer is kept and served while the
/// host cannot be reached (`failed`), so a chip does not vanish on a bad minute.
#[derive(Clone)]
struct Slot<T> {
    /// Not asked again before this time (unix seconds).
    until: i64,
    last: Option<T>,
}

impl<T: Clone> Slot<T> {
    fn answer(&self) -> Result<T, Unavailable> {
        self.last.clone().ok_or(Unavailable)
    }
}

/// The answer is not known right now (offline, rate limited, host error) and there is no earlier one to show.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Unavailable;

impl fmt::Display for Unavailable {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str("status unavailable")
    }
}

#[derive(Default)]
struct Caches {
    /// (account, url) -> (etag, body)
    etags: HashMap<String, (String, Value)>,
    prs: HashMap<String, Slot<Option<PrInfo>>>,
    checks: HashMap<String, Slot<ChecksSummary>>,
    /// api base -> when a rate limited host may be asked again. Every branch of that host waits, not just the one that hit it.
    limited_until: HashMap<String, i64>,
}

static CACHES: Mutex<Option<Caches>> = Mutex::new(None);

fn caches<R>(f: impl FnOnce(&mut Caches) -> R) -> R {
    let mut guard = CACHES.lock().unwrap_or_else(|e| e.into_inner());
    let c = guard.get_or_insert_with(Caches::default);
    if c.etags.len() > CACHE_LIMIT {
        c.etags.clear();
    }
    if c.prs.len() > CACHE_LIMIT {
        c.prs.clear();
    }
    if c.checks.len() > CACHE_LIMIT {
        c.checks.clear();
    }
    f(c)
}

/// A stand-in for the account behind a token, so the answers of one account never reach another. The token itself is
/// never part of a key.
fn account_id(token: &str) -> String {
    let mut h = std::collections::hash_map::DefaultHasher::new();
    "godothub-pr".hash(&mut h);
    token.hash(&mut h);
    format!("{:016x}", h.finish())
}

/// Why a lookup produced nothing.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum Fail {
    /// A real "nothing there" (404, no access): a lasting answer.
    Missing,
    /// Rate limited; the host asked for this many seconds.
    Limited(i64),
    /// Offline, a host error or a half-read answer: a passing problem, keep what was known.
    Offline,
}

impl Fail {
    fn hold_secs(self) -> i64 {
        match self {
            Fail::Limited(secs) => secs,
            _ => MIN_POLL_SECS,
        }
    }
}

async fn get_json<F, Fut>(fetch: &F, url: &str, token: &str) -> Result<Value, Fail>
where
    F: Fn(HttpRequest) -> Fut,
    Fut: Future<Output = Result<HttpResponse, String>>,
{
    let cache_key = format!("{}|{url}", account_id(token));
    let known = caches(|c| c.etags.get(&cache_key).cloned());
    let resp = fetch(HttpRequest {
        url: url.to_string(),
        token: token.to_string(),
        etag: known.as_ref().map(|(e, _)| e.clone()),
    })
    .await
    .map_err(|_| Fail::Offline)?;
    if resp.rate_limited {
        return Err(Fail::Limited(
            resp.retry_after
                .unwrap_or(RATE_LIMIT_BACKOFF_SECS)
                .clamp(1, RATE_LIMIT_MAX_SECS),
        ));
    }
    if resp.status == 304 {
        return known.map(|(_, body)| body).ok_or(Fail::Offline);
    }
    // A host error or a timeout passes; a 404 or a refusal is an answer.
    if resp.status >= 500 || resp.status == 408 {
        return Err(Fail::Offline);
    }
    if !(200..300).contains(&resp.status) {
        return Err(Fail::Missing);
    }
    let body: Value = serde_json::from_str(&resp.body).map_err(|_| Fail::Offline)?;
    if let Some(etag) = resp.etag {
        caches(|c| c.etags.insert(cache_key, (etag, body.clone())));
    }
    Ok(body)
}

/// A secondary lookup: a missing answer is fine, only an outage or a rate limit aborts the whole lookup.
fn optional(result: Result<Value, Fail>) -> Result<Option<Value>, Fail> {
    match result {
        Ok(v) => Ok(Some(v)),
        Err(Fail::Missing) => Ok(None),
        Err(e) => Err(e),
    }
}

// ---------------------------------------------------------------------------------------------------------------
// Targets

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub(crate) enum Provider {
    GitHub,
    GitLab,
}

#[derive(Clone)]
pub(crate) struct Target {
    pub provider: Provider,
    /// `https://api.github.com`, or the GitLab base url without a trailing slash.
    pub api_base: String,
    /// `owner/repo`, or `group/subgroup/project`.
    pub repo_path: String,
    pub web_url: String,
    pub token: String,
}

impl fmt::Debug for Target {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("Target")
            .field("provider", &self.provider)
            .field("api_base", &self.api_base)
            .field("repo_path", &self.repo_path)
            .field("web_url", &self.web_url)
            .field("token", &"<redacted>")
            .finish()
    }
}

/// A path segment of a repository name: letters, digits, `-`, `_` and `.`, and never `.` or `..` themselves.
fn name_segment_ok(s: &str) -> bool {
    !s.is_empty()
        && s != "."
        && s != ".."
        && s.chars()
            .all(|c| c.is_ascii_alphanumeric() || matches!(c, '-' | '_' | '.'))
}

impl Target {
    /// Keyed by what is asked and by the account asking: switching account never shows the other one's answer.
    fn key(&self, what: &str, name: &str) -> String {
        format!(
            "{what}|{}|{}|{}|{name}",
            self.api_base,
            self.repo_path,
            account_id(&self.token)
        )
    }

    /// The repository's path segments, decoded once (a path that arrives already percent-encoded is not encoded again)
    /// and checked. None when anything in it could change the meaning of the url it is put into.
    fn segments(&self) -> Option<Vec<String>> {
        let decoded = pct_decode(&self.repo_path);
        let segs: Vec<String> = decoded.split('/').map(str::to_string).collect();
        let shape_ok = match self.provider {
            Provider::GitHub => segs.len() == 2,
            Provider::GitLab => segs.len() >= 2,
        };
        (shape_ok && segs.iter().all(|s| name_segment_ok(s))).then_some(segs)
    }

    fn gitlab_project(&self) -> String {
        let joined = self.segments().unwrap_or_default().join("/");
        format!("{}/api/v4/projects/{}", self.api_base, pct_encode(&joined))
    }

    fn github_repo(&self) -> String {
        let segs: Vec<String> = self
            .segments()
            .unwrap_or_default()
            .iter()
            .map(|s| pct_encode(s))
            .collect();
        format!("{}/repos/{}", self.api_base, segs.join("/"))
    }
}

/// Percent-encoding for a path component or a query value: everything but the unreserved characters. (Not the form
/// encoding of `git_auth::encode_component`, which turns a space into `+`.)
fn pct_encode(s: &str) -> String {
    let mut out = String::with_capacity(s.len());
    for b in s.bytes() {
        if b.is_ascii_alphanumeric() || matches!(b, b'-' | b'.' | b'_' | b'~') {
            out.push(b as char);
        } else {
            out.push_str(&format!("%{b:02X}"));
        }
    }
    out
}

/// Undoes `%XX` escapes; anything that is not a valid escape stays as it is.
fn pct_decode(s: &str) -> String {
    let b = s.as_bytes();
    let mut out = Vec::with_capacity(b.len());
    let mut i = 0;
    while i < b.len() {
        if b[i] == b'%' && i + 2 < b.len() {
            let hex = std::str::from_utf8(&b[i + 1..i + 3]).ok();
            if let Some(v) = hex.and_then(|h| u8::from_str_radix(h, 16).ok()) {
                out.push(v);
                i += 3;
                continue;
            }
        }
        out.push(b[i]);
        i += 1;
    }
    String::from_utf8_lossy(&out).into_owned()
}

/// The repository and account behind `branch`'s remote, or None when there is nothing to ask (no remote, a host the
/// user has no account for, or no token).
pub(crate) async fn resolve_target(
    app: &AppHandle,
    path: &str,
    branch: &str,
) -> Option<(Target, String)> {
    let (path, local) = (path.to_string(), branch.to_string());
    let repo =
        tokio::task::spawn_blocking(move || git_auth::resolve_remote_repo(&path, Some(&local)))
            .await
            .ok()??;
    let (provider, api_base, token) = match git_auth::remote_host(app, &repo.web_url).await {
        RemoteHost::GitHub => (
            Provider::GitHub,
            "https://api.github.com".to_string(),
            git_auth::github_oauth_token(app)?,
        ),
        RemoteHost::GitLab {
            api_base,
            token: Some(token),
        } => (Provider::GitLab, api_base, token),
        _ => return None,
    };
    if token.trim().is_empty() {
        return None;
    }
    let remote_branch = repo.branch.clone();
    Some((
        Target {
            provider,
            api_base,
            repo_path: repo.repo_path,
            web_url: repo.web_url,
            token,
        },
        remote_branch,
    ))
}

// ---------------------------------------------------------------------------------------------------------------
// Public entry points

fn now_secs() -> i64 {
    std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map(|d| d.as_secs() as i64)
        .unwrap_or(0)
}

/// The newest pull (or merge) request whose source is `branch`, preferring one that is still open. `Ok(None)` is a
/// lasting "there is none"; `Err` means it cannot be known right now and the caller should keep what it has.
pub async fn git_pull_request_for_branch(
    app: AppHandle,
    path: String,
    branch: String,
) -> Result<Option<PrInfo>, String> {
    let Some((target, remote_branch)) = resolve_target(&app, &path, &branch).await else {
        return Ok(None);
    };
    pull_request_with(&target, &remote_branch, now_secs(), http_get)
        .await
        .map_err(|e| e.to_string())
}

/// The CI state of the tip of `git_ref` (a branch or a commit) on the remote. State `none` is a lasting "no checks";
/// `Err` means it cannot be known right now and the caller should keep what it has.
pub async fn git_checks_for_ref(
    app: AppHandle,
    path: String,
    git_ref: String,
) -> Result<ChecksSummary, String> {
    let Some((target, remote_ref)) = resolve_target(&app, &path, &git_ref).await else {
        return Ok(ChecksSummary::none());
    };
    checks_with(&target, &remote_ref, now_secs(), http_get)
        .await
        .map_err(|e| e.to_string())
}

fn host_limited(target: &Target, now: i64) -> bool {
    caches(|c| {
        c.limited_until
            .get(&target.api_base)
            .is_some_and(|until| now < *until)
    })
}

fn note_failure(target: &Target, fail: Fail, now: i64) {
    if let Fail::Limited(secs) = fail {
        caches(|c| c.limited_until.insert(target.api_base.clone(), now + secs));
    }
}

async fn pull_request_with<F, Fut>(
    target: &Target,
    branch: &str,
    now: i64,
    fetch: F,
) -> Result<Option<PrInfo>, Unavailable>
where
    F: Fn(HttpRequest) -> Fut,
    Fut: Future<Output = Result<HttpResponse, String>>,
{
    if target.segments().is_none() {
        return Ok(None);
    }
    let key = target.key("pr", branch);
    let slot = caches(|c| c.prs.get(&key).cloned());
    if let Some(slot) = &slot {
        if now < slot.until {
            return slot.answer();
        }
    }
    let last = slot.and_then(|s| s.last);
    if host_limited(target, now) {
        return last.ok_or(Unavailable);
    }
    let (value, hold) = match lookup_pr(target, branch, &fetch).await {
        Ok(pr) => (Some(pr), MIN_POLL_SECS),
        // Nothing there is an answer; a passing problem keeps the last one.
        Err(Fail::Missing) => (Some(None), MIN_POLL_SECS),
        Err(fail) => {
            note_failure(target, fail, now);
            (None, fail.hold_secs())
        }
    };
    let last = value.or(last);
    caches(|c| {
        c.prs.insert(
            key,
            Slot {
                until: now + hold,
                last: last.clone(),
            },
        )
    });
    last.ok_or(Unavailable)
}

async fn checks_with<F, Fut>(
    target: &Target,
    git_ref: &str,
    now: i64,
    fetch: F,
) -> Result<ChecksSummary, Unavailable>
where
    F: Fn(HttpRequest) -> Fut,
    Fut: Future<Output = Result<HttpResponse, String>>,
{
    if target.segments().is_none() {
        return Ok(ChecksSummary::none());
    }
    let key = target.key("checks", git_ref);
    let slot = caches(|c| c.checks.get(&key).cloned());
    if let Some(slot) = &slot {
        if now < slot.until {
            return slot.answer();
        }
    }
    let last = slot.and_then(|s| s.last);
    if host_limited(target, now) {
        return last.ok_or(Unavailable);
    }
    let (value, hold) = match lookup_checks(target, git_ref, &fetch).await {
        Ok(summary) => (Some(summary), MIN_POLL_SECS),
        Err(Fail::Missing) => (Some(ChecksSummary::none()), MIN_POLL_SECS),
        Err(fail) => {
            note_failure(target, fail, now);
            (None, fail.hold_secs())
        }
    };
    let last = value.or(last);
    caches(|c| {
        c.checks.insert(
            key,
            Slot {
                until: now + hold,
                last: last.clone(),
            },
        )
    });
    last.ok_or(Unavailable)
}

async fn lookup_pr<F, Fut>(t: &Target, branch: &str, fetch: &F) -> Result<Option<PrInfo>, Fail>
where
    F: Fn(HttpRequest) -> Fut,
    Fut: Future<Output = Result<HttpResponse, String>>,
{
    match t.provider {
        Provider::GitHub => github_pr(t, branch, fetch).await,
        Provider::GitLab => gitlab_mr(t, branch, fetch).await,
    }
}

async fn lookup_checks<F, Fut>(t: &Target, git_ref: &str, fetch: &F) -> Result<ChecksSummary, Fail>
where
    F: Fn(HttpRequest) -> Fut,
    Fut: Future<Output = Result<HttpResponse, String>>,
{
    match t.provider {
        Provider::GitHub => github_checks(t, git_ref, fetch).await,
        Provider::GitLab => gitlab_checks(t, git_ref, fetch).await,
    }
}

fn str_of(v: &Value, key: &str) -> String {
    v[key].as_str().unwrap_or("").to_string()
}

/// A ref as a url path: each segment encoded, slashes kept so `feature/x` stays one ref. None for a ref with an empty,
/// `.` or `..` segment, which could walk out of the path it is put into.
fn ref_path(s: &str) -> Option<String> {
    let segs: Vec<&str> = s.split('/').collect();
    if segs.iter().any(|p| p.is_empty() || *p == "." || *p == "..") {
        return None;
    }
    Some(
        segs.iter()
            .map(|p| pct_encode(p))
            .collect::<Vec<_>>()
            .join("/"),
    )
}

// ---------------------------------------------------------------------------------------------------------------
// GitHub

/// Every page of a list endpoint. A first page that is missing is "nothing" (`None`); a later page that cannot be read,
/// or a list longer than [`MAX_PAGES`] pages, is a half-read answer and fails as a passing problem, so it never turns
/// into partial counts.
async fn all_pages<F, Fut>(
    fetch: &F,
    url_of_page: impl Fn(usize) -> String,
    token: &str,
    items_of: impl Fn(&Value) -> Vec<Value>,
    done: impl Fn(&Value, usize, usize) -> bool,
) -> Result<Option<Vec<Value>>, Fail>
where
    F: Fn(HttpRequest) -> Fut,
    Fut: Future<Output = Result<HttpResponse, String>>,
{
    let mut all: Vec<Value> = Vec::new();
    for page in 1..=MAX_PAGES {
        let body = match get_json(fetch, &url_of_page(page), token).await {
            Ok(v) => v,
            Err(Fail::Missing) if page == 1 => return Ok(None),
            Err(Fail::Missing) => return Err(Fail::Offline),
            Err(e) => return Err(e),
        };
        let items = items_of(&body);
        let got = items.len();
        all.extend(items);
        if got == 0 || done(&body, got, all.len()) {
            return Ok(Some(all));
        }
    }
    Err(Fail::Offline)
}

async fn github_pr<F, Fut>(t: &Target, branch: &str, fetch: &F) -> Result<Option<PrInfo>, Fail>
where
    F: Fn(HttpRequest) -> Fut,
    Fut: Future<Output = Result<HttpResponse, String>>,
{
    let owner = t
        .segments()
        .and_then(|s| s.into_iter().next())
        .unwrap_or_default();
    let head = pct_encode(&format!("{owner}:{branch}"));
    let url = format!(
        "{}/pulls?head={head}&state=all&sort=updated&direction=desc&per_page={PAGE_SIZE}",
        t.github_repo()
    );
    let list = match get_json(fetch, &url, &t.token).await {
        Ok(v) => v,
        Err(Fail::Missing) => return Ok(None),
        Err(e) => return Err(e),
    };
    let Some(pulls) = list.as_array() else {
        return Ok(None);
    };
    let chosen = pulls
        .iter()
        .find(|p| p["state"] == "open")
        .or_else(|| pulls.first());
    let Some(p) = chosen else { return Ok(None) };
    let Some(number) = p["number"].as_u64() else {
        return Ok(None);
    };

    let state = if !p["merged_at"].is_null() {
        PrState::Merged
    } else if p["state"] == "closed" {
        PrState::Closed
    } else if p["draft"].as_bool().unwrap_or(false) {
        PrState::Draft
    } else {
        PrState::Open
    };
    let review = if matches!(state, PrState::Open | PrState::Draft) {
        let requested = p["requested_reviewers"]
            .as_array()
            .is_some_and(|a| !a.is_empty())
            || p["requested_teams"]
                .as_array()
                .is_some_and(|a| !a.is_empty());
        let repo = t.github_repo();
        let pages = all_pages(
            fetch,
            |page| format!("{repo}/pulls/{number}/reviews?per_page={PAGE_SIZE}&page={page}"),
            &t.token,
            |body| body.as_array().cloned().unwrap_or_default(),
            |_, got, _| got < PAGE_SIZE,
        )
        .await?;
        match pages {
            Some(reviews) => github_review(&Value::Array(reviews), requested),
            None => PrReview::None,
        }
    } else {
        PrReview::None
    };
    Ok(Some(PrInfo {
        number: number as u32,
        title: str_of(p, "title"),
        url: str_of(p, "html_url"),
        state,
        review,
    }))
}

/// The latest decisive review of each person counts: a later approval replaces an earlier change request.
fn github_review(reviews: &Value, requested: bool) -> PrReview {
    let mut latest: HashMap<String, &str> = HashMap::new();
    for r in reviews.as_array().into_iter().flatten() {
        let state = r["state"].as_str().unwrap_or("");
        if !matches!(state, "APPROVED" | "CHANGES_REQUESTED" | "DISMISSED") {
            continue;
        }
        let who = r["user"]["login"].as_str().unwrap_or("").to_string();
        latest.insert(who, state);
    }
    if latest.values().any(|s| *s == "CHANGES_REQUESTED") {
        PrReview::ChangesRequested
    } else if latest.values().any(|s| *s == "APPROVED") {
        PrReview::Approved
    } else if requested {
        PrReview::Pending
    } else {
        PrReview::None
    }
}

async fn github_checks<F, Fut>(t: &Target, git_ref: &str, fetch: &F) -> Result<ChecksSummary, Fail>
where
    F: Fn(HttpRequest) -> Fut,
    Fut: Future<Output = Result<HttpResponse, String>>,
{
    let Some(ref_part) = ref_path(git_ref) else {
        return Ok(ChecksSummary::none());
    };
    let base = format!("{}/commits/{ref_part}", t.github_repo());
    let (mut passed, mut failed, mut pending) = (0u32, 0u32, 0u32);
    let mut sha = String::new();

    let runs = all_pages(
        fetch,
        |page| format!("{base}/check-runs?per_page={PAGE_SIZE}&page={page}"),
        &t.token,
        |body| body["check_runs"].as_array().cloned().unwrap_or_default(),
        |body, _, seen| seen >= body["total_count"].as_u64().unwrap_or(0) as usize,
    )
    .await?;
    for run in runs.iter().flatten() {
        if sha.is_empty() {
            sha = str_of(run, "head_sha");
        }
        if run["status"] != "completed" {
            pending += 1;
            continue;
        }
        match run["conclusion"].as_str().unwrap_or("") {
            "success" | "neutral" | "skipped" => passed += 1,
            _ => failed += 1,
        }
    }

    if let Some(status) = optional(
        get_json(
            fetch,
            &format!("{base}/status?per_page={PAGE_SIZE}"),
            &t.token,
        )
        .await,
    )? {
        if sha.is_empty() {
            sha = str_of(&status, "sha");
        }
        // A commit without statuses reports a combined "pending", which is not a check, so only the entries count.
        for s in status["statuses"].as_array().into_iter().flatten() {
            match s["state"].as_str().unwrap_or("") {
                "success" => passed += 1,
                "failure" | "error" => failed += 1,
                _ => pending += 1,
            }
        }
    }

    let url = if sha.is_empty() {
        String::new()
    } else {
        format!("{}/commit/{sha}/checks", t.web_url)
    };
    Ok(ChecksSummary::from_counts(passed, failed, pending, url))
}

// ---------------------------------------------------------------------------------------------------------------
// GitLab

async fn gitlab_mr<F, Fut>(t: &Target, branch: &str, fetch: &F) -> Result<Option<PrInfo>, Fail>
where
    F: Fn(HttpRequest) -> Fut,
    Fut: Future<Output = Result<HttpResponse, String>>,
{
    let url = format!(
        "{}/merge_requests?source_branch={}&state=all&order_by=updated_at&sort=desc&per_page=20",
        t.gitlab_project(),
        pct_encode(branch)
    );
    let list = match get_json(fetch, &url, &t.token).await {
        Ok(v) => v,
        Err(Fail::Missing) => return Ok(None),
        Err(e) => return Err(e),
    };
    let Some(mrs) = list.as_array() else {
        return Ok(None);
    };
    // A merge request from a fork has the same source branch name in another project; only this project's own count.
    let own: Vec<&Value> = mrs
        .iter()
        .filter(|m| {
            let (source, target) = (&m["source_project_id"], &m["target_project_id"]);
            !source.is_null() && source == target
        })
        .collect();
    let chosen = own
        .iter()
        .find(|m| m["state"] == "opened")
        .or_else(|| own.first())
        .copied();
    let Some(m) = chosen else { return Ok(None) };
    let Some(iid) = m["iid"].as_u64() else {
        return Ok(None);
    };

    let state = match m["state"].as_str().unwrap_or("") {
        "merged" => PrState::Merged,
        "closed" | "locked" => PrState::Closed,
        _ if m["draft"].as_bool().unwrap_or(false)
            || m["work_in_progress"].as_bool().unwrap_or(false) =>
        {
            PrState::Draft
        }
        _ => PrState::Open,
    };
    let review = if matches!(state, PrState::Open | PrState::Draft) {
        let approvals_url = format!("{}/merge_requests/{iid}/approvals", t.gitlab_project());
        let approved = match optional(get_json(fetch, &approvals_url, &t.token).await)? {
            Some(a) => a["approved_by"].as_array().is_some_and(|x| !x.is_empty()),
            None => false,
        };
        if approved {
            PrReview::Approved
        } else if m["reviewers"].as_array().is_some_and(|r| !r.is_empty()) {
            PrReview::Pending
        } else {
            PrReview::None
        }
    } else {
        PrReview::None
    };
    Ok(Some(PrInfo {
        number: iid as u32,
        title: str_of(m, "title"),
        url: str_of(m, "web_url"),
        state,
        review,
    }))
}

/// GitLab pipeline or job status as a check state. Waiting statuses are pending; a status this code does not know (or
/// one that needs a person: `manual`, `skipped`) counts as nothing rather than as a pending check that never ends.
fn gitlab_class(status: &str) -> CheckState {
    match status {
        "success" | "success-with-warnings" => CheckState::Success,
        "failed" | "canceled" | "cancelled" => CheckState::Failure,
        "pending"
        | "running"
        | "created"
        | "waiting_for_resource"
        | "preparing"
        | "scheduled"
        | "canceling" => CheckState::Pending,
        _ => CheckState::None,
    }
}

async fn gitlab_checks<F, Fut>(t: &Target, git_ref: &str, fetch: &F) -> Result<ChecksSummary, Fail>
where
    F: Fn(HttpRequest) -> Fut,
    Fut: Future<Output = Result<HttpResponse, String>>,
{
    let url = format!(
        "{}/pipelines?ref={}&order_by=id&sort=desc&per_page=1",
        t.gitlab_project(),
        pct_encode(git_ref)
    );
    let list = match get_json(fetch, &url, &t.token).await {
        Ok(v) => v,
        Err(Fail::Missing) => return Ok(ChecksSummary::none()),
        Err(e) => return Err(e),
    };
    let Some(pipeline) = list.as_array().and_then(|a| a.first()) else {
        return Ok(ChecksSummary::none());
    };
    let web = str_of(pipeline, "web_url");
    let overall = gitlab_class(pipeline["status"].as_str().unwrap_or(""));
    if overall == CheckState::None {
        return Ok(ChecksSummary {
            url: web,
            ..ChecksSummary::none()
        });
    }

    let (mut passed, mut failed, mut pending) = (0u32, 0u32, 0u32);
    if let Some(id) = pipeline["id"].as_u64() {
        let project = t.gitlab_project();
        let jobs = all_pages(
            fetch,
            |page| format!("{project}/pipelines/{id}/jobs?per_page={PAGE_SIZE}&page={page}"),
            &t.token,
            |body| body.as_array().cloned().unwrap_or_default(),
            |_, got, _| got < PAGE_SIZE,
        )
        .await?;
        for j in jobs.iter().flatten() {
            let status = j["status"].as_str().unwrap_or("");
            // A job allowed to fail does not fail the pipeline.
            if status == "failed" && j["allow_failure"].as_bool().unwrap_or(false) {
                passed += 1;
                continue;
            }
            match gitlab_class(status) {
                CheckState::Success => passed += 1,
                CheckState::Failure => failed += 1,
                CheckState::Pending => pending += 1,
                // manual, skipped, unknown: not a check
                CheckState::None => {}
            }
        }
    }
    if overall == CheckState::Success {
        // A finished, green pipeline is green, whatever jobs are still waiting for someone (manual, created).
        pending = 0;
    }
    if passed + failed + pending == 0 {
        // Jobs unavailable: fall back to the pipeline as one check.
        match overall {
            CheckState::Success => passed = 1,
            CheckState::Failure => failed = 1,
            _ => pending = 1,
        }
    }
    let mut summary = ChecksSummary::from_counts(passed, failed, pending, web);
    match overall {
        // The pipeline's own verdict wins over the sum of its jobs (a failed pipeline can have only passed jobs left
        // after a retry; a green one can show an old failed job).
        CheckState::Failure => summary.state = CheckState::Failure,
        CheckState::Success => summary.state = CheckState::Success,
        // Still running: more jobs can appear, so all-green so far is not done.
        _ if summary.state == CheckState::Success => summary.state = CheckState::Pending,
        _ => {}
    }
    Ok(summary)
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::sync::atomic::{AtomicUsize, Ordering};
    use std::sync::{Arc, Mutex as StdMutex};

    type Handler = dyn Fn(&HttpRequest) -> Result<HttpResponse, String> + Send + Sync;

    // Most tests only care about the answer a user would see: "not known right now" reads as nothing here. The tests
    // about keeping a chip across a failure call `super::` directly.
    async fn pull_request_with<F, Fut>(t: &Target, b: &str, now: i64, f: F) -> Option<PrInfo>
    where
        F: Fn(HttpRequest) -> Fut,
        Fut: Future<Output = Result<HttpResponse, String>>,
    {
        super::pull_request_with(t, b, now, f).await.unwrap_or(None)
    }

    async fn checks_with<F, Fut>(t: &Target, r: &str, now: i64, f: F) -> ChecksSummary
    where
        F: Fn(HttpRequest) -> Fut,
        Fut: Future<Output = Result<HttpResponse, String>>,
    {
        super::checks_with(t, r, now, f)
            .await
            .unwrap_or_else(|_| ChecksSummary::none())
    }

    /// A fake network: every request is recorded and answered by `handler`.
    #[derive(Clone)]
    struct Net {
        log: Arc<StdMutex<Vec<(String, String, Option<String>)>>>,
        handler: Arc<Handler>,
    }

    impl Net {
        fn new(
            handler: impl Fn(&HttpRequest) -> Result<HttpResponse, String> + Send + Sync + 'static,
        ) -> Self {
            Net {
                log: Arc::new(StdMutex::new(Vec::new())),
                handler: Arc::new(handler),
            }
        }

        fn fetch(
            &self,
        ) -> impl Fn(HttpRequest) -> std::future::Ready<Result<HttpResponse, String>> {
            let net = self.clone();
            move |req| {
                net.log.lock().unwrap().push((
                    req.url.clone(),
                    req.token.clone(),
                    req.etag.clone(),
                ));
                std::future::ready((net.handler)(&req))
            }
        }

        fn urls(&self) -> Vec<String> {
            self.log
                .lock()
                .unwrap()
                .iter()
                .map(|(u, _, _)| u.clone())
                .collect()
        }

        fn count(&self) -> usize {
            self.log.lock().unwrap().len()
        }
    }

    fn ok(body: Value) -> Result<HttpResponse, String> {
        Ok(HttpResponse {
            status: 200,
            body: body.to_string(),
            etag: None,
            rate_limited: false,
            retry_after: None,
        })
    }

    fn status(code: u16) -> Result<HttpResponse, String> {
        Ok(HttpResponse {
            status: code,
            body: "{}".into(),
            etag: None,
            rate_limited: code == 429,
            retry_after: None,
        })
    }

    static IDS: AtomicUsize = AtomicUsize::new(0);

    /// A target no other test shares, so the process-wide caches never leak between tests.
    fn target(provider: Provider) -> Target {
        let n = IDS.fetch_add(1, Ordering::SeqCst);
        match provider {
            Provider::GitHub => Target {
                provider,
                // Unique per test: a rate limit is remembered per host, and tests share the process.
                api_base: format!("https://api{n}.github.test"),
                repo_path: format!("octo/repo{n}"),
                web_url: format!("https://github.com/octo/repo{n}"),
                token: "ghp_secret".into(),
            },
            Provider::GitLab => Target {
                provider,
                api_base: format!("https://git{n}.example.com"),
                repo_path: format!("team/sub/proj{n}"),
                web_url: format!("https://git.example.com/team/sub/proj{n}"),
                token: "glpat_secret".into(),
            },
        }
    }

    fn pull(number: u64, state: &str, draft: bool, merged: bool) -> Value {
        serde_json::json!({
            "number": number, "title": format!("PR {number}"), "html_url": format!("https://github.com/octo/repo/pull/{number}"),
            "state": state, "draft": draft, "merged_at": if merged { Value::from("2026-01-01T00:00:00Z") } else { Value::Null },
            "requested_reviewers": [],
        })
    }

    fn run(n: &str, status: &str, conclusion: Option<&str>) -> Value {
        serde_json::json!({ "name": n, "status": status, "conclusion": conclusion, "head_sha": "abc123" })
    }

    fn github_net(pulls: Value, reviews: Value, runs: Value, statuses: Value) -> Net {
        Net::new(move |req| {
            if req.url.contains("/pulls?") {
                ok(pulls.clone())
            } else if req.url.contains("/reviews") {
                ok(reviews.clone())
            } else if req.url.contains("/check-runs") {
                ok(
                    serde_json::json!({ "total_count": runs.as_array().unwrap().len(), "check_runs": runs.clone() }),
                )
            } else if req.url.contains("/status") {
                ok(
                    serde_json::json!({ "state": "pending", "sha": "abc123", "statuses": statuses.clone() }),
                )
            } else {
                status(404)
            }
        })
    }

    #[tokio::test]
    async fn maps_github_check_runs_to_a_summary() {
        let t = target(Provider::GitHub);
        let net = github_net(
            serde_json::json!([]),
            serde_json::json!([]),
            serde_json::json!([
                run("build", "completed", Some("success")),
                run("lint", "completed", Some("skipped")),
                run("test", "completed", Some("failure")),
                run("deploy", "in_progress", None),
            ]),
            serde_json::json!([{ "state": "success", "context": "ci/legacy" }, { "state": "error", "context": "ci/other" }]),
        );
        let got = checks_with(&t, "feature/x", 1000, net.fetch()).await;
        assert_eq!(got.state, CheckState::Failure);
        assert_eq!((got.passed, got.failed, got.pending), (3, 2, 1));
        assert_eq!(got.url, format!("{}/commit/abc123/checks", t.web_url));
        assert!(
            net.urls()[0].contains("/commits/feature/x/check-runs"),
            "{:?}",
            net.urls()
        );
    }

    #[tokio::test]
    async fn github_checks_state_is_pending_then_success() {
        let t = target(Provider::GitHub);
        let net = github_net(
            serde_json::json!([]),
            serde_json::json!([]),
            serde_json::json!([
                run("a", "queued", None),
                run("b", "completed", Some("success"))
            ]),
            serde_json::json!([]),
        );
        assert_eq!(
            checks_with(&t, "main", 1000, net.fetch()).await.state,
            CheckState::Pending
        );
        let t = target(Provider::GitHub);
        let net = github_net(
            serde_json::json!([]),
            serde_json::json!([]),
            serde_json::json!([run("b", "completed", Some("neutral"))]),
            serde_json::json!([]),
        );
        let got = checks_with(&t, "main", 1000, net.fetch()).await;
        assert_eq!((got.state, got.passed), (CheckState::Success, 1));
    }

    #[tokio::test]
    async fn github_without_checks_or_statuses_is_none() {
        let t = target(Provider::GitHub);
        // GitHub reports a combined "pending" for a commit with no statuses at all; that is not a check.
        let net = github_net(
            serde_json::json!([]),
            serde_json::json!([]),
            serde_json::json!([]),
            serde_json::json!([]),
        );
        let got = checks_with(&t, "main", 1000, net.fetch()).await;
        assert_eq!(
            (got.state, got.passed, got.failed, got.pending),
            (CheckState::None, 0, 0, 0)
        );
    }

    #[tokio::test]
    async fn github_check_runs_follow_pages() {
        let t = target(Provider::GitHub);
        let net = Net::new(|req| {
            if req.url.contains("/check-runs") && req.url.ends_with("page=1") {
                let runs: Vec<Value> = (0..100)
                    .map(|i| run(&format!("j{i}"), "completed", Some("success")))
                    .collect();
                ok(serde_json::json!({ "total_count": 130, "check_runs": runs }))
            } else if req.url.contains("/check-runs") && req.url.ends_with("page=2") {
                let runs: Vec<Value> = (0..30)
                    .map(|i| run(&format!("k{i}"), "completed", Some("failure")))
                    .collect();
                ok(serde_json::json!({ "total_count": 130, "check_runs": runs }))
            } else if req.url.contains("/status") {
                ok(serde_json::json!({ "state": "pending", "statuses": [] }))
            } else {
                status(404)
            }
        });
        let got = checks_with(&t, "main", 1000, net.fetch()).await;
        assert_eq!((got.passed, got.failed, got.pending), (100, 30, 0));
        assert_eq!(
            net.urls()
                .iter()
                .filter(|u| u.contains("/check-runs"))
                .count(),
            2
        );
    }

    #[tokio::test]
    async fn github_pull_request_states() {
        for (list, want) in [
            (
                serde_json::json!([pull(7, "open", false, false)]),
                PrState::Open,
            ),
            (
                serde_json::json!([pull(7, "open", true, false)]),
                PrState::Draft,
            ),
            (
                serde_json::json!([pull(7, "closed", false, true)]),
                PrState::Merged,
            ),
            (
                serde_json::json!([pull(7, "closed", false, false)]),
                PrState::Closed,
            ),
        ] {
            let t = target(Provider::GitHub);
            let net = github_net(
                list,
                serde_json::json!([]),
                serde_json::json!([]),
                serde_json::json!([]),
            );
            let got = pull_request_with(&t, "feature/x", 1000, net.fetch())
                .await
                .expect("a pull request");
            assert_eq!(
                (got.number, got.title.as_str(), got.state),
                (7, "PR 7", want)
            );
            assert_eq!(got.url, "https://github.com/octo/repo/pull/7");
        }
    }

    #[tokio::test]
    async fn github_pull_request_query_asks_for_the_owner_and_branch_in_any_state() {
        let t = target(Provider::GitHub);
        let net = github_net(
            serde_json::json!([]),
            serde_json::json!([]),
            serde_json::json!([]),
            serde_json::json!([]),
        );
        assert_eq!(
            pull_request_with(&t, "feature/x", 1000, net.fetch()).await,
            None
        );
        let url = net.urls().remove(0);
        assert!(
            url.contains(&format!(
                "{}/pulls?head=octo%3Afeature%2Fx&state=all",
                t.repo_path
            )),
            "{url}"
        );
        assert!(!url.contains("ghp_secret"));
        // The token travels in a header only.
        assert_eq!(net.log.lock().unwrap()[0].1, "ghp_secret");
    }

    #[tokio::test]
    async fn an_open_pull_request_beats_a_newer_closed_one() {
        let t = target(Provider::GitHub);
        let net = github_net(
            serde_json::json!([
                pull(9, "closed", false, false),
                pull(4, "open", false, false)
            ]),
            serde_json::json!([]),
            serde_json::json!([]),
            serde_json::json!([]),
        );
        assert_eq!(
            pull_request_with(&t, "b", 1000, net.fetch())
                .await
                .unwrap()
                .number,
            4
        );
    }

    #[tokio::test]
    async fn github_review_summary() {
        let r = |user: &str, state: &str| serde_json::json!({ "user": { "login": user }, "state": state });
        let cases = [
            (vec![r("a", "APPROVED")], false, PrReview::Approved),
            (
                vec![r("a", "APPROVED"), r("b", "CHANGES_REQUESTED")],
                false,
                PrReview::ChangesRequested,
            ),
            // a later approval from the same person replaces their change request
            (
                vec![r("a", "CHANGES_REQUESTED"), r("a", "APPROVED")],
                false,
                PrReview::Approved,
            ),
            (vec![r("a", "COMMENTED")], true, PrReview::Pending),
            (vec![], false, PrReview::None),
        ];
        for (reviews, requested, want) in cases {
            let mut p = pull(3, "open", false, false);
            if requested {
                p["requested_reviewers"] = serde_json::json!([{ "login": "zed" }]);
            }
            let t = target(Provider::GitHub);
            let net = github_net(
                serde_json::json!([p]),
                Value::from(reviews),
                serde_json::json!([]),
                serde_json::json!([]),
            );
            assert_eq!(
                pull_request_with(&t, "b", 1000, net.fetch())
                    .await
                    .unwrap()
                    .review,
                want
            );
        }
    }

    #[tokio::test]
    async fn merged_pull_requests_do_not_ask_for_reviews() {
        let t = target(Provider::GitHub);
        let net = github_net(
            serde_json::json!([pull(2, "closed", false, true)]),
            serde_json::json!([]),
            serde_json::json!([]),
            serde_json::json!([]),
        );
        let got = pull_request_with(&t, "b", 1000, net.fetch()).await.unwrap();
        assert_eq!(got.review, PrReview::None);
        assert!(net.urls().iter().all(|u| !u.contains("/reviews")));
    }

    #[tokio::test]
    async fn rate_limit_returns_none_without_an_error_toast() {
        for code in [429u16, 403] {
            let t = target(Provider::GitHub);
            let net = Net::new(move |_| {
                Ok(HttpResponse {
                    status: code,
                    body: "{}".into(),
                    etag: None,
                    rate_limited: true,
                    retry_after: None,
                })
            });
            assert_eq!(pull_request_with(&t, "b", 1000, net.fetch()).await, None);
            assert_eq!(
                checks_with(&t, "b", 1000, net.fetch()).await.state,
                CheckState::None
            );
            let asked = net.count();
            // the host is then left alone for far longer than the normal minimum
            assert_eq!(
                pull_request_with(&t, "b", 1000 + RATE_LIMIT_BACKOFF_SECS - 1, net.fetch()).await,
                None
            );
            assert_eq!(net.count(), asked);
        }
    }

    #[tokio::test]
    async fn a_rate_limited_host_is_left_alone_for_every_branch() {
        let t = target(Provider::GitHub);
        let net = Net::new(|_| status(429));
        assert_eq!(pull_request_with(&t, "one", 1000, net.fetch()).await, None);
        let asked = net.count();
        // another branch and another kind of lookup on the same host do not try again
        assert_eq!(pull_request_with(&t, "two", 1001, net.fetch()).await, None);
        assert_eq!(
            checks_with(&t, "three", 1002, net.fetch()).await,
            ChecksSummary::none()
        );
        assert_eq!(net.count(), asked);
        // after the backoff it asks again
        pull_request_with(&t, "two", 1000 + RATE_LIMIT_BACKOFF_SECS, net.fetch()).await;
        assert!(net.count() > asked);
    }

    #[test]
    fn web_urls_from_ssh_remotes() {
        for (url, web) in [
            (
                "ssh://git@git.example.com:2222/team/proj.git",
                "https://git.example.com/team/proj",
            ),
            (
                "ssh://git.example.com/team/proj",
                "https://git.example.com/team/proj",
            ),
            (
                "ssh://git@git.example.com/team/we@ird.git",
                "https://git.example.com/team/we@ird",
            ),
            (
                "git@git.example.com:team/proj.git",
                "https://git.example.com/team/proj",
            ),
            (
                "deploy@git.example.com:team/proj.git",
                "https://git.example.com/team/proj",
            ),
            (
                "https://git.example.com/team/proj.git",
                "https://git.example.com/team/proj",
            ),
        ] {
            assert_eq!(crate::git::to_web_url(url), web, "{url}");
        }
    }

    #[tokio::test]
    async fn offline_is_unknown_and_missing_is_nothing() {
        // Offline with nothing known before: "cannot tell", never a cached "there is none".
        let t = target(Provider::GitHub);
        let offline = Net::new(|_| Err("offline".into()));
        assert_eq!(
            super::pull_request_with(&t, "b", 1000, offline.fetch()).await,
            Err(Unavailable)
        );
        assert_eq!(
            super::checks_with(&t, "b", 1000, offline.fetch()).await,
            Err(Unavailable)
        );
        // A real 404 is an answer: nothing there.
        let t = target(Provider::GitHub);
        let missing = Net::new(|_| status(404));
        assert_eq!(
            super::pull_request_with(&t, "b", 1000, missing.fetch()).await,
            Ok(None)
        );
        assert_eq!(
            super::checks_with(&t, "b", 1000, missing.fetch()).await,
            Ok(ChecksSummary::none())
        );
    }

    #[tokio::test]
    async fn a_failed_lookup_keeps_the_last_known_answer() {
        let t = target(Provider::GitHub);
        let up = github_net(
            serde_json::json!([pull(3, "open", false, false)]),
            serde_json::json!([]),
            serde_json::json!([run("a", "completed", Some("success"))]),
            serde_json::json!([]),
        );
        let pr = super::pull_request_with(&t, "b", 1000, up.fetch())
            .await
            .unwrap();
        let checks = super::checks_with(&t, "b", 1000, up.fetch()).await.unwrap();
        assert_eq!(pr.as_ref().map(|p| p.number), Some(3));
        assert_eq!(checks.state, CheckState::Success);
        // later the network drops, then the host errors: the chip data stays
        let down = Net::new(|_| Err("offline".into()));
        let boom = Net::new(|_| status(503));
        for (at, net) in [(1100, &down), (1300, &boom)] {
            assert_eq!(
                super::pull_request_with(&t, "b", at, net.fetch()).await,
                Ok(pr.clone()),
                "{at}"
            );
            assert_eq!(
                super::checks_with(&t, "b", at, net.fetch()).await,
                Ok(checks.clone()),
                "{at}"
            );
        }
        // a rate limit keeps it too
        let limited = Net::new(|_| status(429));
        assert_eq!(
            super::pull_request_with(&t, "b", 1500, limited.fetch()).await,
            Ok(pr.clone())
        );
        // and a real "no pull request" replaces it
        let gone = github_net(
            serde_json::json!([]),
            serde_json::json!([]),
            serde_json::json!([]),
            serde_json::json!([]),
        );
        assert_eq!(
            super::pull_request_with(&t, "b", 1500 + RATE_LIMIT_BACKOFF_SECS, gone.fetch()).await,
            Ok(None)
        );
    }

    #[tokio::test]
    async fn an_unknown_answer_is_retried_after_the_minimum_not_cached_as_nothing() {
        let t = target(Provider::GitHub);
        let down = Net::new(|_| Err("offline".into()));
        assert_eq!(
            super::pull_request_with(&t, "b", 1000, down.fetch()).await,
            Err(Unavailable)
        );
        let asked = down.count();
        assert_eq!(
            super::pull_request_with(&t, "b", 1030, down.fetch()).await,
            Err(Unavailable)
        );
        assert_eq!(down.count(), asked, "no new request inside the minute");
        let up = github_net(
            serde_json::json!([pull(1, "open", false, false)]),
            serde_json::json!([]),
            serde_json::json!([]),
            serde_json::json!([]),
        );
        let got = super::pull_request_with(&t, "b", 1000 + MIN_POLL_SECS, up.fetch()).await;
        assert_eq!(got.unwrap().map(|p| p.number), Some(1));
    }

    #[tokio::test]
    async fn a_branch_is_asked_about_at_most_once_a_minute() {
        let t = target(Provider::GitHub);
        let net = github_net(
            serde_json::json!([pull(1, "open", false, false)]),
            serde_json::json!([]),
            serde_json::json!([]),
            serde_json::json!([]),
        );
        let first = pull_request_with(&t, "b", 1000, net.fetch()).await;
        let asked = net.count();
        assert!(asked > 0);
        for at in [1001, 1030, 1059] {
            assert_eq!(pull_request_with(&t, "b", at, net.fetch()).await, first);
        }
        assert_eq!(net.count(), asked, "no request inside the minimum interval");
        pull_request_with(&t, "b", 1000 + MIN_POLL_SECS, net.fetch()).await;
        assert!(net.count() > asked);
        // another branch is not held back by this one
        let before = net.count();
        pull_request_with(&t, "other", 1001, net.fetch()).await;
        assert!(net.count() > before);
    }

    #[tokio::test]
    async fn unchanged_answers_are_revalidated_with_the_etag() {
        let t = target(Provider::GitHub);
        let body = serde_json::json!([pull(5, "open", false, false)]);
        let net = {
            let body = body.clone();
            Net::new(move |req| {
                if req.url.contains("/pulls?") {
                    if req.etag.as_deref() == Some("\"v1\"") {
                        Ok(HttpResponse {
                            status: 304,
                            body: String::new(),
                            etag: None,
                            rate_limited: false,
                            retry_after: None,
                        })
                    } else {
                        Ok(HttpResponse {
                            status: 200,
                            body: body.to_string(),
                            etag: Some("\"v1\"".into()),
                            rate_limited: false,
                            retry_after: None,
                        })
                    }
                } else {
                    ok(serde_json::json!([]))
                }
            })
        };
        let first = pull_request_with(&t, "b", 1000, net.fetch()).await.unwrap();
        let second = pull_request_with(&t, "b", 1000 + MIN_POLL_SECS, net.fetch())
            .await
            .unwrap();
        assert_eq!(first, second);
        let log = net.log.lock().unwrap();
        let pulls: Vec<_> = log
            .iter()
            .filter(|(u, _, _)| u.contains("/pulls?"))
            .collect();
        assert_eq!(pulls.len(), 2);
        assert_eq!(pulls[0].2, None);
        assert_eq!(pulls[1].2.as_deref(), Some("\"v1\""));
    }

    fn mr(iid: u64, state: &str, draft: bool, reviewers: bool) -> Value {
        serde_json::json!({
            "iid": iid, "source_project_id": 7, "target_project_id": 7, "title": format!("MR {iid}"), "web_url": format!("https://git.example.com/team/sub/proj/-/merge_requests/{iid}"),
            "state": state, "draft": draft, "reviewers": if reviewers { serde_json::json!([{ "username": "r" }]) } else { serde_json::json!([]) },
        })
    }

    #[tokio::test]
    async fn maps_gitlab_merge_requests() {
        for (list, approvals, want_state, want_review) in [
            (
                serde_json::json!([mr(11, "opened", false, false)]),
                serde_json::json!({ "approved_by": [{ "user": {} }] }),
                PrState::Open,
                PrReview::Approved,
            ),
            (
                serde_json::json!([mr(11, "opened", true, true)]),
                serde_json::json!({ "approved_by": [] }),
                PrState::Draft,
                PrReview::Pending,
            ),
            (
                serde_json::json!([mr(11, "merged", false, false)]),
                serde_json::json!({}),
                PrState::Merged,
                PrReview::None,
            ),
            (
                serde_json::json!([mr(11, "closed", false, true)]),
                serde_json::json!({}),
                PrState::Closed,
                PrReview::None,
            ),
            (
                serde_json::json!([mr(11, "opened", false, false)]),
                serde_json::json!({ "approved_by": [] }),
                PrState::Open,
                PrReview::None,
            ),
        ] {
            let t = target(Provider::GitLab);
            let net = Net::new(move |req| {
                if req.url.contains("/merge_requests?") {
                    ok(list.clone())
                } else if req.url.contains("/approvals") {
                    ok(approvals.clone())
                } else {
                    status(404)
                }
            });
            let got = pull_request_with(&t, "feature/x", 1000, net.fetch())
                .await
                .expect("a merge request");
            assert_eq!(
                (got.number, got.state, got.review),
                (11, want_state, want_review)
            );
            let first = net.urls().remove(0);
            assert!(
                first.starts_with(&format!("{}/api/v4/projects/team%2Fsub%2Fproj", t.api_base)),
                "{first}"
            );
            assert!(first.contains("source_branch=feature%2Fx"), "{first}");
        }
    }

    #[tokio::test]
    async fn gitlab_pull_request_with_no_merge_requests_is_none() {
        let t = target(Provider::GitLab);
        let net = Net::new(|_| ok(serde_json::json!([])));
        assert_eq!(pull_request_with(&t, "b", 1000, net.fetch()).await, None);
    }

    fn job(status: &str, allow_failure: bool) -> Value {
        serde_json::json!({ "status": status, "allow_failure": allow_failure })
    }

    #[tokio::test]
    async fn maps_gitlab_pipelines_to_a_summary() {
        let t = target(Provider::GitLab);
        let net = Net::new(|req| {
            if req.url.contains("/pipelines?") {
                ok(
                    serde_json::json!([{ "id": 42, "status": "failed", "web_url": "https://git.example.com/p/-/pipelines/42" }]),
                )
            } else if req.url.contains("/pipelines/42/jobs") {
                ok(serde_json::json!([
                    job("success", false),
                    job("success", false),
                    job("failed", false),
                    job("failed", true),
                    job("running", false)
                ]))
            } else {
                status(404)
            }
        });
        let got = checks_with(&t, "feature/x", 1000, net.fetch()).await;
        assert_eq!(
            got,
            ChecksSummary {
                state: CheckState::Failure,
                passed: 3,
                failed: 1,
                pending: 1,
                url: "https://git.example.com/p/-/pipelines/42".into()
            }
        );
        assert!(net.urls()[0].contains("ref=feature%2Fx"));
    }

    #[tokio::test]
    async fn gitlab_pipeline_states_and_fallbacks() {
        for (pipeline, jobs_ok, want) in [
            ("success", true, CheckState::Success),
            ("running", true, CheckState::Pending),
            ("pending", false, CheckState::Pending),
            ("canceled", false, CheckState::Failure),
            ("skipped", false, CheckState::None),
        ] {
            let t = target(Provider::GitLab);
            let net = Net::new(move |req| {
                if req.url.contains("/pipelines?") {
                    ok(
                        serde_json::json!([{ "id": 1, "status": pipeline, "web_url": "https://git.example.com/p/-/pipelines/1" }]),
                    )
                } else if jobs_ok {
                    ok(serde_json::json!([job(
                        if pipeline == "running" {
                            "running"
                        } else {
                            "success"
                        },
                        false
                    )]))
                } else {
                    status(404)
                }
            });
            let got = checks_with(&t, "main", 1000, net.fetch()).await;
            assert_eq!(got.state, want, "{pipeline}");
        }
        let t = target(Provider::GitLab);
        let net = Net::new(|_| ok(serde_json::json!([])));
        assert_eq!(
            checks_with(&t, "main", 1000, net.fetch()).await,
            ChecksSummary::none()
        );
    }

    // --- fix round 1 ----------------------------------------------------------------------------------------

    fn gitlab_pipeline_net(pipeline_status: &'static str, jobs: Vec<Value>) -> Net {
        Net::new(move |req| {
            if req.url.contains("/pipelines?") {
                ok(
                    serde_json::json!([{ "id": 9, "status": pipeline_status, "web_url": "https://git.example.com/p/-/pipelines/9" }]),
                )
            } else if req.url.contains("/pipelines/9/jobs") {
                ok(Value::Array(jobs.clone()))
            } else {
                status(404)
            }
        })
    }

    #[tokio::test]
    async fn a_green_gitlab_pipeline_with_manual_jobs_is_success() {
        let t = target(Provider::GitLab);
        let net = gitlab_pipeline_net(
            "success",
            vec![
                job("success", false),
                job("manual", false),
                job("created", false),
            ],
        );
        let got = checks_with(&t, "main", 1000, net.fetch()).await;
        assert_eq!(got.state, CheckState::Success);
        assert_eq!((got.passed, got.failed, got.pending), (1, 0, 0));
    }

    #[tokio::test]
    async fn manual_jobs_never_count_as_pending() {
        // a running pipeline with only passed jobs and a manual one is still running, but the manual job is no check
        let t = target(Provider::GitLab);
        let net = gitlab_pipeline_net("running", vec![job("success", false), job("manual", false)]);
        let got = checks_with(&t, "main", 1000, net.fetch()).await;
        assert_eq!(got.pending, 0);
        assert_eq!(got.passed, 1);
        // a finished pipeline whose only jobs are manual: the pipeline is the one check
        let t = target(Provider::GitLab);
        let net = gitlab_pipeline_net("success", vec![job("manual", false)]);
        let got = checks_with(&t, "main", 1000, net.fetch()).await;
        assert_eq!(
            (got.state, got.passed, got.pending),
            (CheckState::Success, 1, 0)
        );
    }

    #[tokio::test]
    async fn gitlab_unknown_pipeline_statuses_are_not_silently_pending() {
        for (pipeline, want) in [
            ("success-with-warnings", CheckState::Success),
            ("manual", CheckState::None),
            ("some_future_status", CheckState::None),
            ("", CheckState::None),
            ("waiting_for_resource", CheckState::Pending),
            ("created", CheckState::Pending),
        ] {
            let t = target(Provider::GitLab);
            let net = gitlab_pipeline_net(pipeline, vec![]);
            let got = checks_with(&t, "main", 1000, net.fetch()).await;
            assert_eq!(got.state, want, "{pipeline:?}");
        }
    }

    #[tokio::test]
    async fn gitlab_merge_requests_from_forks_are_not_ours() {
        let t = target(Provider::GitLab);
        let mut fork = mr(30, "opened", false, false);
        fork["source_project_id"] = Value::from(99);
        let only_fork = Net::new(move |req| {
            if req.url.contains("/merge_requests?") {
                ok(serde_json::json!([fork.clone()]))
            } else {
                ok(serde_json::json!({}))
            }
        });
        assert_eq!(
            pull_request_with(&t, "main", 1000, only_fork.fetch()).await,
            None
        );

        // the project's own merge request wins even when a fork's is newer
        let t = target(Provider::GitLab);
        let mut fork = mr(31, "opened", false, false);
        fork["source_project_id"] = Value::from(99);
        let own = mr(8, "opened", false, false);
        let both = Net::new(move |req| {
            if req.url.contains("/merge_requests?") {
                ok(serde_json::json!([fork.clone(), own.clone()]))
            } else {
                ok(serde_json::json!({}))
            }
        });
        assert_eq!(
            pull_request_with(&t, "main", 1000, both.fetch())
                .await
                .map(|p| p.number),
            Some(8)
        );
    }

    #[test]
    fn rate_limits_are_recognised_by_status_header_and_body() {
        let w = |status, remaining_zero, retry: Option<&str>, reset: Option<&str>, body: &str| {
            rate_limit_wait(status, remaining_zero, retry, reset, body, 1000)
        };
        assert_eq!(w(200, false, None, None, ""), None);
        assert_eq!(
            w(404, true, None, None, ""),
            None,
            "only 429 and 403 can be a rate limit"
        );
        assert_eq!(
            w(403, false, None, None, "Forbidden"),
            None,
            "a plain refusal is not a rate limit"
        );
        assert_eq!(
            w(403, true, None, None, ""),
            Some(RATE_LIMIT_BACKOFF_SECS),
            "the remaining header"
        );
        assert_eq!(
            w(
                403,
                false,
                None,
                None,
                "{\"message\":\"API rate limit exceeded for user\"}"
            ),
            Some(RATE_LIMIT_BACKOFF_SECS),
            "the body"
        );
        assert_eq!(
            w(
                403,
                false,
                None,
                None,
                "You have exceeded a secondary RATE LIMIT"
            ),
            Some(RATE_LIMIT_BACKOFF_SECS)
        );
        assert_eq!(
            w(403, false, Some("45"), None, ""),
            Some(45),
            "a 403 with Retry-After"
        );
        assert_eq!(w(429, false, None, None, ""), Some(RATE_LIMIT_BACKOFF_SECS));
    }

    #[test]
    fn rate_limit_waits_follow_the_host_up_to_fifteen_minutes() {
        let w = |retry: Option<&str>, reset: Option<&str>| {
            rate_limit_wait(429, false, retry, reset, "", 1000)
        };
        assert_eq!(w(Some("30"), None), Some(30));
        assert_eq!(
            w(Some(" 30 "), Some("5000")),
            Some(30),
            "Retry-After wins over the reset time"
        );
        assert_eq!(
            w(None, Some("1120")),
            Some(120),
            "x-ratelimit-reset is an epoch"
        );
        assert_eq!(
            w(None, Some("999")),
            Some(1),
            "a reset in the past is not a negative wait"
        );
        assert_eq!(
            w(Some("86400"), None),
            Some(RATE_LIMIT_MAX_SECS),
            "capped at 15 minutes"
        );
        assert_eq!(w(None, Some("900000")), Some(RATE_LIMIT_MAX_SECS));
        assert_eq!(
            w(Some("soon"), None),
            Some(RATE_LIMIT_BACKOFF_SECS),
            "unreadable falls back"
        );
        assert_eq!(RATE_LIMIT_MAX_SECS, 15 * 60);
    }

    #[tokio::test]
    async fn the_host_is_left_alone_for_as_long_as_it_asked() {
        let limited_for = |secs: i64| {
            Net::new(move |_| {
                Ok(HttpResponse {
                    status: 429,
                    body: "{}".into(),
                    etag: None,
                    rate_limited: true,
                    retry_after: Some(secs),
                })
            })
        };
        let t = target(Provider::GitHub);
        let net = limited_for(30);
        assert_eq!(pull_request_with(&t, "a", 1000, net.fetch()).await, None);
        let asked = net.count();
        assert_eq!(pull_request_with(&t, "b", 1029, net.fetch()).await, None);
        assert_eq!(
            net.count(),
            asked,
            "still inside the 30 s the host asked for"
        );
        pull_request_with(&t, "b", 1030, net.fetch()).await;
        assert!(net.count() > asked, "asks again once it is over");

        // a very long request is capped
        let t = target(Provider::GitHub);
        let net = limited_for(100_000);
        pull_request_with(&t, "a", 1000, net.fetch()).await;
        let asked = net.count();
        pull_request_with(&t, "b", 1000 + RATE_LIMIT_MAX_SECS - 1, net.fetch()).await;
        assert_eq!(net.count(), asked);
        pull_request_with(&t, "b", 1000 + RATE_LIMIT_MAX_SECS, net.fetch()).await;
        assert!(net.count() > asked);
    }

    #[tokio::test]
    async fn branches_with_hash_and_unicode_are_encoded_as_path_and_query() {
        let t = target(Provider::GitHub);
        let net = github_net(
            serde_json::json!([pull(2, "open", false, false)]),
            serde_json::json!([]),
            serde_json::json!([run("a", "completed", Some("success"))]),
            serde_json::json!([]),
        );
        let branch = "fix#12/héllo wörld+1";
        pull_request_with(&t, branch, 1000, net.fetch()).await;
        checks_with(&t, branch, 1000, net.fetch()).await;
        let urls = net.urls();
        assert!(
            urls[0].contains("head=octo%3Afix%2312%2Fh%C3%A9llo%20w%C3%B6rld%2B1&"),
            "{}",
            urls[0]
        );
        let checks_url = urls.iter().find(|u| u.contains("/check-runs")).unwrap();
        assert!(
            checks_url.contains("/commits/fix%2312/h%C3%A9llo%20w%C3%B6rld%2B1/check-runs"),
            "{checks_url}"
        );
        for u in &urls {
            assert!(
                !u.contains('#') && !u.contains('+') && !u.contains(' '),
                "{u}"
            );
        }

        let t = target(Provider::GitLab);
        let net = Net::new(|_| ok(serde_json::json!([])));
        pull_request_with(&t, branch, 1000, net.fetch()).await;
        checks_with(&t, branch, 1000, net.fetch()).await;
        for u in net.urls() {
            assert!(u.contains("=fix%2312%2Fh%C3%A9llo%20w%C3%B6rld%2B1"), "{u}");
        }
    }

    #[tokio::test]
    async fn a_ref_that_could_leave_its_path_asks_nothing() {
        for bad in ["../../admin", "a/../b", "a//b", "/a", "a/", "."] {
            let t = target(Provider::GitHub);
            let net = github_net(
                serde_json::json!([]),
                serde_json::json!([]),
                serde_json::json!([]),
                serde_json::json!([]),
            );
            let got = checks_with(&t, bad, 1000, net.fetch()).await;
            assert_eq!(got, ChecksSummary::none(), "{bad}");
            assert_eq!(net.count(), 0, "{bad}");
        }
    }

    #[tokio::test]
    async fn a_repository_path_that_is_not_a_plain_name_asks_nothing() {
        for (provider, bad) in [
            (Provider::GitHub, "octo/../admin"),
            (Provider::GitHub, "octo/.."),
            (Provider::GitHub, "../repo"),
            (Provider::GitHub, "octo/"),
            (Provider::GitHub, "/repo"),
            (Provider::GitHub, "octo//repo"),
            (Provider::GitHub, ""),
            (Provider::GitHub, "octo"),
            (Provider::GitHub, "octo/repo/extra"),
            (Provider::GitHub, "octo/re po"),
            (Provider::GitHub, "octo/repo?x=1"),
            (Provider::GitHub, "octo/repo#frag"),
            (Provider::GitHub, "octo/repo%2F..%2Fx"),
            (Provider::GitLab, "team/../x"),
            (Provider::GitLab, "team//proj"),
            (Provider::GitLab, "team"),
            (Provider::GitLab, "team/pro j"),
        ] {
            let t = Target {
                repo_path: bad.into(),
                ..target(provider)
            };
            let net = Net::new(|_| ok(serde_json::json!([])));
            assert_eq!(
                pull_request_with(&t, "main", 1000, net.fetch()).await,
                None,
                "{bad}"
            );
            assert_eq!(
                checks_with(&t, "main", 1000, net.fetch()).await,
                ChecksSummary::none(),
                "{bad}"
            );
            assert_eq!(net.count(), 0, "{bad:?} must not reach the network");
        }
    }

    #[tokio::test]
    async fn a_repository_path_that_is_already_encoded_is_not_encoded_twice() {
        let t = Target {
            repo_path: "team%2Fsub%2Fproj".into(),
            ..target(Provider::GitLab)
        };
        let net = Net::new(|_| ok(serde_json::json!([])));
        pull_request_with(&t, "main", 1000, net.fetch()).await;
        let url = net.urls().remove(0);
        assert!(url.contains("/api/v4/projects/team%2Fsub%2Fproj/"), "{url}");
        assert!(!url.contains("%25"), "{url}");

        let plain = Target {
            repo_path: "team/sub/proj".into(),
            ..t.clone()
        };
        assert_eq!(plain.gitlab_project(), t.gitlab_project());
        assert_eq!(pct_encode("a b/c~d"), "a%20b%2Fc~d");
        assert_eq!(pct_decode("a%20b%2fc%zz%"), "a b/c%zz%");
    }

    #[tokio::test]
    async fn another_account_never_sees_the_answer_of_the_first() {
        let t1 = target(Provider::GitHub);
        let t2 = Target {
            token: "ghp_other_account".into(),
            ..t1.clone()
        };
        let net = {
            Net::new(|req| {
                if req.url.contains("/pulls?") {
                    // a private repository: only the first account can see its pull request, and gets an etag
                    if req.token == "ghp_secret" {
                        Ok(HttpResponse {
                            status: 200,
                            body: serde_json::json!([pull(4, "open", false, false)]).to_string(),
                            etag: Some("\"mine\"".into()),
                            rate_limited: false,
                            retry_after: None,
                        })
                    } else {
                        status(404)
                    }
                } else {
                    ok(serde_json::json!([]))
                }
            })
        };
        let first = pull_request_with(&t1, "b", 1000, net.fetch()).await;
        assert_eq!(first.map(|p| p.number), Some(4));
        let asked = net.count();
        // same repository, same branch, same minute, other account: its own request, its own answer
        assert_eq!(pull_request_with(&t2, "b", 1001, net.fetch()).await, None);
        assert!(net.count() > asked);
        let log = net.log.lock().unwrap();
        let pulls: Vec<_> = log
            .iter()
            .filter(|(u, _, _)| u.contains("/pulls?"))
            .collect();
        assert_eq!(pulls.last().unwrap().1, "ghp_other_account");
        assert_eq!(
            pulls.last().unwrap().2,
            None,
            "the first account's etag is not sent for the second"
        );
    }

    #[test]
    fn debug_output_and_cache_keys_never_hold_the_token() {
        let t = target(Provider::GitHub);
        let shown = format!("{t:?}");
        assert!(!shown.contains("ghp_secret"), "{shown}");
        assert!(shown.contains("redacted"));
        assert!(shown.contains(&t.repo_path));
        let key = t.key("pr", "main");
        assert!(!key.contains("ghp_secret"), "{key}");
        // the same account gets the same key, another does not
        assert_eq!(key, t.key("pr", "main"));
        let other = Target {
            token: "ghp_other".into(),
            ..t.clone()
        };
        assert_ne!(key, other.key("pr", "main"));
        assert!(!format!("{:?}", other).contains("ghp_other"));
    }

    #[tokio::test]
    async fn a_half_read_list_of_check_runs_is_unknown_not_partial_counts() {
        let t = target(Provider::GitHub);
        let first_page_then_error = |fail_with: u16| {
            Net::new(move |req| {
                if req.url.contains("/check-runs") && req.url.ends_with("page=1") {
                    let runs: Vec<Value> = (0..100)
                        .map(|i| run(&format!("j{i}"), "completed", Some("success")))
                        .collect();
                    ok(serde_json::json!({ "total_count": 130, "check_runs": runs }))
                } else if req.url.contains("/check-runs") {
                    status(fail_with)
                } else {
                    ok(serde_json::json!({ "state": "pending", "statuses": [] }))
                }
            })
        };
        for code in [500u16, 404] {
            let net = first_page_then_error(code);
            assert_eq!(
                super::checks_with(&t, "main", 1000, net.fetch()).await,
                Err(Unavailable),
                "page 2 answered {code}: no partial 100/100 summary"
            );
        }
        // with an earlier answer it is kept
        let t = target(Provider::GitHub);
        let good = github_net(
            serde_json::json!([]),
            serde_json::json!([]),
            serde_json::json!([run("a", "completed", Some("failure"))]),
            serde_json::json!([]),
        );
        let before = super::checks_with(&t, "main", 1000, good.fetch())
            .await
            .unwrap();
        assert_eq!(before.state, CheckState::Failure);
        let net = first_page_then_error(500);
        assert_eq!(
            super::checks_with(&t, "main", 1000 + MIN_POLL_SECS, net.fetch()).await,
            Ok(before)
        );
    }

    #[tokio::test]
    async fn reviews_are_read_across_pages() {
        let review = |user: &str, state: &str| serde_json::json!({ "user": { "login": user }, "state": state });
        let net = |page2: Result<Vec<Value>, u16>| {
            Net::new(move |req| {
                if req.url.contains("/pulls?") {
                    ok(serde_json::json!([pull(3, "open", false, false)]))
                } else if req.url.contains("/reviews") && req.url.ends_with("page=1") {
                    ok(Value::Array(
                        (0..100)
                            .map(|i| review(&format!("u{i}"), "COMMENTED"))
                            .collect(),
                    ))
                } else if req.url.contains("/reviews") {
                    match &page2 {
                        Ok(v) => ok(Value::Array(v.clone())),
                        Err(code) => status(*code),
                    }
                } else {
                    status(404)
                }
            })
        };
        let t = target(Provider::GitHub);
        let n = net(Ok(vec![review("late", "APPROVED")]));
        let got = pull_request_with(&t, "b", 1000, n.fetch()).await.unwrap();
        assert_eq!(
            got.review,
            PrReview::Approved,
            "an approval on page 2 counts"
        );
        assert_eq!(
            n.urls().iter().filter(|u| u.contains("/reviews")).count(),
            2
        );

        let t = target(Provider::GitHub);
        let n = net(Err(500));
        assert_eq!(
            super::pull_request_with(&t, "b", 1000, n.fetch()).await,
            Err(Unavailable),
            "half the reviews is not a review state"
        );
    }

    #[test]
    fn web_urls_ignore_a_trailing_slash_after_dot_git() {
        for url in [
            "https://git.example.com/team/proj.git/",
            "https://git.example.com/team/proj/",
            "git@git.example.com:team/proj.git/",
            "ssh://git@git.example.com:2222/team/proj.git/",
            "https://git.example.com/team/proj.git",
        ] {
            assert_eq!(
                crate::git::to_web_url(url),
                "https://git.example.com/team/proj",
                "{url}"
            );
        }
    }

    // --- remote url handling and the full entry points -------------------------------------------------------

    use crate::{EventSink, Host, Paths};

    struct NoEvents;
    impl EventSink for NoEvents {
        fn emit(&self, _event: &str, _payload: &serde_json::value::RawValue) {}
    }
    struct NoHost;
    impl Host for NoHost {
        fn show_main_window(&self) {}
        fn hide_main_window(&self) {}
        fn exit(&self, _code: i32) {}
        fn refresh_menus(&self) {}
    }

    fn test_app() -> AppHandle {
        let root = std::env::temp_dir().join(format!(
            "godothub-git-pr-test-{}-{}",
            std::process::id(),
            IDS.fetch_add(1, Ordering::SeqCst)
        ));
        let _ = std::fs::remove_dir_all(&root);
        AppHandle::new(
            Paths::at(root.join("data"), root.join("config"), root.join("cache")),
            Arc::new(NoEvents),
            Arc::new(NoHost),
        )
    }

    fn repo_with_remote(url: &str) -> std::path::PathBuf {
        let dir = std::env::temp_dir().join(format!(
            "godothub-git-pr-repo-{}-{}",
            std::process::id(),
            IDS.fetch_add(1, Ordering::SeqCst)
        ));
        let _ = std::fs::remove_dir_all(&dir);
        std::fs::create_dir_all(&dir).unwrap();
        let p = dir.to_str().unwrap();
        crate::git_helpers::git_cmd(p, ["init", "-q"]).unwrap();
        crate::git_helpers::git_cmd(p, ["remote", "add", "origin", url]).unwrap();
        dir
    }

    #[test]
    fn derives_the_repository_from_every_remote_style() {
        for (url, web, repo) in [
            (
                "https://github.com/octo/repo.git",
                "https://github.com/octo/repo",
                "octo/repo",
            ),
            (
                "https://user:tok@github.com/octo/repo",
                "https://github.com/octo/repo",
                "octo/repo",
            ),
            (
                "git@github.com:octo/repo.git",
                "https://github.com/octo/repo",
                "octo/repo",
            ),
            (
                "ssh://git@github.com/octo/repo.git",
                "https://github.com/octo/repo",
                "octo/repo",
            ),
            (
                "ssh://git@git.example.com:2222/team/sub/proj.git",
                "https://git.example.com/team/sub/proj",
                "team/sub/proj",
            ),
            (
                "git@git.example.com:team/sub/proj.git",
                "https://git.example.com/team/sub/proj",
                "team/sub/proj",
            ),
            (
                "https://git.example.com:8443/team/proj.git",
                "https://git.example.com:8443/team/proj",
                "team/proj",
            ),
        ] {
            let dir = repo_with_remote(url);
            let got = git_auth::resolve_remote_repo(dir.to_str().unwrap(), Some("feature/x"))
                .unwrap_or_else(|| panic!("{url}"));
            assert_eq!(
                (
                    got.web_url.as_str(),
                    got.repo_path.as_str(),
                    got.branch.as_str()
                ),
                (web, repo, "feature/x"),
                "{url}"
            );
            let _ = std::fs::remove_dir_all(dir);
        }
    }

    #[tokio::test]
    async fn no_token_returns_none() {
        let app = test_app();
        for url in [
            "https://github.com/octo/repo.git",
            "https://gitlab.com/team/proj.git",
            "git@git.example.com:a/b.git",
        ] {
            let dir = repo_with_remote(url);
            let p = dir.to_str().unwrap().to_string();
            assert_eq!(
                git_pull_request_for_branch(app.clone(), p.clone(), "main".into()).await,
                Ok(None),
                "{url}"
            );
            assert_eq!(
                git_checks_for_ref(app.clone(), p, "main".into()).await,
                Ok(ChecksSummary::none()),
                "{url}"
            );
            let _ = std::fs::remove_dir_all(dir);
        }
    }

    #[tokio::test]
    async fn not_a_repository_returns_none() {
        let app = test_app();
        let dir = std::env::temp_dir().join(format!(
            "godothub-git-pr-none-{}-{}",
            std::process::id(),
            IDS.fetch_add(1, Ordering::SeqCst)
        ));
        std::fs::create_dir_all(&dir).unwrap();
        assert_eq!(
            git_pull_request_for_branch(app, dir.to_str().unwrap().into(), "main".into()).await,
            Ok(None)
        );
        let _ = std::fs::remove_dir_all(dir);
    }
}
