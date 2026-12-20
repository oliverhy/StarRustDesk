//! RustDesk IPv4 UDP NAT traversal. One connected socket, one KCP connection,
//! the same bounded, encrypted RustDesk byte stream as for TCP.
use crate::routes::Link;
use hbb_common::{
    anyhow::{bail, Context},
    bytes::BytesMut,
    rand::{rngs::OsRng, RngCore},
    tokio::{
        self,
        io::{AsyncRead, AsyncWrite, ReadBuf},
        net::UdpSocket,
        task::JoinHandle,
        time::{sleep, sleep_until, timeout, Duration, Instant},
    },
    ResultType,
};
use kcp_sys::{endpoint::KcpEndpoint, packet_def::KcpPacketHeader, stream::KcpStream};
use std::{
    io,
    net::{Ipv4Addr, SocketAddrV4},
    pin::Pin,
    task::{Context as Task, Poll},
};

const HEADER: usize = std::mem::size_of::<KcpPacketHeader>();
struct Pump(JoinHandle<()>);
impl Drop for Pump {
    fn drop(&mut self) {
        self.0.abort();
    }
}
struct Session {
    stream: KcpStream,
    _pump: Pump,
    _endpoint: KcpEndpoint,
}
impl AsyncRead for Session {
    fn poll_read(
        mut self: Pin<&mut Self>,
        cx: &mut Task<'_>,
        buf: &mut ReadBuf<'_>,
    ) -> Poll<io::Result<()>> {
        Pin::new(&mut self.stream).poll_read(cx, buf)
    }
}
impl AsyncWrite for Session {
    fn poll_write(
        mut self: Pin<&mut Self>,
        cx: &mut Task<'_>,
        buf: &[u8],
    ) -> Poll<io::Result<usize>> {
        Pin::new(&mut self.stream).poll_write(cx, buf)
    }
    fn poll_flush(mut self: Pin<&mut Self>, cx: &mut Task<'_>) -> Poll<io::Result<()>> {
        Pin::new(&mut self.stream).poll_flush(cx)
    }
    fn poll_shutdown(mut self: Pin<&mut Self>, cx: &mut Task<'_>) -> Poll<io::Result<()>> {
        Pin::new(&mut self.stream).poll_shutdown(cx)
    }
}

// Keep answering probes through the first KCP packet. In particular the
// controller may already have sent its non-repeated SYN before our ACK arrives.
async fn handshake(sock: &UdpSocket, peer: SocketAddrV4) -> ResultType<BytesMut> {
    let mut probe = [0u8; 12];
    probe[..4].copy_from_slice(b"RDP?");
    OsRng.fill_bytes(&mut probe[4..]);
    let deadline = Instant::now() + Duration::from_secs(3);
    let mut next = Instant::now();
    let mut delay = 20;
    let mut buf = [0u8; 1501];
    let mut answered = 0;
    loop {
        tokio::select! {
            biased;
            _=sleep_until(deadline)=>bail!("UDP rendezvous timed out"),
            _=sleep_until(next)=>{
                let _=sock.send(&probe).await;
                next=Instant::now()+Duration::from_millis(delay);
                delay=200.min(delay*3/2);
            }
            recv=sock.recv_from(&mut buf)=>{
                let Ok((n,from))=recv else {sleep(Duration::from_millis(10)).await;continue;};
                if from!=peer.into() {continue;}
                if n==12 && &buf[..4]==b"RDP?" && answered<64 {
                    buf[3]=b'!';
                    let _=sock.send(&buf[..12]).await;
                    answered+=1;
                }else if (HEADER..=1500).contains(&n) && !(n==12 && &buf[..4]==b"RDP!"){
                    return Ok(BytesMut::from(&buf[..n]));
                }
            }
        }
    }
}

pub async fn open(
    local: Ipv4Addr,
    broker: SocketAddrV4,
    peer: SocketAddrV4,
    report: Vec<u8>,
) -> ResultType<Link> {
    let sock = UdpSocket::bind((local, 0)).await?;
    // hbbs must observe the source port used for all probes and packets.
    for i in 0..3 {
        if i > 0 {
            sleep(Duration::from_millis(12)).await;
        }
        sock.send_to(&report, broker).await?;
    }
    sock.connect(peer).await?;
    let first = handshake(&sock, peer).await?;
    accept(sock, peer, first).await
}

async fn accept(sock: UdpSocket, peer: SocketAddrV4, first: BytesMut) -> ResultType<Link> {
    let mut ep = KcpEndpoint::new();
    ep.run().await;
    let input = ep.input_sender();
    let mut output = ep.output_receiver().context("missing KCP output")?;
    input
        .send(first.into())
        .await
        .map_err(|_| hbb_common::anyhow::anyhow!("KCP stopped"))?;
    let pump = Pump(tokio::spawn(async move {
        let mut buf = [0u8; 1501];
        loop {
            tokio::select! {
                data=output.recv()=>{
                    let Some(data)=data else {break;};
                    if sock.send(&data.inner()).await.is_err(){break;}
                }
                recv=sock.recv_from(&mut buf)=>{
                    let Ok((n,from))=recv else {break;};
                    if from!=peer.into() || !(HEADER..=1500).contains(&n){continue;}
                    if input.try_send(BytesMut::from(&buf[..n]).into()).is_err(){break;}
                }
            }
        }
    }));
    let id = timeout(Duration::from_secs(3), ep.accept()).await??;
    let stream = KcpStream::new(&ep, id).context("KCP stream unavailable")?;
    Ok(Box::new(Session {
        stream,
        _pump: pump,
        _endpoint: ep,
    }))
}
