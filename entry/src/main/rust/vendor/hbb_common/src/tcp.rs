use crate::{bail, bytes_codec::BytesCodec, config::Socks5Server, proxy::Proxy, ResultType};
use anyhow::Context as AnyhowCtx;
use blake2::{
    digest::{consts::U32, FixedOutput, KeyInit, Update},
    Blake2bMac,
};
use zeroize::Zeroize;
use bytes::{BufMut, Bytes, BytesMut};
use futures::{SinkExt, StreamExt};
use protobuf::Message;
use sodiumoxide::crypto::{
    box_,
    secretbox::{self, Key, Nonce},
};
use std::{
    io::{self, Error, ErrorKind},
    net::{IpAddr, Ipv4Addr, Ipv6Addr, SocketAddr},
    ops::{Deref, DerefMut},
    pin::Pin,
    task::{Context, Poll},
};
use tokio::{
    io::{AsyncRead, AsyncWrite, ReadBuf},
    net::{lookup_host, TcpListener, TcpSocket, ToSocketAddrs},
};
use tokio_socks::IntoTargetAddr;
use tokio_util::codec::Framed;

pub trait TcpStreamTrait: AsyncRead + AsyncWrite + Unpin {}
pub struct DynTcpStream(pub Box<dyn TcpStreamTrait + Send + Sync>);

pub struct Encrypt {
    tx: Key,
    // Only legacy peers (and the separate ID-server channel) use one key.
    rx: Option<Key>,
    sent: u64,
    received: u64,
}

impl Drop for Encrypt {
    fn drop(&mut self) {
        self.tx.0.zeroize();
        if let Some(rx) = &mut self.rx {
            rx.0.zeroize();
        }
    }
}

pub struct FramedStream(
    pub Framed<DynTcpStream, BytesCodec>,
    pub SocketAddr,
    pub Option<Encrypt>,
    pub u64,
);

impl Deref for FramedStream {
    type Target = Framed<DynTcpStream, BytesCodec>;

    fn deref(&self) -> &Self::Target {
        &self.0
    }
}

impl DerefMut for FramedStream {
    fn deref_mut(&mut self) -> &mut Self::Target {
        &mut self.0
    }
}

impl Deref for DynTcpStream {
    type Target = Box<dyn TcpStreamTrait + Send + Sync>;

    fn deref(&self) -> &Self::Target {
        &self.0
    }
}

impl DerefMut for DynTcpStream {
    fn deref_mut(&mut self) -> &mut Self::Target {
        &mut self.0
    }
}

pub(crate) fn new_socket(
    addr: std::net::SocketAddr,
    reuse: bool,
) -> Result<TcpSocket, std::io::Error> {
    let socket = match addr {
        std::net::SocketAddr::V4(..) => TcpSocket::new_v4()?,
        std::net::SocketAddr::V6(..) => TcpSocket::new_v6()?,
    };
    if reuse {
        // windows has no reuse_port, but its reuse_address
        // almost equals to unix's reuse_port + reuse_address,
        // though may introduce nondeterministic behavior
        // illumos has no support for SO_REUSEPORT
        #[cfg(all(unix, not(target_os = "illumos")))]
        socket.set_reuseport(true).ok();
        socket.set_reuseaddr(true).ok();
    }
    socket.bind(addr)?;
    Ok(socket)
}

impl FramedStream {
    pub async fn new<T: ToSocketAddrs + std::fmt::Display>(
        remote_addr: T,
        local_addr: Option<SocketAddr>,
        ms_timeout: u64,
    ) -> ResultType<Self> {
        // One deadline covers DNS and all candidates. A broken first IPv6
        // route must not prevent a working IPv4 address from being attempted.
        let deadline = tokio::time::Instant::now() + std::time::Duration::from_millis(ms_timeout);
        let mut addresses: Vec<_> = tokio::time::timeout_at(deadline, lookup_host(&remote_addr))
            .await??
            .take(16)
            .collect();
        if let Some(first) = addresses.first() {
            if let Some(other) = addresses
                .iter()
                .position(|addr| addr.is_ipv4() != first.is_ipv4())
            {
                addresses.swap(1, other);
            }
        }
        let mut attempts = futures::stream::FuturesUnordered::new();
        for (index, address) in addresses.into_iter().enumerate() {
            attempts.push(async move {
                tokio::time::sleep(std::time::Duration::from_millis(index as u64 * 250)).await;
                let local = local_addr.unwrap_or_else(|| {
                    crate::config::Config::get_any_listen_addr(address.is_ipv4())
                });
                let socket = new_socket(local, true)?;
                let stream = socket.connect(address).await?;
                Ok::<_, anyhow::Error>(stream)
            });
        }
        // Keep the OS error kind, without echoing the target in diagnostics.
        let mut last_error = None;
        let stream = loop {
            match tokio::time::timeout_at(deadline, attempts.next()).await {
                Err(_) => bail!("TCP connect timeout"),
                Ok(None) => return Err(last_error.unwrap_or_else(|| anyhow::anyhow!("DNS returned no addresses"))),
                Ok(Some(Err(error))) => last_error = Some(error),
                Ok(Some(Ok(stream))) => break stream,
            }
        };
        stream.set_nodelay(true).ok();
        let addr = stream.local_addr()?;
        Ok(Self(
            Framed::new(DynTcpStream(Box::new(stream)), BytesCodec::new()),
            addr,
            None,
            0,
        ))
    }

    pub async fn connect<'t, T>(
        target: T,
        local_addr: Option<SocketAddr>,
        proxy_conf: &Socks5Server,
        ms_timeout: u64,
    ) -> ResultType<Self>
    where
        T: IntoTargetAddr<'t>,
    {
        let proxy = Proxy::from_conf(proxy_conf, Some(ms_timeout))?;
        proxy.connect::<T>(target, local_addr).await
    }

    pub fn local_addr(&self) -> SocketAddr {
        self.1
    }

    pub fn set_send_timeout(&mut self, ms: u64) {
        self.3 = ms;
    }

    pub fn from(stream: impl TcpStreamTrait + Send + Sync + 'static, addr: SocketAddr) -> Self {
        Self(
            Framed::new(DynTcpStream(Box::new(stream)), BytesCodec::new()),
            addr,
            None,
            0,
        )
    }

    pub fn set_raw(&mut self) {
        self.0.codec_mut().set_raw();
        self.2 = None;
    }

    pub fn is_secured(&self) -> bool {
        self.2.is_some()
    }

    #[inline]
    pub async fn send(&mut self, msg: &impl Message) -> ResultType<()> {
        self.send_raw(msg.write_to_bytes()?).await
    }

    #[inline]
    pub async fn send_raw(&mut self, msg: Vec<u8>) -> ResultType<()> {
        let mut msg = msg;
        if let Some(key) = self.2.as_mut() {
            msg = key.enc(&msg)?;
        }
        self.send_bytes(bytes::Bytes::from(msg)).await?;
        Ok(())
    }

    #[inline]
    pub async fn send_bytes(&mut self, bytes: Bytes) -> ResultType<()> {
        if self.3 > 0 {
            super::timeout(self.3, self.0.send(bytes)).await??;
        } else {
            self.0.send(bytes).await?;
        }
        Ok(())
    }

    #[inline]
    pub async fn next(&mut self) -> Option<Result<BytesMut, Error>> {
        let mut res = self.0.next().await;
        if let Some(Ok(bytes)) = res.as_mut() {
            if let Some(key) = self.2.as_mut() {
                if let Err(err) = key.dec(bytes) {
                    return Some(Err(err));
                }
            }
        }
        res
    }

    #[inline]
    pub async fn next_timeout(&mut self, ms: u64) -> Option<Result<BytesMut, Error>> {
        if let Ok(res) = super::timeout(ms, self.next()).await {
            res
        } else {
            None
        }
    }

    pub fn set_key(&mut self, key: Key) {
        self.2 = Some(Encrypt::new(key));
    }

    fn get_nonce(seqnum: u64) -> Nonce {
        let mut nonce = Nonce([0u8; secretbox::NONCEBYTES]);
        nonce.0[..std::mem::size_of_val(&seqnum)].copy_from_slice(&seqnum.to_le_bytes());
        nonce
    }
}

const DEFAULT_BACKLOG: u32 = 128;

pub async fn new_listener<T: ToSocketAddrs>(addr: T, reuse: bool) -> ResultType<TcpListener> {
    if !reuse {
        Ok(TcpListener::bind(addr).await?)
    } else {
        let addr = lookup_host(&addr)
            .await?
            .next()
            .context("could not resolve to any address")?;
        new_socket(addr, true)?
            .listen(DEFAULT_BACKLOG)
            .map_err(anyhow::Error::msg)
    }
}

pub async fn listen_any(port: u16) -> ResultType<TcpListener> {
    if let Ok(mut socket) = TcpSocket::new_v6() {
        #[cfg(unix)]
        {
            // illumos has no support for SO_REUSEPORT
            #[cfg(not(target_os = "illumos"))]
            socket.set_reuseport(true).ok();
            socket.set_reuseaddr(true).ok();
            use std::os::unix::io::{FromRawFd, IntoRawFd};
            let raw_fd = socket.into_raw_fd();
            let sock2 = unsafe { socket2::Socket::from_raw_fd(raw_fd) };
            sock2.set_only_v6(false).ok();
            socket = unsafe { TcpSocket::from_raw_fd(sock2.into_raw_fd()) };
        }
        #[cfg(windows)]
        {
            use std::os::windows::prelude::{FromRawSocket, IntoRawSocket};
            let raw_socket = socket.into_raw_socket();
            let sock2 = unsafe { socket2::Socket::from_raw_socket(raw_socket) };
            sock2.set_only_v6(false).ok();
            socket = unsafe { TcpSocket::from_raw_socket(sock2.into_raw_socket()) };
        }
        if socket
            .bind(SocketAddr::new(IpAddr::V6(Ipv6Addr::UNSPECIFIED), port))
            .is_ok()
        {
            if let Ok(l) = socket.listen(DEFAULT_BACKLOG) {
                return Ok(l);
            }
        }
    }
    Ok(new_socket(
        SocketAddr::new(IpAddr::V4(Ipv4Addr::UNSPECIFIED), port),
        true,
    )?
    .listen(DEFAULT_BACKLOG)?)
}

impl Unpin for DynTcpStream {}

impl AsyncRead for DynTcpStream {
    fn poll_read(
        mut self: Pin<&mut Self>,
        cx: &mut Context<'_>,
        buf: &mut ReadBuf<'_>,
    ) -> Poll<io::Result<()>> {
        AsyncRead::poll_read(Pin::new(&mut self.0), cx, buf)
    }
}

impl AsyncWrite for DynTcpStream {
    fn poll_write(
        mut self: Pin<&mut Self>,
        cx: &mut Context<'_>,
        buf: &[u8],
    ) -> Poll<io::Result<usize>> {
        AsyncWrite::poll_write(Pin::new(&mut self.0), cx, buf)
    }

    fn poll_flush(mut self: Pin<&mut Self>, cx: &mut Context<'_>) -> Poll<io::Result<()>> {
        AsyncWrite::poll_flush(Pin::new(&mut self.0), cx)
    }

    fn poll_shutdown(mut self: Pin<&mut Self>, cx: &mut Context<'_>) -> Poll<io::Result<()>> {
        AsyncWrite::poll_shutdown(Pin::new(&mut self.0), cx)
    }
}

impl<R: AsyncRead + AsyncWrite + Unpin> TcpStreamTrait for R {}

impl Encrypt {
    pub fn new(key: Key) -> Self {
        Self { tx: key, rx: None, sent: 0, received: 0 }
    }

    /// RustDesk KX v1: the controller sent the sealed root (initiator).
    /// The signed offer, including a future peer's larger maximum, is bound
    /// separately from our selected version. Never install the root as a
    /// legacy key on this path.
    pub fn initiator_v1(
        mut root: Key,
        initiator: &[u8],
        responder: &[u8; box_::PUBLICKEYBYTES],
        advertised: u32,
    ) -> ResultType<Self> {
        let pair = (|| -> ResultType<Self> {
            if advertised == 0 || initiator.len() != box_::PUBLICKEYBYTES {
                bail!("invalid peer key exchange parameters");
            }
            let derive = |direction: u8| -> ResultType<Key> {
                let mut mac = Blake2bMac::<U32>::new_from_slice(&root.0)
                    .map_err(|_| anyhow::anyhow!("key derivation failed"))?;
                mac.update(b"rdkx-spl");
                mac.update(&[direction]);
                mac.update(&advertised.to_le_bytes());
                mac.update(&1u32.to_le_bytes());
                mac.update(initiator);
                mac.update(responder);
                let mut bytes = mac.finalize_fixed();
                let result = Key(bytes.into());
                bytes.as_mut_slice().zeroize();
                Ok(result)
            };
            let mut encrypted = Self::new(derive(1)?);
            encrypted.rx = Some(derive(2)?);
            Ok(encrypted)
        })();
        root.0.zeroize();
        pair
    }

    pub fn dec(&mut self, bytes: &mut BytesMut) -> Result<(), Error> {
        // Empty transport keepalives do not consume a message nonce.
        if bytes.is_empty() || (self.rx.is_none() && bytes.len() == 1) {
            return Ok(());
        }
        let next = self.received.checked_add(1)
            .ok_or_else(|| Error::new(ErrorKind::InvalidData, "receive sequence exhausted"))?;
        let nonce = FramedStream::get_nonce(next);
        match secretbox::open(bytes, &nonce, self.rx.as_ref().unwrap_or(&self.tx)) {
            Ok(res) => {
                self.received = next;
                bytes.clear();
                bytes.put_slice(&res);
                Ok(())
            }
            Err(()) => Err(Error::new(ErrorKind::Other, "decryption error")),
        }
    }

    pub fn enc(&mut self, data: &[u8]) -> Result<Vec<u8>, Error> {
        let next = self.sent.checked_add(1)
            .ok_or_else(|| Error::new(ErrorKind::InvalidData, "send sequence exhausted"))?;
        let sealed = secretbox::seal(data, &FramedStream::get_nonce(next), &self.tx);
        if sealed.is_empty() {
            return Err(Error::new(ErrorKind::Other, "encryption failed"));
        }
        self.sent = next;
        Ok(sealed)
    }

    pub fn decode(
        symmetric_data: &[u8],
        their_pk_b: &[u8],
        our_sk_b: &box_::SecretKey,
    ) -> ResultType<Key> {
        if their_pk_b.len() != box_::PUBLICKEYBYTES {
            anyhow::bail!("Handshake failed: pk length {}", their_pk_b.len());
        }
        let nonce = box_::Nonce([0u8; box_::NONCEBYTES]);
        let mut pk_ = [0u8; box_::PUBLICKEYBYTES];
        pk_[..].copy_from_slice(their_pk_b);
        let their_pk_b = box_::PublicKey(pk_);
        let symmetric_key = box_::open(symmetric_data, &nonce, &their_pk_b, &our_sk_b)
            .map_err(|_| anyhow::anyhow!("Handshake failed: box decryption failure"))?;
        if symmetric_key.len() != secretbox::KEYBYTES {
            anyhow::bail!("Handshake failed: invalid secret key length from peer");
        }
        let mut key = [0u8; secretbox::KEYBYTES];
        key[..].copy_from_slice(&symmetric_key);
        Ok(Key(key))
    }
}
