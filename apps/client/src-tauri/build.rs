fn main() {
    #[cfg(target_os = "macos")]
    {
        println!("cargo:rerun-if-changed=macos");
        cc::Build::new()
            .files(["macos/AIMOCard.m", "macos/AIMOCardModel.m"])
            .flag("-fobjc-arc")
            .flag("-fblocks")
            .compile("aimo_card");
        // The card's @available checks emit __isPlatformVersionAtLeast. Rust
        // links with -nodefaultlibs, so supply Clang's macOS builtins explicitly.
        let runtime = std::process::Command::new("xcrun")
            .args([
                "--sdk",
                "macosx",
                "clang",
                "-print-file-name=libclang_rt.osx.a",
            ])
            .output()
            .expect("failed to locate the macOS Clang runtime");
        let path = String::from_utf8(runtime.stdout).expect("invalid Clang runtime path");
        let path = std::path::Path::new(path.trim());
        assert!(
            runtime.status.success() && path.is_absolute() && path.is_file(),
            "missing macOS Clang runtime: {}",
            path.display()
        );
        println!("cargo:rustc-link-arg={}", path.display());

        for framework in ["AppKit", "WebKit", "QuartzCore", "ServiceManagement"] {
            println!("cargo:rustc-link-lib=framework={framework}");
        }
    }
    tauri_build::build()
}
