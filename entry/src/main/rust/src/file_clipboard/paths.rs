//! Sandbox-controlled destinations and descriptor-relative, read-only sources.
use std::{
    fs::{File, Metadata},
    io,
    path::Path,
};

#[derive(Clone, Copy, PartialEq, Eq)]
pub(super) struct FileStamp {
    len: u64,
    modified: Option<std::time::SystemTime>,
    #[cfg(unix)]
    dev: u64,
    #[cfg(unix)]
    ino: u64,
}

impl FileStamp {
    pub(super) fn regular(meta: &Metadata) -> Option<Self> {
        #[cfg(unix)]
        use std::os::unix::fs::MetadataExt;
        meta.is_file().then(|| Self {
            len: meta.len(),
            modified: meta.modified().ok(),
            #[cfg(unix)]
            dev: meta.dev(),
            #[cfg(unix)]
            ino: meta.ino(),
        })
    }

    pub(super) fn len(self) -> u64 {
        self.len
    }

    pub(super) fn matches(self, file: &File) -> bool {
        file.metadata().ok().and_then(|meta| Self::regular(&meta)) == Some(self)
    }
}

pub(super) fn create_private_dir(path: &Path) -> io::Result<()> {
    #[cfg(unix)]
    {
        use std::os::unix::fs::DirBuilderExt;
        std::fs::DirBuilder::new().mode(0o700).create(path)
    }
    #[cfg(not(unix))]
    {
        std::fs::create_dir(path)
    }
}

#[cfg(unix)]
pub(super) fn open_child(dir: &File, name: &str, directory: bool) -> io::Result<File> {
    use std::{
        ffi::CString,
        os::fd::{AsRawFd, FromRawFd},
    };
    if !super::component_ok(name) {
        return Err(io::Error::from(io::ErrorKind::InvalidInput));
    }
    let name = CString::new(name)?;
    let flags = libc::O_RDONLY
        | libc::O_NOFOLLOW
        | libc::O_CLOEXEC
        | libc::O_NONBLOCK
        | if directory { libc::O_DIRECTORY } else { 0 };
    // All components are validated; no lookup follows a symlink or uses a peer path.
    let fd = unsafe { libc::openat(dir.as_raw_fd(), name.as_ptr(), flags) };
    if fd < 0 {
        return Err(io::Error::last_os_error());
    }
    let child = unsafe { File::from_raw_fd(fd) };
    let meta = child.metadata()?;
    if (directory && meta.is_dir()) || (!directory && meta.is_file()) {
        Ok(child)
    } else {
        Err(io::Error::from(io::ErrorKind::InvalidInput))
    }
}

#[cfg(unix)]
pub(super) fn open_tree_file(root: &File, relative: &str) -> io::Result<File> {
    let mut dir = root.try_clone()?;
    let mut parts = relative.split('/').peekable();
    while let Some(name) = parts.next() {
        if parts.peek().is_none() {
            return open_child(&dir, name, false);
        }
        dir = open_child(&dir, name, true)?;
    }
    Err(io::Error::from(io::ErrorKind::InvalidInput))
}

#[cfg(unix)]
pub(super) struct DirEntries(std::ptr::NonNull<libc::DIR>);

#[cfg(unix)]
impl Drop for DirEntries {
    fn drop(&mut self) {
        unsafe {
            libc::closedir(self.0.as_ptr());
        }
    }
}

#[cfg(unix)]
pub(super) fn list_open_dir(dir: &File) -> io::Result<DirEntries> {
    use std::os::fd::AsRawFd;
    let fd = unsafe { libc::fcntl(dir.as_raw_fd(), libc::F_DUPFD_CLOEXEC, 3) };
    if fd < 0 {
        return Err(io::Error::last_os_error());
    }
    if let Some(dir) = std::ptr::NonNull::new(unsafe { libc::fdopendir(fd) }) {
        Ok(DirEntries(dir))
    } else {
        let error = io::Error::last_os_error();
        unsafe {
            libc::close(fd);
        }
        Err(error)
    }
}

#[cfg(unix)]
impl Iterator for DirEntries {
    type Item = io::Result<(String, bool)>;

    fn next(&mut self) -> Option<Self::Item> {
        use std::ffi::CStr;
        loop {
            // The product targets Linux/OHOS; distinguish readdir EOF from an
            // I/O error so an unreadable listing is not sent as a partial copy.
            #[cfg(target_os = "linux")]
            unsafe {
                *libc::__errno_location() = 0;
            }
            let entry = unsafe { libc::readdir(self.0.as_ptr()) };
            if entry.is_null() {
                #[cfg(target_os = "linux")]
                {
                    let errno = unsafe { *libc::__errno_location() };
                    if errno != 0 {
                        return Some(Err(io::Error::from_raw_os_error(errno)));
                    }
                }
                return None;
            }
            let name = unsafe { CStr::from_ptr((*entry).d_name.as_ptr()) };
            if matches!(name.to_bytes(), b"." | b"..") {
                continue;
            }
            let mut info = std::mem::MaybeUninit::<libc::stat>::uninit();
            let fd = unsafe { libc::dirfd(self.0.as_ptr()) };
            if unsafe {
                libc::fstatat(
                    fd,
                    name.as_ptr(),
                    info.as_mut_ptr(),
                    libc::AT_SYMLINK_NOFOLLOW,
                )
            } != 0
            {
                return Some(Err(io::Error::last_os_error()));
            }
            let kind = unsafe { info.assume_init() }.st_mode & libc::S_IFMT;
            if kind != libc::S_IFREG && kind != libc::S_IFDIR {
                return Some(Err(io::Error::from(io::ErrorKind::InvalidData)));
            }
            return Some(
                name.to_str()
                    .map(|name| (name.to_owned(), kind == libc::S_IFDIR))
                    .map_err(|_| io::Error::from(io::ErrorKind::InvalidData)),
            );
        }
    }
}

#[cfg(unix)]
pub(super) fn available_bytes(path: &Path) -> io::Result<u64> {
    use std::os::fd::AsRawFd;
    let dir = File::open(path)?;
    let mut stat = std::mem::MaybeUninit::<libc::statvfs>::uninit();
    if unsafe { libc::fstatvfs(dir.as_raw_fd(), stat.as_mut_ptr()) } != 0 {
        return Err(io::Error::last_os_error());
    }
    let stat = unsafe { stat.assume_init() };
    let block = if stat.f_frsize == 0 {
        stat.f_bsize
    } else {
        stat.f_frsize
    };
    Ok((u128::from(stat.f_bavail) * u128::from(block)).min(u128::from(u64::MAX)) as u64)
}

#[cfg(windows)]
pub(super) fn available_bytes(path: &Path) -> io::Result<u64> {
    use std::os::windows::ffi::OsStrExt;
    #[link(name = "kernel32")]
    extern "system" {
        fn GetDiskFreeSpaceExW(
            directory: *const u16,
            caller: *mut u64,
            total: *mut u64,
            free: *mut u64,
        ) -> i32;
    }
    let wide: Vec<u16> = path.as_os_str().encode_wide().chain(Some(0)).collect();
    let mut free = 0;
    let ok = unsafe {
        GetDiskFreeSpaceExW(
            wide.as_ptr(),
            &mut free,
            std::ptr::null_mut(),
            std::ptr::null_mut(),
        )
    };
    if ok != 0 {
        Ok(free)
    } else {
        Err(io::Error::last_os_error())
    }
}

#[cfg(not(any(unix, windows)))]
pub(super) fn available_bytes(_: &Path) -> io::Result<u64> {
    Err(io::Error::from(io::ErrorKind::Unsupported))
}
