use super::*;
use crate::security_tests::accept_verified_test_handshake;
use tokio::net::TcpListener;

fn sample(host: &str, key: &sign::PublicKey) -> LoginRequestData {
    LoginRequestData {
        api: "https://127.0.0.1:21114/tenant".into(),
        rendezvous: host.into(),
        key: base64::encode(key.0, Variant::Original),
        route: "/api/oidc/auth".into(),
        body: serde_json::json!({
            "op":"GitHub","id":"1234567890","uuid":base64::encode([1; 32],Variant::Original),
            "deviceInfo":{"type":"client","os":"harmonyos","name":"test device"},
            "apiDomain":"https://127.0.0.1:21114/tenant"
        }).to_string(),
    }
}

async fn receive(peer: &mut Stream) -> HttpProxyRequest {
    assert!(peer.is_secured());
    let bytes = peer.next_timeout(2000).await.unwrap().unwrap();
    let incoming = RendezvousMessage::parse_from_bytes(&bytes).unwrap();
    let Some(rendezvous_message::Union::HttpProxyRequest(request)) = incoming.union else {
        panic!("expected an encrypted HTTP request")
    };
    assert!(request.headers.iter().all(|h| ["Accept", "Content-Type"].contains(&h.name.as_str())
        && h.value == "application/json"));
    request
}

#[tokio::test]
async fn official_encrypted_transport_preserves_all_three_http_messages() {
    let (pk, sk) = sign::gen_keypair();
    let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
    let address = listener.local_addr().unwrap().to_string();
    let uuid = base64::encode([1; 32], Variant::Original).replace('=', "%3D");
    let query = format!("/api/oidc/auth-query?code=one%2B%2F%3D%26%23&id=1234567890&uuid={uuid}");
    for path in ["/api/login-options", "/api/oidc/auth", &query] {
        let mut data = sample(&address, &pk);
        data.route = path.into();
        let post = path == "/api/oidc/auth";
        if !post { data.body.clear(); }
        let body = data.body.clone();
        let serve = async {
            let (socket, addr) = listener.accept().await.unwrap();
            let mut peer = Stream::from(socket, addr);
            accept_verified_test_handshake(&mut peer, &sk).await;
            let req = receive(&mut peer).await;
            assert_eq!(req.path, format!("/tenant{path}"));
            assert_eq!(req.method, if post { "POST" } else { "GET" });
            assert_eq!(req.body.as_ref(), body.as_bytes());
            let mut resp = RendezvousMessage::new();
            resp.set_http_proxy_response(HttpProxyResponse {
                status: 200,
                body: br#"{"code":"test","url":"/oauth"}"#.to_vec().into(),
                ..Default::default()
            });
            peer.send(&resp).await.unwrap();
        };
        let (result, _) = tokio::time::timeout(Duration::from_secs(6), async {
            tokio::join!(exchange(data), serve)
        }).await.unwrap();
        let result = result.unwrap();
        assert_eq!(result.status, 200);
        assert_eq!(result.body, r#"{"code":"test","url":"/oauth"}"#);
    }
}

#[tokio::test]
async fn wrong_signature_drops_socket_before_login_request() {
    let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
    let (pk, _) = sign::gen_keypair();
    let (_, other_signer) = sign::gen_keypair();
    let data = sample(&listener.local_addr().unwrap().to_string(), &pk);
    let serve = async {
        let (sock, addr) = listener.accept().await.unwrap();
        let mut peer = Stream::from(sock, addr);
        let (temp, _) = box_::gen_keypair();
        let mut msg = RendezvousMessage::new();
        msg.set_key_exchange(KeyExchange {
            keys: vec![sign::sign(&temp.0, &other_signer).into()],
            ..Default::default()
        });
        peer.send(&msg).await.unwrap();
        assert!(tokio::time::timeout(Duration::from_secs(2), peer.next()).await.unwrap().is_none());
    };
    let (answer, _) = tokio::join!(exchange(data), serve);
    assert_eq!(answer.err(), Some("identity"));
}

#[tokio::test]
async fn stalled_proxy_reply_times_out_and_closes_encrypted_connection() {
    let (pk, sk) = sign::gen_keypair();
    let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
    let data = sample(&listener.local_addr().unwrap().to_string(), &pk);
    let id = 73103;
    assert!(rust_oidc_proxy_reserve(id));
    let serve = async {
        let (sock, addr) = listener.accept().await.unwrap();
        let mut peer = Stream::from(sock, addr);
        accept_verified_test_handshake(&mut peer, &sk).await;
        assert_eq!(receive(&mut peer).await.method, "POST");
        // Simulate a service accepting the request but never returning a response.
        assert!(peer.next().await.is_none());
    };
    let (answer, _) = tokio::time::timeout(TIME_LIMIT + Duration::from_secs(4), async {
        tokio::join!(run(id, data), serve)
    }).await.unwrap();
    rust_oidc_proxy_cancel(id);
    assert_eq!(answer.err(), Some("timeout"));
}

#[tokio::test]
async fn cancellation_stops_queued_and_active_handshake() {
    let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
    let (pk, _) = sign::gen_keypair();
    let address = listener.local_addr().unwrap().to_string();
    let id = 73102;
    assert!(rust_oidc_proxy_reserve(id));
    assert!(!rust_oidc_proxy_reserve(id));
    rust_oidc_proxy_cancel(id);
    assert_eq!(run(id, sample(&address, &pk)).await.err(), Some("cancelled"));
    assert!(rust_oidc_proxy_reserve(id));
    let serve = async {
        let (sock, addr) = listener.accept().await.unwrap();
        let mut peer = Stream::from(sock, addr);
        rust_oidc_proxy_cancel(id);
        assert!(tokio::time::timeout(Duration::from_secs(2), peer.next()).await.unwrap().is_none());
    };
    let (answer, _) = tokio::join!(run(id, sample(&address, &pk)), serve);
    assert_eq!(answer.err(), Some("cancelled"));
}

#[test]
fn proxy_is_not_an_arbitrary_url_or_credential_forwarder() {
    let (pk, _) = sign::gen_keypair();
    for bad in ["admin.rustdesk.com", "elsewhere.test", "127.0.0.1.evil", "127.0.0.1:0",
        "user@127.0.0.1", "ws://127.0.0.1", "127.0.0.1:65536", "127.1"] {
        assert!(endpoint(&sample(bad, &pk)).is_err());
    }
    let mut data = sample("127.0.0.1:443", &pk);
    assert_eq!(endpoint(&data).unwrap(), "127.0.0.1:443");
    data.rendezvous = "[::1]".into();
    data.api = "https://[::1]".into();
    assert_eq!(endpoint(&data).unwrap(), "[::1]:21116");
    data.key = base64::encode([0; 32], Variant::Original);
    assert!(endpoint(&data).is_err());
    let mut data = sample("127.0.0.1", &pk);
    data.body = data.body.replacen('{', r#"{"password":"secret","#, 1);
    assert!(request(&data).is_err());
    data.body.clear();
    for path in ["/api/login", "/api/ab", "/api/login-options?token=xx", "//outside.test/api/oidc/auth",
        "/api/oidc/auth-query?code=x&other=y", "/api/oidc/auth-query?code=oops%0a&id=123456&uuid=x"] {
        data.route = path.into();
        assert!(request(&data).is_err());
    }
}

#[test]
fn proxy_errors_and_oversized_bodies_are_never_returned_as_login_data() {
    let mut resp = HttpProxyResponse::new();
    resp.status = 200;
    resp.error = "secret".into();
    assert_eq!(response(resp.clone()).err(), Some("proxy_error"));
    resp.error.clear();
    resp.status = 500;
    resp.body = b"server-private-bearer".to_vec().into();
    let result = response(resp.clone()).unwrap();
    assert_eq!(result.status, 500);
    assert!(result.body.is_empty());
    resp.status = 200;
    resp.body = vec![0; MAX_BODY + 1].into();
    assert_eq!(response(resp).err(), Some("response_limit"));
}
