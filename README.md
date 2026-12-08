# Ultimate YouTube-Inspired MPV Player

A complete, modular MPV configuration and custom Lua UI crafted to recreate the modern frosted-pill YouTube video player experience while providing full desktop media player capabilities across **Linux distributions (Arch, Manjaro, Debian, Ubuntu, Linux Mint, Fedora, openSUSE)** on Wayland and X11.

---

## Features

- **Modern YouTube Frosted-Pill Aesthetic**
  - Subtle translucent glass pills (`50%` resting, `68%` hovered) and translucent dark popovers (`76%–78%` opacity) with crisp 1px inner borders and smooth top/bottom gradient scrims.
  - Bundled **Roboto** (`Regular`, `Medium`, `Bold`) static hinted TTF fonts inside `mpv/fonts/` — zero external font downloads required.
  - Embedded 24x24 vector SVG-to-ASS icons (razor-sharp at any DPI).

- **YouTube-Grade Timeline & Real Video Thumbnail Previews**
  - Red progress bar (`#FF0033`) with expanding track on hover, buffered/seekable range indicator (`demuxer-cache-state`), chapter dividers, and smooth 60fps click/drag seeking across the entire bar.
  - **Real frame-by-frame thumbnail previews** powered by [`thumbfast`](https://github.com/po5/thumbfast), with LuaJIT FFI anti-aliased rounded corners and an in-session `/tmp` (`tmpfs`) LRU cache.

- **Desktop Folder Auto-Playlist & Natural Sorting**
  - Opening any local video automatically discovers supported video files in the same folder (ignoring images, audio files, and documents) and sorts them naturally (`Video 1`, `Video 2`, `Video 10`).
  - **Smart Previous / Next**: Clicking **Next** advances through the folder playlist; clicking **Previous** restarts the current video when > 5s into playback (press again within 1.5s to jump to the previous video).
  - **Full Playlist Drawer (`P` / `^`)**: View all discovered/queued videos, click any item to play immediately, reorder items (`↑`/`↓`), remove items (`×`), clear queue, toggle Shuffle & Playlist Repeat, add files or folders via native file dialogs, and save/restore a temporary session playlist.

- **External Audio & External Subtitle Loading**
  - **Load external audio file...** (`Alt+A` or **Settings → Audio track**): Opens a Wayland-native file picker (`zenity`) for `.mp3`, `.flac`, `.wav`, `.aac`, `.m4a`, `.ogg`, `.opus`, etc., loads it as an audio track on the current video, switches seamlessly between original and external audio, adjusts `±0.1s` delay, and lets you unload external audio tracks.
  - **Load subtitle file...** (`Alt+S` or **Settings → Subtitles/CC**): Opens a native file picker for `.srt`, `.ass`, `.ssa`, `.vtt`, `.sub`, etc., pairs with automatic matching sidecar detection (`sub-auto=fuzzy`), and preserves all font/size/color/position/delay controls.

- **Dedicated Screenshots (`/home/stitch/Pictures/Screenshots`)**
  - Click the Screenshot button (or press `S` / `Shift+S` for raw video frame) to save collision-free PNG frames named `<VideoName>_<Timestamp>.png` directly to `/home/stitch/Pictures/Screenshots` (auto-created if missing, with explicit error feedback if unavailable).

- **Complete Desktop Player Control Menu (`G` / Right-Click)**
  - **Open file...** / **Open folder...** (`Ctrl+O` / `Shift+O`)
  - **Playback controls**: Play/Pause, Stop, Restart, Prev/Next, Seek ±10s, A-B Repeat, Loop Video, Playlist Repeat, Shuffle, and Playback Speed (`0.25x–2x` + custom `±0.05x`).
  - **Audio**: External audio loading/unloading, track switcher, Stable Volume (`dynaudnorm`), `±0.1s` delay & reset.
  - **Subtitles**: External subtitle loading/unloading, track switcher, enable/disable, style & sync delay.
  - **Video & Quality**: Screenshot, Aspect Ratio (`Auto`, `16:9`, `4:3`, `21:9`, `1:1`), Rotation (`0°`, `90°`, `180°`, `270°`), Zoom/Crop (`panscan`), Color Adjustments (Brightness, Contrast, Saturation, Gamma), Deinterlacing, Debanding, Scaler & HWDEC.

---

## Bundled Typography

YouTube's HTML5 player interface uses **Roboto** (`"YouTube Noto", Roboto, Arial, Helvetica, sans-serif`) for timecodes, menus, quality labels, and captions. Static hinted `Roboto-Regular.ttf`, `Roboto-Medium.ttf`, and `Roboto-Bold.ttf` (Apache License 2.0, [`googlefonts/roboto-2`](https://github.com/googlefonts/roboto-2)) are bundled directly in `mpv/fonts/` and installed to `~/.config/mpv/fonts/`, so MPV loads them automatically.

---

## Supported Linux Distributions & Dependencies

Defined in [`dependencies/packages.txt`](dependencies/packages.txt). `install.sh` inspects `/etc/os-release` (`ID`, `ID_LIKE`, `VERSION_ID`) and maps dependencies automatically:

| Distribution Family | Package Manager | Required Packages | Recommended / Optional Packages |
| --- | --- | --- | --- |
| **Arch Linux / Manjaro / EndeavourOS** | `pacman` | `mpv`, `ffmpeg` | `yt-dlp`, `zenity`, `ttf-roboto`, `noto-fonts`, `wl-clipboard` |
| **Debian / Ubuntu / Linux Mint** | `apt` | `mpv`, `ffmpeg` | `yt-dlp`, `zenity`, `fonts-roboto`, `fonts-noto-core`, `wl-clipboard` |
| **Fedora** *(RPM Fusion Free for `mpv`/`ffmpeg`)* | `dnf` | `mpv`, `ffmpeg` *(or `ffmpeg-free`)* | `yt-dlp`, `zenity`, `google-roboto-fonts`, `google-noto-sans-fonts`, `wl-clipboard` |
| **openSUSE Tumbleweed / Leap** | `zypper` | `mpv`, `ffmpeg` *(or `ffmpeg-7`)* | `yt-dlp`, `zenity`, `google-roboto-fonts`, `google-noto-fonts`, `wl-clipboard` |

> **Desktop-independent dialogs**: Native file/folder pickers support `zenity` (default installed if none present), `kdialog`, and `yad` across GNOME, KDE, niri, Sway, Hyprland, XFCE, and Cinnamon.

---

## Installation

1. Download `mpvconf-linux.zip` from the GitHub Releases page and extract it:
   ```sh
   unzip mpvconf-linux.zip
   cd mpvconf
   ```
2. Run the cross-distribution installer:
   ```sh
   chmod +x install.sh
   ./install.sh
   ```
   Options:
   - `./install.sh --skip-deps` — install configs, bundled fonts, and scripts only without invoking the system package manager.
   - `./install.sh -y` — auto-confirm package manager prompts.

What `install.sh` does:
- Detects your Linux distribution via `/etc/os-release`, checks already-installed packages, and installs only missing dependencies.
- Verifies that the installed `mpv` build has Lua scripting enabled and checks `mpv --vo=help` (automatically switching the installed copy to `vo=gpu` on older distro builds that lack `gpu-next`).
- Backs up any existing `~/.config/mpv/` configuration to `~/.config/mpv.backup.<timestamp>/`, preserves unrelated user scripts, and writes `~/.config/mpv/.youtube-mpv-manifest` for safe uninstallation via `./uninstall.sh`.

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
| `Alt+S` / `Alt+A` | Load External Subtitle / Load External Audio |
| `Z` / `X` | Subtitle delay `-0.1s` / `+0.1s` |
| `A` | Cycle Audio track |
| `Ctrl+-` / `Ctrl+=` | Audio delay `-0.1s` / `+0.1s` |
| `Ctrl+O` / `Shift+O` | Open Video File(s) / Open Video Folder |
| `G` / Right-Click | Toggle Settings menu |
| `P` / `H` | Toggle Playlist / Chapters drawer |
| `Shift+N` / `Shift+P` | Next / Previous (or Restart) Video |
| `Shift+I` | Toggle Picture-in-Picture |
| `S` / `Shift+S` | Save Screenshot (with subs / raw frame) to `/home/stitch/Pictures/Screenshots` |
| `I` | Toggle Stats for nerds |
| `?` / `F1` | Toggle Keyboard Shortcuts overlay |
| `D` / `B` / `Shift+L` / `Alt+L` | Toggle Deinterlace / Deband / Loop / A-B Loop |

---

## Customization

- **Screenshot directory & Playlist behavior**: Edit `~/.config/mpv/script-opts/youtube_player.conf`:
  - `screenshot_dir=/home/stitch/Pictures/Screenshots`
  - `auto_load_folder=yes`
  - `prev_restart_threshold=5`
- **Wayland / niri / NVIDIA RTX 2050**: `mpv.conf` uses `vo=gpu-next`, `gpu-context=auto`, `hwdec=auto-safe`, and `hwdec-codecs=all`. See [`assets/other/niri-window-rules.kdl`](assets/other/niri-window-rules.kdl) for optional floating PiP rules.

---

## Licenses

- Project configuration & `youtube_player` Lua scripts: **MIT** ([`LICENSES/LICENSE`](LICENSES/LICENSE))
- `thumbfast.lua`: **MPL-2.0** ([`LICENSES/LICENSE-thumbfast-MPL-2.0.txt`](LICENSES/LICENSE-thumbfast-MPL-2.0.txt))
- Bundled `Roboto` fonts (`mpv/fonts/`): **Apache-2.0** ([`LICENSES/LICENSE-Roboto-Apache-2.0.txt`](LICENSES/LICENSE-Roboto-Apache-2.0.txt))
- Vector icon geometry (Material Design Icons): **Apache-2.0** ([`LICENSES/THIRD_PARTY_NOTICES.txt`](LICENSES/THIRD_PARTY_NOTICES.txt))
