use super::*;
use hbb_common::tokio;
use hbb_common::message_proto::{FileTransferDone, FileTransferSendRequest, FileTransferCancel};

struct Scratch(PathBuf);
impl Scratch {
    fn new() -> Self {
        let root = std::env::temp_dir().join(format!("sesame-pc-test-{:032x}", OsRng.gen::<u128>()));
        fs::create_dir(&root).unwrap();
        Self(root)
    }
    fn inbox(&self) -> PathBuf { self.0.join("pc-inbox") }
    fn session<'a>(&self, stats: &'a Stats, quota: u64) -> Session<'a> {
        Session { grant: Grant::new(&self.0, quota, vec![]).unwrap(), jobs: BTreeMap::new(), stats }
    }
}

impl Drop for Scratch {
    fn drop(&mut self) {
        // Only the newly created random directory, never a configured user path.
        fs::remove_dir_all(&self.0).unwrap();
    }
}

fn request(path: &str, size: u64) -> FileTransferReceiveRequest {
    FileTransferReceiveRequest {
        id: 1, path: path.into(), total_size: size, files: vec![FileEntry {
            entry_type: FileType::File.into(), size, ..Default::default()
        }], ..Default::default()
    }
}
fn block(data: Vec<u8>, compressed: bool) -> file_response::Union {
    file_response::Union::Block(FileTransferBlock {
        id: 1, data: data.into(), compressed, ..Default::default()
    })
}
fn start(session: &mut Session<'_>, name: &str, size: u64) {
    assert!(session.action(file_action::Union::Receive(request(name, size))).is_empty());
    let confirm = session.response(file_response::Union::Digest(FileTransferDigest {
        id: 1, file_size: size, ..Default::default()
    }), || true).unwrap();
    assert!(confirm.file_action().has_send_confirm());
}
fn done() -> file_response::Union {
    file_response::Union::Done(FileTransferDone { id: 1, file_num: 1, ..Default::default() })
}

#[test]
fn compressed_upload_requires_complete_file_and_live_consent() {
    let root = Scratch::new();
    let stats = Stats::default();
    let plain = vec![b'X'; BLOCK];
    let mut s = root.session(&stats, 3 * BLOCK as u64);
    let dest = root.inbox().join("测试.txt");
    for live in [false,true] {
        start(&mut s, "/测试.txt", BLOCK as u64);
        assert!(s.response(block(zstd::bulk::compress(&plain, 1).unwrap(), true), || true).is_none());
        assert!(s.response(block(vec![], false), || true).is_none());
        assert!(!dest.exists());
        let ack = s.response(done(), || live).unwrap();
        assert_eq!(ack.file_response().has_done(), live);
        assert_eq!(dest.exists(), live);
    }
    assert_eq!(fs::read(dest).unwrap(), plain);
    assert_eq!(stats.uploads.load(Ordering::Relaxed), 1);
    assert_eq!(fs::read_dir(root.inbox()).unwrap().count(), 1);
    assert!(Upload::new(&mut s.grant, &request("/测试.txt",0)).is_err());
    start(&mut s, "/empty", 0);
    assert!(s.response(block(vec![], false), || true).is_none());
    assert!(s.response(done(), || true).unwrap().file_response().has_done());
    assert_eq!(fs::metadata(root.inbox().join("empty")).unwrap().len(), 0);
}

#[test]
fn incomplete_transfers_do_not_hide_full_inbox_or_change_published_files() {
    let tmp = Scratch::new();
    fs::create_dir(tmp.inbox()).unwrap();
    let staging = tmp.inbox().join(".receiving-00112233445566778899aabbccddeeff");
    fs::write(&staging, b"unpublished").unwrap();
    for n in 0..MAX_ITEMS {
        fs::write(tmp.inbox().join(format!("published-{n}")), b"saved").unwrap();
    }
    let mut grant = Grant::new(&tmp.0, 1024, vec![]).unwrap();
    assert_eq!(grant.remaining, 0);
    assert!(Upload::new(&mut grant, &request("/extra", 1)).is_err());
    assert_eq!(fs::read(staging).unwrap(), b"unpublished");
    assert_eq!(fs::read(tmp.inbox().join("published-0")).unwrap(), b"saved");
    fs::remove_file(tmp.inbox().join("published-1")).unwrap();
    assert_eq!(Grant::new(&tmp.0, 1024, vec![]).unwrap().remaining, 1);
}

#[test]
fn file_paths_quota_missing_digest_cancel_and_oversize_are_denied() {
    let root = Scratch::new();
    let stats = Stats::default();
    let mut s = root.session(&stats, 100);
    for name in ["", "/", "//x", "/..", "../parent", ".hidden", "/x/y", "x\\y", "x:y", "Nul.txt", "COM2", "a.", "b ", "x\0"] {
        assert!(Upload::new(&mut s.grant, &request(name, 1)).is_err());
    }
    assert!(Upload::new(&mut s.grant, &request("too-big", 101)).is_err());
    assert!(s.action(file_action::Union::Receive(request("/incomplete",5))).is_empty());
    assert!(s.response(block(vec![1;5], false), || true).unwrap().file_response().has_error());
    start(&mut s,"/compressed",5);
    let bomb = zstd::bulk::compress(&vec![1;BLOCK+1],1).unwrap();
    assert!(s.response(block(bomb,true), || true).unwrap().file_response().has_error());
    start(&mut s,"/short",5);
    assert!(s.response(done(), || true).unwrap().file_response().has_error());
    start(&mut s,"/cancel",5);
    s.action(file_action::Union::Cancel(FileTransferCancel { id:1, ..Default::default() }));
    start(&mut s,"/racing",0);
    s.response(block(vec![],false), || true);
    let other = root.inbox().join("racing");
    fs::write(&other, b"existing").unwrap();
    assert!(s.response(done(), || true).unwrap().file_response().has_error());
    assert_eq!(fs::read(other).unwrap(), b"existing");
    start(&mut s,"/unfinished",2);
    drop(s);
    assert_eq!(fs::read_dir(root.inbox()).unwrap().count(),1);
}

// Exercise the vendored RustDesk TransferJob in both roles rather than
// constructing optimistic block boundaries by hand. No network or user files.
#[tokio::test]
async fn rustdesk_file_jobs_round_trip_zero_exact_and_partial_blocks() {
    use wire::{DataSource, JobType, TransferJob};
    for len in [0, BLOCK, 2 * BLOCK + 17] {
        let tmp = Scratch::new();
        let stats = Stats::default();
        let src = tmp.0.join("local.txt");
        let dst = tmp.0.join("received.txt");
        let data: Vec<_> = (0..len).map(|n| (n % 251) as u8).collect();
        fs::write(&src, &data).unwrap();
        let grant = Grant::new(&tmp.0, 4 * BLOCK as u64,
            vec![("测试.txt".into(), File::open(&src).unwrap())]).unwrap();
        let mut host = Session { grant, jobs: BTreeMap::new(), stats: &stats };
        let mut up = TransferJob::new_read(7, JobType::Generic, "/uploaded.txt".into(),
            DataSource::FilePath(src), 0, false, false, true).unwrap();
        let receive = wire::new_receive(7, "/uploaded.txt".into(), 0, up.files().clone(), up.total_size());
        assert!(host.action(receive.file_action().union.clone().unwrap()).is_empty());
        let (last_modified, file_size) = up.init_data_stream_for_cm().await.unwrap().unwrap();
        let response = host.response(file_response::Union::Digest(FileTransferDigest {
            id: 7, last_modified, file_size, ..Default::default()
        }), || true).unwrap();
        assert!(response.file_action().has_send_confirm());
        up.confirm(response.file_action().send_confirm()).await;
        while let Some(block) = up.read().await.unwrap() {
            assert!(host.response(file_response::Union::Block(block), || true).is_none());
        }
        let done = wire::new_done(7, up.file_num());
        let ack = host.response(done.file_response().union.clone().unwrap(), || true).unwrap();
        assert!(ack.file_response().has_done());
        assert_eq!(fs::read(tmp.inbox().join("uploaded.txt")).unwrap(), data);

        let send = wire::new_send(8, JobType::Generic, "/测试.txt".into(), 0, false);
        let response = host.action(send.file_action().union.clone().unwrap());
        let mut down = TransferJob::new_write(8, JobType::Generic, "/测试.txt".into(),
            DataSource::FilePath(dst.clone()), 0, false, true, true);
        down.set_files(response[0].file_response().dir().entries.clone()).unwrap();
        let info = response[1].file_response().digest();
        down.set_digest(info.file_size, info.last_modified);
        let confirm = wire::new_send_confirm(FileTransferSendConfirmRequest {
            id: 8, union: Some(confirm::Union::OffsetBlk(0)), ..Default::default()
        });
        assert!(host.action(confirm.file_action().union.clone().unwrap()).is_empty());
        loop {
            let msg = host.send_block(8).unwrap();
            if msg.file_response().has_done() { break; }
            down.write(msg.file_response().block().clone()).await.unwrap();
        }
        // Match the PC client's completion barrier before synchronous verification.
        down.flush_download().await.unwrap();
        down.modify_time();
        drop(down);
        assert_eq!(fs::read(dst).unwrap(), data);
        assert_eq!(stats.bytes.load(Ordering::Relaxed), (2 * len) as u64);
        assert!(host.jobs.is_empty());
    }
}

#[test]
fn selected_handle_only_and_exact_multiblock_download() {
    let root = Scratch::new();
    let stats = Stats::default();
    let content = vec![17u8; BLOCK + 124];
    let src = root.0.join("local-name.dat");
    fs::write(&src, &content).unwrap();
    let grant = Grant::new(&root.0, 0, vec![("visible.dat".into(), File::open(&src).unwrap())]).unwrap();
    assert!(!root.inbox().exists());
    let mut s = Session { grant, jobs: BTreeMap::new(), stats: &stats };
    let send = |p: &str| file_action::Union::Send(FileTransferSendRequest {
        id: 2, path: p.into(), ..Default::default()
    });
    for p in ["/local-name.dat", "/../local-name.dat", "/private"] {
        assert!(s.action(send(p))[0].file_response().has_error());
    }
    assert!(s.action(file_action::Union::Receive(request("blocked",0)))[0].file_response().has_error());
    let response = s.action(send("/visible.dat"));
    assert_eq!(response.len(),2);
    assert!(response[0].file_response().dir().entries[0].name.is_empty());
    assert_eq!(response[1].file_response().digest().file_size, content.len() as u64);
    assert!(s.ready().is_none() && s.send_block(2).is_err());
    s.action(file_action::Union::SendConfirm(FileTransferSendConfirmRequest {
        id:2, union:Some(confirm::Union::OffsetBlk(0)), ..Default::default()
    }));
    assert_eq!(s.ready(),Some(2));
    let mut got = vec![];
    for _ in 0..2 {
        let msg = s.send_block(2).unwrap();
        let b = msg.file_response().block();
        got.extend(media::unpack(&b.data, b.compressed, BLOCK).unwrap());
    }
    assert_eq!(got,content);
    assert!(s.send_block(2).unwrap().file_response().block().data.is_empty());
    assert!(s.send_block(2).unwrap().file_response().has_done());
    assert_eq!(s.ready(),None);
    assert_eq!(stats.downloads.load(Ordering::Relaxed),1);
}
