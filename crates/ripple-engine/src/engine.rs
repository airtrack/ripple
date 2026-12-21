use std::{
    collections::HashSet,
    net::Ipv6Addr,
    num::NonZeroU32,
    path::{Path, PathBuf},
    sync::{
        Arc,
        atomic::{AtomicBool, Ordering},
    },
    time::Duration,
};

use librqbit::{
    AddTorrent, AddTorrentOptions, AddTorrentResponse, Api, ConnectionOptions, DhtSessionConfig,
    ListenerMode, ListenerOptions, Magnet, PeerConnectionOptions, Session, SessionOptions,
    SessionPersistenceConfig,
    api::TorrentIdOrHash,
    dht::DhtPersistenceConfig,
    limits::LimitsConfig,
};

use crate::{
    format::{
        display_torrent_name, downsample_piece_bits, map_connection_protocol, map_torrent_status,
        pack_piece_bits,
    },
    models::{
        AddTaskOptions, ConnectionProtocol, EngineConfig, EngineError, EngineSnapshot, PeerInfo,
        PreviewFileInfo, SessionOverview, TorrentDetail, TorrentFileInfo, TorrentPreview,
        TorrentStatus, TorrentSummary, TrackerInfo,
    },
};

const PIECE_HEATMAP_BUCKETS: usize = 96;
const ADD_URL_TIMEOUT: Duration = Duration::from_secs(90);
const SIGNIFICANT_FILE_MIN_BYTES: u64 = 1024 * 1024;

#[derive(uniffi::Object)]
pub struct RippleEngine {
    runtime: tokio::runtime::Runtime,
    session: Arc<Session>,
    api: Api,
    download_dir: PathBuf,
    trackers_enabled: bool,
    shutting_down: AtomicBool,
}

#[uniffi::export]
impl RippleEngine {
    #[uniffi::constructor]
    pub fn new(config: EngineConfig) -> Result<Arc<Self>, EngineError> {
        let download_dir = PathBuf::from(config.download_dir.trim());
        let state_dir = PathBuf::from(config.state_dir.trim());

        if download_dir.as_os_str().is_empty() {
            return Err(EngineError::InvalidInput(
                "download_dir must not be empty".to_owned(),
            ));
        }
        if state_dir.as_os_str().is_empty() {
            return Err(EngineError::InvalidInput(
                "state_dir must not be empty".to_owned(),
            ));
        }

        let trackers = parse_tracker_urls(&config.default_trackers)?;

        std::fs::create_dir_all(&download_dir)
            .map_err(|err| EngineError::SessionInit(format!("create download_dir: {err}")))?;
        let session_dir = state_dir.join("session");
        std::fs::create_dir_all(&session_dir)
            .map_err(|err| EngineError::SessionInit(format!("create session_dir: {err}")))?;

        let runtime = tokio::runtime::Builder::new_multi_thread()
            .enable_all()
            .thread_name("ripple-rt")
            .build()
            .map_err(|err| EngineError::SessionInit(format!("start tokio runtime: {err}")))?;

        let dht = config.enable_dht.then(|| DhtSessionConfig {
            persistence: Some(DhtPersistenceConfig {
                config_filename: Some(state_dir.join("dht.json")),
                ..Default::default()
            }),
            ..Default::default()
        });

        let listen_mode = if config.enable_utp {
            ListenerMode::TcpAndUtp
        } else {
            ListenerMode::TcpOnly
        };

        let peer_opts = PeerConnectionOptions {
            connect_timeout: config
                .connect_timeout_secs
                .filter(|&s| s > 0)
                .map(Duration::from_secs),
            max_request_window: config
                .max_request_window
                .filter(|&w| w > 0)
                .map(|w| w as usize),
            ..Default::default()
        };

        let connect = ConnectionOptions {
            enable_tcp: true,
            proxy_url: clean_optional_text(config.proxy_url),
            peer_opts: Some(peer_opts),
        };

        let ratelimits = LimitsConfig {
            download_bps: to_nonzero_u32(config.download_limit_bps),
            upload_bps: to_nonzero_u32(config.upload_limit_bps),
        };

        let opts = SessionOptions {
            dht,
            disable_trackers: !config.enable_trackers,
            fastresume: config.enable_fastresume,
            persistence: Some(SessionPersistenceConfig::Json {
                folder: Some(session_dir),
            }),
            listen: Some(ListenerOptions {
                mode: listen_mode,
                listen_addr: (Ipv6Addr::UNSPECIFIED, config.listen_port.unwrap_or(0)).into(),
                enable_upnp_port_forwarding: config.enable_upnp,
                ipv4_only: config.ipv4_only,
                ..Default::default()
            }),
            connect: Some(connect),
            concurrent_init_limit: config
                .concurrent_init_limit
                .filter(|&v| v > 0)
                .map(|v| v as usize),
            ratelimits,
            blocklist_url: clean_optional_text(config.blocklist_url),
            trackers,
            peer_limit: config.peer_limit.filter(|&v| v > 0).map(|v| v as usize),
            disable_local_service_discovery: !config.enable_lsd,
            ipv4_only: config.ipv4_only,
            client_name_and_version: Some(concat!("Ripple ", env!("CARGO_PKG_VERSION")).to_owned()),
            ..Default::default()
        };

        let session = runtime
            .block_on(Session::new_with_opts(download_dir.clone(), opts))
            .map_err(|err| EngineError::SessionInit(format!("{err:#}")))?;

        let api = Api::new(session.clone(), None);

        Ok(Arc::new(Self {
            runtime,
            session,
            api,
            download_dir,
            trackers_enabled: config.enable_trackers,
            shutting_down: AtomicBool::new(false),
        }))
    }

    pub fn snapshot(&self, selected_torrent_id: Option<u32>) -> Result<EngineSnapshot, EngineError> {
        let session_stats = self.api.api_session_stats();
        let limits = self.session.ratelimits.get_config();

        let overview = SessionOverview {
            download_speed_bps: session_stats.download_speed.as_bytes(),
            upload_speed_bps: session_stats.upload_speed.as_bytes(),
            fetched_bytes: session_stats.counters.fetched_bytes,
            uploaded_bytes: session_stats.counters.uploaded_bytes,
            active_peers: session_stats.peers.live,
            uptime_seconds: session_stats.uptime_seconds,
            download_limit_bps: limits.download_bps.map(|v| u64::from(v.get())),
            upload_limit_bps: limits.upload_bps.map(|v| u64::from(v.get())),
        };

        let mut torrents = self.session.with_torrents(|entries| {
            entries
                .map(|(id, handle)| build_summary(id, handle))
                .collect::<Vec<_>>()
        });
        torrents.sort_by_key(|item| item.id);

        let selected_detail = selected_torrent_id.and_then(|id| self.build_detail(id));

        Ok(EngineSnapshot {
            overview,
            torrents,
            selected_detail,
        })
    }

    pub fn add_magnet(
        &self,
        magnet_or_url: String,
        options: AddTaskOptions,
    ) -> Result<u32, EngineError> {
        let trimmed = magnet_or_url.trim();
        if trimmed.is_empty() {
            return Err(EngineError::InvalidInput(
                "magnet or URL must not be empty".to_owned(),
            ));
        }

        let effective_url = normalize_magnet_or_url(trimmed, &options.custom_trackers)?;
        if effective_url.starts_with("magnet:")
            && let Ok(magnet) = Magnet::parse(&effective_url)
            && let Some(info_hash) = magnet.as_id20()
            && let Some(existing) = self.session.get(TorrentIdOrHash::Hash(info_hash))
        {
            return u32::try_from(existing.id())
                .map_err(|_| EngineError::OperationFailed("torrent id overflow".to_owned()));
        }

        let opts = build_add_torrent_options(options)?;
        if opts.output_folder.is_some() {
            return self.add_with_smart_output_folder(AddTorrent::from_url(effective_url), opts, true);
        }

        let response = self
            .runtime
            .block_on(async {
                tokio::time::timeout(
                    ADD_URL_TIMEOUT,
                    self.api
                        .api_add_torrent(AddTorrent::from_url(effective_url), Some(opts)),
                )
                .await
            })
            .map_err(|_| {
                EngineError::OperationFailed(
                    "Timed out resolving torrent metadata after 90s (no peers or trackers reachable)"
                        .to_owned(),
                )
            })?
            .map_err(|err| EngineError::OperationFailed(format!("{err:#}")))?;

        response
            .id
            .and_then(|id| u32::try_from(id).ok())
            .ok_or_else(|| EngineError::OperationFailed("torrent added without an id".to_owned()))
    }

    pub fn add_torrent_file(
        &self,
        file_path: String,
        options: AddTaskOptions,
    ) -> Result<u32, EngineError> {
        let trimmed = file_path.trim();
        if trimmed.is_empty() {
            return Err(EngineError::InvalidInput(
                "torrent file path must not be empty".to_owned(),
            ));
        }

        let add = AddTorrent::from_local_filename(trimmed)
            .map_err(|err| EngineError::InvalidInput(format!("{err:#}")))?;
        let opts = build_add_torrent_options(options)?;

        if opts.output_folder.is_some() {
            return self.add_with_smart_output_folder(add, opts, false);
        }

        let response = self
            .runtime
            .block_on(self.api.api_add_torrent(add, Some(opts)))
            .map_err(|err| EngineError::OperationFailed(format!("{err:#}")))?;

        response
            .id
            .and_then(|id| u32::try_from(id).ok())
            .ok_or_else(|| EngineError::OperationFailed("torrent added without an id".to_owned()))
    }

    pub fn preview_magnet(
        &self,
        magnet_or_url: String,
        custom_trackers: Vec<String>,
    ) -> Result<TorrentPreview, EngineError> {
        let trimmed = magnet_or_url.trim();
        if trimmed.is_empty() {
            return Err(EngineError::InvalidInput(
                "magnet or URL must not be empty".to_owned(),
            ));
        }

        let effective_url = normalize_magnet_or_url(trimmed, &custom_trackers)?;
        let opts = AddTorrentOptions {
            list_only: true,
            ..Default::default()
        };

        let response = self
            .runtime
            .block_on(async {
                tokio::time::timeout(
                    ADD_URL_TIMEOUT,
                    self.api
                        .api_add_torrent(AddTorrent::from_url(effective_url), Some(opts)),
                )
                .await
            })
            .map_err(|_| {
                EngineError::OperationFailed(
                    "Timed out resolving torrent metadata after 90s (no peers or trackers reachable)"
                        .to_owned(),
                )
            })?
            .map_err(|err| EngineError::OperationFailed(format!("{err:#}")))?;

        Ok(preview_from_api_response(response))
    }

    pub fn preview_torrent_file(&self, file_path: String) -> Result<TorrentPreview, EngineError> {
        let trimmed = file_path.trim();
        if trimmed.is_empty() {
            return Err(EngineError::InvalidInput(
                "torrent file path must not be empty".to_owned(),
            ));
        }

        let add = AddTorrent::from_local_filename(trimmed)
            .map_err(|err| EngineError::InvalidInput(format!("{err:#}")))?;
        let opts = AddTorrentOptions {
            list_only: true,
            ..Default::default()
        };

        let response = self
            .runtime
            .block_on(self.api.api_add_torrent(add, Some(opts)))
            .map_err(|err| EngineError::OperationFailed(format!("{err:#}")))?;

        Ok(preview_from_api_response(response))
    }

    pub fn pause_torrent(&self, torrent_id: u32) -> Result<(), EngineError> {
        let idx = TorrentIdOrHash::Id(torrent_id as usize);
        self.runtime
            .block_on(self.api.api_torrent_action_pause(idx))
            .map_err(map_api_error)?;
        Ok(())
    }

    pub fn resume_torrent(&self, torrent_id: u32) -> Result<(), EngineError> {
        let idx = TorrentIdOrHash::Id(torrent_id as usize);
        self.runtime
            .block_on(self.api.api_torrent_action_start(idx))
            .map_err(map_api_error)?;
        Ok(())
    }

    pub fn remove_torrent(&self, torrent_id: u32, delete_files: bool) -> Result<(), EngineError> {
        let idx = TorrentIdOrHash::Id(torrent_id as usize);
        if delete_files {
            self.runtime
                .block_on(self.api.api_torrent_action_delete(idx))
                .map_err(map_api_error)?;
        } else {
            self.runtime
                .block_on(self.api.api_torrent_action_forget(idx))
                .map_err(map_api_error)?;
        }
        Ok(())
    }

    pub fn set_included_files(
        &self,
        torrent_id: u32,
        file_indices: Vec<u32>,
    ) -> Result<(), EngineError> {
        let idx = TorrentIdOrHash::Id(torrent_id as usize);
        let set: HashSet<usize> = file_indices.into_iter().map(|i| i as usize).collect();
        self.runtime
            .block_on(self.api.api_torrent_action_update_only_files(idx, &set))
            .map_err(map_api_error)?;
        Ok(())
    }

    pub fn export_torrent_bytes(&self, torrent_id: u32) -> Result<Vec<u8>, EngineError> {
        let idx = TorrentIdOrHash::Id(torrent_id as usize);
        let handle = self
            .session
            .get(idx)
            .ok_or_else(|| EngineError::NotFound(format!("torrent id {torrent_id} not found")))?;

        let bytes = handle
            .with_metadata(|meta| meta.torrent_bytes.to_vec())
            .map_err(|err| EngineError::OperationFailed(format!("{err:#}")))?;

        if bytes.is_empty() {
            return Err(EngineError::OperationFailed(
                "torrent metadata bytes are not available".to_owned(),
            ));
        }

        Ok(bytes)
    }

    pub fn set_rate_limits(
        &self,
        download_limit_bps: Option<u64>,
        upload_limit_bps: Option<u64>,
    ) -> Result<(), EngineError> {
        self.session
            .ratelimits
            .set_download_bps(to_nonzero_u32(download_limit_bps));
        self.session
            .ratelimits
            .set_upload_bps(to_nonzero_u32(upload_limit_bps));
        Ok(())
    }

    pub fn shutdown(&self) {
        if !self.shutting_down.swap(true, Ordering::SeqCst) {
            self.runtime.block_on(self.session.stop());
        }
    }
}

impl Drop for RippleEngine {
    fn drop(&mut self) {
        self.shutdown();
    }
}

impl RippleEngine {
    /// Resolves metadata via `list_only` first so custom `output_folder` choices apply
    /// the same multi-file subfolder behavior as the default download directory while
    /// avoiding double-nesting and auto-detecting existing files for seamless resume.
    fn add_with_smart_output_folder(
        &self,
        add: AddTorrent<'_>,
        mut opts: AddTorrentOptions,
        apply_timeout: bool,
    ) -> Result<u32, EngineError> {
        let selected_dir = opts
            .output_folder
            .clone()
            .ok_or_else(|| EngineError::InvalidInput("output_folder must be set".to_owned()))?;

        let probe_opts = AddTorrentOptions {
            list_only: true,
            trackers: opts.trackers.clone(),
            ..Default::default()
        };

        let probe_response = if apply_timeout {
            self.runtime
                .block_on(async {
                    tokio::time::timeout(
                        ADD_URL_TIMEOUT,
                        self.session.add_torrent(add, Some(probe_opts)),
                    )
                    .await
                })
                .map_err(|_| {
                    EngineError::OperationFailed(
                        "Timed out resolving torrent metadata after 90s (no peers or trackers reachable)"
                            .to_owned(),
                    )
                })?
                .map_err(|err| EngineError::OperationFailed(format!("{err:#}")))?
        } else {
            self.runtime
                .block_on(self.session.add_torrent(add, Some(probe_opts)))
                .map_err(|err| EngineError::OperationFailed(format!("{err:#}")))?
        };

        let list_only = match probe_response {
            AddTorrentResponse::ListOnly(response) => response,
            AddTorrentResponse::AlreadyManaged(id, _) | AddTorrentResponse::Added(id, _) => {
                return u32::try_from(id)
                    .map_err(|_| EngineError::OperationFailed("torrent id overflow".to_owned()));
            }
        };

        let default_subfolder = list_only
            .output_folder
            .strip_prefix(&self.download_dir)
            .ok()
            .filter(|p| !p.as_os_str().is_empty());

        let files: Vec<FileMatchEntry> = list_only
            .info
            .iter_file_details()
            .filter(|fd| !fd.attrs().padding)
            .map(|fd| FileMatchEntry {
                relative_path: fd.filename.to_pathbuf(),
                len: fd.len,
            })
            .collect();

        let resolved_dir =
            resolve_smart_output_folder(Path::new(&selected_dir), default_subfolder, &files);
        opts.output_folder = Some(resolved_dir.to_string_lossy().into_owned());

        if !list_only.seen_peers.is_empty() {
            opts.initial_peers = Some(list_only.seen_peers);
        }
        if opts.only_files.is_none() && opts.only_files_regex.is_none() && list_only.only_files.is_some() {
            opts.only_files = list_only.only_files;
        }

        let response = self
            .runtime
            .block_on(self.api.api_add_torrent(
                AddTorrent::TorrentFileBytes(list_only.torrent_bytes),
                Some(opts),
            ))
            .map_err(|err| EngineError::OperationFailed(format!("{err:#}")))?;

        response
            .id
            .and_then(|id| u32::try_from(id).ok())
            .ok_or_else(|| EngineError::OperationFailed("torrent added without an id".to_owned()))
    }

    fn build_detail(&self, torrent_id: u32) -> Option<TorrentDetail> {
        let idx = TorrentIdOrHash::Id(torrent_id as usize);
        let handle = self.session.get(idx)?;
        let summary = build_summary(torrent_id as usize, &handle);
        let stats = handle.stats();

        let metadata = handle.metadata.load();
        let files = match self.api.api_torrent_details(idx) {
            Ok(details) => details
                .files
                .unwrap_or_default()
                .into_iter()
                .enumerate()
                .map(|(file_idx, file)| {
                    let downloaded_bytes = stats.file_progress.get(file_idx).copied().unwrap_or(0);
                    let short_name = file
                        .components
                        .last()
                        .cloned()
                        .unwrap_or_else(|| file.name.clone());
                    let (piece_start, piece_end) = metadata
                        .as_ref()
                        .and_then(|meta| meta.file_infos.get(file_idx))
                        .map(|info| (info.piece_range.start, info.piece_range.end))
                        .unwrap_or((0, 0));
                    TorrentFileInfo {
                        index: file_idx as u32,
                        path: file.name,
                        name: short_name,
                        length: file.length,
                        downloaded_bytes,
                        included: file.included,
                        piece_start,
                        piece_end,
                    }
                })
                .collect(),
            Err(_) => Vec::new(),
        };

        let peers = match handle.live() {
            Some(live) => {
                // `PeerStatsFilterState` is not re-exported by librqbit, so deserialize `{"state":"all"}`
                // directly to include connecting peers without patching the upstream crate.
                let filter = serde_json::from_str(r#"{"state":"all"}"#).unwrap_or_default();
                let snap = live.per_peer_stats_snapshot(filter);
                let list: Vec<PeerInfo> = snap
                    .peers
                    .into_iter()
                    .filter(|(_, peer)| peer_state_rank(peer.state).is_some())
                    .map(|(address, peer)| {
                        let client_name = match peer.state {
                            "live" => peer.client_name.unwrap_or_else(|| "Unknown".to_owned()),
                            _ => peer.client_name.unwrap_or_default(),
                        };
                        PeerInfo {
                            address,
                            client_name,
                            protocol: match peer.conn_kind {
                                Some(kind) => map_connection_protocol(&kind.to_string()),
                                None => ConnectionProtocol::Unknown,
                            },
                            state: peer.state.to_owned(),
                            fetched_bytes: peer.counters.fetched_bytes,
                            uploaded_bytes: peer.counters.uploaded_bytes,
                            downloaded_pieces: peer.counters.downloaded_and_checked_pieces,
                            errors: peer.counters.errors,
                        }
                    })
                    .collect();
                filter_and_sort_peers(list)
            }
            None => Vec::new(),
        };

        let tracker_status = if !self.trackers_enabled {
            "disabled"
        } else {
            match summary.status {
                TorrentStatus::Downloading | TorrentStatus::Seeding => "active",
                TorrentStatus::Initializing => "initializing",
                TorrentStatus::Paused => "paused",
                TorrentStatus::Error => "error",
            }
        };
        let mut trackers: Vec<TrackerInfo> = handle
            .shared()
            .trackers
            .iter()
            .map(|url| TrackerInfo {
                url: url.to_string(),
                scheme: url.scheme().to_owned(),
                status: tracker_status.to_owned(),
            })
            .collect();
        trackers.sort_by(|a, b| a.url.cmp(&b.url));

        let (piece_buckets, piece_have_bits) = match self.api.api_dump_haves(idx) {
            Ok((bitbox, total_pieces)) => {
                let owned: Vec<bool> = bitbox.iter().by_vals().take(total_pieces as usize).collect();
                (
                    downsample_piece_bits(&owned, PIECE_HEATMAP_BUCKETS),
                    pack_piece_bits(&owned),
                )
            }
            Err(_) => (Vec::new(), Vec::new()),
        };

        let live_stats = stats.live.as_ref();
        let average_piece_download_ms = live_stats
            .and_then(|l| l.average_piece_download_time)
            .map(|d| d.as_millis() as u64);
        let seen_peers = live_stats.map(|l| l.snapshot.peer_stats.seen).unwrap_or(0);
        let live_tcp_peers = live_stats
            .map(|l| l.snapshot.peer_stats.live_tcp)
            .unwrap_or(0);
        let live_utp_peers = live_stats
            .map(|l| l.snapshot.peer_stats.live_utp)
            .unwrap_or(0);
        let connecting_peers = live_stats
            .map(|l| l.snapshot.peer_stats.connecting)
            .unwrap_or(0);
        let queued_peers = live_stats
            .map(|l| l.snapshot.peer_stats.queued)
            .unwrap_or(0);

        Some(TorrentDetail {
            summary,
            files,
            peers,
            trackers,
            piece_buckets,
            piece_have_bits,
            average_piece_download_ms,
            seen_peers,
            live_tcp_peers,
            live_utp_peers,
            connecting_peers,
            queued_peers,
        })
    }
}

fn build_summary(id: usize, handle: &Arc<librqbit::ManagedTorrent>) -> TorrentSummary {
    let stats = handle.stats();
    let info_hash = handle.shared().info_hash.as_string();
    let total_pieces = handle
        .metadata
        .load()
        .as_ref()
        .map(|m| m.info.lengths().total_pieces())
        .unwrap_or(0);

    let live = stats.live.as_ref();
    let download_speed_bps = live.map(|l| l.download_speed.as_bytes()).unwrap_or(0);
    let upload_speed_bps = live.map(|l| l.upload_speed.as_bytes()).unwrap_or(0);
    let connected_peers = live.map(|l| l.snapshot.peer_stats.live).unwrap_or(0);
    let seeders = live
        .map(|l| l.snapshot.peer_stats.live_seeders)
        .unwrap_or(0);

    let eta_seconds = handle
        .live()
        .and_then(|l| l.down_speed_estimator().time_remaining())
        .map(|d| d.as_secs());

    TorrentSummary {
        id: id as u32,
        info_hash: info_hash.clone(),
        name: display_torrent_name(handle.name(), &info_hash),
        output_folder: handle.output_folder().to_string_lossy().into_owned(),
        status: map_torrent_status(&stats),
        finished: stats.finished,
        progress_bytes: stats.progress_bytes,
        total_bytes: stats.total_bytes,
        uploaded_bytes: stats.uploaded_bytes,
        download_speed_bps,
        upload_speed_bps,
        eta_seconds,
        connected_peers,
        seeders,
        total_pieces,
        error_message: stats.error,
    }
}

fn build_add_torrent_options(options: AddTaskOptions) -> Result<AddTorrentOptions, EngineError> {
    let cleaned_trackers: Vec<String> = options
        .custom_trackers
        .into_iter()
        .map(|s| s.trim().to_owned())
        .filter(|s| !s.is_empty())
        .collect();

    for tracker in &cleaned_trackers {
        url::Url::parse(tracker).map_err(|err| {
            EngineError::InvalidInput(format!("invalid tracker URL \"{tracker}\": {err}"))
        })?;
    }

    let only_files = options
        .only_files
        .filter(|list| !list.is_empty())
        .map(|list| list.into_iter().map(|i| i as usize).collect::<Vec<_>>());
    let only_files_regex = if only_files.is_some() {
        None
    } else {
        clean_optional_text(options.only_files_regex)
    };

    Ok(AddTorrentOptions {
        paused: options.start_paused,
        overwrite: options.overwrite,
        output_folder: clean_optional_text(options.output_folder),
        only_files,
        only_files_regex,
        peer_limit: options
            .peer_limit
            .filter(|&limit| limit > 0)
            .map(|limit| limit as usize),
        ratelimits: LimitsConfig {
            download_bps: to_nonzero_u32(options.download_limit_bps),
            upload_bps: to_nonzero_u32(options.upload_limit_bps),
        },
        trackers: (!cleaned_trackers.is_empty()).then_some(cleaned_trackers),
        ..Default::default()
    })
}

fn preview_from_api_response(response: librqbit::api::ApiAddTorrentResponse) -> TorrentPreview {
    let details = response.details;
    let info_hash = details.info_hash;
    let name = display_torrent_name(details.name, &info_hash);
    let files: Vec<PreviewFileInfo> = details
        .files
        .unwrap_or_default()
        .into_iter()
        .enumerate()
        .map(|(idx, file)| {
            let short_name = file
                .components
                .last()
                .cloned()
                .unwrap_or_else(|| file.name.clone());
            PreviewFileInfo {
                index: idx as u32,
                path: file.name,
                name: short_name,
                length: file.length,
            }
        })
        .collect();
    let total_bytes = files.iter().map(|f| f.length).sum();
    TorrentPreview {
        info_hash,
        name,
        total_bytes,
        files,
    }
}

fn parse_tracker_urls(raw_trackers: &[String]) -> Result<HashSet<url::Url>, EngineError> {
    let mut parsed = HashSet::new();
    for entry in raw_trackers {
        let trimmed = entry.trim();
        if trimmed.is_empty() {
            continue;
        }
        let url = url::Url::parse(trimmed).map_err(|err| {
            EngineError::InvalidInput(format!("invalid default tracker \"{trimmed}\": {err}"))
        })?;
        parsed.insert(url);
    }
    Ok(parsed)
}

fn is_bare_info_hash(value: &str) -> bool {
    value.len() == 40 && value.bytes().all(|b| b.is_ascii_hexdigit())
}

fn normalize_magnet_or_url(raw: &str, custom_trackers: &[String]) -> Result<String, EngineError> {
    let trimmed = raw.trim();
    let normalized = if is_bare_info_hash(trimmed) {
        format!("magnet:?xt=urn:btih:{}", trimmed.to_ascii_lowercase())
    } else if trimmed.len() >= 7 && trimmed[..7].eq_ignore_ascii_case("magnet:") {
        format!("magnet:{}", &trimmed[7..])
    } else if trimmed.len() >= 7 && trimmed[..7].eq_ignore_ascii_case("http://") {
        format!("http://{}", &trimmed[7..])
    } else if trimmed.len() >= 8 && trimmed[..8].eq_ignore_ascii_case("https://") {
        format!("https://{}", &trimmed[8..])
    } else {
        trimmed.to_owned()
    };

    let trackers: Vec<&str> = custom_trackers
        .iter()
        .map(|t| t.trim())
        .filter(|t| !t.is_empty())
        .collect();

    if trackers.is_empty() || !normalized.starts_with("magnet:") {
        return Ok(normalized);
    }

    let mut parsed = url::Url::parse(&normalized)
        .map_err(|err| EngineError::InvalidInput(format!("invalid magnet URL: {err}")))?;

    {
        let mut pairs = parsed.query_pairs_mut();
        for tracker in trackers {
            url::Url::parse(tracker).map_err(|err| {
                EngineError::InvalidInput(format!("invalid tracker URL \"{tracker}\": {err}"))
            })?;
            pairs.append_pair("tr", tracker);
        }
    }

    Ok(parsed.into())
}

struct FileMatchEntry {
    relative_path: PathBuf,
    len: u64,
}

fn resolve_smart_output_folder(
    selected_dir: &Path,
    default_subfolder: Option<&Path>,
    files: &[FileMatchEntry],
) -> PathBuf {
    let Some(subfolder) = default_subfolder.filter(|p| !p.as_os_str().is_empty()) else {
        return selected_dir.to_path_buf();
    };

    let nested_dir = selected_dir.join(subfolder);

    // 1. Prefer `<selected_dir>/<subfolder>` if matching payload files already live there.
    if has_any_existing_torrent_file(&nested_dir, files) {
        return nested_dir;
    }

    // 2. If `selected_dir` directly contains confident payload matches (user picked the
    //    torrent folder itself or a renamed copy of it), resume in place without nesting.
    if has_confident_direct_match(selected_dir, files) {
        return selected_dir.to_path_buf();
    }

    // 3. Avoid double-nesting `<name>/<name>` when the chosen folder already matches `subfolder`.
    if folder_name_matches(selected_dir, subfolder) {
        return selected_dir.to_path_buf();
    }

    // 4. Match default-directory behavior by placing multi-file torrents inside `<subfolder>`.
    nested_dir
}

fn is_candidate_file(dir: &Path, entry: &FileMatchEntry) -> bool {
    if entry.len == 0 {
        return false;
    }
    let Ok(meta) = std::fs::metadata(dir.join(&entry.relative_path)) else {
        return false;
    };
    meta.is_file() && meta.len() > 0 && meta.len() <= entry.len
}

fn has_any_existing_torrent_file(dir: &Path, files: &[FileMatchEntry]) -> bool {
    files.iter().any(|entry| is_candidate_file(dir, entry))
}

fn has_confident_direct_match(dir: &Path, files: &[FileMatchEntry]) -> bool {
    let max_len = files.iter().map(|entry| entry.len).max().unwrap_or(0);
    let mut matched = 0usize;

    for entry in files {
        if !is_candidate_file(dir, entry) {
            continue;
        }
        matched += 1;
        if entry.len == max_len
            || entry.len >= SIGNIFICANT_FILE_MIN_BYTES
            || entry.relative_path.components().count() > 1
            || matched >= 2
        {
            return true;
        }
    }

    false
}

fn folder_name_matches(selected_dir: &Path, subfolder: &Path) -> bool {
    let (Some(selected_name), Some(sub_name)) = (selected_dir.file_name(), subfolder.file_name())
    else {
        return false;
    };

    #[cfg(target_os = "macos")]
    {
        match (selected_name.to_str(), sub_name.to_str()) {
            (Some(a), Some(b)) => a.to_lowercase() == b.to_lowercase(),
            _ => selected_name == sub_name,
        }
    }

    #[cfg(not(target_os = "macos"))]
    {
        selected_name == sub_name
    }
}

fn clean_optional_text(text: Option<String>) -> Option<String> {
    text.map(|t| t.trim().to_owned()).filter(|t| !t.is_empty())
}

fn to_nonzero_u32(limit_bps: Option<u64>) -> Option<NonZeroU32> {
    limit_bps.and_then(|bps| {
        if bps == 0 {
            None
        } else {
            NonZeroU32::new(bps.min(u64::from(u32::MAX)) as u32)
        }
    })
}

fn peer_state_rank(state: &str) -> Option<u8> {
    match state {
        "live" => Some(0),
        "connecting" => Some(1),
        _ => None,
    }
}

fn filter_and_sort_peers(mut peers: Vec<PeerInfo>) -> Vec<PeerInfo> {
    peers.retain(|p| peer_state_rank(&p.state).is_some());
    peers.sort_by(|a, b| {
        let rank_a = peer_state_rank(&a.state).unwrap_or(u8::MAX);
        let rank_b = peer_state_rank(&b.state).unwrap_or(u8::MAX);
        rank_a.cmp(&rank_b).then_with(|| {
            if rank_a == 0 {
                b.fetched_bytes
                    .cmp(&a.fetched_bytes)
                    .then_with(|| a.address.cmp(&b.address))
            } else {
                a.address.cmp(&b.address)
            }
        })
    });
    peers
}

fn map_api_error(err: librqbit::ApiError) -> EngineError {
    let text = format!("{err:#}");
    if text.contains("not found") {
        EngineError::NotFound(text)
    } else {
        EngineError::OperationFailed(text)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn converts_rate_limits_safely() {
        assert_eq!(to_nonzero_u32(None), None);
        assert_eq!(to_nonzero_u32(Some(0)), None);
        assert_eq!(to_nonzero_u32(Some(1024)), NonZeroU32::new(1024));
        assert_eq!(
            to_nonzero_u32(Some(u64::MAX)),
            NonZeroU32::new(u32::MAX)
        );
    }

    #[test]
    fn parses_and_validates_tracker_urls() {
        let valid = parse_tracker_urls(&[
            "  ".to_owned(),
            "udp://tracker.opentrackr.org:1337/announce".to_owned(),
            "https://example.com/announce".to_owned(),
        ])
        .unwrap();
        assert_eq!(valid.len(), 2);

        let invalid = parse_tracker_urls(&["not a url".to_owned()]);
        assert!(matches!(invalid, Err(EngineError::InvalidInput(_))));
    }

    #[test]
    fn normalizes_magnets_hashes_and_appends_custom_trackers() {
        let base = "MAGNET:?xt=urn:btih:0123456789abcdef0123456789abcdef01234567&dn=Sample";
        let normalized_only = normalize_magnet_or_url(base, &[]).unwrap();
        assert!(normalized_only.starts_with("magnet:?"));

        let updated = normalize_magnet_or_url(
            base,
            &[
                " ".to_owned(),
                "udp://tracker.example.org:1337/announce".to_owned(),
            ],
        )
        .unwrap();
        assert!(updated.starts_with("magnet:?"));
        assert!(updated.contains("tr=udp%3A%2F%2Ftracker.example.org%3A1337%2Fannounce"));

        let bare = "0123456789ABCDEF0123456789abcdef01234567";
        let from_bare = normalize_magnet_or_url(
            bare,
            &["https://tracker.example.org/announce".to_owned()],
        )
        .unwrap();
        assert!(from_bare.starts_with("magnet:?xt=urn:btih:0123456789abcdef"));
        assert!(from_bare.contains("tr=https%3A%2F%2Ftracker.example.org%2Fannounce"));

        let http_torrent = "HTTPS://example.com/sample.torrent";
        assert_eq!(
            normalize_magnet_or_url(
                http_torrent,
                &["udp://tracker.example.org:1337/announce".to_owned()]
            )
            .unwrap(),
            "https://example.com/sample.torrent"
        );
    }

    #[test]
    fn explicit_only_files_takes_precedence_over_regex() {
        let opts = build_add_torrent_options(AddTaskOptions {
            only_files: Some(vec![0, 2]),
            only_files_regex: Some(".*\\.mkv$".to_owned()),
            ..Default::default()
        })
        .unwrap();
        assert_eq!(opts.only_files, Some(vec![0, 2]));
        assert_eq!(opts.only_files_regex, None);
    }

    #[test]
    fn smart_output_folder_mirrors_default_and_detects_existing_files() {
        let base = std::env::temp_dir().join(format!("ripple-smart-dir-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&base);
        std::fs::create_dir_all(&base).unwrap();

        let files = vec![
            FileMatchEntry {
                relative_path: PathBuf::from("README.txt"),
                len: 1024,
            },
            FileMatchEntry {
                relative_path: PathBuf::from("Ep01.mkv"),
                len: 10 * 1024 * 1024,
            },
            FileMatchEntry {
                relative_path: PathBuf::from("Subs/Ep01.srt"),
                len: 4096,
            },
        ];
        let sub = Path::new("ShowS01");

        // 1. Single-file torrent (no subfolder) uses selected_dir directly.
        assert_eq!(resolve_smart_output_folder(&base, None, &files), base);

        // 2. Fresh multi-file torrent appends `<subfolder>` like default download dir.
        let fresh_dir = base.join("Downloads");
        std::fs::create_dir_all(&fresh_dir).unwrap();
        assert_eq!(
            resolve_smart_output_folder(&fresh_dir, Some(sub), &files),
            fresh_dir.join("ShowS01")
        );

        // 3. Unrelated small README.txt in parent folder must NOT trigger direct match.
        std::fs::write(fresh_dir.join("README.txt"), b"unrelated note").unwrap();
        assert_eq!(
            resolve_smart_output_folder(&fresh_dir, Some(sub), &files),
            fresh_dir.join("ShowS01")
        );

        // 4. Existing data inside `<selected>/<subfolder>` selects nested subfolder.
        let nested = fresh_dir.join("ShowS01");
        std::fs::create_dir_all(&nested).unwrap();
        std::fs::write(nested.join("Ep01.mkv"), vec![1u8; 4096]).unwrap();
        assert_eq!(
            resolve_smart_output_folder(&fresh_dir, Some(sub), &files),
            nested
        );

        // 5. Picking `<selected>/<subfolder>` directly resumes in place (no double nesting).
        assert_eq!(
            resolve_smart_output_folder(&nested, Some(sub), &files),
            nested
        );

        // 6. Picking a renamed folder containing partial payload resumes in place.
        let renamed = base.join("MyRenamedShow");
        std::fs::create_dir_all(&renamed).unwrap();
        std::fs::write(renamed.join("Ep01.mkv"), vec![2u8; 4096]).unwrap();
        assert_eq!(
            resolve_smart_output_folder(&renamed, Some(sub), &files),
            renamed
        );

        // 7. Picking an empty folder whose name matches `subfolder` (case-insensitive on macOS)
        //    avoids double-nesting `<name>/<name>`.
        let precreated = base.join("shows01");
        std::fs::create_dir_all(&precreated).unwrap();
        assert_eq!(
            resolve_smart_output_folder(&precreated, Some(sub), &files),
            precreated
        );

        let _ = std::fs::remove_dir_all(&base);
    }

    #[test]
    fn filters_and_sorts_live_and_connecting_peers() {
        let make_peer = |address: &str, state: &str, fetched_bytes: u64| PeerInfo {
            address: address.to_owned(),
            client_name: String::new(),
            protocol: ConnectionProtocol::Unknown,
            state: state.to_owned(),
            fetched_bytes,
            uploaded_bytes: 0,
            downloaded_pieces: 0,
            errors: 0,
        };

        let input = vec![
            make_peer("10.0.0.9:6881", "dead", 9999),
            make_peer("10.0.0.8:6881", "not needed", 8888),
            make_peer("10.0.0.5:6881", "queued", 0),
            make_peer("10.0.0.3:6881", "queued", 0),
            make_peer("10.0.0.7:6881", "connecting", 0),
            make_peer("10.0.0.6:6881", "connecting", 0),
            make_peer("10.0.0.2:6881", "live", 100),
            make_peer("10.0.0.1:6881", "live", 500),
        ];

        let result = filter_and_sort_peers(input);
        let summary: Vec<(&str, &str)> = result
            .iter()
            .map(|p| (p.address.as_str(), p.state.as_str()))
            .collect();

        assert_eq!(
            summary,
            vec![
                ("10.0.0.1:6881", "live"),
                ("10.0.0.2:6881", "live"),
                ("10.0.0.6:6881", "connecting"),
                ("10.0.0.7:6881", "connecting"),
            ]
        );
    }

    #[test]
    fn exports_original_torrent_bytes_and_handles_missing_id() {
        let base = std::env::temp_dir().join(format!("ripple-export-test-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&base);
        let download_dir = base.join("downloads");
        let state_dir = base.join("state");
        std::fs::create_dir_all(&download_dir).unwrap();
        std::fs::create_dir_all(&state_dir).unwrap();

        let torrent_bytes = build_minimal_test_torrent(b"sample.bin", b"hello ripple");
        let torrent_path = base.join("sample.torrent");
        std::fs::write(&torrent_path, &torrent_bytes).unwrap();

        let engine = RippleEngine::new(EngineConfig {
            download_dir: download_dir.to_string_lossy().into_owned(),
            state_dir: state_dir.to_string_lossy().into_owned(),
            enable_dht: false,
            enable_utp: false,
            enable_upnp: false,
            listen_port: None,
            enable_lsd: false,
            enable_trackers: false,
            ipv4_only: true,
            proxy_url: None,
            peer_limit: None,
            concurrent_init_limit: None,
            connect_timeout_secs: None,
            max_request_window: None,
            download_limit_bps: None,
            upload_limit_bps: None,
            default_trackers: Vec::new(),
            blocklist_url: None,
            enable_fastresume: false,
        })
        .unwrap();

        assert!(matches!(
            engine.export_torrent_bytes(999),
            Err(EngineError::NotFound(_))
        ));

        let id = engine
            .add_torrent_file(
                torrent_path.to_string_lossy().into_owned(),
                AddTaskOptions {
                    start_paused: true,
                    overwrite: true,
                    ..Default::default()
                },
            )
            .unwrap();

        let exported = engine.export_torrent_bytes(id).unwrap();
        assert_eq!(exported, torrent_bytes);

        engine.shutdown();
        let _ = std::fs::remove_dir_all(&base);
    }

    fn build_minimal_test_torrent(name: &[u8], payload: &[u8]) -> Vec<u8> {
        // 20-byte placeholder SHA-1 piece hash is sufficient for paused metadata ingestion.
        let announce = b"http://tracker.example.org:8080/announce";
        let piece_hash = [0xABu8; 20];
        let mut out = Vec::new();
        out.extend_from_slice(b"d8:announce");
        out.extend_from_slice(announce.len().to_string().as_bytes());
        out.push(b':');
        out.extend_from_slice(announce);
        out.extend_from_slice(b"4:infod6:lengthi");
        out.extend_from_slice(payload.len().to_string().as_bytes());
        out.extend_from_slice(b"e4:name");
        out.extend_from_slice(name.len().to_string().as_bytes());
        out.push(b':');
        out.extend_from_slice(name);
        out.extend_from_slice(b"12:piece lengthi16384e6:pieces20:");
        out.extend_from_slice(&piece_hash);
        out.extend_from_slice(b"ee");
        out
    }
}
