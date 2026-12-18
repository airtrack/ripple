use librqbit::{TorrentStats, TorrentStatsState};

use crate::models::{ConnectionProtocol, TorrentStatus};

pub(crate) fn map_torrent_status(stats: &TorrentStats) -> TorrentStatus {
    match stats.state {
        TorrentStatsState::Initializing { paused } => {
            if paused {
                TorrentStatus::Paused
            } else {
                TorrentStatus::Initializing
            }
        }
        TorrentStatsState::Live => {
            if stats.finished {
                TorrentStatus::Seeding
            } else {
                TorrentStatus::Downloading
            }
        }
        TorrentStatsState::Paused => TorrentStatus::Paused,
        TorrentStatsState::Error => TorrentStatus::Error,
    }
}

pub(crate) fn map_connection_protocol(raw: &str) -> ConnectionProtocol {
    match raw {
        "tcp" => ConnectionProtocol::Tcp,
        "uTP" | "utp" => ConnectionProtocol::Utp,
        "socks" => ConnectionProtocol::Socks,
        _ => ConnectionProtocol::Unknown,
    }
}

pub(crate) fn display_torrent_name(raw_name: Option<String>, info_hash: &str) -> String {
    match raw_name.map(|s| s.trim().to_owned()) {
        Some(name) if !name.is_empty() => name,
        _ => {
            let short_hash: String = info_hash.chars().take(10).collect();
            format!("Magnet ({short_hash})")
        }
    }
}

/// Downsamples per-piece ownership booleans into `max_buckets` normalized [0.0, 1.0] ratios
/// so the inspector can draw a compact piece progress bar even for torrents with thousands of pieces.
pub(crate) fn downsample_piece_bits(bits: &[bool], max_buckets: usize) -> Vec<f32> {
    if bits.is_empty() || max_buckets == 0 {
        return Vec::new();
    }

    let bucket_count = bits.len().min(max_buckets);
    let mut buckets = Vec::with_capacity(bucket_count);

    for idx in 0..bucket_count {
        let start = idx * bits.len() / bucket_count;
        let end = ((idx + 1) * bits.len() / bucket_count).max(start + 1);
        let slice = &bits[start..end];
        let owned = slice.iter().filter(|&&have| have).count();
        buckets.push(owned as f32 / slice.len() as f32);
    }

    buckets
}

/// Packs piece ownership flags in MSB-first BitTorrent bitfield order
/// (piece `i` is stored at byte `i / 8`, bit `7 - (i % 8)`).
pub(crate) fn pack_piece_bits(bits: &[bool]) -> Vec<u8> {
    let mut packed = vec![0u8; bits.len().div_ceil(8)];
    for (idx, &have) in bits.iter().enumerate() {
        if have {
            packed[idx / 8] |= 1u8 << (7 - (idx % 8));
        }
    }
    packed
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn maps_display_name_with_fallback() {
        assert_eq!(
            display_torrent_name(Some("Ubuntu 26.04 LTS".to_owned()), "abcdef123456"),
            "Ubuntu 26.04 LTS"
        );
        assert_eq!(
            display_torrent_name(Some("   ".to_owned()), "0123456789abcdef"),
            "Magnet (0123456789)"
        );
        assert_eq!(
            display_torrent_name(None, "abcdef1234567890"),
            "Magnet (abcdef1234)"
        );
    }

    #[test]
    fn downsamples_piece_bits_accurately() {
        assert!(downsample_piece_bits(&[], 64).is_empty());

        let exact = vec![true, false, true];
        assert_eq!(downsample_piece_bits(&exact, 8), vec![1.0, 0.0, 1.0]);

        let four = vec![true, true, false, true];
        assert_eq!(downsample_piece_bits(&four, 2), vec![1.0, 0.5]);
    }

    #[test]
    fn packs_piece_bits_in_msb_first_order() {
        assert!(pack_piece_bits(&[]).is_empty());

        let exact_byte = [true, false, true, false, false, false, false, true];
        assert_eq!(pack_piece_bits(&exact_byte), vec![0b1010_0001]);

        let ten_bits = [
            false, true, false, false, false, false, false, false, true, true,
        ];
        assert_eq!(pack_piece_bits(&ten_bits), vec![0b0100_0000, 0b1100_0000]);
    }

    #[test]
    fn maps_connection_protocol_variants() {
        assert_eq!(map_connection_protocol("tcp"), ConnectionProtocol::Tcp);
        assert_eq!(map_connection_protocol("uTP"), ConnectionProtocol::Utp);
        assert_eq!(map_connection_protocol("socks"), ConnectionProtocol::Socks);
        assert_eq!(map_connection_protocol("other"), ConnectionProtocol::Unknown);
    }
}
