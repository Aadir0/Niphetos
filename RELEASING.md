# Releasing

```sh
./release.sh 0.2.0 "What changed"
```

Bumps the version, signs and notarizes the macOS build, and publishes release artifacts to GitHub Releases.

## Windows

`windows/` is the Windows app (**Niphetos**) in Rust, built on the shared platform-independent `core/` simulation (`cargo test --locked --manifest-path core/Cargo.toml`).

- **Direct binary:** `cargo build --locked --release --bin Niphetos --manifest-path windows/Cargo.toml` produces `windows/target/release/Niphetos.exe`.
- **Installer:** `windows/build.sh` builds the app and its per-user installer into `dist/Niphetos-Setup.exe` (no administrator rights required; `Niphetos.exe --uninstall` removes it).
- **Microsoft Store package:** `windows/store/pack.ps1` packages `Niphetos.exe`, `windows/store/AppxManifest.xml`, and `windows/store/Assets` into `dist/Niphetos.msix` using `makeappx.exe`.

## macOS

One-time setup on the macOS release machine:

- a "Developer ID Application" certificate in the keychain;
- a notarytool profile: `xcrun notarytool store-credentials snowhush --apple-id <apple-id> --team-id <team-id>`;
- the Sparkle EdDSA private key in the login keychain (`.build/sparkle-tools/bin/generate_keys`); its public key is `SUPublicEDKey` in `Resources/Info.plist`;
- for cross-compiling Windows from macOS: `rustup target add x86_64-pc-windows-msvc` and `cargo install cargo-xwin`.

## Checks

Every pull request and every push to `main` runs `.github/workflows/ci.yml` on GitHub:

- **Simulation tests (`ubuntu-latest`):** `cargo fmt --check` on `core/` and `windows/`, plus `cargo test --locked --manifest-path core/Cargo.toml`.
- **Windows app (`windows-latest`):** `cargo build --locked --release --bin Niphetos --manifest-path windows/Cargo.toml` and `windows/store/pack.ps1` (uploading `dist/Niphetos.msix` as `niphetos-msix`).
- **Mac app (`macos-latest`):** `swift build -c release`.
