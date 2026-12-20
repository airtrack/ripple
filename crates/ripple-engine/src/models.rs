use std::fmt;

#[derive(Debug, thiserror::Error, uniffi::Error)]
pub enum EngineError {
    #[error("Invalid input: {0}")]
    InvalidInput(String),
    #[error("Torrent not found: {0}")]
    NotFound(String),
    #[error("Failed to initialize engine: {0}")]
    SessionInit(String),
    #[error("Engine operation failed: {0}")]
    OperationFailed(String),
}

#[derive(Debug, Clone, uniffi::Record)]
pub struct EngineConfig {
    pub download_dir: String,
    pub state_dir: String,
    pub enable_dht: bool,
    pub enable_utp: bool,
    pub enable_upnp: bool,
    pub listen_port: Option<u16>,
    pub enable_lsd: bool,
    pub enable_trackers: bool,
    pub ipv4_only: bool,
    pub proxy_url: Option<String>,
    pub peer_limit: Option<u32>,
    pub concurrent_init_limit: Option<u32>,
    pub connect_timeout_secs: Option<u64>,
    pub max_request_window: Option<u32>,
    pub download_limit_bps: Option<u64>,
    pub upload_limit_bps: Option<u64>,
    pub default_trackers: Vec<String>,
    pub blocklist_url: Option<String>,
    pub enable_fastresume: bool,
}

#[derive(Debug, Clone, Default, uniffi::Record)]
pub struct AddTaskOptions {
    pub output_folder: Option<String>,
    pub start_paused: bool,
    pub overwrite: bool,
    pub download_limit_bps: Option<u64>,
    pub upload_limit_bps: Option<u64>,
    pub peer_limit: Option<u32>,
    pub only_files: Option<Vec<u32>>,
    pub only_files_regex: Option<String>,
    pub custom_trackers: Vec<String>,
}

#[derive(Debug, Clone, uniffi::Record)]
pub struct PreviewFileInfo {
    pub index: u32,
    pub path: String,
    pub name: String,
    pub length: u64,
}

#[derive(Debug, Clone, uniffi::Record)]
pub struct TorrentPreview {
    pub info_hash: String,
    pub name: String,
    pub total_bytes: u64,
    pub files: Vec<PreviewFileInfo>,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum TorrentStatus {
    Initializing,
    Downloading,
    Seeding,
    Paused,
    Error,
}

impl fmt::Display for TorrentStatus {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        let label = match self {
            Self::Initializing => "initializing",
            Self::Downloading => "downloading",
            Self::Seeding => "seeding",
            Self::Paused => "paused",
            Self::Error => "error",
        };
        f.write_str(label)
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum ConnectionProtocol {
    Tcp,
    Utp,
    Socks,
    Unknown,
}

#[derive(Debug, Clone, uniffi::Record)]
pub struct SessionOverview {
    pub download_speed_bps: u64,
    pub upload_speed_bps: u64,
    pub fetched_bytes: u64,
    pub uploaded_bytes: u64,
    pub active_peers: u32,
    pub uptime_seconds: u64,
    pub download_limit_bps: Option<u64>,
    pub upload_limit_bps: Option<u64>,
}

#[derive(Debug, Clone, uniffi::Record)]
pub struct TorrentSummary {
    pub id: u32,
    pub info_hash: String,
    pub name: String,
    pub output_folder: String,
    pub status: TorrentStatus,
    pub finished: bool,
    pub progress_bytes: u64,
    pub total_bytes: u64,
    pub uploaded_bytes: u64,
    pub download_speed_bps: u64,
    pub upload_speed_bps: u64,
    pub eta_seconds: Option<u64>,
    pub connected_peers: u32,
    pub seeders: u32,
    pub total_pieces: u32,
    pub error_message: Option<String>,
}

#[derive(Debug, Clone, uniffi::Record)]
pub struct TorrentFileInfo {
    pub index: u32,
    pub path: String,
    pub name: String,
    pub length: u64,
    pub downloaded_bytes: u64,
    pub included: bool,
    pub piece_start: u32,
    pub piece_end: u32,
}

#[derive(Debug, Clone, uniffi::Record)]
pub struct PeerInfo {
    pub address: String,
    pub client_name: String,
    pub protocol: ConnectionProtocol,
    pub state: String,
    pub fetched_bytes: u64,
    pub uploaded_bytes: u64,
    pub downloaded_pieces: u32,
    pub errors: u32,
}

#[derive(Debug, Clone, uniffi::Record)]
pub struct TrackerInfo {
    pub url: String,
    pub scheme: String,
    pub status: String,
}

#[derive(Debug, Clone, uniffi::Record)]
pub struct TorrentDetail {
    pub summary: TorrentSummary,
    pub files: Vec<TorrentFileInfo>,
    pub peers: Vec<PeerInfo>,
    pub trackers: Vec<TrackerInfo>,
    pub piece_buckets: Vec<f32>,
    pub piece_have_bits: Vec<u8>,
    pub average_piece_download_ms: Option<u64>,
    pub seen_peers: u32,
    pub live_tcp_peers: u32,
    pub live_utp_peers: u32,
    pub connecting_peers: u32,
    pub queued_peers: u32,
}

#[derive(Debug, Clone, uniffi::Record)]
pub struct EngineSnapshot {
    pub overview: SessionOverview,
    pub torrents: Vec<TorrentSummary>,
    pub selected_detail: Option<TorrentDetail>,
}
