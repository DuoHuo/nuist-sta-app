//! 单线程事件循环管理 TLS、用户态网络栈及回环桥接，避免每包跨 FFI。

use crate::{frame, link::IpLink};
use mio::{Events, Interest, Poll, Token, Waker};
use rustls::{ClientConfig, ClientConnection, RootCertStore, StreamOwned};
use serde_json::{json, Value};
use smoltcp::iface::{Config, Interface, PollResult, SocketHandle, SocketSet};
use smoltcp::socket::{dns, tcp};
use smoltcp::time::{Duration as NetDuration, Instant as NetInstant};
use smoltcp::wire::{DnsQueryType, HardwareAddress, IpAddress, IpCidr};
use socket2::{SockRef, TcpKeepalive};
use std::collections::{HashMap, VecDeque};
use std::io::{self, Read, Write};
#[cfg(test)]
use std::net::TcpListener;
use std::net::{Ipv4Addr, Shutdown, TcpStream, ToSocketAddrs};
use std::panic::{catch_unwind, AssertUnwindSafe};
use std::sync::atomic::{AtomicBool, AtomicI64, AtomicU32, AtomicU64, AtomicUsize, Ordering};
use std::sync::mpsc::{self, Receiver, SyncSender};
use std::sync::{Arc, Mutex, OnceLock};
use std::thread;
use std::time::{Duration, Instant};

/// 同时占用隧道 TCP / DNS 资源的目标连接上限；网页并发资源与后台 Dio 共用。
const MAX_CONNECTIONS: usize = 128;
/// 尚未发出目标请求的本地连接上限，防止突发连接在握手阶段占满文件描述符。
const MAX_HANDSHAKES: usize = 32;
/// Runner 级 DNS 缓存容量上限（按过期优先 + 最旧访问淘汰）。
const DNS_CACHE_CAPACITY: usize = 128;
/// Runner 级 DNS 正缓存 TTL（单调时钟）。
const DNS_CACHE_TTL: Duration = Duration::from_secs(240);
/// 本地客户端发出完整 CONNECT 或 SOCKS5 请求的期限。
const HANDSHAKE_TIMEOUT: Duration = Duration::from_secs(5);
const BUFFER_SIZE: usize = 64 * 1024;
const IO_BUFFER_SIZE: usize = 16 * 1024;
const TCP_OPEN_TIMEOUT: Duration = Duration::from_secs(8);
const DNS_OPEN_TIMEOUT: Duration = Duration::from_secs(3);
const BLACKHOLE_IDLE: Duration = Duration::from_secs(3);
const BLACKHOLE_PROBE_TIMEOUT: Duration = Duration::from_millis(2500);
const IO_BUDGET: usize = 16;
const OUTPUT_CAPACITY: usize = 256;
const PROBE_TIMEOUT: Duration = Duration::from_secs(3);
const TUNNEL: Token = Token(0);
const LISTENER: Token = Token(1);
const CONTROL: Token = Token(2);
// 原客户端为 500ms；测试阶段放宽到 10s，网关兼容性仍需实网验证。
const HEARTBEAT_INTERVAL: Duration = Duration::from_secs(10);
const RECEIVE_TIMEOUT: Duration = Duration::from_secs(30);
const PROGRESS_TIMEOUT: Duration = Duration::from_secs(5);
const RECOVERY_TIMEOUT: Duration = Duration::from_secs(10);
const TERMINAL_DRAIN_TIMEOUT: Duration = Duration::from_secs(1);
const START_TIMEOUT: Duration = Duration::from_secs(25);
static RESOLVERS: AtomicUsize = AtomicUsize::new(0);

/// 启动控制与安全阶段信息；取消时关闭握手 Socket，不等待阻塞的解析器。
pub struct StartControl {
    cancelled: AtomicBool,
    socket: Mutex<Option<TcpStream>>,
    progress: Mutex<StartProgress>,
}

struct StartProgress {
    started: Instant,
    changed: Instant,
    stage: &'static str,
    timings: Vec<(&'static str, u128)>,
}

impl StartControl {
    pub fn new() -> Self {
        let now = Instant::now();
        Self {
            cancelled: AtomicBool::new(false),
            socket: Mutex::new(None),
            progress: Mutex::new(StartProgress {
                started: now,
                changed: now,
                stage: "等待调用",
                timings: Vec::new(),
            }),
        }
    }

    pub fn cancel(&self) {
        self.cancelled.store(true, Ordering::Release);
        if let Ok(socket) = self.socket.lock() {
            if let Some(socket) = socket.as_ref() {
                let _ = socket.shutdown(Shutdown::Both);
            }
        }
    }

    pub fn check(&self, deadline: Instant) -> io::Result<()> {
        if self.cancelled.load(Ordering::Acquire) {
            // rustls 会重试 Interrupted；取消必须返回不可重试的连接错误。
            return Err(error(io::ErrorKind::ConnectionAborted, "VPN 启动已取消"));
        }
        if Instant::now() >= deadline {
            return Err(error(io::ErrorKind::TimedOut, "VPN 启动整体超时"));
        }
        Ok(())
    }

    fn stage(&self, stage: &'static str) {
        if let Ok(mut progress) = self.progress.lock() {
            let previous = progress.stage;
            let elapsed = progress.changed.elapsed().as_millis();
            progress.timings.push((previous, elapsed));
            progress.stage = stage;
            progress.changed = Instant::now();
        }
    }

    pub fn status(&self) -> Value {
        let progress = self.progress.lock().unwrap_or_else(|e| e.into_inner());
        json!({"stage": progress.stage, "stageElapsedMs": progress.changed.elapsed().as_millis(),
            "elapsedMs": progress.started.elapsed().as_millis(), "timings": progress.timings})
    }
}

/// 每次 I/O 都使用同一 deadline，分段响应也不能无限延长握手。
struct DeadlineTcp {
    stream: TcpStream,
    control: Arc<StartControl>,
    deadline: Instant,
}

impl Read for DeadlineTcp {
    fn read(&mut self, bytes: &mut [u8]) -> io::Result<usize> {
        loop {
            self.control.check(self.deadline)?;
            self.stream.set_read_timeout(Some(
                self.deadline
                    .saturating_duration_since(Instant::now())
                    .min(Duration::from_millis(200))
                    .max(Duration::from_millis(1)),
            ))?;
            match self.stream.read(bytes) {
                Err(e)
                    if matches!(
                        e.kind(),
                        io::ErrorKind::WouldBlock | io::ErrorKind::TimedOut
                    ) => {}
                result => return result,
            }
        }
    }
}

impl Write for DeadlineTcp {
    fn write(&mut self, bytes: &[u8]) -> io::Result<usize> {
        loop {
            self.control.check(self.deadline)?;
            self.stream.set_write_timeout(Some(
                self.deadline
                    .saturating_duration_since(Instant::now())
                    .min(Duration::from_millis(200))
                    .max(Duration::from_millis(1)),
            ))?;
            match self.stream.write(bytes) {
                Err(e)
                    if matches!(
                        e.kind(),
                        io::ErrorKind::WouldBlock | io::ErrorKind::TimedOut
                    ) => {}
                result => return result,
            }
        }
    }
    fn flush(&mut self) -> io::Result<()> {
        self.control.check(self.deadline)?;
        self.stream.flush()
    }
}

fn resolve(
    host: String,
    port: u16,
    control: &StartControl,
    deadline: Instant,
) -> io::Result<Vec<std::net::SocketAddr>> {
    // 数字地址无需系统解析线程，避免无意义占用不可取消 getaddrinfo 保护槽。
    if let Ok(address) = host.parse::<std::net::IpAddr>() {
        control.check(deadline)?;
        return Ok(vec![std::net::SocketAddr::new(address, port)]);
    }
    // 系统 getaddrinfo 本身不能取消；限制残留解析线程数量，调用方仍有期限。
    RESOLVERS
        .fetch_update(Ordering::AcqRel, Ordering::Acquire, |count| {
            (count < 4).then_some(count + 1)
        })
        .map_err(|_| error(io::ErrorKind::WouldBlock, "VPN DNS 解析任务已达上限"))?;
    let (sender, receiver) = mpsc::sync_channel(1);
    if let Err(e) = thread::Builder::new()
        .name("nuist-vpn-dns".into())
        .spawn(move || {
            let result = (host.as_str(), port)
                .to_socket_addrs()
                .map(|addresses| addresses.collect());
            RESOLVERS.fetch_sub(1, Ordering::AcqRel);
            let _ = sender.send(result);
        })
    {
        RESOLVERS.fetch_sub(1, Ordering::AcqRel);
        return Err(e);
    }
    loop {
        control.check(deadline)?;
        match receiver.recv_timeout(deadline.saturating_duration_since(Instant::now())) {
            Ok(result) => return result,
            Err(mpsc::RecvTimeoutError::Timeout) => {}
            Err(_) => return Err(error(io::ErrorKind::BrokenPipe, "VPN DNS 解析线程已退出")),
        }
    }
}

/// 引擎健康状态：全原子无锁维护，热循环更新进度与收包统计不触发 Mutex 锁竞争。
struct Health {
    epoch: Instant,
    progress_us: AtomicI64,
    received_us: AtomicI64,
    heartbeats: AtomicU32,
    received_bytes: AtomicU64,
    recovering: AtomicBool,
    draining: AtomicBool,
    dns_timeouts: AtomicU64,
    tcp_timeouts: AtomicU64,
    loop_iterations: AtomicU64,
}

impl Health {
    fn new(now: Instant) -> Self {
        Self {
            epoch: now,
            progress_us: AtomicI64::new(0),
            received_us: AtomicI64::new(0),
            heartbeats: AtomicU32::new(0),
            received_bytes: AtomicU64::new(0),
            recovering: AtomicBool::new(false),
            draining: AtomicBool::new(false),
            dns_timeouts: AtomicU64::new(0),
            tcp_timeouts: AtomicU64::new(0),
            loop_iterations: AtomicU64::new(0),
        }
    }

    fn offset_us(&self, now: Instant) -> i64 {
        now.saturating_duration_since(self.epoch)
            .as_micros()
            .min(i64::MAX as u128) as i64
    }

    fn elapsed_since_us(&self, recorded_us: i64, now: Instant) -> Duration {
        let diff = self.offset_us(now).saturating_sub(recorded_us).max(0) as u64;
        Duration::from_micros(diff)
    }

    fn record_progress(&self, now: Instant) {
        self.progress_us
            .store(self.offset_us(now), Ordering::Relaxed);
        self.loop_iterations.fetch_add(1, Ordering::Relaxed);
    }

    fn record_received_bytes(&self, count: u64) {
        self.received_bytes.fetch_add(count, Ordering::Relaxed);
    }

    /// 记录收到完整协议帧并清除恢复状态，返回此前是否处于恢复中。
    fn record_complete_frame(&self, now: Instant) -> bool {
        self.received_us
            .store(self.offset_us(now), Ordering::Release);
        self.recovering.swap(false, Ordering::AcqRel)
    }

    fn set_heartbeats(&self, count: u32) {
        self.heartbeats.store(count, Ordering::Relaxed);
    }

    fn set_recovering(&self, value: bool) {
        self.recovering.store(value, Ordering::Release);
    }

    fn set_draining(&self, value: bool) {
        self.draining.store(value, Ordering::Release);
    }

    fn inc_dns_timeouts(&self) {
        self.dns_timeouts.fetch_add(1, Ordering::Relaxed);
    }

    fn inc_tcp_timeouts(&self) {
        self.tcp_timeouts.fetch_add(1, Ordering::Relaxed);
    }

    #[cfg(test)]
    fn set_received_ago(&self, now: Instant, ago: Duration) {
        let target = self
            .offset_us(now)
            .saturating_sub(ago.as_micros().min(i64::MAX as u128) as i64);
        self.received_us.store(target, Ordering::Release);
    }

    #[cfg(test)]
    fn received_us(&self) -> i64 {
        self.received_us.load(Ordering::Acquire)
    }

    #[cfg(test)]
    fn received_bytes(&self) -> u64 {
        self.received_bytes.load(Ordering::Relaxed)
    }

    #[cfg(test)]
    fn is_recovering(&self) -> bool {
        self.recovering.load(Ordering::Acquire)
    }

    #[cfg(test)]
    fn is_draining(&self) -> bool {
        self.draining.load(Ordering::Acquire)
    }
}

/// 归一化 DNS 查询域名（忽略大小写与末尾根点）。
fn normalize_dns_host(host: &str) -> String {
    host.trim_end_matches('.').to_ascii_lowercase()
}

struct CachedDnsEntry {
    ip: IpAddress,
    expires_at: Instant,
    last_accessed: Instant,
}

/// Runner 级轻量有界 TTL DNS 缓存：使用单调时钟，满容时优先清理过期条目，再淘汰最旧访问条目。
/// 仅缓存成功解析的 A 记录，解析失败不写入缓存，避免瞬断污染。
struct DnsCache {
    entries: HashMap<String, CachedDnsEntry>,
    capacity: usize,
    ttl: Duration,
}

impl DnsCache {
    fn new(capacity: usize, ttl: Duration) -> Self {
        Self {
            entries: HashMap::with_capacity(capacity.min(16)),
            capacity,
            ttl,
        }
    }

    fn get(&mut self, key: &str, now: Instant) -> Option<IpAddress> {
        let expired = self
            .entries
            .get(key)
            .is_some_and(|entry| now >= entry.expires_at);
        if expired {
            self.entries.remove(key);
            return None;
        }
        let entry = self.entries.get_mut(key)?;
        entry.last_accessed = now;
        Some(entry.ip)
    }

    fn insert(&mut self, key: String, ip: IpAddress, now: Instant) {
        if self.capacity == 0 {
            return;
        }
        if let Some(entry) = self.entries.get_mut(&key) {
            entry.ip = ip;
            entry.expires_at = now + self.ttl;
            entry.last_accessed = now;
            return;
        }
        if self.entries.len() >= self.capacity {
            // 先清理全部已过期条目；仍满时淘汰最旧访问条目。
            self.entries.retain(|_, entry| now < entry.expires_at);
            if self.entries.len() >= self.capacity {
                if let Some(oldest_key) = self
                    .entries
                    .iter()
                    .min_by_key(|(_, entry)| entry.last_accessed)
                    .map(|(k, _)| k.clone())
                {
                    self.entries.remove(&oldest_key);
                }
            }
        }
        self.entries.insert(
            key,
            CachedDnsEntry {
                ip,
                expires_at: now + self.ttl,
                last_accessed: now,
            },
        );
    }

    fn clear(&mut self) {
        self.entries.clear();
    }

    #[cfg(test)]
    fn len(&self) -> usize {
        self.entries.len()
    }
}

/// 单飞 DNS 查询状态：同域名并发查询复用一个 smoltcp DNS 槽，完成后统一唤醒等待流。
struct InFlightDns {
    query: dns::QueryHandle,
    waiters: Vec<Token>,
}

fn error(kind: io::ErrorKind, message: &str) -> io::Error {
    io::Error::new(kind, message)
}

fn random<const N: usize>() -> io::Result<[u8; N]> {
    let mut bytes = [0; N];
    rustls::crypto::ring::default_provider()
        .secure_random
        .fill(&mut bytes)
        .map_err(|_| error(io::ErrorKind::Other, "安全随机数不可用"))?;
    Ok(bytes)
}

#[derive(Clone)]
struct ExitEvent {
    reason: String,
    diagnostic: Option<Value>,
}

fn publish_exit(id: &AtomicU64, emitted: &AtomicBool, event: &Mutex<Option<ExitEvent>>) {
    let id = id.load(Ordering::Acquire);
    if id == 0 {
        return;
    }
    let event = event.lock().unwrap_or_else(|e| e.into_inner()).clone();
    if let Some(event) = event {
        if !emitted.swap(true, Ordering::AcqRel) {
            crate::emit_event_with_diagnostic(id, "exited", &event.reason, event.diagnostic);
        }
    }
}

/// 老旧内核不支持完整 keepalive 参数时，只退回 idle 时间；所有降级都不阻断握手。
fn configure_keepalive(mut apply: impl FnMut(&TcpKeepalive) -> io::Result<()>) {
    let complete = TcpKeepalive::new()
        .with_time(Duration::from_secs(15))
        .with_interval(Duration::from_secs(5))
        .with_retries(3);
    if apply(&complete).is_err() {
        let _ = apply(&TcpKeepalive::new().with_time(Duration::from_secs(15)));
    }
}

enum Command {
    Probe(String, Duration, SyncSender<io::Result<()>>),
    ClearDnsCache(Option<SyncSender<()>>),
    #[cfg(test)]
    SimulateSuspend(SyncSender<()>),
}

#[derive(Clone)]
pub struct Handle {
    commands: SyncSender<Command>,
    running: Arc<AtomicBool>,
    exit_reason: Arc<Mutex<Option<String>>>,
    health: Arc<Health>,
    socket: Arc<TcpStream>,
    waker: Arc<Waker>,
    engine_id: Arc<AtomicU64>,
    exited_emitted: Arc<AtomicBool>,
    exit_event: Arc<Mutex<Option<ExitEvent>>>,
    /// 本机回环代理端口，同一端口按首字节区分 HTTP CONNECT 与 SOCKS5，不设口令。
    pub proxy_port: u16,
}

impl Handle {
    pub fn alive(&self) -> bool {
        self.running.load(Ordering::Acquire)
    }
    pub fn exit_reason(&self) -> Option<String> {
        self.exit_reason
            .lock()
            .unwrap_or_else(|e| e.into_inner())
            .clone()
    }
    pub fn set_id(&self, id: u64) {
        self.engine_id.store(id, Ordering::Release);
        publish_exit(&self.engine_id, &self.exited_emitted, &self.exit_event);
    }
    pub fn stop(&self) {
        self.running.store(false, Ordering::Release);
        let _ = self.socket.shutdown(Shutdown::Both);
        let _ = self.waker.wake();
    }
    pub fn status(&self) -> Value {
        let now = Instant::now();
        let alive = self.alive();
        let recovering = self.health.recovering.load(Ordering::Acquire);
        let draining = self.health.draining.load(Ordering::Acquire);
        let progress_elapsed = self
            .health
            .elapsed_since_us(self.health.progress_us.load(Ordering::Relaxed), now);
        let received_elapsed = self
            .health
            .elapsed_since_us(self.health.received_us.load(Ordering::Acquire), now);
        json!({"alive": alive, "healthy": alive && !recovering && !draining,
            "needsProbe": alive && (received_elapsed >= RECEIVE_TIMEOUT || recovering),
            "exitReason": self.exit_reason(), "loopIdleMs": progress_elapsed.as_millis(),
            "rxIdleMs": received_elapsed.as_millis(),
            "heartbeats": self.health.heartbeats.load(Ordering::Relaxed),
            "receivedBytes": self.health.received_bytes.load(Ordering::Relaxed),
            "recovering": recovering, "draining": draining,
            "dnsTimeouts": self.health.dns_timeouts.load(Ordering::Relaxed),
            "tcpTimeouts": self.health.tcp_timeouts.load(Ordering::Relaxed),
            "loopIterations": self.health.loop_iterations.load(Ordering::Relaxed)})
    }
    pub fn probe(&self, host: String, timeout: Duration) -> io::Result<()> {
        if !self.alive() {
            return Err(error(io::ErrorKind::NotConnected, "VPN 隧道已关闭"));
        }
        let (sender, receiver) = mpsc::sync_channel(1);
        self.commands
            .try_send(Command::Probe(host, timeout, sender))
            .map_err(|_| error(io::ErrorKind::WouldBlock, "VPN 探测队列不可用"))?;
        self.waker.wake()?;
        receiver
            .recv_timeout(timeout + Duration::from_secs(1))
            .map_err(|e| {
                error(
                    if matches!(e, mpsc::RecvTimeoutError::Timeout) {
                        io::ErrorKind::TimedOut
                    } else {
                        io::ErrorKind::ConnectionAborted
                    },
                    "VPN 探测未完成",
                )
            })?
    }
    /// 通知事件循环清空 Runner 级 DNS 缓存（例如网络变化或手动刷新时）。
    #[allow(dead_code)]
    pub fn clear_dns_cache(&self) -> io::Result<()> {
        if !self.alive() {
            return Err(error(io::ErrorKind::NotConnected, "VPN 隧道已关闭"));
        }
        let (sender, receiver) = mpsc::sync_channel(1);
        self.commands
            .try_send(Command::ClearDnsCache(Some(sender)))
            .map_err(|_| error(io::ErrorKind::WouldBlock, "VPN 控制队列不可用"))?;
        self.waker.wake()?;
        receiver
            .recv_timeout(Duration::from_secs(1))
            .map_err(|_| error(io::ErrorKind::TimedOut, "清空 DNS 缓存未完成"))
    }
}

fn build_client_config(roots: RootCertStore) -> io::Result<Arc<ClientConfig>> {
    let tls = ClientConfig::builder_with_provider(Arc::new(rustls::crypto::ring::default_provider()))
        .with_safe_default_protocol_versions()
        .map_err(io::Error::other)?
        .with_root_certificates(roots)
        .with_no_client_auth();
    Ok(Arc::new(tls))
}

fn default_client_config() -> io::Result<Arc<ClientConfig>> {
    static DEFAULT_TLS_CONFIG: OnceLock<Arc<ClientConfig>> = OnceLock::new();
    if let Some(config) = DEFAULT_TLS_CONFIG.get() {
        return Ok(Arc::clone(config));
    }
    let roots = RootCertStore::from_iter(webpki_roots::TLS_SERVER_ROOTS.iter().cloned());
    let config = build_client_config(roots)?;
    Ok(Arc::clone(DEFAULT_TLS_CONFIG.get_or_init(|| config)))
}

pub fn start_controlled(
    value: &Value,
    control: Arc<StartControl>,
) -> io::Result<(Handle, frame::AuthInfo)> {
    start_inner(value, None, control, START_TIMEOUT)
}

#[cfg(test)]
fn start_with_roots(value: &Value, roots: RootCertStore) -> io::Result<(Handle, frame::AuthInfo)> {
    static START_TEST: Mutex<()> = Mutex::new(());
    let _starting = START_TEST.lock().unwrap_or_else(|error| error.into_inner());
    start_with_control(value, roots, Arc::new(StartControl::new()))
}

#[cfg(test)]
fn start_with_control(
    value: &Value,
    roots: RootCertStore,
    control: Arc<StartControl>,
) -> io::Result<(Handle, frame::AuthInfo)> {
    start_with_deadline(value, roots, control, START_TIMEOUT)
}

#[cfg(test)]
fn start_with_deadline(
    value: &Value,
    roots: RootCertStore,
    control: Arc<StartControl>,
    timeout: Duration,
) -> io::Result<(Handle, frame::AuthInfo)> {
    start_inner(value, Some(roots), control, timeout)
}

fn start_inner(
    value: &Value,
    roots: Option<RootCertStore>,
    control: Arc<StartControl>,
    timeout: Duration,
) -> io::Result<(Handle, frame::AuthInfo)> {
    let deadline = Instant::now() + timeout;
    control.check(deadline)?;
    control.stage("配置");
    let field = |key: &str| {
        value[key]
            .as_str()
            .filter(|s| !s.is_empty())
            .ok_or_else(|| error(io::ErrorKind::InvalidInput, "VPN 配置缺少必要字段"))
    };
    let host = field("host")?;
    let probe_host = field("probeHost")?;
    let user = field("user")?;
    let token = field("token")?;
    let port = value["port"]
        .as_u64()
        .filter(|p| (1..=65535).contains(p))
        .ok_or_else(|| error(io::ErrorKind::InvalidInput, "VPN 网关端口不合法"))?
        as u16;
    let server_name = rustls::pki_types::ServerName::try_from(host.to_owned())
        .map_err(|_| error(io::ErrorKind::InvalidInput, "VPN 网关主机名不合法"))?;
    let tls = match roots {
        Some(roots) => build_client_config(roots)?,
        None => default_client_config()?,
    };
    control.stage("DNS");
    let addresses = resolve(
        host.to_owned(),
        port,
        &control,
        (Instant::now() + Duration::from_secs(5)).min(deadline),
    )?;
    control.stage("TCP");
    let tcp_deadline = (Instant::now() + Duration::from_secs(10)).min(deadline);
    let mut raw = None;
    for address in addresses.into_iter().take(4) {
        control.check(deadline)?;
        let remaining = tcp_deadline.saturating_duration_since(Instant::now());
        if remaining.is_zero() {
            break;
        }
        if let Ok(stream) =
            TcpStream::connect_timeout(&address, remaining.min(Duration::from_secs(3)))
        {
            raw = Some(stream);
            break;
        }
    }
    let raw = raw.ok_or_else(|| error(io::ErrorKind::NotConnected, "无法连接 VPN 网关"))?;
    raw.set_nodelay(true)?;
    configure_keepalive(|options| SockRef::from(&raw).set_tcp_keepalive(options));
    *control.socket.lock().unwrap_or_else(|e| e.into_inner()) = Some(raw.try_clone()?);
    control.check(deadline)?;
    let mut connection = ClientConnection::new(tls, server_name).map_err(io::Error::other)?;
    connection.set_buffer_limit(Some(BUFFER_SIZE * 4));
    control.stage("TLS");
    let mut tunnel = StreamOwned::new(
        connection,
        DeadlineTcp {
            stream: raw,
            control: control.clone(),
            deadline,
        },
    );
    while tunnel.conn.is_handshaking() {
        tunnel.conn.complete_io(&mut tunnel.sock)?;
    }
    control.stage("协议鉴权");
    let info = frame::authenticate(&mut tunnel, user, token)?;
    control.check(deadline)?;
    control
        .socket
        .lock()
        .unwrap_or_else(|e| e.into_inner())
        .take();
    let tunnel = StreamOwned::new(tunnel.conn, tunnel.sock.stream);
    tunnel.sock.set_read_timeout(None)?;
    tunnel.sock.set_write_timeout(None)?;
    tunnel.sock.set_nonblocking(true)?;

    let (sender, receiver) = mpsc::sync_channel(MAX_CONNECTIONS);
    let running = Arc::new(AtomicBool::new(true));
    let exit_reason = Arc::new(Mutex::new(None));
    let now = Instant::now();
    let health = Arc::new(Health::new(now));
    let control_socket = Arc::new(tunnel.sock.try_clone()?);
    let tunnel = StreamOwned::new(tunnel.conn, mio::net::TcpStream::from_std(tunnel.sock));
    let mut runner = Runner::new(
        tunnel,
        &info,
        receiver,
        running.clone(),
        health.clone(),
        probe_host.to_owned(),
    )?;
    let exited_emitted = Arc::new(AtomicBool::new(false));
    let exit_event = Arc::new(Mutex::new(None));
    let engine_id = runner.engine_id.clone();
    let handle = Handle {
        commands: sender,
        running: running.clone(),
        exit_reason: exit_reason.clone(),
        health,
        socket: control_socket,
        waker: runner.waker.clone(),
        engine_id: engine_id.clone(),
        exited_emitted: exited_emitted.clone(),
        exit_event: exit_event.clone(),
        proxy_port: runner
            .listener
            .as_ref()
            .expect("启动时代理监听存在")
            .local_addr()?
            .port(),
    };
    thread::Builder::new()
        .name("nuist-vpn".into())
        .spawn(move || {
            let outcome = catch_unwind(AssertUnwindSafe(|| runner.run())).unwrap_or_else(|_| {
                runner.exit_code = Some("native_engine_panic".into());
                Err(io::Error::other("VPN 引擎线程发生 panic"))
            });
            let reason = runner.exit_code.take().unwrap_or_else(|| match &outcome {
                Ok(()) => "stopped".to_owned(),
                Err(error) => format!("{:?}", error.kind()),
            });
            *exit_reason.lock().unwrap_or_else(|e| e.into_inner()) = Some(reason.clone());
            let diagnostic = outcome
                .as_ref()
                .err()
                .map(|error| crate::NativeFailure::io_details(error, &reason, "native.engine"));
            *exit_event.lock().unwrap_or_else(|e| e.into_inner()) =
                Some(ExitEvent { reason, diagnostic });
            running.store(false, Ordering::Release);
            publish_exit(&engine_id, &exited_emitted, &exit_event);
        })?;
    control.stage("完成");
    Ok((handle, info))
}

struct Flow {
    /// 正在等待单飞 DNS 查询的归一化域名；为空表示不在 DNS 等待阶段。
    dns_host: Option<String>,
    tcp: Option<SocketHandle>,
    port: u16,
    deadline: Instant,
    connect_started: Option<Instant>,
    local: mio::net::TcpStream,
    token: Token,
    interest: Interest,
    headers: Vec<u8>,
    pending: Vec<u8>,
    pending_offset: usize,
    ingress: Vec<u8>,
    protocol: Protocol,
    /// 已解析出目标并占用隧道连接名额，直到连接被移除。
    requested: bool,
    established: bool,
    reject: bool,
    local_eof: bool,
    remote_eof: bool,
    /// 已在当前或下一轮待推进队列中，避免重复入队。
    queued: bool,
    /// 本地回环 Socket 仍有可读数据或上次读取未触达 WouldBlock（受发送窗口/预算限制暂停）。
    local_readable: bool,
    /// 本地回环 Socket 写入已触达 WouldBlock，等待 WRITABLE 事件解除。
    local_write_blocked: bool,
    touched: Instant,
}

struct Probe {
    query: dns::QueryHandle,
    deadline: Instant,
    replies: Vec<SyncSender<io::Result<()>>>,
    blackhole: bool,
    recovery: bool,
    observed_frames: u64,
}

struct Runner {
    tunnel: StreamOwned<ClientConnection, mio::net::TcpStream>,
    tunnel_interest: Interest,
    poll: Poll,
    events: Events,
    waker: Arc<Waker>,
    listener: Option<mio::net::TcpListener>,
    probe_host: String,
    /// 已发出目标请求的连接数；用于在接收新连接与校验配额时 O(1) 计数。
    tunnel_flows: usize,
    next_token: usize,
    engine_id: Arc<AtomicU64>,
    device: IpLink,
    interface: Interface,
    sockets: SocketSet<'static>,
    dns: SocketHandle,
    dns_cache: DnsCache,
    in_flight_dns: HashMap<String, InFlightDns>,
    commands: Receiver<Command>,
    running: Arc<AtomicBool>,
    flows: HashMap<Token, Flow>,
    /// 本轮或下轮需要推进的活跃流 Token 队列。
    pending_flows: Vec<Token>,
    pending_accept: bool,
    pending_tls: bool,
    pending_commands: bool,
    /// TLS 读循环因预算上限或接收背压提前退出，未触达 WouldBlock，需继续读取。
    tls_read_pending: bool,
    /// 用户态协议栈被写入/新建/关闭操作修改，需要执行 interface.poll()。
    stack_dirty: bool,
    /// smoltcp 下一次定时器到期时间缓存：None 表示未计算或已失效，Some(None) 表示已确认无待触发定时器。
    next_iface_poll: Option<Option<NetInstant>>,
    /// 全部活跃流中最早的超时时间（用于跳过无到期流时的扫描）。
    next_flow_deadline: Option<Instant>,
    local_port: u16,
    decoder: frame::Decoder,
    output: VecDeque<Vec<u8>>,
    output_offset: usize,
    io_buffer: Box<[u8]>,
    started: Instant,
    last_received: Instant,
    last_heartbeat: Instant,
    heartbeat: u32,
    health: Arc<Health>,
    last_progress: Instant,
    recovery_deadline: Option<Instant>,
    io_progress: u64,
    terminal: Option<io::Error>,
    drain_deadline: Option<Instant>,
    probe: Option<Probe>,
    consecutive_timeouts: u32,
    exit_code: Option<String>,
    budget_exhausted: bool,
    tls_write_blocked: bool,
    #[cfg(test)]
    io_budget: usize,
    #[cfg(test)]
    io_chunk_limit: usize,
    #[cfg(test)]
    local_read_syscalls: u64,
}

/// 本地连接使用的代理协议；首字节为 0x05 时按 SOCKS5，否则按 HTTP CONNECT。
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum Protocol {
    Unknown,
    Http,
    SocksGreeting,
    SocksRequest,
    Socks,
}

/// 代理对本地客户端的答复，分别映射为 HTTP 状态码与 SOCKS5 REP 字段。
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum Reply {
    Ok,
    BadRequest,
    NotAllowed,
    AddressType,
    Full,
    Unreachable,
    Refused,
    Timeout,
    Failure,
}

impl Reply {
    fn http_status(self) -> (u16, &'static str) {
        match self {
            Reply::Ok => (200, "Connection Established"),
            Reply::BadRequest | Reply::AddressType => (400, "Bad Request"),
            Reply::NotAllowed => (405, "Method Not Allowed"),
            Reply::Full => (503, "Service Unavailable"),
            Reply::Timeout => (504, "Gateway Timeout"),
            Reply::Unreachable | Reply::Refused | Reply::Failure => (502, "Bad Gateway"),
        }
    }

    /// RFC 1928 第 6 节的 REP 取值。
    fn socks_code(self) -> u8 {
        match self {
            Reply::Ok => 0x00,
            Reply::BadRequest | Reply::Full | Reply::Failure => 0x01,
            Reply::Unreachable => 0x04,
            Reply::Refused => 0x05,
            Reply::Timeout => 0x06,
            Reply::NotAllowed => 0x07,
            Reply::AddressType => 0x08,
        }
    }
}

const SOCKS_VERSION: u8 = 0x05;
const SOCKS_NO_AUTH: u8 = 0x00;
const SOCKS_NO_ACCEPTABLE_METHOD: u8 = 0xff;
const SOCKS_CONNECT: u8 = 0x01;
const SOCKS_IPV4: u8 = 0x01;
const SOCKS_DOMAIN: u8 = 0x03;

fn valid_target(host: &str, port: u16) -> bool {
    port > 0
        && !host.is_empty()
        && host.len() <= 253
        && host.is_ascii()
        && !host.contains(':')
        && !host
            .bytes()
            .any(|b| b.is_ascii_whitespace() || b == b'/' || b == b'@')
}

/// 解析完整的 HTTP CONNECT 请求头；本机回环代理完全信任本机，不校验口令。
fn parse_connect(headers: &[u8]) -> Result<(String, u16), Reply> {
    let text = std::str::from_utf8(headers).map_err(|_| Reply::BadRequest)?;
    let mut lines = text.split("\r\n");
    let mut request = lines.next().ok_or(Reply::BadRequest)?.split_whitespace();
    if request.next() != Some("CONNECT") {
        return Err(Reply::NotAllowed);
    }
    let authority = request.next().ok_or(Reply::BadRequest)?;
    if request.next() != Some("HTTP/1.1") || request.next().is_some() {
        return Err(Reply::BadRequest);
    }
    if lines
        .filter(|line| !line.is_empty())
        .any(|line| !line.contains(':'))
    {
        return Err(Reply::BadRequest);
    }
    let (host, port) = authority.rsplit_once(':').ok_or(Reply::BadRequest)?;
    let port = port.parse::<u16>().map_err(|_| Reply::BadRequest)?;
    if !valid_target(host, port) {
        return Err(Reply::BadRequest);
    }
    Ok((host.to_owned(), port))
}

/// 解析 SOCKS5 CONNECT 请求，数据不足时返回 `Ok(None)`；成功时附带已消费的字节数。
///
/// 只支持 IPv4 与域名地址，IPv6 因隧道 DNS 只查 A 记录而返回地址类型不支持。
fn parse_socks_request(bytes: &[u8]) -> Result<Option<(String, u16, usize)>, Reply> {
    if bytes.len() < 4 {
        return Ok(None);
    }
    if bytes[0] != SOCKS_VERSION {
        return Err(Reply::Failure);
    }
    if bytes[1] != SOCKS_CONNECT {
        return Err(Reply::NotAllowed);
    }
    let (host, used) = match bytes[3] {
        SOCKS_IPV4 => {
            if bytes.len() < 10 {
                return Ok(None);
            }
            (
                Ipv4Addr::new(bytes[4], bytes[5], bytes[6], bytes[7]).to_string(),
                10,
            )
        }
        SOCKS_DOMAIN => {
            let Some(&length) = bytes.get(4) else {
                return Ok(None);
            };
            let length = length as usize;
            if bytes.len() < 5 + length + 2 {
                return Ok(None);
            }
            let host = std::str::from_utf8(&bytes[5..5 + length]).map_err(|_| Reply::Failure)?;
            (host.to_owned(), 5 + length + 2)
        }
        _ => return Err(Reply::AddressType),
    };
    let port = u16::from_be_bytes([bytes[used - 2], bytes[used - 1]]);
    if !valid_target(&host, port) {
        return Err(Reply::Failure);
    }
    Ok(Some((host, port, used)))
}

impl Runner {
    fn new(
        mut tunnel: StreamOwned<ClientConnection, mio::net::TcpStream>,
        info: &frame::AuthInfo,
        commands: Receiver<Command>,
        running: Arc<AtomicBool>,
        health: Arc<Health>,
        probe_host: String,
    ) -> io::Result<Self> {
        let mut device = IpLink::with_tx_headroom(frame::DATA_HEADER_LEN);
        let mut config = Config::new(HardwareAddress::Ip);
        config.random_seed = u64::from_le_bytes(random()?);
        let mut interface = Interface::new(config, &mut device, NetInstant::from_millis(0));
        interface.update_ip_addrs(|addresses| {
            addresses
                .push(IpCidr::new(IpAddress::Ipv4(info.address), 32))
                .expect("固定单地址容量足够");
        });
        interface
            .routes_mut()
            .add_default_ipv4_route(info.address)
            .map_err(|_| error(io::ErrorKind::Other, "无法设置隧道路由"))?;
        let mut sockets = SocketSet::new(Vec::new());
        let queries: Vec<_> = (0..MAX_CONNECTIONS + 1).map(|_| None).collect();
        let dns = sockets.add(dns::Socket::new(&[IpAddress::Ipv4(info.dns)], queries));
        let poll = Poll::new()?;
        poll.registry()
            .register(&mut tunnel.sock, TUNNEL, Interest::READABLE)?;
        let mut listener = mio::net::TcpListener::bind((Ipv4Addr::LOCALHOST, 0).into())?;
        poll.registry()
            .register(&mut listener, LISTENER, Interest::READABLE)?;
        let waker = Arc::new(Waker::new(poll.registry(), CONTROL)?);
        let now = Instant::now();
        Ok(Self {
            tunnel,
            tunnel_interest: Interest::READABLE,
            poll,
            events: Events::with_capacity(128),
            waker,
            listener: Some(listener),
            probe_host,
            tunnel_flows: 0,
            next_token: 3,
            engine_id: Arc::new(AtomicU64::new(0)),
            device,
            interface,
            sockets,
            dns,
            dns_cache: DnsCache::new(DNS_CACHE_CAPACITY, DNS_CACHE_TTL),
            in_flight_dns: HashMap::new(),
            commands,
            running,
            flows: HashMap::new(),
            pending_flows: Vec::new(),
            pending_accept: true,
            pending_tls: true,
            pending_commands: true,
            tls_read_pending: true,
            stack_dirty: true,
            next_iface_poll: None,
            next_flow_deadline: None,
            local_port: 49152 + (u16::from_le_bytes(random()?) % 16384),
            decoder: frame::Decoder::default(),
            output: VecDeque::new(),
            output_offset: 0,
            io_buffer: vec![0; IO_BUFFER_SIZE].into_boxed_slice(),
            started: now,
            last_received: now,
            last_heartbeat: now - HEARTBEAT_INTERVAL,
            heartbeat: 0,
            health,
            last_progress: now,
            recovery_deadline: None,
            io_progress: 0,
            terminal: None,
            drain_deadline: None,
            probe: None,
            consecutive_timeouts: 0,
            exit_code: None,
            budget_exhausted: false,
            tls_write_blocked: false,
            #[cfg(test)]
            io_budget: IO_BUDGET,
            #[cfg(test)]
            io_chunk_limit: usize::MAX,
            #[cfg(test)]
            local_read_syscalls: 0,
        })
    }

    fn flow_deadline(flow: &Flow) -> Instant {
        if flow.established || flow.reject {
            flow.touched + Duration::from_secs(180)
        } else {
            flow.deadline
        }
    }

    fn note_flow_deadline(&mut self, deadline: Instant) {
        self.next_flow_deadline = Some(match self.next_flow_deadline {
            Some(existing) => existing.min(deadline),
            None => deadline,
        });
    }

    fn enqueue_flow(&mut self, token: Token) {
        if let Some(flow) = self.flows.get_mut(&token) {
            if !flow.queued {
                flow.queued = true;
                self.pending_flows.push(token);
            }
        }
    }

    fn enqueue_all_flows(&mut self) {
        for (&token, flow) in &mut self.flows {
            if !flow.queued {
                flow.queued = true;
                self.pending_flows.push(token);
            }
        }
    }

    fn enqueue_expired_flows(&mut self, now: Instant) {
        let mut next_deadline: Option<Instant> = None;
        for (&token, flow) in &mut self.flows {
            let deadline = Self::flow_deadline(flow);
            if now >= deadline {
                if !flow.queued {
                    flow.queued = true;
                    self.pending_flows.push(token);
                }
            } else {
                next_deadline = Some(match next_deadline {
                    Some(existing) => existing.min(deadline),
                    None => deadline,
                });
            }
        }
        self.next_flow_deadline = next_deadline;
    }

    /// 将某条流从单飞 DNS 等待列表移除；仅当最后一个等待者离开时才取消底层查询。
    fn detach_flow_from_dns(&mut self, token: Token, host: &str) {
        let remove = if let Some(entry) = self.in_flight_dns.get_mut(host) {
            entry.waiters.retain(|&waiter| waiter != token);
            entry.waiters.is_empty()
        } else {
            false
        };
        if remove {
            if let Some(entry) = self.in_flight_dns.remove(host) {
                self.sockets
                    .get_mut::<dns::Socket>(self.dns)
                    .cancel_query(entry.query);
                self.mark_stack_dirty();
            }
        }
    }

    fn cancel_all_in_flight_dns(&mut self) {
        if self.in_flight_dns.is_empty() {
            return;
        }
        let dns_socket = self.sockets.get_mut::<dns::Socket>(self.dns);
        for (_, entry) in self.in_flight_dns.drain() {
            dns_socket.cancel_query(entry.query);
        }
        for flow in self.flows.values_mut() {
            flow.dns_host = None;
        }
        self.mark_stack_dirty();
    }

    fn poll_in_flight_dns(&mut self, now: Instant) {
        if self.in_flight_dns.is_empty() {
            return;
        }
        let mut completed = Vec::new();
        {
            let dns_socket = self.sockets.get_mut::<dns::Socket>(self.dns);
            for (host, entry) in &self.in_flight_dns {
                match dns_socket.get_query_result(entry.query) {
                    Ok(addresses) => {
                        completed.push((host.clone(), Ok(addresses.first().copied())));
                    }
                    Err(dns::GetQueryResultError::Pending) => {}
                    Err(_) => {
                        completed.push((host.clone(), Err(())));
                    }
                }
            }
        }
        for (host, outcome) in completed {
            let Some(entry) = self.in_flight_dns.remove(&host) else {
                continue;
            };
            let resolved_ip = match outcome {
                Ok(Some(ip)) => {
                    self.dns_cache.insert(host, ip, now);
                    Some(ip)
                }
                _ => None,
            };
            for token in entry.waiters {
                let port = {
                    let Some(flow) = self.flows.get_mut(&token) else {
                        continue;
                    };
                    flow.dns_host = None;
                    if flow.reject || flow.established || self.terminal.is_some() {
                        None
                    } else {
                        Some(flow.port)
                    }
                };
                if let Some(port) = port {
                    match resolved_ip {
                        Some(ip) => {
                            let connect_result = self.connect_tcp(ip, port);
                            let tcp_deadline = now + TCP_OPEN_TIMEOUT;
                            self.note_flow_deadline(tcp_deadline);
                            if let Some(flow) = self.flows.get_mut(&token) {
                                flow.deadline = tcp_deadline;
                                match connect_result {
                                    Ok(tcp) => {
                                        flow.tcp = Some(tcp);
                                        self.mark_stack_dirty();
                                    }
                                    Err(_) => Self::respond(flow, Reply::Failure),
                                }
                            }
                        }
                        None => {
                            if let Some(flow) = self.flows.get_mut(&token) {
                                Self::respond(flow, Reply::Unreachable);
                            }
                        }
                    }
                }
                self.enqueue_flow(token);
            }
        }
    }

    fn enqueue_stack_ready_flows(&mut self) {
        for (&token, flow) in &mut self.flows {
            if flow.queued {
                continue;
            }
            let Some(handle) = flow.tcp else {
                continue;
            };
            let socket = self.sockets.get::<tcp::Socket>(handle);
            let ready = if !flow.established {
                matches!(
                    socket.state(),
                    tcp::State::Established | tcp::State::CloseWait | tcp::State::Closed
                )
            } else {
                (!flow.local_write_blocked && socket.can_recv())
                    || (!flow.remote_eof && !socket.may_recv() && !socket.can_recv())
                    || socket.state() == tcp::State::Closed
                    || (self.terminal.is_none()
                        && !flow.local_eof
                        && (flow.local_readable || !flow.ingress.is_empty())
                        && socket.can_send()
                        && socket.send_queue() < socket.send_capacity())
            };
            if ready {
                flow.queued = true;
                self.pending_flows.push(token);
            }
        }
    }

    /// 标记用户态协议栈已被修改，同时使已缓存的下次 poll 定时器失效。
    fn mark_stack_dirty(&mut self) {
        self.stack_dirty = true;
        self.next_iface_poll = None;
    }

    fn poll_interface(&mut self, timestamp: NetInstant, now: Instant) {
        if !self.device.can_transmit() {
            return;
        }
        let was_dirty = self.stack_dirty;
        let had_incoming = !self.device.incoming.is_empty();
        let timer_due = self
            .next_iface_poll
            .flatten()
            .is_some_and(|due| timestamp >= due);
        if !was_dirty && !had_incoming && !timer_due {
            return;
        }
        self.stack_dirty = false;
        let result = self
            .interface
            .poll(timestamp, &mut self.device, &mut self.sockets);
        self.next_iface_poll = Some(
            self.interface
                .poll_delay(timestamp, &self.sockets)
                .map(|delay| timestamp + delay),
        );
        if !self.device.outgoing.is_empty() {
            self.pending_tls = true;
        }
        let state_changed = matches!(result, PollResult::SocketStateChanged);
        if state_changed || timer_due || (was_dirty && !self.in_flight_dns.is_empty()) {
            self.poll_in_flight_dns(now);
        }
        if state_changed || timer_due {
            self.enqueue_stack_ready_flows();
        }
    }

    fn dispatch_events(&mut self) {
        for event in self.events.iter() {
            match event.token() {
                TUNNEL => {
                    self.pending_tls = true;
                    if event.is_readable() || event.is_read_closed() || event.is_error() {
                        self.tls_read_pending = true;
                    }
                    if event.is_writable() || event.is_write_closed() || event.is_error() {
                        self.tls_write_blocked = false;
                    }
                }
                LISTENER => {
                    self.pending_accept = true;
                }
                CONTROL => {
                    self.pending_commands = true;
                }
                token => {
                    if let Some(flow) = self.flows.get_mut(&token) {
                        if event.is_readable() || event.is_read_closed() || event.is_error() {
                            flow.local_readable = true;
                        }
                        if event.is_writable() || event.is_write_closed() || event.is_error() {
                            flow.local_write_blocked = false;
                        }
                        if !flow.queued {
                            flow.queued = true;
                            self.pending_flows.push(token);
                        }
                    }
                }
            }
        }
    }

    fn advance_pending_flows(&mut self) {
        if self.pending_flows.is_empty() {
            return;
        }
        let mut batch = std::mem::take(&mut self.pending_flows);
        for token in batch.drain(..) {
            let Some(mut flow) = self.flows.remove(&token) else {
                continue;
            };
            flow.queued = false;
            match self.advance(&mut flow) {
                Ok(true) => {
                    let re_enqueue = flow.queued;
                    let deadline = Self::flow_deadline(&flow);
                    self.flows.insert(token, flow);
                    self.note_flow_deadline(deadline);
                    if re_enqueue {
                        self.pending_flows.push(token);
                    }
                }
                Ok(false) | Err(_) => self.remove(flow),
            }
        }
        if self.pending_flows.is_empty() {
            self.pending_flows = batch;
        }
    }

    fn io_budget(&self) -> usize {
        #[cfg(test)]
        {
            self.io_budget
        }
        #[cfg(not(test))]
        {
            IO_BUDGET
        }
    }

    fn io_chunk_limit(&self) -> usize {
        #[cfg(test)]
        {
            self.io_chunk_limit
        }
        #[cfg(not(test))]
        {
            usize::MAX
        }
    }

    fn connect_tcp(&mut self, ip: IpAddress, port: u16) -> io::Result<SocketHandle> {
        let mut socket = tcp::Socket::new(
            tcp::SocketBuffer::new(vec![0; BUFFER_SIZE]),
            tcp::SocketBuffer::new(vec![0; BUFFER_SIZE]),
        );
        socket.set_timeout(Some(NetDuration::from_secs(60)));
        socket.set_keep_alive(Some(NetDuration::from_secs(20)));
        // 长连接可能跨越一次端口环绕，必须检查整个 socket 集合（含 TIME_WAIT）。
        loop {
            self.local_port = if self.local_port == 65535 {
                49152
            } else {
                self.local_port + 1
            };
            if !self.sockets.iter().any(|(_, existing)| matches!(existing,
                smoltcp::socket::Socket::Tcp(existing) if existing.local_endpoint().is_some_and(|e| e.port == self.local_port))) {
                break;
            }
        }
        socket
            .connect(self.interface.context(), (ip, port), self.local_port)
            .map_err(|_| error(io::ErrorKind::ConnectionRefused, "无法创建隧道内 TCP 连接"))?;
        Ok(self.sockets.add(socket))
    }

    fn accept_clients(&mut self) -> io::Result<()> {
        if self.terminal.is_some() {
            return Ok(());
        }
        loop {
            let Some(listener) = self.listener.as_mut() else {
                return Ok(());
            };
            match listener.accept() {
                Ok((mut local, _)) => {
                    // 隧道名额在读到请求后按协议答复；这里只限制握手中的连接数。
                    // 尚未读取任何字节，无法区分协议，沿用 Dio 能识别为不可重试的 HTTP 503。
                    if self.flows.len().saturating_sub(self.tunnel_flows) >= MAX_HANDSHAKES {
                        let _ = local.write_all(
                            b"HTTP/1.1 503 Service Unavailable\r\nConnection: close\r\n\r\n",
                        );
                        continue;
                    }
                    local.set_nodelay(true)?;
                    let mut token = Token(self.next_token);
                    while self.flows.contains_key(&token) {
                        self.next_token = self.next_token.wrapping_add(1).max(3);
                        token = Token(self.next_token);
                    }
                    self.next_token = self.next_token.wrapping_add(1).max(3);
                    self.poll
                        .registry()
                        .register(&mut local, token, Interest::READABLE)?;
                    let now = Instant::now();
                    let deadline = now + HANDSHAKE_TIMEOUT;
                    self.flows.insert(
                        token,
                        Flow {
                            dns_host: None,
                            tcp: None,
                            port: 0,
                            deadline,
                            connect_started: None,
                            local,
                            token,
                            interest: Interest::READABLE,
                            headers: Vec::new(),
                            pending: Vec::new(),
                            pending_offset: 0,
                            ingress: Vec::new(),
                            protocol: Protocol::Unknown,
                            requested: false,
                            established: false,
                            reject: false,
                            local_eof: false,
                            remote_eof: false,
                            queued: true,
                            local_readable: true,
                            local_write_blocked: false,
                            touched: now,
                        },
                    );
                    self.pending_flows.push(token);
                    self.note_flow_deadline(deadline);
                }
                Err(e) if e.kind() == io::ErrorKind::WouldBlock => break,
                Err(e) => return Err(e),
            }
        }
        Ok(())
    }

    /// 把答复追加到待发送字节之后；客户端连发方法协商和请求时，尚未发出的
    /// `[05 00]` 不能被随后的答复冲掉。
    fn queue_reply(flow: &mut Flow, bytes: &[u8]) {
        if flow.pending_offset == flow.pending.len() {
            flow.pending.clear();
            flow.pending_offset = 0;
        }
        flow.pending.extend_from_slice(bytes);
    }

    /// 按连接所用协议写入答复；非成功答复发送完毕后关闭连接。
    fn respond(flow: &mut Flow, reply: Reply) {
        let bytes = match flow.protocol {
            // 方法协商尚未完成时只能拒绝全部认证方法，客户端随即断开。
            Protocol::SocksGreeting => vec![SOCKS_VERSION, SOCKS_NO_ACCEPTABLE_METHOD],
            Protocol::SocksRequest | Protocol::Socks => {
                vec![SOCKS_VERSION, reply.socks_code(), 0, SOCKS_IPV4, 0, 0, 0, 0, 0, 0]
            }
            Protocol::Unknown | Protocol::Http => {
                let (status, phrase) = reply.http_status();
                format!("HTTP/1.1 {status} {phrase}\r\n\r\n").into_bytes()
            }
        };
        Self::queue_reply(flow, &bytes);
        flow.reject = reply != Reply::Ok;
    }

    /// 解析已读取的握手字节，得到目标后打开隧道连接；数据不足时等待下次可读。
    fn handshake(&mut self, flow: &mut Flow, now: Instant) {
        loop {
            match flow.protocol {
                Protocol::Unknown => {
                    let Some(&first) = flow.headers.first() else {
                        return;
                    };
                    flow.protocol = if first == SOCKS_VERSION {
                        Protocol::SocksGreeting
                    } else {
                        Protocol::Http
                    };
                }
                Protocol::Http => {
                    if let Some(end) = flow
                        .headers
                        .windows(4)
                        .position(|bytes| bytes == b"\r\n\r\n")
                    {
                        let end = end + 4;
                        match parse_connect(&flow.headers[..end]) {
                            Ok((host, port)) => {
                                flow.ingress = flow.headers.split_off(end);
                                flow.headers.clear();
                                self.open_target(flow, &host, port, now);
                            }
                            Err(reply) => Self::respond(flow, reply),
                        }
                    } else if flow.headers.len() >= 8192 {
                        Self::respond(flow, Reply::BadRequest);
                    }
                    return;
                }
                Protocol::SocksGreeting => {
                    let Some(&count) = flow.headers.get(1) else {
                        return;
                    };
                    let end = 2 + count as usize;
                    if flow.headers.len() < end {
                        return;
                    }
                    if !flow.headers[2..end].contains(&SOCKS_NO_AUTH) {
                        Self::respond(flow, Reply::NotAllowed);
                        return;
                    }
                    flow.headers.drain(..end);
                    Self::queue_reply(flow, &[SOCKS_VERSION, SOCKS_NO_AUTH]);
                    flow.protocol = Protocol::SocksRequest;
                }
                Protocol::SocksRequest => {
                    match parse_socks_request(&flow.headers) {
                        Ok(None) => {}
                        Ok(Some((host, port, used))) => {
                            flow.ingress = flow.headers.split_off(used);
                            flow.headers.clear();
                            flow.protocol = Protocol::Socks;
                            self.open_target(flow, &host, port, now);
                        }
                        Err(reply) => Self::respond(flow, reply),
                    }
                    return;
                }
                Protocol::Socks => return,
            }
        }
    }

    /// 占用隧道名额并开始解析或连接目标；名额用尽时按协议答复连接数已满。
    fn open_target(&mut self, flow: &mut Flow, host: &str, port: u16, now: Instant) {
        if self.tunnel_flows >= MAX_CONNECTIONS {
            Self::respond(flow, Reply::Full);
            return;
        }
        self.tunnel_flows += 1;
        flow.requested = true;
        flow.port = port;
        flow.connect_started = Some(now);
        if let Ok(ip) = host.parse::<Ipv4Addr>() {
            flow.deadline = now + TCP_OPEN_TIMEOUT;
            self.note_flow_deadline(flow.deadline);
            match self.connect_tcp(ip.into(), port) {
                Ok(tcp) => {
                    flow.tcp = Some(tcp);
                    self.mark_stack_dirty();
                }
                Err(_) => Self::respond(flow, Reply::Failure),
            }
            return;
        }
        let key = normalize_dns_host(host);
        if let Some(ip) = self.dns_cache.get(&key, now) {
            flow.deadline = now + TCP_OPEN_TIMEOUT;
            self.note_flow_deadline(flow.deadline);
            match self.connect_tcp(ip, port) {
                Ok(tcp) => {
                    flow.tcp = Some(tcp);
                    self.mark_stack_dirty();
                }
                Err(_) => Self::respond(flow, Reply::Failure),
            }
            return;
        }
        flow.deadline = now + DNS_OPEN_TIMEOUT;
        self.note_flow_deadline(flow.deadline);
        if let Some(in_flight) = self.in_flight_dns.get_mut(&key) {
            if !in_flight.waiters.contains(&flow.token) {
                in_flight.waiters.push(flow.token);
            }
            flow.dns_host = Some(key);
            return;
        }
        match self.sockets.get_mut::<dns::Socket>(self.dns).start_query(
            self.interface.context(),
            &key,
            DnsQueryType::A,
        ) {
            Ok(query) => {
                self.in_flight_dns.insert(
                    key.clone(),
                    InFlightDns {
                        query,
                        waiters: vec![flow.token],
                    },
                );
                flow.dns_host = Some(key);
                self.mark_stack_dirty();
            }
            Err(_) => Self::respond(flow, Reply::Failure),
        }
    }

    fn start_probe(
        &mut self,
        host: &str,
        timeout: Duration,
        reply: Option<SyncSender<io::Result<()>>>,
        blackhole: bool,
        recovery: bool,
    ) -> io::Result<()> {
        if self.terminal.is_some() {
            if let Some(reply) = reply {
                let _ = reply.send(Err(error(
                    io::ErrorKind::ConnectionAborted,
                    "VPN 已进入排空",
                )));
            }
            return Ok(());
        }
        if let Some(probe) = self.probe.as_mut() {
            probe.blackhole |= blackhole;
            probe.recovery |= recovery;
            if let Some(reply) = reply {
                probe.replies.push(reply);
            }
            return Ok(());
        }
        // 探活始终绕过 DNS 缓存直接发包，避免命中缓存掩盖隧道黑洞。
        match self.sockets.get_mut::<dns::Socket>(self.dns).start_query(
            self.interface.context(),
            host,
            DnsQueryType::A,
        ) {
            Ok(query) => {
                self.mark_stack_dirty();
                self.probe = Some(Probe {
                    query,
                    deadline: Instant::now() + timeout,
                    replies: reply.into_iter().collect(),
                    blackhole,
                    recovery,
                    observed_frames: self.decoder.completed_frames(),
                })
            }
            Err(_) => {
                if let Some(reply) = reply {
                    let _ = reply.send(Err(error(
                        io::ErrorKind::InvalidInput,
                        "VPN 探活主机或查询槽不可用",
                    )));
                }
                if blackhole || recovery {
                    self.exit_code = Some(
                        if blackhole {
                            "blackhole_detected"
                        } else {
                            "recovery_timeout"
                        }
                        .into(),
                    );
                    return Err(error(io::ErrorKind::TimedOut, "VPN 内置 DNS 探活无法启动"));
                }
            }
        }
        Ok(())
    }

    /// 黑洞判定属于引擎主循环，不能被单条目标连接的错误处理吞掉。
    fn check_blackhole(&mut self) -> io::Result<()> {
        if self.probe.is_some() || self.last_received.elapsed() < BLACKHOLE_IDLE {
            return Ok(());
        }
        let now = Instant::now();
        let stalled_connection = self.consecutive_timeouts >= 2
            || self.flows.values().any(|flow| {
                flow.requested
                    && !flow.established
                    && !flow.reject
                    && flow
                        .connect_started
                        .is_some_and(|started| now.duration_since(started) >= BLACKHOLE_IDLE)
            });
        if stalled_connection {
            self.start_probe(
                &self.probe_host.clone(),
                BLACKHOLE_PROBE_TIMEOUT,
                None,
                true,
                false,
            )?;
        }
        Ok(())
    }

    fn advance(&mut self, flow: &mut Flow) -> io::Result<bool> {
        let now = Instant::now();
        let budget = self.io_budget();
        let chunk_limit = self.io_chunk_limit();
        if !flow.established && !flow.reject && now >= flow.deadline {
            if flow.requested {
                if let Some(host) = flow.dns_host.take() {
                    self.health.inc_dns_timeouts();
                    self.detach_flow_from_dns(flow.token, &host);
                } else {
                    self.health.inc_tcp_timeouts();
                }
                self.consecutive_timeouts += 1;
            }
            Self::respond(flow, Reply::Timeout);
        }
        if self.terminal.is_some() && !flow.established {
            return Ok(false);
        }
        if !flow.requested && !flow.reject && flow.local_readable {
            let mut bytes = [0u8; 1024];
            // SOCKS5 方法协商需要先回复再收请求，每轮读完已到达的字节后统一解析。
            while flow.headers.len() < 8192 {
                #[cfg(test)]
                {
                    self.local_read_syscalls += 1;
                }
                match flow.local.read(&mut bytes) {
                    Ok(0) => {
                        flow.local_readable = false;
                        return Ok(false);
                    }
                    Ok(count) => flow.headers.extend_from_slice(&bytes[..count]),
                    Err(e) if e.kind() == io::ErrorKind::WouldBlock => {
                        flow.local_readable = false;
                        break;
                    }
                    Err(e) => return Err(e),
                }
            }
            self.handshake(flow, now);
        }
        if flow.requested
            && !flow.established
            && !flow.reject
            && flow.local_readable
            && flow.ingress.len() < BUFFER_SIZE
        {
            let mut bytes = [0u8; 1024];
            while flow.ingress.len() < BUFFER_SIZE {
                #[cfg(test)]
                {
                    self.local_read_syscalls += 1;
                }
                match flow.local.read(&mut bytes) {
                    Ok(0) => {
                        flow.local_readable = false;
                        return Ok(false);
                    }
                    Ok(count) => flow.ingress.extend_from_slice(&bytes[..count]),
                    Err(e) if e.kind() == io::ErrorKind::WouldBlock => {
                        flow.local_readable = false;
                        break;
                    }
                    Err(e) => return Err(e),
                }
            }
        }
        if !flow.reject {
            if let Some(tcp) = flow.tcp {
                let socket = self.sockets.get_mut::<tcp::Socket>(tcp);
                if socket.state() == tcp::State::Closed
                    && self.terminal.is_none()
                    && (!flow.established || !socket.can_recv())
                {
                    if flow.established {
                        // 已切换为原始字节流，远端 RST 只能关闭连接，不能把 HTTP 错误混进正文。
                        return Err(error(io::ErrorKind::ConnectionAborted, "隧道内 TCP 已关闭"));
                    }
                    Self::respond(flow, Reply::Refused);
                } else if !flow.established
                    && matches!(
                        socket.state(),
                        tcp::State::Established | tcp::State::CloseWait
                    )
                {
                    flow.established = true;
                    self.consecutive_timeouts = 0;
                    Self::respond(flow, Reply::Ok);
                }
            }
        }
        while flow.pending_offset < flow.pending.len() {
            match flow.local.write(&flow.pending[flow.pending_offset..]) {
                Ok(0) => return Ok(false),
                Ok(count) => {
                    flow.local_write_blocked = false;
                    flow.pending_offset += count;
                    self.io_progress = self.io_progress.wrapping_add(1);
                }
                Err(e) if e.kind() == io::ErrorKind::WouldBlock => {
                    flow.local_write_blocked = true;
                    break;
                }
                Err(e) => return Err(e),
            }
        }
        if flow.pending_offset == flow.pending.len() {
            flow.pending.clear();
            flow.pending_offset = 0;
            if flow.reject {
                return Ok(false);
            }
        }
        if flow.established && flow.pending.is_empty() {
            let mut stack_touched = false;
            let socket = self
                .sockets
                .get_mut::<tcp::Socket>(flow.tcp.expect("建连后 TCP 存在"));
            if self.terminal.is_none() && !flow.local_eof {
                if !flow.ingress.is_empty() && socket.can_send() {
                    let sent = socket
                        .send_slice(&flow.ingress)
                        .map_err(|_| error(io::ErrorKind::BrokenPipe, "隧道发送失败"))?;
                    if sent > 0 {
                        flow.ingress.drain(..sent);
                        flow.touched = now;
                        stack_touched = true;
                        self.io_progress = self.io_progress.wrapping_add(1);
                    }
                }
                let mut read_rounds = 0;
                if flow.local_readable {
                    for _ in 0..budget {
                        if !flow.ingress.is_empty() || !socket.can_send() {
                            break;
                        }
                        let bytes = &mut self.io_buffer;
                        let capacity = (socket.send_capacity() - socket.send_queue())
                            .min(bytes.len())
                            .min(chunk_limit);
                        if capacity == 0 {
                            break;
                        }
                        #[cfg(test)]
                        {
                            self.local_read_syscalls += 1;
                        }
                        match flow.local.read(&mut bytes[..capacity]) {
                            Ok(0) => {
                                flow.local_eof = true;
                                flow.local_readable = false;
                                socket.close();
                                stack_touched = true;
                                break;
                            }
                            Ok(count) => {
                                read_rounds += 1;
                                socket
                                    .send_slice(&bytes[..count])
                                    .map_err(|_| error(io::ErrorKind::BrokenPipe, "隧道发送失败"))?;
                                flow.touched = now;
                                stack_touched = true;
                                self.io_progress = self.io_progress.wrapping_add(1);
                            }
                            Err(e) if e.kind() == io::ErrorKind::WouldBlock => {
                                flow.local_readable = false;
                                break;
                            }
                            Err(e) => return Err(e),
                        }
                    }
                }
                if read_rounds == budget {
                    self.budget_exhausted = true;
                    flow.queued = true;
                }
            }
            let mut write_rounds = 0;
            for _ in 0..budget {
                if !socket.can_recv() {
                    break;
                }
                let mut blocked = false;
                let written = socket
                    .recv(
                        |bytes| match flow.local.write(&bytes[..bytes.len().min(chunk_limit)]) {
                            Ok(count) => (count, Ok(count)),
                            Err(e) if e.kind() == io::ErrorKind::WouldBlock => {
                                blocked = true;
                                (0, Ok(0))
                            }
                            Err(e) => (0, Err(e)),
                        },
                    )
                    .map_err(|_| error(io::ErrorKind::BrokenPipe, "隧道接收失败"))??;
                if blocked {
                    flow.local_write_blocked = true;
                    break;
                }
                if written == 0 {
                    break;
                }
                flow.local_write_blocked = false;
                write_rounds += 1;
                flow.touched = now;
                stack_touched = true;
                self.io_progress = self.io_progress.wrapping_add(1);
            }
            if write_rounds == budget && socket.can_recv() && !flow.local_write_blocked {
                self.budget_exhausted = true;
                flow.queued = true;
            }
            if !socket.may_recv() && !socket.can_recv() && !flow.remote_eof {
                let _ = flow.local.shutdown(Shutdown::Write);
                flow.remote_eof = true;
            }
            if self.terminal.is_some() && !socket.can_recv() {
                let _ = flow.local.shutdown(Shutdown::Write);
                if Self::drain_local(flow, &mut self.io_buffer) {
                    return Ok(false);
                }
                self.budget_exhausted = true;
                flow.queued = true;
            }
            if socket.state() == tcp::State::Closed && !socket.can_recv() {
                return Ok(false);
            }
            if stack_touched {
                self.mark_stack_dirty();
            }
        }
        let wants_write = !flow.pending.is_empty()
            || (flow.local_write_blocked
                && flow
                    .tcp
                    .is_some_and(|tcp| self.sockets.get::<tcp::Socket>(tcp).can_recv()));
        let interest = if wants_write {
            Interest::READABLE.add(Interest::WRITABLE)
        } else {
            Interest::READABLE
        };
        if interest != flow.interest {
            self.poll
                .registry()
                .reregister(&mut flow.local, flow.token, interest)?;
            flow.interest = interest;
        }
        Ok(now.duration_since(flow.touched) < Duration::from_secs(180))
    }

    /// 关闭前抽干已经到达本地 Socket 的数据，减少有未读请求时内核 RST 冲掉响应尾部。
    fn drain_local(flow: &mut Flow, bytes: &mut [u8]) -> bool {
        for _ in 0..IO_BUDGET {
            match flow.local.read(bytes) {
                Ok(0) => return true,
                Ok(_) => {}
                Err(error) if error.kind() == io::ErrorKind::WouldBlock => return true,
                Err(error) if error.kind() == io::ErrorKind::Interrupted => continue,
                Err(_) => return true,
            }
        }
        false
    }

    fn remove(&mut self, mut flow: Flow) {
        if flow.requested {
            self.tunnel_flows = self.tunnel_flows.saturating_sub(1);
        }
        if self.terminal.is_some() {
            let _ = Self::drain_local(&mut flow, &mut self.io_buffer);
        }
        let _ = self.poll.registry().deregister(&mut flow.local);
        if let Some(host) = flow.dns_host.take() {
            self.detach_flow_from_dns(flow.token, &host);
        }
        if let Some(handle) = flow.tcp.take() {
            self.sockets.get_mut::<tcp::Socket>(handle).abort();
            self.sockets.remove(handle);
            self.mark_stack_dirty();
        }
        if self.flows.is_empty() {
            self.next_flow_deadline = None;
        }
    }

    fn pump_tls(&mut self) -> io::Result<()> {
        if self.terminal.is_some() {
            return Ok(());
        }
        // 每轮设上限，防止一条大下载饿死连接命令和心跳。
        let budget = self.io_budget();
        let mut read_rounds = 0;
        let mut read_would_block = false;
        let mut backpressured = false;
        for _ in 0..budget {
            // 先消耗已解密的数据：握手读取可能已把后续报文一并收进 rustls。
            loop {
                // 最小 IPv4 帧为 8 字节头 + 20 字节包。为 Decoder 中可能
                // 已有的半帧预留一个槽，不从可靠 TLS 流主动读出随后要丢弃的包。
                let capacity = self.device.receive_capacity();
                if capacity < 2 {
                    backpressured = true;
                    break;
                }
                let limit = self.io_buffer.len().min((capacity - 1) * 28);
                match self.tunnel.conn.reader().read(&mut self.io_buffer[..limit]) {
                    // 非空缓冲读到 0 表示已收到 close_notify；即使 TCP 仍保持
                    // 打开，TLS 也不会再有数据，不能继续把它报告为健康隧道。
                    Ok(0) => {
                        self.receive_terminal(error(
                            io::ErrorKind::UnexpectedEof,
                            "VPN 网关已关闭 TLS",
                        ));
                        return Ok(());
                    }
                    Ok(count) => {
                        self.io_progress = self.io_progress.wrapping_add(1);
                        let completed = self.decoder.completed_frames();
                        let mut injected = false;
                        for packet in self.decoder.push(&self.io_buffer[..count])? {
                            self.device.inject(packet);
                            injected = true;
                        }
                        if injected {
                            self.mark_stack_dirty();
                        }
                        self.health.record_received_bytes(count as u64);
                        if completed != self.decoder.completed_frames() {
                            self.last_received = Instant::now();
                            let recovered = self.health.record_complete_frame(self.last_received);
                            self.recovery_deadline = None;
                            if recovered {
                                crate::emit_event(
                                    self.engine_id.load(Ordering::Acquire),
                                    "healthy",
                                    "complete_frame_received",
                                );
                            }
                        }
                    }
                    Err(e) if e.kind() == io::ErrorKind::WouldBlock => break,
                    Err(e) if e.kind() == io::ErrorKind::UnexpectedEof => {
                        self.receive_terminal(e);
                        return Ok(());
                    }
                    Err(e) => return Err(e),
                }
            }
            if self.device.receive_capacity() < 2 {
                backpressured = true;
                break;
            }
            match self.tunnel.conn.read_tls(&mut self.tunnel.sock) {
                Ok(0) => {
                    self.receive_terminal(error(io::ErrorKind::UnexpectedEof, "VPN 网关已断开"));
                    return Ok(());
                }
                Ok(_) => {
                    read_rounds += 1;
                    self.io_progress = self.io_progress.wrapping_add(1);
                    self.tunnel
                        .conn
                        .process_new_packets()
                        .map_err(io::Error::other)?;
                }
                Err(e) if e.kind() == io::ErrorKind::WouldBlock => {
                    read_would_block = true;
                    break;
                }
                Err(e) => return Err(e),
            }
        }
        if read_rounds == budget {
            self.budget_exhausted = true;
            self.tls_read_pending = true;
        } else if backpressured {
            self.tls_read_pending = true;
        } else if read_would_block {
            self.tls_read_pending = false;
        }
        // 部分合法网关不回复保活帧；空闲无数据不等于关闭，留待请求/前台
        // 发起一次有界 DNS 探测。真正 TLS/TCP EOF 仍走终态清理。
        if self.last_heartbeat.elapsed() >= HEARTBEAT_INTERVAL {
            if self.output.len() < OUTPUT_CAPACITY {
                self.heartbeat = self.heartbeat.wrapping_add(1);
                self.health.set_heartbeats(self.heartbeat);
                self.output
                    .push_back(frame::heartbeat(self.heartbeat).to_vec());
            }
            // 背压跳过保活时也推迟下次检查，不能让已经过去的心跳截止时间造成 poll(0)。
            self.last_heartbeat = Instant::now();
        }
        let was_tx_full = !self.device.can_transmit();
        while self.output.len() < OUTPUT_CAPACITY {
            let Some(mut packet) = self.device.outgoing.pop_front() else {
                break;
            };
            frame::seal_data_in_place(&mut packet)?;
            self.output.push_back(packet);
        }
        if was_tx_full && self.device.can_transmit() {
            self.mark_stack_dirty();
        }
        while let Some(bytes) = self.output.front() {
            let count = self
                .tunnel
                .conn
                .writer()
                .write(&bytes[self.output_offset..])?;
            if count == 0 {
                break;
            }
            self.output_offset += count;
            if self.output_offset == bytes.len() {
                if let Some(buf) = self.output.pop_front() {
                    self.device.recycle_tx_buf(buf);
                }
                self.output_offset = 0;
            }
        }
        self.tls_write_blocked = false;
        let mut write_rounds = 0;
        for _ in 0..budget * 2 {
            if !self.tunnel.conn.wants_write() {
                break;
            }
            match self.tunnel.conn.write_tls(&mut self.tunnel.sock) {
                Ok(0) => return Err(error(io::ErrorKind::WriteZero, "VPN 写入中断")),
                Ok(_) => {
                    write_rounds += 1;
                    self.io_progress = self.io_progress.wrapping_add(1);
                }
                Err(e) if e.kind() == io::ErrorKind::WouldBlock => {
                    self.tls_write_blocked = true;
                    break;
                }
                Err(e) => return Err(e),
            }
        }
        if write_rounds == budget * 2
            || (!self.tls_write_blocked
                && (!self.output.is_empty()
                    || !self.device.outgoing.is_empty()
                    || self.tunnel.conn.wants_write()))
        {
            self.budget_exhausted = true;
        }
        Ok(())
    }

    fn receive_terminal(&mut self, failure: io::Error) {
        if self.terminal.is_some() {
            return;
        }
        self.terminal = Some(failure);
        self.cancel_all_in_flight_dns();
        self.dns_cache.clear();
        self.output.clear();
        self.output_offset = 0;
        self.device.enter_draining();
        // 进入终态前耗尽的 TLS 预算已无意义，不能用它继续零期限轮询。
        self.budget_exhausted = false;
        self.tls_read_pending = false;
        self.pending_tls = false;
        self.pending_accept = false;
        let _ = self.poll.registry().deregister(&mut self.tunnel.sock);
        if let Some(mut listener) = self.listener.take() {
            let _ = self.poll.registry().deregister(&mut listener);
        }
        self.drain_deadline = Some(Instant::now() + TERMINAL_DRAIN_TIMEOUT);
        self.health.set_draining(true);
        self.health.set_recovering(false);
        self.recovery_deadline = None;
        self.enqueue_all_flows();
        crate::emit_diagnostic_event(
            self.engine_id.load(Ordering::Acquire),
            "draining",
            "receive_terminal",
            self.terminal.as_ref(),
        );
    }

    fn update_progress(&mut self) -> io::Result<()> {
        let now = Instant::now();
        if self.terminal.is_none()
            && now.duration_since(self.last_progress) > PROGRESS_TIMEOUT
            && self.recovery_deadline.is_none()
        {
            self.recovery_deadline = Some(now + RECOVERY_TIMEOUT);
            self.last_heartbeat = now - HEARTBEAT_INTERVAL;
            self.dns_cache.clear();
            self.pending_tls = true;
            self.mark_stack_dirty();
            self.health.set_recovering(true);
            // 合法网关可以不回心跳；恢复必须发起实际 DNS 探活，不能仅等待心跳回复。
            self.start_probe(&self.probe_host.clone(), PROBE_TIMEOUT, None, false, true)?;
            crate::emit_event(
                self.engine_id.load(Ordering::Acquire),
                "unhealthy",
                "scheduler_stall",
            );
        }
        self.last_progress = now;
        self.health.record_progress(now);
        Ok(())
    }

    fn poll_finished(&mut self, expected: Instant, interrupted: bool) {
        if interrupted || Instant::now() <= expected + PROGRESS_TIMEOUT {
            self.last_progress = Instant::now();
        }
    }

    fn command(&mut self, command: Command) -> io::Result<()> {
        match command {
            Command::Probe(host, timeout, reply) => {
                self.start_probe(&host, timeout, Some(reply), false, false)
            }
            Command::ClearDnsCache(reply) => {
                self.dns_cache.clear();
                if let Some(reply) = reply {
                    let _ = reply.send(());
                }
                Ok(())
            }
            #[cfg(test)]
            Command::SimulateSuspend(reply) => {
                let now = Instant::now();
                self.last_received = now - Duration::from_secs(40);
                self.last_progress = self.last_received;
                self.health.set_received_ago(now, Duration::from_secs(40));
                self.update_progress()?;
                let _ = reply.send(());
                Ok(())
            }
        }
    }

    fn advance_probe(&mut self) -> io::Result<()> {
        if self.terminal.is_some() {
            if let Some(probe) = self.probe.take() {
                self.sockets
                    .get_mut::<dns::Socket>(self.dns)
                    .cancel_query(probe.query);
                self.mark_stack_dirty();
                for reply in probe.replies {
                    let _ = reply.send(Err(error(
                        io::ErrorKind::ConnectionAborted,
                        "VPN 已进入排空",
                    )));
                }
            }
            return Ok(());
        }
        if let Some(probe) = self.probe.as_ref() {
            let result = self
                .sockets
                .get_mut::<dns::Socket>(self.dns)
                .get_query_result(probe.query);
            let pending = matches!(result, Err(dns::GetQueryResultError::Pending));
            // 完整的隧道数据或有效 DNS 拒绝响应都能证明链路活着，避免只因某个目标 DNS 失败误杀。
            let answered = !pending || self.decoder.completed_frames() > probe.observed_frames;
            if answered || Instant::now() >= probe.deadline {
                let probe = self.probe.take().expect("探活存在");
                if pending {
                    self.sockets
                        .get_mut::<dns::Socket>(self.dns)
                        .cancel_query(probe.query);
                    self.mark_stack_dirty();
                }
                for reply in probe.replies {
                    let _ = reply.send(if answered {
                        Ok(())
                    } else {
                        Err(error(io::ErrorKind::TimedOut, "VPN DNS 探活超时"))
                    });
                }
                if !answered && (probe.blackhole || probe.recovery) {
                    self.exit_code = Some(
                        if probe.blackhole {
                            "blackhole_detected"
                        } else {
                            "recovery_timeout"
                        }
                        .into(),
                    );
                    return Err(error(io::ErrorKind::TimedOut, "VPN 内置 DNS 探活失败"));
                }
                if answered {
                    self.consecutive_timeouts = 0;
                }
            }
        }
        Ok(())
    }

    fn poll_timeout(&mut self, timestamp: NetInstant) -> Duration {
        if self.budget_exhausted {
            return Duration::ZERO;
        }
        let now = Instant::now();
        let mut deadline = if self.terminal.is_some() {
            self.drain_deadline.expect("终态排空期限存在")
        } else {
            self.last_heartbeat + HEARTBEAT_INTERVAL
        };
        if let Some(recovery) = self.recovery_deadline {
            deadline = deadline.min(recovery);
        }
        if let Some(probe) = self.probe.as_ref() {
            deadline = deadline.min(probe.deadline);
        }
        if let Some(flow_deadline) = self.next_flow_deadline {
            deadline = deadline.min(flow_deadline);
        }
        if self.terminal.is_none() && self.probe.is_none() {
            if self.consecutive_timeouts >= 2 {
                deadline = deadline.min(self.last_received + BLACKHOLE_IDLE);
            }
            for flow in self.flows.values() {
                if flow.requested && !flow.established && !flow.reject {
                    if let Some(started) = flow.connect_started {
                        deadline = deadline.min(
                            (started + BLACKHOLE_IDLE).max(self.last_received + BLACKHOLE_IDLE),
                        );
                    }
                }
            }
        }
        let timer = deadline.saturating_duration_since(now);
        // 终态无心跳、无发送；写背压时协议栈立即重发也只能等 OS 写就绪，不能 poll(0) 空转。
        if self.terminal.is_some() || !self.device.can_transmit() {
            return timer;
        }
        let due = match self.next_iface_poll {
            Some(cached) => cached,
            None => {
                let computed = self
                    .interface
                    .poll_delay(timestamp, &self.sockets)
                    .map(|delay| timestamp + delay);
                if !self.stack_dirty {
                    self.next_iface_poll = Some(computed);
                }
                computed
            }
        };
        let iface_delay = due.map(|due| {
            let ms = due
                .total_millis()
                .saturating_sub(timestamp.total_millis())
                .max(0) as u64;
            Duration::from_millis(ms)
        });
        iface_delay.map(|delay| delay.min(timer)).unwrap_or(timer)
    }

    fn run(&mut self) -> io::Result<()> {
        while self.running.load(Ordering::Acquire) {
            self.budget_exhausted = false;
            self.update_progress()?;
            let now = Instant::now();
            if self
                .recovery_deadline
                .is_some_and(|deadline| now >= deadline)
            {
                self.exit_code = Some("recovery_timeout".into());
                return Err(error(io::ErrorKind::TimedOut, "VPN 恢复期限耗尽"));
            }
            if self.pending_commands {
                self.pending_commands = false;
                for index in 0..=MAX_CONNECTIONS {
                    if index == MAX_CONNECTIONS {
                        self.pending_commands = true;
                        break;
                    }
                    match self.commands.try_recv() {
                        Ok(command) => self.command(command)?,
                        Err(mpsc::TryRecvError::Empty) => break,
                        Err(mpsc::TryRecvError::Disconnected) => return Ok(()),
                    }
                }
            }
            if self.pending_accept {
                self.pending_accept = false;
                self.accept_clients()?;
            }
            if self.terminal.is_none() {
                let heartbeat_due = now >= self.last_heartbeat + HEARTBEAT_INTERVAL;
                let can_continue_read =
                    self.tls_read_pending && self.device.receive_capacity() >= 2;
                let has_writable_output = !self.tls_write_blocked
                    && (!self.output.is_empty()
                        || !self.device.outgoing.is_empty()
                        || self.tunnel.conn.wants_write());
                if self.pending_tls || heartbeat_due || can_continue_read || has_writable_output {
                    self.pending_tls = false;
                    self.pump_tls()?;
                }
            }
            let timestamp = NetInstant::from_millis(self.started.elapsed().as_millis() as i64);
            let now = Instant::now();
            self.poll_interface(timestamp, now);
            self.advance_probe()?;
            self.check_blackhole()?;
            if self
                .next_flow_deadline
                .is_some_and(|deadline| now >= deadline)
            {
                self.enqueue_expired_flows(now);
            }
            self.advance_pending_flows();
            let timestamp = NetInstant::from_millis(self.started.elapsed().as_millis() as i64);
            let now = Instant::now();
            self.poll_interface(timestamp, now);
            self.advance_probe()?;
            if self.terminal.is_none()
                && (self.pending_tls
                    || (!self.tls_write_blocked
                        && (!self.output.is_empty()
                            || !self.device.outgoing.is_empty()
                            || self.tunnel.conn.wants_write()))
                    || (self.tls_read_pending && self.device.receive_capacity() >= 2))
            {
                self.pending_tls = false;
                self.pump_tls()?;
                if !self.device.incoming.is_empty() {
                    self.mark_stack_dirty();
                }
            }
            if self.terminal.is_some()
                && (self.flows.is_empty()
                    || self
                        .drain_deadline
                        .is_some_and(|deadline| Instant::now() >= deadline))
            {
                return Err(self.terminal.take().expect("终态存在"));
            }
            let interest = if self.tunnel.conn.wants_write() || !self.output.is_empty() {
                Interest::READABLE.add(Interest::WRITABLE)
            } else {
                Interest::READABLE
            };
            if self.terminal.is_none() && interest != self.tunnel_interest {
                self.poll
                    .registry()
                    .reregister(&mut self.tunnel.sock, TUNNEL, interest)?;
                self.tunnel_interest = interest;
            }
            // 接收队列还可被协议栈消费、或仍有待推进流/未消费事件时继续驱动，不能把尾包留到下次 OS 边沿。
            if ((!self.device.incoming.is_empty() || self.stack_dirty)
                && self.device.can_transmit())
                || !self.pending_flows.is_empty()
                || self.pending_commands
                || self.pending_accept
                || (self.terminal.is_none()
                    && self.tls_read_pending
                    && self.device.receive_capacity() >= 2)
            {
                self.budget_exhausted = true;
            }
            let timeout = self.poll_timeout(timestamp);
            let expected = Instant::now() + timeout;
            match self.poll.poll(&mut self.events, Some(timeout)) {
                Ok(()) => {
                    self.dispatch_events();
                }
                Err(e) if e.kind() == io::ErrorKind::Interrupted => {
                    self.poll_finished(expected, true);
                    continue;
                }
                Err(e) => return Err(e),
            }
            // 正常 Poll 和 EINTR 均补偿等待时间，真正超出预计期限才触发调度恢复。
            self.poll_finished(expected, false);
        }
        Ok(())
    }
}

impl Drop for Runner {
    fn drop(&mut self) {
        self.running.store(false, Ordering::Release);
        for flow in self.flows.values_mut() {
            let _ = Self::drain_local(flow, &mut self.io_buffer);
        }
        let _ = self.tunnel.sock.shutdown(Shutdown::Both);
    }
}

#[cfg(test)]
#[path = "engine_tests.rs"]
mod tests;
