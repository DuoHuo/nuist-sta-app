//! 有界的 IP 链路，不创建 TUN，也不修改系统路由。
//!
//! 发送侧维护有界帧缓冲复用池，并可为协议帧头预留前缀空间，避免每包二次堆分配与整包拷贝。

use smoltcp::phy::{Device, DeviceCapabilities, Medium, RxToken, TxToken};
use smoltcp::time::Instant;
use std::collections::VecDeque;

const CAPACITY: usize = 256;
/// 帧缓冲复用池容量上限，与有界发送队列对齐，避免突发后常驻过多堆内存。
const POOL_CAPACITY: usize = 256;
/// 单个复用缓冲默认预留容量（12B 帧头 + 1500B MTU + 64B 余量）。
const DEFAULT_BUFFER_CAPACITY: usize = crate::frame::DATA_HEADER_LEN + crate::frame::MTU + 64;
const MIN_RECYCLED_CAPACITY: usize = crate::frame::DATA_HEADER_LEN + crate::frame::MTU;
const MAX_RECYCLED_CAPACITY: usize = 4096;

#[derive(Default)]
pub struct IpLink {
    pub incoming: VecDeque<Vec<u8>>,
    pub outgoing: VecDeque<Vec<u8>>,
    tx_pool: Vec<Vec<u8>>,
    tx_headroom: usize,
    draining: bool,
}

fn recycle_into(pool: &mut Vec<Vec<u8>>, mut buf: Vec<u8>) {
    let cap = buf.capacity();
    if pool.len() < POOL_CAPACITY && (MIN_RECYCLED_CAPACITY..=MAX_RECYCLED_CAPACITY).contains(&cap)
    {
        buf.clear();
        pool.push(buf);
    }
}

impl IpLink {
    /// 创建带固定发送前缀预留空间的链路，便于协议栈直接将 IP 包写入帧有效载荷区。
    pub fn with_tx_headroom(headroom: usize) -> Self {
        Self {
            tx_headroom: headroom,
            ..Self::default()
        }
    }

    /// 发送缓冲前部预留的协议帧头字节数。
    #[cfg(test)]
    pub fn tx_headroom(&self) -> usize {
        self.tx_headroom
    }

    /// 将已写完发送队列的帧缓冲归还至有界复用池；尺寸不匹配或池满时直接释放。
    pub fn recycle_tx_buf(&mut self, buf: Vec<u8>) {
        if !self.draining {
            recycle_into(&mut self.tx_pool, buf);
        }
    }

    /// 当前复用池中已缓存的空闲缓冲数量。
    #[cfg(test)]
    pub fn tx_pool_len(&self) -> usize {
        self.tx_pool.len()
    }

    /// 可接收的数据包数量，用于在读取 TLS 明文前施加背压。
    pub fn receive_capacity(&self) -> usize {
        CAPACITY.saturating_sub(self.incoming.len())
    }

    /// 终态只交付已经收到的尾包，之后生成的 ACK 不再阻塞接收队列。
    pub fn enter_draining(&mut self) {
        self.draining = true;
        self.outgoing.clear();
        self.tx_pool.clear();
    }

    pub fn can_transmit(&self) -> bool {
        self.draining || self.outgoing.len() < CAPACITY
    }

    pub fn inject(&mut self, packet: Vec<u8>) {
        // 接收拥塞时丢包，交给 TCP 重传，避免无限占用内存。
        if self.incoming.len() < CAPACITY {
            self.incoming.push_back(packet);
        }
    }
}

pub struct Rx(Vec<u8>);

pub struct Tx<'a> {
    outgoing: Option<&'a mut VecDeque<Vec<u8>>>,
    pool: &'a mut Vec<Vec<u8>>,
    headroom: usize,
}

impl RxToken for Rx {
    fn consume<R, F: FnOnce(&[u8]) -> R>(self, f: F) -> R {
        f(&self.0)
    }
}

impl TxToken for Tx<'_> {
    fn consume<R, F: FnOnce(&mut [u8]) -> R>(self, len: usize, f: F) -> R {
        let total = self.headroom + len;
        let mut buf = self
            .pool
            .pop()
            .unwrap_or_else(|| Vec::with_capacity(DEFAULT_BUFFER_CAPACITY.max(total)));
        buf.clear();
        buf.resize(total, 0);
        let result = f(&mut buf[self.headroom..total]);
        // draining 终态（outgoing 为 None）直接丢弃缓冲，不回填已清空的复用池。
        if let Some(queue) = self.outgoing {
            queue.push_back(buf);
        }
        result
    }
}

impl Device for IpLink {
    type RxToken<'a> = Rx;
    type TxToken<'a> = Tx<'a>;

    fn receive(&mut self, _timestamp: Instant) -> Option<(Rx, Tx<'_>)> {
        if !self.can_transmit() {
            return None;
        }
        let rx = Rx(self.incoming.pop_front()?);
        let tx = Tx {
            outgoing: if self.draining {
                None
            } else {
                Some(&mut self.outgoing)
            },
            pool: &mut self.tx_pool,
            headroom: self.tx_headroom,
        };
        Some((rx, tx))
    }

    fn transmit(&mut self, _timestamp: Instant) -> Option<Tx<'_>> {
        self.can_transmit().then(|| Tx {
            outgoing: if self.draining {
                None
            } else {
                Some(&mut self.outgoing)
            },
            pool: &mut self.tx_pool,
            headroom: self.tx_headroom,
        })
    }

    fn capabilities(&self) -> DeviceCapabilities {
        let mut caps = DeviceCapabilities::default();
        caps.medium = Medium::Ip;
        caps.max_transmission_unit = crate::frame::MTU;
        caps
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::frame;

    #[test]
    fn tx_pool_reserves_headroom_seals_in_place_and_reuses_allocation() {
        let mut link = IpLink::with_tx_headroom(frame::DATA_HEADER_LEN);
        let mut payload: Vec<u8> = (0..128).map(|i| (i % 251) as u8).collect();
        payload[0] = 0x45;

        let token = link.transmit(Instant::from_millis(0)).unwrap();
        token.consume(payload.len(), |buf| buf.copy_from_slice(&payload));
        let mut first = link.outgoing.pop_front().unwrap();
        let first_ptr = first.as_ptr();
        assert_eq!(first.len(), frame::DATA_HEADER_LEN + payload.len());
        frame::seal_data_in_place(&mut first).unwrap();
        assert_eq!(first, frame::data(&payload).unwrap());

        // 回收后再次发送，必须复用同一块堆内存且零重新分配。
        link.recycle_tx_buf(first);
        assert_eq!(link.tx_pool_len(), 1);

        let token = link.transmit(Instant::from_millis(0)).unwrap();
        token.consume(payload.len(), |buf| buf.copy_from_slice(&payload));
        let mut second = link.outgoing.pop_front().unwrap();
        assert_eq!(second.as_ptr(), first_ptr, "帧缓冲池必须复用已回收缓冲");
        frame::seal_data_in_place(&mut second).unwrap();
        assert_eq!(second, frame::data(&payload).unwrap());
    }

    #[test]
    fn tx_pool_is_bounded_and_filters_undersized_or_oversized_buffers() {
        let mut link = IpLink::with_tx_headroom(frame::DATA_HEADER_LEN);
        // 过小（如 16B 心跳帧）或超大缓冲都不进入池。
        link.recycle_tx_buf(Vec::with_capacity(16));
        link.recycle_tx_buf(Vec::with_capacity(MAX_RECYCLED_CAPACITY + 1));
        assert_eq!(link.tx_pool_len(), 0);

        // 超过上限时自动丢弃，不无限占用内存。
        for _ in 0..POOL_CAPACITY + 32 {
            link.recycle_tx_buf(Vec::with_capacity(DEFAULT_BUFFER_CAPACITY));
        }
        assert_eq!(link.tx_pool_len(), POOL_CAPACITY);

        link.enter_draining();
        assert_eq!(link.tx_pool_len(), 0);
        // 终态不再回收新缓冲（包括 TxToken::consume 产生的丢弃帧）。
        link.recycle_tx_buf(Vec::with_capacity(DEFAULT_BUFFER_CAPACITY));
        let token = link.transmit(Instant::from_millis(0)).unwrap();
        token.consume(64, |buf| buf.fill(0x5a));
        assert!(link.outgoing.is_empty());
        assert_eq!(link.tx_pool_len(), 0);
    }
}
