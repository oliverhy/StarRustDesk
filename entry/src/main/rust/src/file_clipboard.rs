//! RustDesk Cliprdr interoperability. File data is streamed only after an
//! authorized paste, and a peer's manifest never names an existing local source.
mod paths;

use hbb_common::message_proto::{
    cliprdr::Union, Cliprdr, CliprdrFileContentsRequest, CliprdrFileContentsResponse,
    CliprdrFormat, CliprdrMonitorReady, CliprdrServerFormatDataRequest,
    CliprdrServerFormatDataResponse, CliprdrServerFormatList, CliprdrServerFormatListResponse,
};
use serde::Serialize;
use std::{
    collections::{hash_map::Entry, HashMap},
    fs::{self, File, OpenOptions},
    io::{Read, Seek, SeekFrom, Write},
    path::{Path, PathBuf},
    sync::{
        atomic::{AtomicBool, Ordering},
        Arc,
    },
    time::{Duration, Instant},
};

const DESCRIPTOR_NAME: &str = "FileGroupDescriptorW";
const CONTENTS_NAME: &str = "FileContents";
const DESCRIPTOR_ID: i32 = 49334;
const CONTENTS_ID: i32 = 49267;
const DESCRIPTOR_BYTES: usize = 592;
// Windows RustDesk bounds the descriptor array, not the sum of file sizes.
const MAX_ENTRIES: usize = 16_384;
// HarmonyOS pasteboard's MAX_RECORD_NUM applies to top-level URIs, not children.
pub const MAX_ROOTS: usize = 512;
const MAX_READ: usize = 16 * 1024 * 1024;
const PULL_BLOCK: u64 = 4 * 1024 * 1024;
const DISK_RESERVE: u64 = 64 * 1024 * 1024;
const DIRECTORY_ENTRY_RESERVE: u64 = 4096;
const OFFER_IDLE: Duration = Duration::from_secs(180);
const IO_TIMEOUT: Duration = Duration::from_secs(15);
const FLAG_ATTRIBUTES: u32 = 0x04;
const FLAG_SIZE: u32 = 0x40;
const ATTR_DIRECTORY: u32 = 0x10;
const ATTR_REGULAR: u32 = 0x80;
const ATTR_REPARSE_POINT: u32 = 0x400;
const REQUEST_SIZE: i32 = 1;
const REQUEST_RANGE: i32 = 2;
const OK: i32 = 1;
const FAIL: i32 = 2;

#[derive(Clone, Debug, PartialEq, Eq)]
struct Descriptor {
    // Canonical, validated relative path. Only wire encoding changes separators.
    name: String,
    kind: EntryKind,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum EntryKind {
    Directory,
    File(Option<u64>),
}

impl EntryKind {
    fn size(self) -> Option<u64> {
        match self {
            Self::Directory => Some(0),
            Self::File(bytes) => bytes,
        }
    }
}

struct Layout {
    dirs: Vec<String>,
    roots: Vec<String>,
    count: usize,
}

pub struct Source {
    pub file: File,
    pub name: String,
}

enum SourceFile {
    Handle(File, paths::FileStamp),
    #[cfg(unix)]
    Descendant {
        root: Arc<File>,
        relative: String,
        stamp: paths::FileStamp,
    },
}

impl SourceFile {
    fn read_at(&self, offset: u64, length: usize) -> Option<Vec<u8>> {
        let (mut file, stamp) = match self {
            Self::Handle(file, stamp) => (file.try_clone().ok()?, *stamp),
            #[cfg(unix)]
            Self::Descendant {
                root,
                relative,
                stamp,
            } => (paths::open_tree_file(root, relative).ok()?, *stamp),
        };
        if !stamp.matches(&file) {
            return None;
        }
        let mut data = vec![0; length];
        file.seek(SeekFrom::Start(offset)).ok()?;
        file.read_exact(&mut data).ok()?;
        stamp.matches(&file).then_some(data)
    }
}

struct OfferedEntry {
    descriptor: Descriptor,
    file: Option<SourceFile>,
}

pub struct PreparedOffer {
    files: Vec<OfferedEntry>,
    manifest: Vec<u8>,
    total: u64,
}

struct Offer {
    files: Vec<OfferedEntry>,
    served_up_to: Vec<u64>,
    manifest: Vec<u8>,
    manifest_id: i32,
    announced_manifest: bool,
    confirmed: bool,
    expires: Instant,
    budget: u64,
}

impl Offer {
    fn served(&self) -> bool {
        self.announced_manifest
            && self
                .served_up_to
                .iter()
                .zip(&self.files)
                .all(|(offset, entry)| Some(*offset) == entry.descriptor.kind.size())
    }
}

// Only this instance can clean up its own freshly created sandbox directory.
struct Bundle {
    dir: PathBuf,
    paths: Vec<PathBuf>,
    folders: Vec<PathBuf>,
    total: u64,
}

impl Drop for Bundle {
    fn drop(&mut self) {
        let _ = fs::remove_dir_all(&self.dir);
    }
}

struct Pull {
    bundle: Bundle,
    entries: Vec<Descriptor>,
    layout: Option<Layout>,
    waiting_manifest: bool,
    manifest_id: i32,
    next_size_probe: usize,
    disk_checked: bool,
    index: usize,
    offset: u64,
    received: u64,
    total: u64,
    file: Option<File>,
    request: Option<Contents>,
    deadline: Instant,
}

#[derive(Clone, Copy)]
enum Contents {
    Size { stream: i32, index: usize },
    Range { stream: i32, length: usize },
}

impl Contents {
    fn stream(self) -> i32 {
        match self {
            Self::Size { stream, .. } | Self::Range { stream, .. } => stream,
        }
    }
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Status {
    session: u64,
    pub text_blocked: bool,
    pub text_revision: u32,
    supported: bool,
    enabled: bool,
    remote_offer: bool,
    outgoing: &'static str,
    phase: &'static str,
    received: u64,
    total: u64,
    paths: Vec<String>,
    folders: Vec<String>,
}

#[derive(Default)]
pub struct State {
    session: u64,
    capable: bool,
    denied_file: bool,
    denied_clipboard: bool,
    text_revision: u32,
    expect_list_ack: bool,
    enabled: bool,
    preparing_offer: Option<Arc<AtomicBool>>,
    offer: Option<Offer>,
    outgoing: &'static str,
    waiting_list_ack: bool,
    remote_format: Option<i32>,
    ignore_next_manifest: bool,
    pull: Option<Pull>,
    ready: Option<Bundle>,
    phase: &'static str,
    stream_id: i32,
}

fn message(union: Union) -> Cliprdr {
    Cliprdr {
        union: Some(union),
        ..Default::default()
    }
}

fn component_ok(name: &str) -> bool {
    if name.is_empty()
        || name == "."
        || name == ".."
        || name.ends_with([' ', '.'])
        || name.starts_with(' ')
        || name.len() > 255
        || name
            .chars()
            .any(|c| c.is_control() || "\\/:*?\"<>|".contains(c))
    {
        return false;
    }
    let stem = name
        .split('.')
        .next()
        .unwrap_or_default()
        .trim_end()
        .to_ascii_uppercase();
    !matches!(
        stem.as_str(),
        "CON" | "PRN" | "AUX" | "NUL" | "CONIN$" | "CONOUT$"
    ) && !["COM", "LPT"].iter().any(|prefix| {
        stem.strip_prefix(prefix).is_some_and(|suffix| {
            matches!(
                suffix,
                "0" | "1" | "2" | "3" | "4" | "5" | "6" | "7" | "8" | "9" | "¹" | "²" | "³"
            )
        })
    })
}

fn normalized_path(name: &str) -> Option<String> {
    if name.encode_utf16().count() >= 260 {
        return None;
    }
    let path = name.replace('\\', "/");
    path.split('/').all(component_ok).then_some(path)
}

fn validated_layout(entries: &[Descriptor]) -> Result<Layout, &'static str> {
    if entries.is_empty() || entries.len() > MAX_ENTRIES {
        return Err("invalid_manifest");
    }
    // Include implicit parents (some peers omit directory descriptors), but
    // never let an implicit directory alias a file, or differ only by case.
    let mut nodes: HashMap<String, (String, bool, bool)> = HashMap::new();
    for entry in entries {
        if normalized_path(&entry.name).as_deref() != Some(entry.name.as_str()) {
            return Err("invalid_manifest");
        }
        for (path, directory, explicit) in entry
            .name
            .match_indices('/')
            .map(|(end, _)| (&entry.name[..end], true, false))
            .chain(std::iter::once((
                entry.name.as_str(),
                entry.kind == EntryKind::Directory,
                true,
            )))
        {
            match nodes.entry(path.to_lowercase()) {
                Entry::Vacant(slot) => {
                    slot.insert((path.to_owned(), directory, explicit));
                }
                Entry::Occupied(mut slot) => {
                    let (prior_path, prior_directory, prior_explicit) = slot.get_mut();
                    if prior_path != path
                        || *prior_directory != directory
                        || (explicit && *prior_explicit)
                    {
                        return Err("invalid_manifest");
                    }
                    *prior_explicit |= explicit;
                }
            }
            if nodes.len() > MAX_ENTRIES {
                return Err("invalid_manifest");
            }
        }
    }
    let count = nodes.len();
    let mut dirs = Vec::new();
    let mut roots = Vec::new();
    for (_, (path, directory, _)) in nodes {
        if !path.contains('/') {
            roots.push(path.clone());
        }
        if directory {
            dirs.push(path);
        }
    }
    if roots.len() > MAX_ROOTS {
        return Err("too_many_roots");
    }
    dirs.sort_unstable(); // Each prefix sorts before its children.
    roots.sort_unstable();
    Ok(Layout { dirs, roots, count })
}

fn sum_known_sizes(entries: &[Descriptor]) -> Option<u64> {
    entries
        .iter()
        .try_fold(0u64, |sum, entry| sum.checked_add(entry.kind.size()?))
}

fn fits_cache(free: u64, total: u64, nodes: usize) -> bool {
    total
        .checked_add(DISK_RESERVE)
        .and_then(|bytes| bytes.checked_add((nodes as u64).checked_mul(DIRECTORY_ENTRY_RESERVE)?))
        .is_some_and(|bytes| bytes <= free)
}

fn read_u32(bytes: &[u8], offset: usize) -> u32 {
    // All offsets are in fixed-size, validated descriptors.
    u32::from_le_bytes(bytes[offset..offset + 4].try_into().unwrap())
}

fn encode_descriptors(entries: &[Descriptor]) -> Vec<u8> {
    let mut bytes = vec![0; 4 + entries.len() * DESCRIPTOR_BYTES];
    bytes[..4].copy_from_slice(&(entries.len() as u32).to_le_bytes());
    for (entry, info) in bytes[4..].chunks_exact_mut(DESCRIPTOR_BYTES).zip(entries) {
        let (flags, attrs, bytes) = match info.kind {
            EntryKind::Directory => (FLAG_ATTRIBUTES, ATTR_DIRECTORY, 0),
            EntryKind::File(Some(size)) => (FLAG_ATTRIBUTES | FLAG_SIZE, ATTR_REGULAR, size),
            EntryKind::File(None) => (FLAG_ATTRIBUTES, ATTR_REGULAR, 0),
        };
        entry[..4].copy_from_slice(&flags.to_le_bytes());
        entry[36..40].copy_from_slice(&attrs.to_le_bytes());
        entry[64..68].copy_from_slice(&((bytes >> 32) as u32).to_le_bytes());
        entry[68..72].copy_from_slice(&(bytes as u32).to_le_bytes());
        let wire_name = info.name.replace('/', "\\");
        for (out, unit) in entry[72..]
            .chunks_exact_mut(2)
            .zip(wire_name.encode_utf16())
        {
            out.copy_from_slice(&unit.to_le_bytes());
        }
    }
    bytes
}

fn parse_descriptors(bytes: &[u8]) -> Result<(Vec<Descriptor>, Layout), &'static str> {
    if bytes.len() < 4 {
        return Err("invalid_manifest");
    }
    let count = read_u32(bytes, 0) as usize;
    if count == 0 || count > MAX_ENTRIES || bytes.len() != 4 + count * DESCRIPTOR_BYTES {
        return Err("invalid_manifest");
    }
    let mut entries = Vec::with_capacity(count);
    for entry in bytes[4..].chunks_exact(DESCRIPTOR_BYTES) {
        let attrs = read_u32(entry, 36);
        // Never reproduce remote mode bits or create links. Windows reparse
        // entries cannot be represented safely as ordinary local files.
        if attrs & ATTR_REPARSE_POINT != 0 {
            return Err("invalid_manifest");
        }
        let units: Vec<u16> = entry[72..]
            .chunks_exact(2)
            .map(|c| u16::from_le_bytes([c[0], c[1]]))
            .take_while(|u| *u != 0)
            .collect();
        let name = String::from_utf16(&units)
            .ok()
            .and_then(|name| normalized_path(&name))
            .ok_or("invalid_manifest")?;
        let kind = if attrs & ATTR_DIRECTORY != 0 {
            EntryKind::Directory
        } else if read_u32(entry, 0) & FLAG_SIZE != 0 {
            EntryKind::File(Some(
                ((read_u32(entry, 64) as u64) << 32) | read_u32(entry, 68) as u64,
            ))
        } else {
            // Pre-1.5.4 Windows: use FILECONTENTS_SIZE, not unmarked fields.
            EntryKind::File(None)
        };
        entries.push(Descriptor { name, kind });
    }
    let layout = validated_layout(&entries)?;
    Ok((entries, layout))
}

fn manifest_id(bytes: &[u8]) -> i32 {
    bytes.iter().fold(0x811c_9dc5u32, |h, b| {
        (h ^ *b as u32).wrapping_mul(0x0100_0193)
    }) as i32
}

fn format_list() -> Cliprdr {
    message(Union::FormatList(CliprdrServerFormatList {
        formats: [
            (DESCRIPTOR_ID, DESCRIPTOR_NAME),
            (CONTENTS_ID, CONTENTS_NAME),
        ]
        .into_iter()
        .map(|(id, format)| CliprdrFormat {
            id,
            format: format.into(),
            ..Default::default()
        })
        .collect(),
        ..Default::default()
    }))
}

#[cfg(unix)]
fn collect_directory(
    root: &Arc<File>,
    dir: &File,
    root_name: &str,
    relative: &str,
    files: &mut Vec<OfferedEntry>,
    cancelled: &AtomicBool,
) -> Result<(), &'static str> {
    let children = paths::list_open_dir(dir).map_err(|_| "source_unavailable")?;
    for child in children {
        if cancelled.load(Ordering::Relaxed) {
            return Err("cancelled");
        }
        if files.len() >= MAX_ENTRIES {
            return Err("invalid_selection");
        }
        let (name, is_dir) = child.map_err(|_| "source_unavailable")?;
        if !component_ok(&name) {
            return Err("invalid_selection");
        }
        let relative_name = if relative.is_empty() {
            name.clone()
        } else {
            format!("{relative}/{name}")
        };
        let full_name = format!("{root_name}/{relative_name}");
        if full_name.encode_utf16().count() >= 260 {
            return Err("invalid_selection");
        }
        // Reopen via the held directory, without following a symlink, even if
        // the entry changed since readdir reported its type.
        let opened = paths::open_child(dir, &name, is_dir).map_err(|_| "source_unavailable")?;
        if is_dir {
            files.push(OfferedEntry {
                descriptor: Descriptor {
                    name: full_name,
                    kind: EntryKind::Directory,
                },
                file: None,
            });
            collect_directory(root, &opened, root_name, &relative_name, files, cancelled)?;
        } else {
            let stamp =
                paths::FileStamp::regular(&opened.metadata().map_err(|_| "source_unavailable")?)
                    .ok_or("invalid_selection")?;
            files.push(OfferedEntry {
                descriptor: Descriptor {
                    name: full_name,
                    kind: EntryKind::File(Some(stamp.len())),
                },
                file: Some(SourceFile::Descendant {
                    root: Arc::clone(root),
                    relative: relative_name,
                    stamp,
                }),
            });
        }
    }
    Ok(())
}

pub fn prepare_sources(
    sources: Vec<Source>,
    cancelled: &AtomicBool,
) -> Result<PreparedOffer, &'static str> {
    if sources.is_empty() || sources.len() > MAX_ROOTS {
        return Err("invalid_selection");
    }
    let mut files = Vec::with_capacity(sources.len());
    for source in sources {
        if cancelled.load(Ordering::Relaxed) {
            return Err("cancelled");
        }
        if !component_ok(&source.name) || files.len() >= MAX_ENTRIES {
            return Err("invalid_selection");
        }
        let meta = source.file.metadata().map_err(|_| "source_unavailable")?;
        if let Some(stamp) = paths::FileStamp::regular(&meta) {
            files.push(OfferedEntry {
                descriptor: Descriptor {
                    name: source.name,
                    kind: EntryKind::File(Some(stamp.len())),
                },
                file: Some(SourceFile::Handle(source.file, stamp)),
            });
        } else if meta.is_dir() {
            #[cfg(unix)]
            {
                let root = Arc::new(source.file);
                files.push(OfferedEntry {
                    descriptor: Descriptor {
                        name: source.name.clone(),
                        kind: EntryKind::Directory,
                    },
                    file: None,
                });
                collect_directory(&root, &root, &source.name, "", &mut files, cancelled)?;
            }
            #[cfg(not(unix))]
            return Err("invalid_selection");
        } else {
            return Err("invalid_selection");
        }
    }
    let descriptors: Vec<_> = files.iter().map(|entry| entry.descriptor.clone()).collect();
    validated_layout(&descriptors).map_err(|_| "invalid_selection")?;
    let total = sum_known_sizes(&descriptors).ok_or("invalid_selection")?;
    Ok(PreparedOffer {
        manifest: encode_descriptors(&descriptors),
        files,
        total,
    })
}

fn storage_error(error: std::io::Error) -> &'static str {
    if error.kind() == std::io::ErrorKind::StorageFull
        || error.kind() == std::io::ErrorKind::QuotaExceeded
    {
        "no_space"
    } else {
        "receive_failed"
    }
}

fn content_request(
    stream: i32,
    index: usize,
    offset: u64,
    len: usize,
    flags: i32,
    id: i32,
) -> Cliprdr {
    message(Union::FileContentsRequest(CliprdrFileContentsRequest {
        stream_id: stream,
        list_index: index as i32,
        dw_flags: flags,
        n_position_low: offset as u32 as i32,
        n_position_high: (offset >> 32) as i32,
        cb_requested: len as i32,
        have_clip_data_id: true,
        clip_data_id: id,
        ..Default::default()
    }))
}

impl State {
    pub fn scope(&mut self, session: u64) {
        if self.session != session {
            self.revoke_offer();
            *self = Self {
                session,
                ..Default::default()
            };
        }
    }

    pub fn peer(&mut self, session: u64, capable: bool, expect_list_ack: bool) {
        self.scope(session);
        self.capable = capable;
        self.expect_list_ack = expect_list_ack;
    }

    pub fn permission(&mut self, session: u64, kind: i32, allowed: bool) {
        self.scope(session);
        match kind {
            2 => {
                if self.denied_clipboard == allowed {
                    self.denied_clipboard = !allowed;
                    self.text_revision = self.text_revision.wrapping_add(1);
                }
            }
            4 => self.denied_file = !allowed,
            _ => return,
        }
        if !allowed {
            self.disable();
        }
    }

    // RustDesk Permission::Clipboard controls text independently of the
    // negotiated file extension and Permission::File. Older peers omit it.
    pub fn text_revision(&self, session: u64) -> Option<u32> {
        (self.session == session && !self.denied_clipboard).then_some(self.text_revision)
    }

    pub fn supported(&self) -> bool {
        self.capable && !self.denied_file && !self.denied_clipboard
    }

    pub fn enable(&mut self) -> Option<Cliprdr> {
        if !self.supported() {
            return None;
        }
        self.enabled = true;
        Some(message(Union::Ready(CliprdrMonitorReady::new())))
    }

    pub fn disable(&mut self) {
        self.enabled = false;
        self.revoke_offer();
        self.remote_format = None;
        self.cancel();
    }

    pub fn cancel(&mut self) {
        if self.pull.as_ref().is_some_and(|p| p.waiting_manifest) {
            // FormatDataResponse has no correlation ID. Never accept a late
            // descriptor as belonging to a newly authorized receive.
            self.ignore_next_manifest = true;
        }
        if let Some(mut pull) = self.pull.take() {
            pull.file.take();
        }
        self.ready = None;
        self.phase = "idle";
    }

    fn receive_error(&mut self, reason: &'static str) -> Option<Cliprdr> {
        self.cancel();
        self.phase = reason;
        None
    }

    fn continue_receive(&mut self) -> Option<Cliprdr> {
        match self.advance_pull() {
            Ok(next) => next,
            Err(reason) => self.receive_error(reason),
        }
    }

    pub fn revoke_offer(&mut self) {
        if let Some(token) = self.preparing_offer.take() {
            token.store(true, Ordering::Relaxed);
        }
        self.offer = None;
        self.outgoing = "idle";
    }

    fn expire(&mut self) {
        let now = Instant::now();
        if self.offer.as_ref().is_some_and(|o| o.expires <= now) {
            self.revoke_offer();
        }
        if self.pull.as_ref().is_some_and(|p| p.deadline <= now) {
            self.cancel();
            self.phase = "timed_out";
        }
    }

    pub fn text_only_status(&self) -> Status {
        Self {
            session: self.session,
            denied_clipboard: self.denied_clipboard,
            text_revision: self.text_revision,
            ..Default::default()
        }.status()
    }

    pub fn status(&mut self) -> Status {
        self.expire();
        Status {
            session: self.session,
            text_blocked: self.denied_clipboard,
            text_revision: self.text_revision,
            supported: self.supported(),
            enabled: self.enabled,
            remote_offer: self.remote_format.is_some() && !self.ignore_next_manifest,
            outgoing: if self.outgoing.is_empty() {
                "idle"
            } else {
                self.outgoing
            },
            phase: if self.phase.is_empty() {
                "idle"
            } else {
                self.phase
            },
            received: self
                .pull
                .as_ref()
                .map(|p| p.received)
                .or_else(|| self.ready.as_ref().map(|bundle| bundle.total))
                .unwrap_or(0),
            total: self
                .pull
                .as_ref()
                .map(|p| p.total)
                .or_else(|| self.ready.as_ref().map(|bundle| bundle.total))
                .unwrap_or(0),
            paths: self
                .ready
                .as_ref()
                .map(|bundle| {
                    bundle
                        .paths
                        .iter()
                        .filter_map(|p| p.to_str().map(str::to_owned))
                        .collect()
                })
                .unwrap_or_default(),
            folders: self
                .ready
                .as_ref()
                .map(|bundle| {
                    bundle
                        .folders
                        .iter()
                        .filter_map(|p| p.to_str().map(str::to_owned))
                        .collect()
                })
                .unwrap_or_default(),
        }
    }

    pub fn begin_prepare_offer(&mut self) -> Option<Arc<AtomicBool>> {
        self.expire();
        let in_use = self
            .offer
            .as_ref()
            .is_some_and(|o| o.announced_manifest && !o.served());
        if !self.enabled || self.waiting_list_ack || in_use || self.preparing_offer.is_some() {
            return None;
        }
        self.offer = None;
        let token = Arc::new(AtomicBool::new(false));
        self.preparing_offer = Some(Arc::clone(&token));
        self.outgoing = "preparing";
        Some(token)
    }

    pub fn finish_prepare_offer(
        &mut self,
        token: &Arc<AtomicBool>,
        result: Result<PreparedOffer, &'static str>,
    ) -> Option<Cliprdr> {
        if !self.enabled
            || token.load(Ordering::Relaxed)
            || !self
                .preparing_offer
                .as_ref()
                .is_some_and(|job| Arc::ptr_eq(job, token))
        {
            return None;
        }
        self.preparing_offer = None;
        let PreparedOffer {
            files,
            manifest,
            total,
        } = match result {
            Ok(offer) => offer,
            Err(reason) => {
                self.outgoing = reason;
                return None;
            }
        };
        self.outgoing = if self.expect_list_ack {
            "waiting"
        } else {
            "ready"
        };
        self.waiting_list_ack = self.expect_list_ack;
        self.offer = Some(Offer {
            served_up_to: vec![0; files.len()],
            files,
            manifest_id: manifest_id(&manifest),
            manifest,
            announced_manifest: false,
            confirmed: !self.expect_list_ack,
            expires: Instant::now() + OFFER_IDLE,
            budget: total.saturating_mul(3).saturating_add(MAX_READ as u64),
        });
        Some(format_list())
    }

    pub fn begin(&mut self, dir: &Path) -> Option<Cliprdr> {
        self.expire();
        if !self.enabled || self.pull.is_some() || self.ignore_next_manifest {
            return None;
        }
        let format = self.remote_format?;
        // The path comes from the local ability's sandbox, never from a peer.
        paths::create_private_dir(dir).ok()?;
        self.remote_format = None;
        self.ready = None;
        self.phase = "preparing";
        self.pull = Some(Pull {
            bundle: Bundle {
                dir: dir.to_owned(),
                paths: Vec::new(),
                folders: Vec::new(),
                total: 0,
            },
            entries: Vec::new(),
            layout: None,
            waiting_manifest: true,
            manifest_id: 0,
            next_size_probe: 0,
            disk_checked: false,
            index: 0,
            offset: 0,
            received: 0,
            total: 0,
            file: None,
            request: None,
            deadline: Instant::now() + IO_TIMEOUT,
        });
        Some(message(Union::FormatDataRequest(
            CliprdrServerFormatDataRequest {
                requested_format_id: format,
                ..Default::default()
            },
        )))
    }

    fn advance_pull(&mut self) -> Result<Option<Cliprdr>, &'static str> {
        let pull = self.pull.as_mut().ok_or("receive_failed")?;
        if !pull.disk_checked {
            while let Some(entry) = pull.entries.get(pull.next_size_probe) {
                let index = pull.next_size_probe;
                pull.next_size_probe += 1;
                if let EntryKind::File(None) = entry.kind {
                    self.stream_id = self.stream_id.checked_add(1).ok_or("receive_failed")?;
                    pull.request = Some(Contents::Size {
                        stream: self.stream_id,
                        index,
                    });
                    pull.deadline = Instant::now() + IO_TIMEOUT;
                    return Ok(Some(content_request(
                        self.stream_id,
                        index,
                        0,
                        8,
                        REQUEST_SIZE,
                        pull.manifest_id,
                    )));
                }
            }
            pull.total = sum_known_sizes(&pull.entries).ok_or("invalid_manifest")?;
            let layout = pull.layout.take().ok_or("invalid_manifest")?;
            let free = paths::available_bytes(&pull.bundle.dir).map_err(|_| "space_unknown")?;
            if !fits_cache(free, pull.total, layout.count) {
                return Err("no_space");
            }
            pull.bundle.folders = layout
                .roots
                .iter()
                .filter(|name| layout.dirs.binary_search(name).is_ok())
                .map(|name| pull.bundle.dir.join(name))
                .collect();
            for dir in layout.dirs {
                paths::create_private_dir(&pull.bundle.dir.join(dir)).map_err(storage_error)?;
            }
            pull.bundle.paths = layout
                .roots
                .into_iter()
                .map(|name| pull.bundle.dir.join(name))
                .collect();
            pull.bundle.total = pull.total;
            pull.disk_checked = true;
            self.phase = "receiving";
        }
        while let Some(info) = pull.entries.get(pull.index) {
            let size = match info.kind {
                EntryKind::Directory => {
                    pull.index += 1;
                    continue;
                }
                EntryKind::File(Some(size)) => size,
                EntryKind::File(None) => return Err("size_unavailable"),
            };
            if pull.file.is_none() {
                let dest = pull.bundle.dir.join(&info.name);
                pull.file = Some(
                    OpenOptions::new()
                        .write(true)
                        .create_new(true)
                        .open(&dest)
                        .map_err(storage_error)?,
                );
            }
            if pull.offset == size {
                if let Some(file) = pull.file.take() {
                    file.sync_data().map_err(storage_error)?;
                }
                pull.index += 1;
                pull.offset = 0;
                continue;
            }
            let length = (size - pull.offset).min(PULL_BLOCK) as usize;
            self.stream_id = self.stream_id.checked_add(1).ok_or("receive_failed")?;
            pull.request = Some(Contents::Range {
                stream: self.stream_id,
                length,
            });
            pull.deadline = Instant::now() + IO_TIMEOUT;
            return Ok(Some(content_request(
                self.stream_id,
                pull.index,
                pull.offset,
                length,
                REQUEST_RANGE,
                pull.manifest_id,
            )));
        }
        self.ready = self.pull.take().map(|done| done.bundle);
        self.phase = "ready";
        Ok(None)
    }

    fn serve(&mut self, request: &CliprdrFileContentsRequest) -> Option<Vec<u8>> {
        let offer = self.offer.as_mut()?;
        if !offer.confirmed
            || !offer.announced_manifest
            || (request.have_clip_data_id && request.clip_data_id != offer.manifest_id)
        {
            return None;
        }
        let index = usize::try_from(request.list_index).ok()?;
        let item = offer.files.get(index)?;
        let size = item.descriptor.kind.size()?;
        let file = item.file.as_ref()?;
        if request.dw_flags == REQUEST_SIZE && request.cb_requested == 8 {
            offer.expires = Instant::now() + OFFER_IDLE;
            return Some(size.to_le_bytes().to_vec());
        }
        let requested = usize::try_from(request.cb_requested).ok()?;
        let offset =
            ((request.n_position_high as u32 as u64) << 32) | request.n_position_low as u32 as u64;
        if request.dw_flags != REQUEST_RANGE
            || requested == 0
            || requested > MAX_READ
            || offset > size
        {
            return None;
        }
        let read_size = (size - offset).min(requested as u64);
        if read_size > offer.budget {
            return None;
        }
        let data = file.read_at(offset, read_size as usize)?;
        offer.budget -= read_size;
        offer.expires = Instant::now() + OFFER_IDLE;
        if offset <= offer.served_up_to[index] {
            offer.served_up_to[index] = offer.served_up_to[index].max(offset + read_size);
        }
        if offer.served() {
            self.outgoing = "served";
        }
        Some(data)
    }

    pub fn incoming(&mut self, clip: Cliprdr) -> Option<Cliprdr> {
        self.expire();
        let union = clip.union?;
        // Drain a response for a cancelled operation even while disabled.
        if matches!(&union, Union::FormatDataResponse(_)) && self.ignore_next_manifest {
            self.ignore_next_manifest = false;
            return None;
        }
        if let Union::FormatListResponse(response) = &union {
            if self.waiting_list_ack {
                self.waiting_list_ack = false;
                if let Some(offer) = self.offer.as_mut() {
                    offer.confirmed = response.msg_flags == OK;
                    offer.expires = Instant::now() + OFFER_IDLE;
                    self.outgoing = if offer.confirmed { "ready" } else { "rejected" };
                    if !offer.confirmed {
                        self.offer = None;
                    }
                }
            }
            return None;
        }
        if !self.enabled {
            return None;
        }
        match union {
            Union::Ready(_) => None,
            Union::TryEmpty(_) => {
                self.remote_format = None;
                // A delivered user-authorized copy is already local.
                if self.pull.is_some() {
                    self.cancel();
                }
                None
            }
            Union::FormatList(list) => {
                if self.pull.is_some() {
                    self.cancel();
                }
                let id = list
                    .formats
                    .iter()
                    .find(|f| f.format == DESCRIPTOR_NAME)
                    .map(|f| f.id);
                self.remote_format = if list.formats.len() <= 128
                    && list.formats.iter().any(|f| f.format == CONTENTS_NAME)
                {
                    id.filter(|i| *i > 0)
                } else {
                    None
                };
                Some(message(Union::FormatListResponse(
                    CliprdrServerFormatListResponse {
                        msg_flags: if self.remote_format.is_some() {
                            OK
                        } else {
                            FAIL
                        },
                        ..Default::default()
                    },
                )))
            }
            Union::FormatDataRequest(request) => {
                let data = self
                    .offer
                    .as_mut()
                    .filter(|o| o.confirmed && request.requested_format_id == DESCRIPTOR_ID)
                    .map(|o| {
                        o.announced_manifest = true;
                        o.expires = Instant::now() + OFFER_IDLE;
                        o.manifest.clone()
                    });
                Some(message(Union::FormatDataResponse(
                    CliprdrServerFormatDataResponse {
                        msg_flags: if data.is_some() { OK } else { FAIL },
                        format_data: data.unwrap_or_default().into(),
                        ..Default::default()
                    },
                )))
            }
            Union::FileContentsRequest(request) => {
                let data = self.serve(&request);
                Some(message(Union::FileContentsResponse(
                    CliprdrFileContentsResponse {
                        msg_flags: if data.is_some() { OK } else { FAIL },
                        stream_id: request.stream_id,
                        requested_data: data.unwrap_or_default().into(),
                        ..Default::default()
                    },
                )))
            }
            Union::FormatDataResponse(response) => {
                let pull = self.pull.as_mut().filter(|p| p.waiting_manifest)?;
                pull.waiting_manifest = false;
                if response.msg_flags != OK {
                    return self.receive_error("unsupported_or_failed");
                }
                let bytes = response.format_data.as_ref();
                let (entries, layout) = match parse_descriptors(bytes) {
                    Ok(parsed) => parsed,
                    Err(reason) => return self.receive_error(reason),
                };
                pull.manifest_id = manifest_id(bytes);
                pull.entries = entries;
                pull.layout = Some(layout);
                self.continue_receive()
            }
            Union::FileContentsResponse(response) => {
                let pull = self.pull.as_mut()?;
                let request = pull.request?;
                if response.stream_id != request.stream() {
                    return None;
                }
                pull.request = None;
                let data = response.requested_data.as_ref();
                match request {
                    Contents::Size { index, .. } => {
                        if response.msg_flags != OK || data.len() != 8 {
                            return self.receive_error("size_unavailable");
                        }
                        let size = u64::from_le_bytes(data.try_into().unwrap());
                        pull.entries[index].kind = EntryKind::File(Some(size));
                    }
                    Contents::Range { length, .. } => {
                        if response.msg_flags != OK || data.is_empty() || data.len() > length {
                            return self.receive_error("receive_failed");
                        }
                        let Some(file) = pull.file.as_mut() else {
                            return self.receive_error("receive_failed");
                        };
                        if let Err(error) = file.write_all(data) {
                            return self.receive_error(storage_error(error));
                        }
                        // Some sources return a shorter successful read. The
                        // next request starts at the number of bytes received.
                        pull.offset += data.len() as u64;
                        pull.received += data.len() as u64;
                    }
                }
                self.continue_receive()
            }
            _ => None,
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::time::{SystemTime, UNIX_EPOCH};

    #[test]
    fn text_permission_is_session_scoped_and_independent_of_files() {
        let mut state = State::default();
        state.scope(42);
        assert_eq!(state.text_revision(42), Some(0));
        state.permission(42, 4, false);
        assert_eq!(state.text_revision(42), Some(0));
        state.permission(42, 2, false);
        assert_eq!(state.text_revision(42), None);
        state.permission(42, 2, false);
        assert!(state.status().text_blocked);
        let denied = serde_json::to_value(state.text_only_status()).unwrap();
        assert_eq!(denied["textBlocked"], true);
        assert_eq!(denied["textRevision"], 1);
        state.permission(42, 2, true);
        assert!(!state.supported());
        assert_eq!(state.text_revision(42), Some(2));
        state.scope(43);
        assert_eq!(state.text_revision(42), None);
        assert_eq!(state.text_revision(43), Some(0));
    }

    fn scratch() -> Bundle {
        let nonce = SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .unwrap()
            .as_nanos();
        let dir =
            std::env::temp_dir().join(format!("srd-clipboard-{}-{nonce}", std::process::id()));
        fs::create_dir(&dir).unwrap();
        Bundle {
            dir,
            paths: Vec::new(),
            folders: Vec::new(),
            total: 0,
        }
    }

    fn regular(name: &str, size: Option<u64>) -> Descriptor {
        Descriptor {
            name: name.into(),
            kind: EntryKind::File(size),
        }
    }

    fn directory(name: &str) -> Descriptor {
        Descriptor {
            name: name.into(),
            kind: EntryKind::Directory,
        }
    }

    fn announce(state: &mut State, sources: Vec<Source>) -> Cliprdr {
        let token = state.begin_prepare_offer().unwrap();
        let prepared = prepare_sources(sources, &token);
        state.finish_prepare_offer(&token, prepared).unwrap()
    }

    fn manifest(entries: &[Descriptor]) -> Cliprdr {
        message(Union::FormatDataResponse(CliprdrServerFormatDataResponse {
            msg_flags: OK,
            format_data: encode_descriptors(entries).into(),
            ..Default::default()
        }))
    }

    fn response(stream_id: i32, bytes: &[u8]) -> Cliprdr {
        message(Union::FileContentsResponse(CliprdrFileContentsResponse {
            stream_id,
            msg_flags: OK,
            requested_data: bytes.to_vec().into(),
            ..Default::default()
        }))
    }

    fn request(message: Cliprdr) -> CliprdrFileContentsRequest {
        match message.union.unwrap() {
            Union::FileContentsRequest(request) => request,
            _ => panic!("expected file contents request"),
        }
    }

    #[test]
    fn descriptors_keep_directories_utf16_and_64_bit_sizes() {
        let entries = vec![
            regular("组/示例 📄.txt", Some(5 * 1024 * 1024 * 1024 + 7)),
            directory("组"),
            directory("组/空"),
            regular("empty", Some(0)),
        ];
        let bytes = encode_descriptors(&entries);
        let (files, layout) = parse_descriptors(&bytes).unwrap();
        assert_eq!(files, entries);
        assert_eq!(layout.roots, ["empty", "组"]);
        assert_eq!(layout.dirs, ["组", "组/空"]);
        assert_eq!(sum_known_sizes(&files), Some(5 * 1024 * 1024 * 1024 + 7));
        assert!(parse_descriptors(&bytes[..bytes.len() - 1]).is_err());
        assert_eq!(manifest_id(b"foobar") as u32, 0xbf9c_f968);
    }

    #[test]
    fn descriptors_reject_traversal_special_entries_and_aliases() {
        let entries = |name: &str| vec![regular(name, Some(1))];
        for name in [
            "a/../../test",
            "..",
            "/absolute",
            "a//b",
            "file:stream",
            "nul.txt",
            "a/CoM¹.txt",
            "bad.",
            "path/../item",
            "path\\..\\item",
            "\\\\server\\share",
        ] {
            assert!(parse_descriptors(&encode_descriptors(&entries(name))).is_err());
        }
        let mut bytes = encode_descriptors(&entries("link"));
        bytes[40..44].copy_from_slice(&(ATTR_REGULAR | ATTR_REPARSE_POINT).to_le_bytes());
        assert!(parse_descriptors(&bytes).is_err());
        let mut duplicates = entries("A.txt");
        duplicates.extend(entries("a.txt"));
        assert!(parse_descriptors(&encode_descriptors(&duplicates)).is_err());
        assert!(validated_layout(&[
            regular("conflict", Some(1)),
            regular("conflict/child", Some(1))
        ])
        .is_err());
        assert!(
            validated_layout(&[directory("Folder"), regular("folder/child", Some(1))]).is_err()
        );
    }

    #[test]
    fn system_clipboard_root_limit_does_not_count_children() {
        let flat: Vec<_> = (0..=MAX_ROOTS)
            .map(|i| regular(&format!("f{i}"), Some(0)))
            .collect();
        assert!(matches!(validated_layout(&flat), Err("too_many_roots")));
        let nested: Vec<_> = (0..=MAX_ROOTS)
            .map(|i| regular(&format!("folder/f{i}"), Some(0)))
            .collect();
        assert_eq!(validated_layout(&nested).unwrap().roots, ["folder"]);
        let oversized = vec![0; 4 + (MAX_ENTRIES + 1) * DESCRIPTOR_BYTES];
        assert!(parse_descriptors(&oversized).is_err());
    }

    #[test]
    fn storage_quota_is_live_space_not_a_512_mib_file_limit() {
        const GIB: u64 = 1024 * 1024 * 1024;
        assert!(fits_cache(8 * GIB, 5 * GIB, 5));
        assert!(!fits_cache(GIB, GIB, 1));
        assert!(!fits_cache(u64::MAX, u64::MAX, 1));
        let root = scratch();
        let mut state = State::default();
        state.peer(1, true, false);
        state.enable().unwrap();
        state.incoming(format_list());
        let dest = root.dir.join("disk-rejected");
        state.begin(&dest).unwrap();
        assert!(state
            .incoming(manifest(&[regular("full", Some(u64::MAX))]))
            .is_none());
        assert_eq!(state.status().phase, "no_space");
        assert!(!dest.exists());
    }

    #[test]
    fn legacy_windows_sizes_are_queried_before_opening_and_accept_partial_reads() {
        let root = scratch();
        let mut state = State::default();
        state.peer(2, true, false);
        state.enable().unwrap();
        state.incoming(format_list());
        let dest = root.dir.join("legacy");
        state.begin(&dest).unwrap();
        let source = manifest(&[
            regular("目录/f", None),
            directory("目录/空"),
            regular("零", None),
        ]);
        let id = match source.union.as_ref().unwrap() {
            Union::FormatDataResponse(data) => manifest_id(&data.format_data),
            _ => unreachable!(),
        };
        let size = request(state.incoming(source).unwrap());
        assert_eq!(
            (size.dw_flags, size.cb_requested, size.list_index),
            (REQUEST_SIZE, 8, 0)
        );
        assert_eq!(size.clip_data_id, id);
        assert!(size.have_clip_data_id);
        assert!(state
            .incoming(response(size.stream_id + 500, &1u64.to_le_bytes()))
            .is_none());
        assert!(!dest.join("目录").exists());
        let zero = request(
            state
                .incoming(response(size.stream_id, &3u64.to_le_bytes()))
                .unwrap(),
        );
        assert_eq!((zero.dw_flags, zero.list_index), (REQUEST_SIZE, 2));
        let read = request(
            state
                .incoming(response(zero.stream_id, &0u64.to_le_bytes()))
                .unwrap(),
        );
        assert_eq!((read.dw_flags, read.cb_requested), (REQUEST_RANGE, 3));
        let next = request(state.incoming(response(read.stream_id, b"a")).unwrap());
        assert_eq!((next.n_position_low, next.cb_requested), (1, 2));
        assert!(state.incoming(response(next.stream_id, b"bc")).is_none());
        let status = state.status();
        assert_eq!(
            (status.phase, status.received, status.total),
            ("ready", 3, 3)
        );
        assert_eq!(status.paths.len(), 2); // one directory and one file, not their children
        assert_eq!(status.folders.len(), 1);
        assert!(dest.join("目录/空").is_dir());
        assert_eq!(fs::read(dest.join("目录/f")).unwrap(), b"abc");
        assert_eq!(fs::metadata(dest.join("零")).unwrap().len(), 0);
    }

    #[test]
    fn invalid_size_response_never_publishes_an_empty_file() {
        let root = scratch();
        let mut state = State::default();
        state.peer(8, true, false);
        state.enable().unwrap();
        state.incoming(format_list());
        let dest = root.dir.join("bad-size");
        state.begin(&dest).unwrap();
        let pending = request(
            state
                .incoming(manifest(&[regular("legacy", None)]))
                .unwrap(),
        );
        assert!(state
            .incoming(response(pending.stream_id, &[0; 7]))
            .is_none());
        assert_eq!(state.status().phase, "size_unavailable");
        assert!(!dest.exists());
    }

    #[test]
    fn stale_prepare_cannot_publish_after_permission_revocation() {
        let root = scratch();
        let path = root.dir.join("source");
        fs::write(&path, b"test").unwrap();
        let mut state = State::default();
        state.peer(3, true, false);
        state.enable().unwrap();
        let token = state.begin_prepare_offer().unwrap();
        let prepared = prepare_sources(
            vec![Source {
                file: File::open(path).unwrap(),
                name: "source".into(),
            }],
            &token,
        )
        .unwrap();
        state.permission(3, 4, false);
        assert!(token.load(Ordering::Relaxed));
        assert!(state.finish_prepare_offer(&token, Ok(prepared)).is_none());
        assert!(!state.status().enabled);
    }

    #[test]
    fn only_authorized_offer_publishes_names_or_data() {
        let mut state = State::default();
        assert!(state.incoming(format_list()).is_none());
        state.peer(3, true, false);
        assert!(state.enable().is_some());
        assert!(state.incoming(format_list()).is_some());
        assert!(state.status().remote_offer);
        assert!(state.pull.is_none());
        state.permission(3, 4, false);
        assert!(!state.status().enabled);
        assert!(!state.status().remote_offer);
        state.scope(4);
        assert!(!state.status().supported);
    }

    #[test]
    fn official_message_shapes_exchange_flat_files_in_requested_chunks() {
        let root = scratch();
        let source_path = root.dir.join("source");
        let data: Vec<u8> = (0..PULL_BLOCK as usize + 137)
            .map(|i| (i % 251) as u8)
            .collect();
        fs::write(&source_path, &data).unwrap();
        let empty_path = root.dir.join("empty");
        fs::write(&empty_path, []).unwrap();
        let mut source = State::default();
        let mut receiver = State::default();
        source.peer(1, true, true);
        receiver.peer(2, true, false);
        source.enable().unwrap();
        receiver.enable().unwrap();
        let announced = announce(
            &mut source,
            vec![
                Source {
                    file: File::open(&source_path).unwrap(),
                    name: "例.txt".into(),
                },
                Source {
                    file: File::open(&empty_path).unwrap(),
                    name: "empty".into(),
                },
            ],
        );
        let rogue_request = message(Union::FileContentsRequest(CliprdrFileContentsRequest {
            stream_id: 99,
            list_index: 0,
            dw_flags: 2,
            cb_requested: 1,
            ..Default::default()
        }));
        assert!(
            matches!(source.incoming(rogue_request.clone()).unwrap().union,
            Some(Union::FileContentsResponse(ref r)) if r.msg_flags == FAIL)
        );
        assert_eq!(source.status().outgoing, "waiting");
        source.incoming(receiver.incoming(announced).unwrap());
        assert_eq!(source.status().outgoing, "ready");
        assert!(receiver.status().remote_offer);
        assert!(receiver.pull.is_none()); // copy advertising is not a download
        let dest = root.dir.join("received");
        let descriptor_request = receiver.begin(&dest).unwrap();
        let mut req = receiver.incoming(source.incoming(descriptor_request).unwrap());
        let mut chunks = 0;
        while let Some(request) = req {
            if let Some(Union::FileContentsRequest(mut bad)) = request.union.clone() {
                bad.have_clip_data_id = true;
                bad.clip_data_id = manifest_id(b"wrong manifest");
                assert!(
                    matches!(source.incoming(message(Union::FileContentsRequest(bad))).unwrap().union,
                    Some(Union::FileContentsResponse(ref r)) if r.msg_flags == FAIL)
                );
            }
            req = receiver.incoming(source.incoming(request).unwrap());
            chunks += 1;
            assert!(chunks <= 4);
        }
        assert_eq!(chunks, 2);
        assert_eq!(source.status().outgoing, "served");
        assert_eq!(receiver.status().phase, "ready");
        assert_eq!(fs::read(dest.join("例.txt")).unwrap(), data);
        assert_eq!(fs::metadata(dest.join("empty")).unwrap().len(), 0);
        receiver.scope(3);
        assert!(!dest.exists());
    }

    #[test]
    fn cancelled_descriptor_response_cannot_attach_to_another_paste() {
        let root = scratch();
        let mut state = State::default();
        state.peer(12, true, false);
        state.enable().unwrap();
        state.incoming(format_list());
        let dest = root.dir.join("first");
        assert!(state.begin(&dest).is_some());
        state.cancel();
        assert!(!dest.exists());
        state.incoming(format_list());
        assert!(state.begin(&root.dir.join("second")).is_none());
        let late = manifest(&[regular("late", Some(10))]);
        assert!(state.incoming(late).is_none());
        assert!(state.begin(&root.dir.join("second")).is_some());
        state.permission(12, 2, false);
        assert!(!root.dir.join("second").exists());
        assert!(!state.status().enabled);
    }

    #[cfg(any(target_os = "linux", target_os = "android"))]
    #[test]
    fn authorized_directory_keeps_empty_children_and_never_follows_replacement_link() {
        use std::os::unix::fs::symlink;
        let root = scratch();
        let folder = root.dir.join("selected");
        fs::create_dir_all(folder.join("deep/empty")).unwrap();
        let child = folder.join("deep/data");
        fs::write(&child, b"good").unwrap();
        let outside = root.dir.join("private");
        fs::write(&outside, b"nope").unwrap();
        let mut state = State::default();
        state.peer(1, true, false);
        state.enable().unwrap();
        announce(
            &mut state,
            vec![Source {
                file: File::open(&folder).unwrap(),
                name: "folder".into(),
            }],
        );
        let offer = state.offer.as_mut().unwrap();
        offer.announced_manifest = true;
        let index = offer
            .files
            .iter()
            .position(|item| item.descriptor.name == "folder/deep/data")
            .unwrap();
        let id = offer.manifest_id;
        let read = request(content_request(1, index, 0, 4, REQUEST_RANGE, id));
        assert_eq!(state.serve(&read).unwrap(), b"good");
        fs::remove_file(&child).unwrap();
        symlink(&outside, &child).unwrap();
        assert!(state.serve(&read).is_none());
        assert!(prepare_sources(
            vec![Source {
                file: File::open(&folder).unwrap(),
                name: "folder".into()
            }],
            &AtomicBool::new(false)
        )
        .is_err());
    }
}
