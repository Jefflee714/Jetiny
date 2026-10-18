# Jetiny

A lightweight macOS app for image compression and format conversion, video and animation to WebP/GIF, watermarking, batch file renaming, and uniform image layouts.

macOS 輕量圖片壓縮與轉檔工具，支援影片與動態圖片轉 WebP／GIF、自訂浮水印、批次修改檔名、統一版面。

## Features / 功能

Original files are never overwritten: every output gets a `_jetiny` suffix, numbered when the name is taken.

原始檔永遠不會被覆寫：輸出檔一律加上 `_jetiny` 後綴，同名時自動編號。

### Image Compression / 圖片壓縮
- Input: JPEG, PNG, GIF, WebP, TIFF, BMP, HEIC, RAW (CR2, NEF, ARW, DNG, etc.), plus AVIF and JPEG XL when macOS can read them
- Output formats: JPEG, PNG, WebP, HEIC, AVIF (HEIC and AVIF are offered only when macOS can write them)
- Adjustable quality (1–100%), max width, EXIF removal

### Video & Animation / 影片與動態圖片
- Convert videos (MP4, MOV and other formats macOS can play) to animated WebP or GIF
- Animated GIF, WebP and APNG keep their frames, frame timing and loop count (up to 1,000 frames)
- Animated WebP is usually much smaller than GIF
- Frame rate 1–30 fps for videos, max width control
- Frame and memory limits guard long conversions; if a conversion stops early because of them, the result says so instead of reporting success

### Watermark / 自訂浮水印
- Text watermark: custom font, size, weight, color, shadow
- Image watermark: adjustable size, opacity
- 9-position placement, rotation, tiling

### Batch Rename / 批次修改檔名
- Format (text + separator + sequence number)
- Find & replace
- Add prefix / suffix
- Live preview, conflict detection, undo support
- Case-only renames (`img` → `IMG`) work on case-insensitive disks

### Uniform Layout / 統一版面
- Fit a batch of differently sized images, such as logos, into canvases of the same size and export them as PNG
- Canvas size with aspect-ratio lock; 1×, 2× or 3× output
- Padding and 9-point alignment; images are scaled proportionally to fit inside the padding, never distorted
- Trims whitespace built into the source images (transparent or near-white margins), so built-in margins don't make some images look smaller than others
- Grid view to check the whole set at once, on a checkerboard, white or black background
- Per-image adjustments for scale and offset

## Requirements / 系統需求

- macOS 14.0+
- Optimized for 8 GB RAM Macs

## Download / 下載

Go to [Releases](../../releases) and download the latest `.zip` file.
Unzip and drag `Jetiny.app` to your Applications folder.

前往 [Releases](../../releases) 下載最新 `.zip`，解壓後將 `Jetiny.app` 拖到應用程式資料夾。

## Build from Source / 從原始碼編譯

### Prerequisites / 前置需求

- Xcode 16+
- [XcodeGen](https://github.com/yonaskolb/XcodeGen)

```bash
brew install xcodegen
```

### Build / 編譯

```bash
git clone https://github.com/Jefflee714/Jetiny.git
cd Jetiny
xcodegen generate
open Jetiny.xcodeproj
```

Then build and run in Xcode (⌘R).

### Release Build / 發佈編譯

```bash
xcodegen generate
xcodebuild -project Jetiny.xcodeproj -scheme Jetiny -configuration Release build
```

## Localization / 多語系

Jetiny supports **Traditional Chinese** and **English**.
Switch language from the menu: **Jetiny > Language**.

Jetiny 支援**繁體中文**和**英文**，可從選單 **Jetiny > 語言** 切換。

### Add a New Language / 新增語言

Translations are managed in `Jetiny/App/Localizable.xcstrings` (String Catalog).

Add your translations to `Jetiny/App/Localizable.xcstrings` and build. **No code changes needed** — the language list is read from `Bundle.main.localizations`, and the display name comes from the system, so a new language appears in the menu automatically.

翻譯集中在 `Jetiny/App/Localizable.xcstrings`（String Catalog）。

在 `Jetiny/App/Localizable.xcstrings` 加入翻譯後 build 即可，**不需要改任何程式碼** —— 語系清單從 `Bundle.main.localizations` 讀取，顯示名稱由系統提供，新語言會自動出現在選單。

## Contributing / 貢獻

Contributions are welcome. Please read [CONTRIBUTING.md](CONTRIBUTING.md) before opening a pull request — it includes the Contributor License Agreement, hard rules, and build requirements.

歡迎貢獻。送出 pull request 前請先閱讀 [CONTRIBUTING.md](CONTRIBUTING.md)，內含貢獻者授權協議、硬規則與編譯要求。

Opening an issue does not require agreeing to the CLA. 開 issue 不需要同意 CLA。

## License / 授權

**Copyright © 2026 Jefflee (Jetalk). All rights reserved.**

Jetiny is **dual-licensed**:

- **Open source use** — licensed under the [GNU General Public License v3.0](LICENSE). You may use, modify, and redistribute Jetiny under the terms of the GPL-3.0.
- **Commercial use** — a separate commercial license is available from the copyright holder for use cases that the GPL-3.0 does not permit. Contact [Jetalk](https://jetalk.com) for enquiries.

As the sole copyright holder, Jetalk reserves the right to license this software under terms other than the GPL-3.0. This does not affect your rights under the GPL-3.0 for any version you have already received.

---

Jetiny 採**雙授權**：

- **開源使用** — 採用 [GPL-3.0 授權](LICENSE)，你可以依 GPL-3.0 條款使用、修改與再散布。
- **商業使用** — GPL-3.0 不允許的使用情境，可另行洽詢商業授權。請聯繫 [Jetalk](https://jetalk.com)。

作為唯一著作權人，Jetalk 保留以 GPL-3.0 以外條款授權本軟體的權利。這不影響你對已取得版本依 GPL-3.0 所享有的權利。

### Third-Party Licenses / 第三方授權

| Dependency | Version | Note |
|---|---|---|
| [Swift-WebP](https://github.com/ainame/Swift-WebP) | 0.6.1 | Direct dependency |
| [libwebp-Xcode](https://github.com/SDWebImage/libwebp-Xcode) | 1.5.0 | Transitive, via Swift-WebP |

## Author / 作者

Designed and developed by [Jetalk](https://jetalk.com)
