//! Dedicated encrypted file session. Remote paths are virtual names, never
//! host directories. Exported files are the handles returned by the PC picker.
use super::*;
use hbb_common::{
    fs as wire,
    message_proto::{
        file_action, file_response, file_transfer_send_confirm_request as confirm,
        file_transfer_send_request, FileEntry, FileResponse, FileTransferBlock, FileTransferDigest,
        FileTransferReceiveRequest, FileTransferSendConfirmRequest, FileType,
    },
};
use std::{
    collections::BTreeMap,
    fs::{self, File, OpenOptions},
    io::{Read, Seek, SeekFrom, Write},
    path::{Path, PathBuf},
    time::UNIX_EPOCH,
};

#[cfg(test)]
#[path = "exchange_tests.rs"]
mod tests;

const BLOCK: usize = 128 * 1024;
const FRAME: usize = BLOCK + 4096;
const MAX_JOBS: usize = 16;
pub const MAX_ITEMS: usize = 128;
const GENERIC_ERROR: &str = "File not shared, invalid or already exists";
const ROOT: &str = "/";

pub(super) fn safe_name(s: &str) -> bool {
    !s.is_empty() && s.len() <= 240 && !s.starts_with('.') &&
        !s.ends_with('.') && s.trim() == s &&
        !s.chars().any(|c| c.is_control() || "/\\:*?\"<>|".contains(c) ||
            matches!(c, '\u{202a}'..='\u{202e}' | '\u{2066}'..='\u{2069}')) &&
        !matches!(s.split('.').next().unwrap_or("").to_ascii_uppercase().as_str(),
            "CON" | "PRN" | "AUX" | "NUL" | "COM1" | "COM2" | "COM3" | "COM4" | "COM5" | "COM6" |
            "COM7" | "COM8" | "COM9" | "LPT1" | "LPT2" | "LPT3" | "LPT4" | "LPT5" | "LPT6" |
            "LPT7" | "LPT8" | "LPT9")
}

fn leaf(path: &str) -> ResultType<&str> {
    let name = path.strip_prefix('/').unwrap_or(path);
    ensure!(safe_name(name), "unsafe name");
    Ok(name)
}

struct Export {
    file: File,
    entry: FileEntry,
}

pub(super) struct Grant {
    exports: BTreeMap<String, Export>,
    inbox: Option<PathBuf>,
    quota: u64,
    remaining: usize,
}

impl Grant {
    pub fn new(root: &Path, quota: u64, selected: Vec<(String, File)>) -> ResultType<Self> {
        ensure!(selected.len() <= MAX_ITEMS && (!selected.is_empty() || quota > 0), "empty grant");
        let mut exports = BTreeMap::new();
        for (name, file) in selected {
            ensure!(safe_name(&name) && !exports.contains_key(&name), "invalid selection");
            let meta = file.metadata()?;
            ensure!(meta.is_file(), "expected ordinary file");
            let entry = FileEntry {
                name: name.clone(), size: meta.len(), entry_type: FileType::File.into(),
                modified_time: meta.modified().ok().and_then(|t| t.duration_since(UNIX_EPOCH).ok())
                    .map_or(0, |d| d.as_secs()),
                ..Default::default()
            };
            exports.insert(name, Export { file, entry });
        }
        let mut remaining = MAX_ITEMS;
        let inbox = if quota > 0 {
            ensure!(root.is_absolute() && fs::symlink_metadata(root)?.is_dir(), "invalid sandbox");
            let dir = root.join("pc-inbox");
            if let Err(err) = fs::create_dir(&dir) {
                ensure!(err.kind() == std::io::ErrorKind::AlreadyExists &&
                    fs::symlink_metadata(&dir)?.is_dir(), "unsafe inbox");
            }
            // A killed transfer may leave staging entries. Apply the item
            // limit to published names, not to the first N directory entries.
            // Never unlink another live session's staging file here.
            for file in fs::read_dir(&dir)? {
                let item = file?;
                if !item.file_name().to_string_lossy().starts_with('.') {
                    remaining -= 1;
                    if remaining == 0 { break; }
                }
            }
            Some(dir)
        } else { None };
        Ok(Self { exports, inbox, quota, remaining })
    }
    fn listing(&self) -> Message {
        wire::new_dir(0, ROOT.into(), self.exports.values().map(|e| e.entry.clone()).collect())
    }
}

struct Upload {
    // The temporary file is never in the visible list. Publish only a
    // complete regular file, with a no-replace operation in this sandbox.
    temp: PathBuf,
    dest: PathBuf,
    file: Option<File>,
    expected: u64,
    received: u64,
    confirmed: bool,
    eof: bool,
}

impl Drop for Upload {
    fn drop(&mut self) {
        drop(self.file.take());
        let _ = fs::remove_file(&self.temp);
    }
}

impl Upload {
    fn new(grant: &mut Grant, req: &FileTransferReceiveRequest) -> ResultType<Self> {
        let root = grant.inbox.as_ref().context("disabled")?;
        ensure!(req.id > 0 && req.file_num == 0 && req.files.len() == 1 && grant.remaining > 0, "invalid job");
        let entry = &req.files[0];
        ensure!(entry.entry_type.enum_value() == Ok(FileType::File) && !entry.is_hidden &&
            entry.size == req.total_size && entry.size <= grant.quota, "invalid length");
        let name = if entry.name.is_empty() { leaf(&req.path)? } else {
            ensure!(matches!(req.path.as_str(), "" | "/") && safe_name(&entry.name), "outside inbox");
            entry.name.as_str()
        };
        let dest = root.join(name);
        ensure!(matches!(fs::symlink_metadata(&dest), Err(e) if e.kind() == std::io::ErrorKind::NotFound),
            "destination exists");
        let temp = root.join(format!(".receiving-{:032x}", OsRng.gen::<u128>()));
        let file = OpenOptions::new().write(true).create_new(true).open(&temp)?;
        grant.quota -= entry.size;
        grant.remaining -= 1;
        Ok(Self { temp, dest, file: Some(file), expected: entry.size, received: 0, confirmed: false, eof: false })
    }

    fn write(&mut self, b: FileTransferBlock) -> ResultType<()> {
        ensure!(self.confirmed && !self.eof && b.file_num == 0 && b.blk_id == 0, "out of order");
        if b.data.is_empty() {
            ensure!(!b.compressed && self.received == self.expected, "missing data");
            self.eof = true;
            return Ok(());
        }
        let bytes = media::unpack(&b.data, b.compressed, BLOCK).context("bad block")?;
        ensure!(!bytes.is_empty() && (bytes.len() as u64) <= self.expected - self.received, "length mismatch");
        self.file.as_mut().context("not open")?.write_all(&bytes)?;
        self.received += bytes.len() as u64;
        Ok(())
    }
    fn publish(mut self, live: impl Fn() -> bool) -> ResultType<()> {
        ensure!(self.confirmed && self.eof && self.expected == self.received, "incomplete");
        let file = self.file.take().context("not open")?;
        file.sync_all()?;
        drop(file);
        ensure!(live(), "session closed");
        fs::hard_link(&self.temp, &self.dest)?;
        Ok(())
    }
}

enum Job {
    Upload(Upload),
    Download { name: String, offset: u64, ready: bool, eof: bool },
}

#[derive(Default)]
pub(super) struct Stats {
    pub uploads: AtomicU64,
    pub downloads: AtomicU64,
    pub bytes: AtomicU64,
    pub denied: AtomicU64,
}

struct Session<'a> {
    grant: Grant,
    jobs: BTreeMap<i32, Job>,
    stats: &'a Stats,
}

fn digest(id: i32, e: &FileEntry) -> Message {
    let mut response = FileResponse::new();
    response.set_digest(FileTransferDigest {
        id, last_modified: e.modified_time, file_size: e.size, ..Default::default()
    });
    let mut m = Message::new();
    m.set_file_response(response);
    m
}

impl Session<'_> {
    fn reject(&mut self, id: i32) -> Message {
        self.jobs.remove(&id);
        self.stats.denied.fetch_add(1, Ordering::Relaxed);
        wire::new_error(id, GENERIC_ERROR, 0)
    }
    fn ready(&self) -> Option<i32> {
        self.jobs.iter().find_map(|(id, job)| matches!(job, Job::Download { ready: true, .. }).then_some(*id))
    }
    fn send_block(&mut self, id: i32) -> ResultType<Message> {
        let Some(Job::Download { name, offset, ready: true, eof }) = self.jobs.get_mut(&id) else {
            bail!("job not confirmed")
        };
        if *eof {
            self.jobs.remove(&id);
            self.stats.downloads.fetch_add(1, Ordering::Relaxed);
            return Ok(wire::new_done(id, 1));
        }
        let item = self.grant.exports.get_mut(name).context("not granted")?;
        let size = item.entry.size;
        ensure!(item.file.metadata()?.len() == size && *offset <= size, "changed size");
        let mut data = vec![0; (size - *offset).min(BLOCK as u64) as usize];
        if data.is_empty() {
            *eof = true;
        } else {
            item.file.seek(SeekFrom::Start(*offset))?;
            item.file.read_exact(&mut data)?;
            *offset += data.len() as u64;
            self.stats.bytes.fetch_add(data.len() as u64, Ordering::Relaxed);
        }
        let compressed = hbb_common::compress::compress(&data);
        let use_compression = !compressed.is_empty() && compressed.len() < data.len();
        Ok(wire::new_block(FileTransferBlock {
            id, compressed: use_compression, data: if use_compression { compressed } else { data }.into(),
            ..Default::default()
        }))
    }

    fn action(&mut self, action: file_action::Union) -> Vec<Message> {
        use file_action::Union::*;
        match action {
            ReadDir(r) if matches!(r.path.as_str(), "" | "/") => vec![self.grant.listing()],
            Cancel(r) => { self.jobs.remove(&r.id); vec![] }
            Send(r) => {
                let id = r.id;
                if id > 0 && !self.jobs.contains_key(&id) && self.jobs.len() < MAX_JOBS && r.file_num == 0 &&
                    r.file_type.enum_value() == Ok(file_transfer_send_request::FileType::Generic) {
                    if let Some(item) = leaf(&r.path).ok().and_then(|name| self.grant.exports.get(name)) {
                        let mut entry = item.entry.clone();
                        self.jobs.insert(id, Job::Download {
                            name: entry.name.clone(), offset: 0, ready: false, eof: false,
                        });
                        // Official single-file jobs carry the name in the path.
                        entry.name.clear();
                        return vec![wire::new_dir(id, r.path, vec![entry.clone()]), digest(id, &entry)];
                    }
                }
                vec![self.reject(id)]
            }
            Receive(r) => {
                if !self.jobs.contains_key(&r.id) && self.jobs.len() < MAX_JOBS {
                    if let Ok(up) = Upload::new(&mut self.grant, &r) {
                        self.jobs.insert(r.id, Job::Upload(up));
                        return vec![];
                    }
                }
                vec![self.reject(r.id)]
            }
            SendConfirm(r) => {
                if r.file_num == 0 {
                    if let Some(Job::Download { ready, .. }) = self.jobs.get_mut(&r.id) {
                        if !*ready {
                            match r.union {
                                Some(confirm::Union::OffsetBlk(0)) => { *ready = true; return vec![]; }
                                Some(confirm::Union::Skip(true)) => {
                                    self.jobs.remove(&r.id);
                                    return vec![wire::new_done(r.id, 1)];
                                }
                                _ => (),
                            }
                        }
                    }
                }
                vec![self.reject(r.id)]
            }
            // Never modify, delete or recursively enumerate local directories.
            Create(r) => vec![self.reject(r.id)],
            RemoveDir(r) => vec![self.reject(r.id)],
            RemoveFile(r) => vec![self.reject(r.id)],
            AllFiles(r) => vec![self.reject(r.id)],
            Rename(r) => vec![self.reject(r.id)],
            _ => vec![self.reject(0)],
        }
    }

    fn response(&mut self, response: file_response::Union, live: impl Fn() -> bool) -> Option<Message> {
        use file_response::Union::*;
        match response {
            Digest(d) => {
                if let Some(Job::Upload(up)) = self.jobs.get_mut(&d.id) {
                    if !up.confirmed && !d.is_upload && d.file_num == 0 && d.file_size == up.expected &&
                        !d.is_resume && d.transferred_size == 0 {
                        up.confirmed = true;
                        return Some(wire::new_send_confirm(FileTransferSendConfirmRequest {
                            id: d.id, union: Some(confirm::Union::OffsetBlk(0)), ..Default::default()
                        }));
                    }
                }
                Some(self.reject(d.id))
            }
            Block(b) => {
                let id = b.id;
                if let Some(Job::Upload(up)) = self.jobs.get_mut(&id) {
                    let before = up.received;
                    if up.write(b).is_ok() {
                        self.stats.bytes.fetch_add(up.received - before, Ordering::Relaxed);
                        return None;
                    }
                }
                Some(self.reject(id))
            }
            Done(d) => {
                if let Some(Job::Upload(up)) = self.jobs.remove(&d.id) {
                    if matches!(d.file_num, 0 | 1) && up.publish(live).is_ok() {
                        self.stats.uploads.fetch_add(1, Ordering::Relaxed);
                        return Some(wire::new_done(d.id, d.file_num));
                    }
                }
                Some(self.reject(d.id))
            }
            Error(e) => { self.jobs.remove(&e.id); None }
            _ => Some(self.reject(0)),
        }
    }
}

impl<S: TcpStreamTrait> Pending<S> {
    pub(super) async fn serve_files(mut self, grant: Grant, stats: &Stats, live: impl Fn() -> bool) -> ResultType<()> {
        ensure!(self.files && !self.view_only && self.standby.is_none() && self.enrollment.is_none() &&
            Instant::now() < self.until && live(), "invalid file consent");
        let end = self.duration.map(|d| Instant::now() + d);
        within_session(end, async {
            let mut session = Session { grant, jobs: BTreeMap::new(), stats };
            self.channel.wire.codec_mut().set_max_packet_length(FRAME);
            let mut response = LoginResponse::new();
            response.set_peer_info(PeerInfo {
                username: "HarmonyOS PC".into(), hostname: "芝麻远控 · 文件交换".into(),
                platform: "HarmonyOS".into(), version: crate::HOST_VERSION.into(),
                ..Default::default()
            });
            let mut login = Message::new();
            login.set_login_response(response);
            self.channel.send(login, CONTROL_CAP).await?;
            self.channel.send(session.grant.listing(), FRAME).await?;
            let mut watch = Liveness::default();
            let mut heartbeat = interval(LIVENESS_PROBE);
            heartbeat.set_missed_tick_behavior(MissedTickBehavior::Skip);
            loop {
                ensure!(live(), "revoked");
                let ready = session.ready();
                let messages = select! {
                    _ = heartbeat.tick() => {
                        let now = Instant::now();
                        ensure!(!watch.expired(now), "file connection lost");
                        if let Some(test) = watch.probe(now) {
                            let mut m = Message::new();
                            m.set_test_delay(test);
                            vec![m]
                        } else { vec![] }
                    }
                    _ = hbb_common::tokio::task::yield_now(), if ready.is_some() => {
                        let id = ready.context("job")?;
                        vec![session.send_block(id).unwrap_or_else(|_| session.reject(id))]
                    }
                    input = self.channel.read() => {
                        ensure!(live(), "revoked");
                        match input?.union {
                            Some(message::Union::TestDelay(d)) if d.from_client => {
                                let mut m = Message::new();
                                m.set_test_delay(d);
                                vec![m]
                            }
                            Some(message::Union::TestDelay(d)) => { watch.reply(&d); vec![] }
                            Some(message::Union::Misc(m)) if m.has_close_reason() => return Ok(()),
                            Some(message::Union::FileAction(f)) => session.action(f.union.context("no action")?),
                            Some(message::Union::FileResponse(f)) =>
                                session.response(f.union.context("no response")?, || live() &&
                                    end.is_none_or(|until| Instant::now() < until)).into_iter().collect(),
                            _ => vec![],
                        }
                    }
                };
                for message in messages {
                    ensure!(live(), "revoked");
                    self.channel.send(message, FRAME).await?;
                }
            }
        }).await?
    }
}
