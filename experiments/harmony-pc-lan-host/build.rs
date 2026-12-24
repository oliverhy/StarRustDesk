// The wire peer is the application, not this private helper crate. In
// particular a pre-1.1.10 version disables RustDesk's file digest handshake.
fn main() {
    const APP: &str = "../../AppScope/app.json5";
    println!("cargo:rerun-if-changed={APP}");
    let app = std::fs::read_to_string(APP).expect("AppScope manifest");
    let version = app.lines()
        .find_map(|line| line.trim().strip_prefix("\"versionName\""))
        .and_then(|s| s.trim().strip_prefix(':'))
        .and_then(|s| s.trim().strip_prefix('"'))
        .and_then(|s| s.split_once('"').map(|entry| entry.0))
        .expect("application version");
    assert!(version.split('.').count() == 3 && version.split('.').all(|p| p.parse::<u32>().is_ok()));
    println!("cargo:rustc-env=SESAME_HOST_VERSION={version}");
}
