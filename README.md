# Ultimate YouTube-Inspired MPV Player

A complete, modular MPV configuration and custom Lua UI crafted to recreate the modern frosted-pill YouTube video player experience on **Arch Linux + Wayland (niri) + NVIDIA RTX 2050 Laptop GPU**.

---

## Features

- **Modern YouTube Frosted-Pill Aesthetic**
  - Subtle translucent glass pills (`50%` resting, `68%` hovered) and translucent dark popovers (`76%–78%` opacity) with crisp 1px inner borders and smooth top/bottom gradient scrims.
  - Bundled **Roboto** (`Regular`, `Medium`, `Bold`) static hinted TTF fonts inside `mpv/fonts/` — zero external font downloads required.
  - Embedded 24x24 vector SVG-to-ASS icons (razor-sharp at any DPI).
  - Smooth fade, hover-growth, gear-rotation, and slide transitions that automatically pause the tick timer when hidden (0% idle CPU overhead).

- **YouTube-Grade Timeline & Real Video Thumbnail Previews**
  - Red progress bar (`#FF0033`) with expanding track on hover, buffered/seekable range indicator (`demuxer-cache-state`), chapter dividers, and responsive scrubber handle.
  - Smooth 60fps click-to-seek and drag-to-seek across the entire timeline bar with live zero-lag scrubber tracking.
  - **Real frame-by-frame thumbnail previews** powered by [`thumbfast`](https://github.com/po5/thumbfast):
    - Generates actual frames on-the-fly for hovered timestamps.
    - Applies smooth anti-aliased rounded corners via LuaJIT FFI premultiplied alpha masking.
    - Maintains an in-session `/tmp` (`tmpfs`) LRU cache (default 64 frames) so scrubbing back and forth is instant without re-decoding.
    - Clamps thumbnail, timestamp pill, and chapter title cleanly inside screen edges.

- **Full Player Controls & Strict Zone-Based Input Routing**
  - Left cluster: Play/Pause/Replay circle, Previous/Next media pill, hover-expanding Volume slider pill + Mute, clickable Time pill (toggle remaining time), and dynamic Current Chapter pill.
  - Center pill: Quick drawer toggle (`^`) for Playlist & Chapters.
  - Right pill: Screenshot, Picture-in-Picture, Playlist/Chapters, Subtitles (`CC` with red active indicator), Settings (`⚙` with `HD`/`4K` badge), and Fullscreen.
  - Strict Z-ordered hit-testing: Modals → Settings Menu → Control Buttons/Sliders → Timeline → Empty Canvas (with VO window-drag prevention on interactive UI elements so drags and clicks never collide).

- **YouTube-Style Settings Popover**
  - **Main Menu**: Quick toggles (*Stable Volume / Normalization*, *Loop Video*) + submenus (*Audio track*, *Subtitles/CC*, *Playback speed*, *Video & Quality*) + *Stats for nerds* & *Keyboard shortcuts*.
  - **Playback Speed**: `0.25x` to `2x` presets plus `±0.05x` custom stepper.
  - **Subtitles**: Track selection, on/off toggle, font size, font family (`Roboto`, `Noto Sans`, `sans-serif`, `monospace`), color (`White`, `Yellow`, `Cyan`, `Green`), vertical position, and `±0.1s` sync delay.
  - **Audio**: Track selection, dynamic volume normalization (`dynaudnorm`), and `±0.1s` audio sync delay.
  - **Video**: Live Deinterlacing toggle, Debanding toggle, Scaling profile selector (`EWA Lanczos Sharp`, `Spline36`, `Bilinear`), and Hardware Decoding mode (`Auto-Safe NVDEC` vs `Software`).

---

## Bundled Typography

YouTube's HTML5 player interface uses **Roboto** (`"YouTube Noto", Roboto, Arial, Helvetica, sans-serif`) for timecodes, menus, quality labels, and captions, paired with proprietary *YouTube Sans* for display titles. Among open-source candidates (*Roboto*, *Inter*, *Open Sans*, *Noto Sans*), **Roboto** provides the closest glyph geometry, compact tabular-like proportions, and crisp legibility at OSD scale.

Static hinted `Roboto-Regular.ttf`, `Roboto-Medium.ttf`, and `Roboto-Bold.ttf` (Apache License 2.0, [`googlefonts/roboto-2`](https://github.com/googlefonts/roboto-2)) are bundled directly in `mpv/fonts/` and installed to `~/.config/mpv/fonts/`, so MPV loads them out of the box.

---

## Dependencies (Arch Linux)

Defined in [`dependencies/packages.txt`](dependencies/packages.txt):

| Package | Purpose |
| --- | --- |
| `mpv` | Media player (Arch `extra`, includes LuaJIT & libass) |
| `yt-dlp` | Streaming YouTube & web video URLs |
| `ffmpeg` | Media utilities & filter support |
| `ttf-roboto` | System-wide Roboto font registration |
| `noto-fonts` | Fallback Unicode / CJK glyph coverage |
| `wl-clipboard` | Wayland clipboard support |

---

## Installation

1. Download `mpvconf-archlinux.zip` from the GitHub Releases page (or clone this repository) and extract it:
   ```sh
   unzip mpvconf-archlinux.zip
   cd mpvconf
   ```
2. Run the installer:
   ```sh
   chmod +x install.sh uninstall.sh
   ./install.sh
   ```
   Options:
   - `./install.sh --skip-deps` — install configs, fonts, and scripts only without calling `pacman`.
   - `./install.sh -y` — pass `--noconfirm` to `pacman`.

What `install.sh` does:
- Verifies Arch Linux and installs missing packages from official repositories via `pacman -S --needed`.
- Backs up any existing configuration in `~/.config/mpv/` to `~/.config/mpv.backup.<timestamp>/`.
- Installs configuration files, bundled Roboto fonts, `thumbfast.lua`, and `youtube_player/` into `~/.config/mpv/` without overwriting unrelated user scripts.
- Records installed paths in `~/.config/mpv/.youtube-mpv-manifest` for safe uninstallation.

---

## Uninstallation

```sh
./uninstall.sh
```
`uninstall.sh` removes only files recorded in `~/.config/mpv/.youtube-mpv-manifest`, preserves all unrelated user scripts/configs, and offers to restore your pre-installation backup.

---

## Keyboard Shortcuts

| Key | Action |
| --- | --- |
| `Space` / `K` | Play / Pause |
| `F` / Double-Click | Toggle Fullscreen |
| `J` / `L` | Seek `-10s` / `+10s` |
| `Left` / `Right` | Seek `-5s` / `+5s` |
| `Shift+Left` / `Shift+Right` | Exact seek `-1s` / `+1s` |
| `0` – `9` | Jump to `0%` – `90%` |
| `,` / `.` | Frame step backward / forward |
| `Up` / `Down` / Wheel | Volume `±5%` |
| `Ctrl+Wheel` | Seek `±5s` |
| `M` | Mute / Unmute |
| `<` / `>` / `BS` | Playback speed `-0.25x` / `+0.25x` / Reset `1x` |
| `C` / `V` | Toggle Subtitles / Cycle Subtitle track |
| `Z` / `X` | Subtitle delay `-0.1s` / `+0.1s` |
| `A` | Cycle Audio track |
| `Ctrl+-` / `Ctrl+=` | Audio delay `-0.1s` / `+0.1s` |
| `G` / Right-Click | Toggle Settings menu |
| `P` / `H` | Toggle Playlist / Chapters drawer |
| `Shift+N` / `Shift+P` | Next / Previous playlist item |
| `Shift+I` | Toggle Picture-in-Picture |
| `S` / `Shift+S` | Screenshot (with subtitles / raw frame) |
| `I` | Toggle Stats for nerds |
| `?` / `F1` | Toggle Keyboard Shortcuts overlay |
| `D` / `B` / `Shift+L` | Toggle Deinterlace / Deband / Loop |

---

## Wayland, niri, and NVIDIA RTX 2050 Notes

- **Renderer & Hardware Decode**: `mpv.conf` uses `vo=gpu-next`, `gpu-context=auto`, `hwdec=auto-safe`, and `hwdec-codecs=all` so NVIDIA NVDEC accelerates H.264, HEVC, VP9, and AV1 on the RTX 2050 Laptop GPU under Wayland.
  - If you encounter driver-specific Vulkan issues on Wayland, switch `gpu-context=wayland` in `~/.config/mpv/mpv.conf` (EGL/OpenGL) or toggle `HWDEC` in **Settings → Video & Quality**.
- **niri Compositor & Picture-in-Picture**: Wayland prevents client windows from arbitrarily repositioning themselves. `Shift+I` sets `ontop=yes`, `border=no`, and `window-scale=0.35`. Combine with niri's floating toggle (`Mod+V`) to float and position the PiP window anywhere. See [`assets/other/niri-window-rules.kdl`](assets/other/niri-window-rules.kdl).

---

## Licenses

- Project configuration & `youtube_player` Lua scripts: **MIT** ([`LICENSES/LICENSE`](LICENSES/LICENSE))
- `thumbfast.lua`: **MPL-2.0** ([`LICENSES/LICENSE-thumbfast-MPL-2.0.txt`](LICENSES/LICENSE-thumbfast-MPL-2.0.txt))
- Bundled `Roboto` fonts (`mpv/fonts/`): **Apache-2.0** ([`LICENSES/LICENSE-Roboto-Apache-2.0.txt`](LICENSES/LICENSE-Roboto-Apache-2.0.txt))
- Vector icon geometry (Material Design Icons): **Apache-2.0** ([`LICENSES/THIRD_PARTY_NOTICES.txt`](LICENSES/THIRD_PARTY_NOTICES.txt))
