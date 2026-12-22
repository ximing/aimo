fn main() {
    #[cfg(target_os = "macos")]
    {
        println!("cargo:rerun-if-changed=macos");
        cc::Build::new()
            .files(["macos/AIMOCard.m", "macos/AIMOCardModel.m"])
            .flag("-fobjc-arc")
            .flag("-fblocks")
            .compile("aimo_card");
        for framework in ["AppKit", "WebKit", "QuartzCore", "ServiceManagement"] {
            println!("cargo:rustc-link-lib=framework={framework}");
        }
    }
    tauri_build::build()
}
