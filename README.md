# Jetiny

A lightweight macOS app for image compression and format conversion, video and animation to WebP/GIF, watermarking, batch file renaming, uniform image layouts, and web font conversion.

macOS 輕量圖片壓縮與轉檔工具，支援影片與動態圖片轉 WebP／GIF、自訂浮水印、批次修改檔名、統一版面、字體轉檔。

![Drop photos in, choose WebP, press Start](Screenshots/compress.gif)

Everything runs on your Mac. Files are never uploaded, and there is no account, tracking or advertising.

所有處理都在你的 Mac 上完成，不會上傳檔案，不需要帳號，也沒有追蹤與廣告。

## Features / 功能

Original files are never overwritten: when a name is already taken, the output is numbered instead. Outputs get a `_jetiny` suffix, which can be turned off for images, animations and videos.

原始檔永遠不會被覆寫：遇到同名檔案時，輸出檔會自動編號。輸出檔會加上 `_jetiny` 後綴，圖片、動態圖片與影片可以選擇不加。

### Image Compression / 圖片壓縮
- Input: JPEG, PNG, GIF, WebP, TIFF, BMP, HEIC, SVG, RAW (CR2, NEF, ARW, DNG, etc.), plus AVIF and JPEG XL when macOS can read them
- Output formats: JPEG, PNG, WebP, HEIC, AVIF, ICO (HEIC and AVIF are offered only when macOS can write them)
- ICO files hold any of 16, 24, 32, 48, 64, 128 and 256 px in one file, with transparency
- SVG is drawn at the width you choose, up to 4,096 px. An SVG that needs images, fonts or styles from outside the file is reported instead of being converted without them
- Adjustable quality (1–100%), max width, EXIF removal

* 可讀入：JPEG、PNG、GIF、WebP、TIFF、BMP、HEIC、SVG、RAW（CR2、NEF、ARW、DNG 等）；macOS 支援時也能讀 AVIF 與 JPEG XL
* 可輸出：JPEG、PNG、WebP、HEIC、AVIF、ICO（HEIC 與 AVIF 要 macOS 能寫入才會出現）
* 一個 ICO 檔可以放 16、24、32、48、64、128、256 px 的任意組合，支援透明
* SVG 照你設定的寬度繪製，最大 4,096 px。需要外部圖片、字型或樣式的 SVG 會回報失敗，不會轉出少東西的圖
* 可調品質（1–100%）、最大寬度，可移除 EXIF

![Image compression settings](Screenshots/compress.png)

### Video & Animation / 影片與動態圖片
- Convert videos (MP4, MOV and other formats macOS can play) to animated WebP or GIF
- Animated GIF, WebP and APNG keep their frames, frame timing and loop count (up to 1,000 frames)
- Animated WebP is usually much smaller than GIF
- Frame rate 1–30 fps for videos, max width control
- Frame and memory limits guard long conversions; if a conversion stops early because of them, the result says so instead of reporting success

* 影片（MP4、MOV 與其他 macOS 能播放的格式）轉成動態 WebP 或 GIF
* 動態 GIF、WebP、APNG 會保留每一幀、每幀的時間與循環次數（最多 1,000 幀）
* 動態 WebP 通常比 GIF 小很多
* 影片幀率可調 1–30 fps，也可以設最大寬度
* 轉很長的影片時有幀數與記憶體上限；因此提早停止時會明確說明，不會當成轉好了

![Three videos converted to animated WebP](Screenshots/video.gif)

### Watermark / 自訂浮水印
- Text watermark: custom font, size, weight, color, shadow
- Image watermark: adjustable size, opacity
- 9-position placement, rotation, tiling

* 文字浮水印：可選字體、大小、粗細、顏色與陰影
* 圖片浮水印：可調大小與透明度
* 九宮格位置、旋轉、重複鋪滿整張圖片

![A text watermark repeated across a photo](Screenshots/watermark.gif)

### Batch Rename / 批次修改檔名
- Format (text + separator + sequence number)
- Find & replace
- Add prefix / suffix
- By position: count to a character from the start or the end, then insert text, remove some characters or remove everything on one side of it, with an optional sequence number
- Live preview, conflict detection, undo support
- Files can take over each other's names, for example when renumbering `IMG_01`–`IMG_10` in a different order
- Case-only renames (`img` → `IMG`) work on case-insensitive disks

* 格式化（文字＋分隔符＋流水號）
* 取代文字
* 加入前綴或後綴
* 指定位置：從開頭或結尾數到第幾個字，插入文字、移除幾個字，或把某一側全部移除，也可以加流水號
* 即時預覽、檔名衝突檢查、可以復原
* 檔案之間可以互換名稱，例如把 `IMG_01`–`IMG_10` 換個順序重新編號
* 只改大小寫（`img` → `IMG`）在不分大小寫的磁碟上也能改

![Six photos renamed at once, with a live preview](Screenshots/rename.gif)

### Uniform Layout / 統一版面
- Fit a batch of differently sized images, such as logos, into canvases of the same size and export them as PNG
- Canvas size with aspect-ratio lock; 1×, 2× or 3× output
- Padding and 9-point alignment; images are scaled proportionally to fit inside the padding, never distorted
- Trims whitespace built into the source images (transparent or near-white margins), so built-in margins don't make some images look smaller than others
- Grid view to check the whole set at once, on a checkerboard, white or black background
- Per-image adjustments for scale and offset

* 把一批大小不一的圖片（例如 logo）放進同樣尺寸的版面，輸出成 PNG
* 版面尺寸可以鎖定比例，輸出倍率可選 1×、2×、3×
* 可設內距與九宮格對齊；圖片等比縮放到內距以內，不會變形
* 先裁掉圖片本身的留白（透明或接近白色的邊），自帶留白的圖才不會看起來比別張小
* 網格檢視可以一次看完整批，背景可切換方格、白底或黑底
* 每一張都能單獨調整縮放與位移

![Eight logos of different sizes fitted into canvases of the same size](Screenshots/layout.gif)

### Font Conversion / 字體轉檔
- Convert between TTF, OTF, WOFF and WOFF2, in batches, into one or more formats at a time
- WOFF2 is packed with Google's Brotli encoder at its smallest setting
- WOFF and WOFF2 convert back to an installable font: TTF or OTF, whichever the font was made as
- Opening WOFF2 files needs macOS 15.8.3 or later in macOS 15, 26.7.3 or later in macOS 26, or 27.2.1 or later; earlier versions have a security flaw there (CVE-2026-111497). Making WOFF2 files works on every version
- Every result is read back and compared with the original before it is saved
- Files holding several fonts (TTC, OTC) are not supported
- Font licenses differ: check that yours allows converting the font and using it on the web

* TTF、OTF、WOFF、WOFF2 批次互轉，一次可以輸出一種或多種格式
* WOFF2 用 Google 的 Brotli 以最高壓縮率製作
* WOFF 與 WOFF2 可以還原成能安裝的字體，照字體原本的類型輸出 TTF 或 OTF
* 讀取 WOFF2 需要 macOS 15.8.3 以上（macOS 15）、26.7.3 以上（macOS 26）或 27.2.1 以上，更早的版本有安全漏洞（CVE-2026-111497）。製作 WOFF2 不受影響，每個版本都可以
* 每個檔案存檔前都會讀回來，跟原檔比對
* 不支援一個檔案包含多套字體的 TTC、OTC
* 每套字體的授權不同，轉檔或放上網站前，請先確認授權允許

![Five fonts converted to WOFF2 and WOFF](Screenshots/fonts.gif)

## Requirements / 系統需求

- macOS 14.0+
- Universal app for Apple silicon and Intel
- Optimized for 8 GB RAM Macs

* macOS 14.0 以上
* 通用版 app，支援 Apple 晶片與 Intel
* 針對 8 GB 記憶體的 Mac 調校

## Download / 下載

Go to [Releases](../../releases) and download the latest `.zip` file.
Unzip and drag `Jetiny.app` to your Applications folder.

The app is not notarized by Apple. If macOS blocks it on first launch, open **System Settings → Privacy & Security** and click **Open Anyway**.

前往 [Releases](../../releases) 下載最新 `.zip`，解壓後將 `Jetiny.app` 拖到應用程式資料夾。

這個 app 沒有經過 Apple 公證。第一次開啟如果被擋下，請到「**系統設定 → 隱私權與安全性**」按「**強制打開**」。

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

接著在 Xcode 按 ⌘R 編譯並執行。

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
| [Swift-WebP](https://github.com/ainame/Swift-WebP) | 0.6.1 | Direct dependency (MIT) |
| [libwebp-Xcode](https://github.com/SDWebImage/libwebp-Xcode) | 1.5.0 | Transitive, via Swift-WebP; packages Google's libwebp (BSD-3-Clause) |
| [Brotli](https://github.com/google/brotli) | 1.2.1 | Encoder source, unmodified, in `Packages/Brotli` ([MIT](Packages/Brotli/LICENSE)) |

The full texts come with the app: **Jetiny > About Jetiny > Third-Party Licenses**.

完整授權文字附在 app 裡：**Jetiny > 關於 Jetiny > 第三方授權**。

## Author / 作者

Designed and developed by [Jetalk](https://jetalk.com)
