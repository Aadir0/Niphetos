<p align="center">
  <img src="site/assets/icon-512.png" width="128" height="128" alt="Niphetos icon">
</p>

<h1 align="center">Niphetos</h1>

<p align="center">It's snowing on your desktop.</p>

<p align="center">
  <sub>Windows 10 or 11 · macOS 14 or later · MIT Licensed</sub>
</p>

Niphetos is a lightweight desktop atmosphere app that lives in the system tray on Windows and the menu bar on macOS. Snow, autumn leaves, cherry blossom petals, and rain drift across your screen, interact with your windows and cursor, and come with interactive snowmen, Halloween mode, and dynamic lighting.

## Features

### Weather & Seasons
- **Snow:** Flakes sway in the breeze, pile up along the bottom of the screen and the tops of your windows (following rounded corners), slide off dragged or shaken windows, and burst into powder when a window closes or minimizes.
- **Autumn Leaves:** Leaves tumble and swing down, pile into textured heaps, scatter under your cursor, and can be swirled into a vortex (middle-hold).
- **Rain:** Rain streaks down and splashes on the ground, spatters window edges, forms beaded drops that run down glass with wet trails, and reacts to left-click splashes.
- **Cherry Blossom:** Pink petals glide and glint as they fall, pile up like leaves, and optionally wither before fading.
- **Mixed Mode:** Combine any two weather modes falling and piling together.

### Interactive Snowmen & Snowballs
- **Build & Play:** Middle-drag on accumulated snow to roll a snowball, then middle-click on snow or atop a base snowball to assemble a snowman with peppermint candy-stick hands. Left-click while holding a snowball to throw it, or right-click a snowman to break it apart.
- **Customize:** Left-click a snowman with `Shift` (hat), `Ctrl` (scarf), or `Alt` (hands/accessories) to cycle styles.

### Halloween Mode
- **Spooky Atmosphere:** Automatically active from October 30 to dawn on November 1, or toggleable anytime via **Mode › Halloween**. Glowing jack-o'-lanterns sit in the drift while ghosts rise up holding signs.
- **Pumpkin Snowmen:** Roll a lower base snowball and middle-click near it to top it with a scary carved glowing pumpkin head. Roaming Halloween snowmen hop back and forth across snowpiles and window edges.

### Dynamic Lighting
- **Placeable Light Sources:** Enable **Dynamic Lighting** and **Middle-Click Places Lights** to place and remove lights in open air (up to 16):
  - **Hanging Lamp:** Dangles from a flexible string-like chain that bends, slacks when lifted, and swings naturally with left-drag (right-drag to reposition).
  - **Point Light:** Floating radiant orb with soft multi-stage 360° glow.
  - **Street Stand Light:** Tall wrought-iron street lamp scaling dynamically with display height.
  - **Floodlight:** Wide-beam directional swinging spotlight.
- **Live Color & Intensity:** Choose from color presets or open **Custom Color...** to preview colors live on your lights without clicking OK, plus an **Intensity** slider (`0.25x`–`2.00x`).

### Controls & Settings
- **Atmosphere & Physics:** Sliders for **Intensity**, **Falling Opacity**, **Temperature**, **Wind**, **Fall Speed**, **Pile Drag** (control how much the cursor pushes snow/leaf piles), and **Swirl Strength / Radius**.
- **Display & System:** **Minecraft Snow Falling**, **3D Snow**, **Melt / Wither**, **Deep Interaction** (settles on desktop selection marquees), **Behind Windows**, **Show over Full Screen**, **Behind Taskbar**, **Show in Screenshots**, **Max Performance**, and **Open at Login**.
- **Low Overhead:** Pauses automatically when the screen sleeps, locks, or is covered by a full-screen app, and hides from screenshots/screen sharing by default.

## Building

### Windows
Requires Rust (with `x86_64-pc-windows-gnu` + WinLibs/MinGW or MSVC) and Windows 10/11:

```powershell
# Build and run in release mode
.\build-and-run.ps1

# Or build manually
cargo build --release --bin Niphetos --manifest-path windows/Cargo.toml
```

### Core Simulation Tests
```sh
cargo test --locked --manifest-path core/Cargo.toml
```

### macOS
```sh
./build.sh            # build/Snowhush.app, signed ad hoc
open build/Snowhush.app
```

## License

Licensed under the [MIT License](LICENSE).
