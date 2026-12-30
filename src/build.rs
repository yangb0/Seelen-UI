use std::{fs::create_dir, path::PathBuf};

use slu_utils::{checksums::CheckSums, signature::sign_minisign};

fn main() {
    let _ = create_dir("gen");

    let mut checksums = CheckSums::new();
    read_folder_recursive(PathBuf::from("static"), &mut |path| {
        checksums.add(&path).unwrap();
    });

    let target_dir = target_dir();
    let sums_path = target_dir.join("SHA256SUMS");
    checksums.write(&sums_path).unwrap();

    // Official release builds sign SHA256SUMS with the minisign key so the app can verify
    // its bundled static resources at startup. Local/fork builds have no access to that
    // private key: write a placeholder signature (required by the NSIS hooks) and expose a
    // compile-time flag so the runtime skips the whole integrity trust chain.
    let key = std::env::var("TAURI_SIGNING_PRIVATE_KEY").unwrap_or_default();
    let password = std::env::var("TAURI_SIGNING_PRIVATE_KEY_PASSWORD").unwrap_or_default();
    let signed = !cfg!(debug_assertions) && !key.is_empty() && !password.is_empty();

    // Emitting any rerun-if directive disables Cargo's default watch of the whole crate,
    // so explicitly watch `static/` to keep SHA256SUMS in sync with bundled resources.
    println!("cargo:rerun-if-changed=static");
    println!("cargo:rerun-if-env-changed=TAURI_SIGNING_PRIVATE_KEY");
    println!("cargo:rerun-if-env-changed=TAURI_SIGNING_PRIVATE_KEY_PASSWORD");
    println!("cargo:rustc-env=SEELEN_BUNDLE_SIGNED={signed}");

    if signed {
        sign_sha256sums(&sums_path, &key, password);
    } else {
        std::fs::write(
            sums_path.with_extension("sig"),
            "NOT SIGNED - signature verification disabled for this build",
        )
        .unwrap();
    }

    tauri_build::build();
}

fn target_dir() -> PathBuf {
    let out_dir = PathBuf::from(std::env::var("OUT_DIR").unwrap());
    // see <https://github.com/rust-lang/cargo/issues/5457>
    out_dir
        .parent()
        .unwrap()
        .parent()
        .unwrap()
        .parent()
        .unwrap()
        .to_path_buf()
}

fn read_folder_recursive<F>(path: PathBuf, cb: &mut F)
where
    F: FnMut(PathBuf),
{
    for entry in std::fs::read_dir(path).unwrap() {
        let entry = entry.unwrap();
        let path = entry.path();
        if path.is_dir() {
            read_folder_recursive(path, cb);
        } else {
            cb(path);
        }
    }
}

fn sign_sha256sums(path: &PathBuf, key_base64: &str, password: String) {
    let data = std::fs::read(path).expect("Failed to read SHA256SUMS file");
    let signature = sign_minisign(&data, key_base64, password).expect("Failed to sign data");

    let sig_path = path.with_extension("sig");
    std::fs::write(&sig_path, signature).expect("Failed to write signature");
}
