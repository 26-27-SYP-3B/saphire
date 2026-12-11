use std::collections::HashMap;
use std::net::{IpAddr, SocketAddr};
use std::sync::{Mutex, OnceLock};
use std::time::{Duration, Instant};

use axum::extract::ConnectInfo;
use axum::extract::Request;

/// A per-IP token bucket. Separate per endpoint group, so a login flood cannot starve
/// registration and a player that reads its queue cannot stop the library.
/// The most buckets one limiter keeps. A map keyed by addresses is bounded by the addresses that
/// exist; one keyed by a proxy's header is not, so it needs a number of its own.
pub const MAX_BUCKETS: usize = 4096;

pub struct RateLimiter {
    buckets: Mutex<HashMap<String, Bucket>>,
    capacity: usize,
    refill: Duration,
}

struct Bucket {
    tokens: f64,
    last: Instant,
}

pub fn new(capacity: usize, refill: Duration) -> RateLimiter {
    RateLimiter {
        buckets: Mutex::new(HashMap::new()),
        capacity,
        refill,
    }
}

/// Reports whether a request from `ip` fits in the bucket. When it does not, the second
/// value is the seconds until the next token refills, so a handler can answer with an
/// honest `Retry-After` instead of a fixed guess that overstates the wait.
///
/// A bucket that has been idle long enough to be fully refilled is equivalent to a fresh
/// one, so stale entries are pruned and the map stays bounded to the addresses that are
/// actually active.
pub fn allow(limiter: &RateLimiter, ip: &str) -> (bool, u64) {
    let mut buckets = limiter.buckets.lock().expect("the limiter lock");
    let now = Instant::now();

    if !buckets.contains_key(ip) {
        prune(&mut buckets, now, limiter.capacity, limiter.refill);
        // The keys come from addresses, and behind a trusted proxy from its header, so the map
        // has to stay bounded by something other than the number of addresses that exist: the
        // bucket that has been idle longest is dropped at the cap. It is the one closest to
        // being refilled, so dropping it changes the least.
        if buckets.len() >= MAX_BUCKETS
            && let Some(oldest) = buckets.iter().min_by_key(|(_, bucket)| bucket.last).map(|(key, _)| key.clone())
        {
            buckets.remove(&oldest);
        }
    }

    let bucket = buckets
        .entry(ip.to_string())
        .or_insert_with(|| Bucket {
            tokens: limiter.capacity as f64,
            last: now,
        });

    bucket.tokens += now.duration_since(bucket.last).as_secs_f64() / limiter.refill.as_secs_f64();
    if bucket.tokens > limiter.capacity as f64 {
        bucket.tokens = limiter.capacity as f64;
    }
    bucket.last = now;

    if bucket.tokens < 1.0 {
        return (false, ((1.0 - bucket.tokens) * limiter.refill.as_secs_f64()).ceil() as u64);
    }

    bucket.tokens -= 1.0;
    (true, 0)
}

fn prune(buckets: &mut HashMap<String, Bucket>, now: Instant, capacity: usize, refill: Duration) {
    // A bucket idle for a full refill of the capacity would have been indistinguishable
    // from a new one, so dropping it cannot change an answer.
    let idle = refill * capacity as u32;
    let stale: Vec<String> = buckets
        .iter()
        .filter(|(_, bucket)| now.duration_since(bucket.last) >= idle)
        .map(|(ip, _)| ip.clone())
        .collect();
    for ip in stale {
        buckets.remove(&ip);
    }
}

/// The address a bucket belongs to. `X-Forwarded-For` is only read when the direct peer is a
/// reverse proxy the operator named; otherwise the peer address is the key, with the port split
/// off. See [trusted_proxies] for why the default is this machine only.
pub fn client_ip(req: &Request) -> String {
    client_ip_with(req, trusted_proxies())
}

/// The same, against an explicit list of trusted proxies, so the rule is testable without
/// reading the environment.
pub fn client_ip_with(req: &Request, trusted: &[IpAddr]) -> String {
    if let Some(key) = forwarded_key(req, trusted) {
        return key;
    }

    match req.extensions().get::<ConnectInfo<SocketAddr>>() {
        Some(info) => peer_key(&info.0.to_string()),
        // An unknown peer shares one bucket.
        None => String::new(),
    }
}

/// The proxies allowed to name the caller. Only this machine is trusted by default: a client on
/// the same LAN — or, in Docker, every client behind the published port, because the peer is
/// then the bridge address — also has a private address, so trusting "private" would let any of
/// them send a fresh `X-Forwarded-For` per request and never meet a limit.
///
/// A real proxy is named once in `SAPHIRE_TRUSTED_PROXY` (comma-separated addresses), which is
/// what makes per-client buckets possible behind one.
fn trusted_proxies() -> &'static [IpAddr] {
    static PROXIES: OnceLock<Vec<IpAddr>> = OnceLock::new();
    PROXIES.get_or_init(|| {
        let configured = std::env::var("SAPHIRE_TRUSTED_PROXY").unwrap_or_default();
        parse_trusted_proxies(&configured)
    })
}

/// Reads a comma-separated list of addresses. A value that is not an address is dropped rather
/// than guessed at: a typo must not widen the trust.
pub fn parse_trusted_proxies(configured: &str) -> Vec<IpAddr> {
    let mut proxies = Vec::new();
    for part in configured.split(',') {
        let part = part.trim();
        if part.is_empty() {
            continue;
        }
        match part.parse::<IpAddr>() {
            Ok(ip) => proxies.push(ip),
            Err(_) => eprintln!("SAPHIRE_TRUSTED_PROXY: {part} is not an address, ignored"),
        }
    }
    proxies
}

/// The bucket named by a trusted `X-Forwarded-For`, or nothing when the peer is not a trusted
/// proxy or the header is missing. Kept separate from `client_ip` so the conditions are early
/// returns rather than nested `if`s.
fn forwarded_key(req: &Request, trusted: &[IpAddr]) -> Option<String> {
    let peer = req.extensions().get::<ConnectInfo<SocketAddr>>()?.0;
    if !is_trusted_proxy(peer.ip(), trusted) {
        return None;
    }

    // The chain is read from the right: the closest hop is the last entry of the last line, and
    // each trusted proxy in front of it is skipped. The first address that is not one of our
    // proxies is the caller. Walking from the left would take whatever the client sent, and a
    // proxy that appends a *new header line* would leave the client's own line first.
    for value in req.headers().get_all("x-forwarded-for").iter().rev() {
        let Ok(value) = value.to_str() else {
            continue;
        };
        for entry in value.split(',').rev() {
            let entry = entry.trim();
            if entry.is_empty() {
                continue;
            }
            let key = peer_key(entry);
            // A value that is not an address is not a hop; it cannot name a bucket either.
            let Ok(address) = key.parse::<IpAddr>() else {
                continue;
            };
            if is_trusted_proxy(address, trusted) {
                continue;
            }
            return Some(key);
        }
    }

    None
}

/// Whether the peer may name the caller: this machine, or an address the operator configured.
/// A dual-stack peer may be reported as `::ffff:127.0.0.1`, so a mapped address is compared as
/// the IPv4 address it is.
fn is_trusted_proxy(ip: IpAddr, trusted: &[IpAddr]) -> bool {
    let ip = as_ipv4_mapped(ip);
    ip.is_loopback() || trusted.iter().any(|allowed| as_ipv4_mapped(*allowed) == ip)
}

/// `::ffff:127.0.0.1` and `127.0.0.1` are the same peer, and an operator writes the list by
/// hand, so both spellings have to match.
fn as_ipv4_mapped(ip: IpAddr) -> IpAddr {
    match ip {
        IpAddr::V6(v6) => v6.to_ipv4_mapped().map(IpAddr::V4).unwrap_or(IpAddr::V6(v6)),
        v4 => v4,
    }
}

/// Turns a peer address as the server reports it into the key of its bucket. A bracketed
/// IPv6 keeps its address and zone; a port is split off, so `127.0.0.1:8080` and `::1:8080`
/// do not fall into one shared bucket.
pub fn peer_key(remote: &str) -> String {
    // A value that is an address on its own has no port to split off. An unbracketed IPv6 from
    // a proxy header is such a value, and cutting it at the last colon would cut the address
    // rather than the port.
    if let Ok(parsed) = remote.parse::<IpAddr>() {
        return parsed.to_string();
    }

    let host = match remote.find(']') {
        // Bracketed: the address is inside the brackets and the port follows them.
        Some(end) => remote[..end].trim_matches('['),
        // Plain address and port, or an address with no port at all.
        None => match remote.rfind(':') {
            Some(end) => &remote[..end],
            None => remote,
        },
    };

    // A zone (`fe80::1%eth0`) names the interface, not the client, and it is free text from a
    // header when the peer is a proxy. It is dropped: two spellings of one address belonging to
    // one bucket is the safer mistake, and the key stays short.
    match host.split_once('%') {
        Some((address, _)) => match address.parse::<IpAddr>() {
            Ok(parsed) => parsed.to_string(),
            Err(_) => String::new(),
        },
        None => match host.parse::<IpAddr>() {
            Ok(parsed) => parsed.to_string(),
            Err(_) => String::new(),
        },
    }
}
