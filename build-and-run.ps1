$ErrorActionPreference = "Stop"

$winlibs = "C:\Users\Anuj Chauhan\AppData\Local\Microsoft\WinGet\Packages\BrechtSanders.WinLibs.POSIX.MSVCRT_Microsoft.Winget.Source_8wekyb3d8bbwe\mingw64\bin"
if (Test-Path $winlibs) {
    $env:PATH = "$winlibs;$env:PATH"
}

$env:RUSTFLAGS = "-C link-self-contained=yes"

Get-Process Snowhush -ErrorAction SilentlyContinue | Stop-Process -Force
Get-Process Snowmate -ErrorAction SilentlyContinue | Stop-Process -Force

cargo +stable-x86_64-pc-windows-gnu build --release --manifest-path "$PSScriptRoot\windows\Cargo.toml"

Start-Process -FilePath "$PSScriptRoot\windows\target\release\Snowmate.exe"
