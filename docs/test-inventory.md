# Jetiny 測試清單

盤點日期 **2026-08-01**，對應 commit `918e7bd`（v1.2.2）。2026-10-18 補上壓縮模組的 `AnimationOutputTests`（14 個）。

```bash
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcodebuild -project Jetiny.xcodeproj -scheme Jetiny -destination 'platform=macOS' test
```

**143 個測試 ／ 14 個 suite ／ 全過。** 框架是 Swift Testing（`import Testing`，非 XCTest）。

測試檔住在它測的那一層底下（`Jetiny/Core/Tests/`、`Jetiny/Modules/X/Tests/`），`project.yml` 用萬用字元收，**新模組加測試不需要改 `project.yml`**。

## 分佈

| 層 ／ 模組 | suite | 測試數 |
|---|---:|---:|
| `Core` | 3 | 31 |
| `Modules/Canvas` | 5 | 72 |
| `Modules/Rename` | 4 | 20 |
| `Modules/Compression` | 2 | 20 |
| **合計** | **14** | **143** |

**這個分佈本身就是結論**：Canvas 佔了一半，而**壓縮 —— 這個 app 的主功能 —— 在 2026-10-18 之前只有 6 個，而且全部在測錯誤訊息的字串，一個都沒碰到影像管線**。現在動畫輸出與 HEIC／AVIF 輸出有了編碼再解碼的測試，但 JPEG／PNG／WebP 靜態圖的管線仍然沒有。詳見末節「沒有測試的地方」。

---

## `Core` — 31 個

### `BatchRunnerTests`（11）— 排程、併發上限、取消

- Every unit runs and outcomes are counted
- Progress reaches exactly 1.0 when everything is terminal
- An empty batch does not run and leaves progress at zero
- A second run resets the counts from the first
- Explicit concurrency override is respected
- An exclusive unit forces the whole batch to run one at a time
- A heavy unit caps concurrency at two
- Concurrency never exceeds the number of units
- Cancelling stops new work and still reaches full progress
- Cancellation state is cleared for the next run
- isRunning is false once the batch settles

### `FileDiscoveryTests`（11）— 目錄走訪的守衛

- A directory is walked recursively
- A file passed directly is taken without being walked
- A URL that does not exist is skipped rather than failing the scan
- Hidden files and .DS_Store are skipped
- A symlink pointing at nothing is skipped
- Directories themselves are never returned as items
- Returning nil from make rejects a file
- A rejected file does not consume the limit
- The limit caps how many items one scan returns
- The limit is shared across several inputs, not applied per input
- An empty input list yields nothing

### `OutputPathTests`（9）— **最高準則的實作本體**：永不覆寫原檔

- Output path is never equal to the source path
- A source already ending in _jetiny still produces a different path
- Collision appends an incrementing counter
- Counter keeps incrementing past existing numbered outputs
- Generated output paths never collide with an existing file
- Output extension follows the requested format, not the source
- An explicit output directory is honoured
- Names containing spaces and dots are handled
- Concurrent callers never receive the same output path

> 最後一項的保證比名字聽起來弱 —— `NSLock` 只序列化名稱計算，不佔位。見 [known-issues.md](known-issues.md) 第一節第 8 條。

---

## `Modules/Canvas` — 72 個

### `CanvasLayoutTests`（18）— 版面計算：永不裁切、永不變形

- Content is never cropped: the frame stays inside the canvas
- Content is never distorted: the aspect ratio survives
- Centred content leaves equal margins on opposite sides
- A wide logo touches the padding on the left and right
- Zero padding puts a matching shape flush against the canvas edge
- Top-left alignment sits against the padding, not the canvas
- Every alignment keeps the same size, only the position moves
- A small logo is enlarged to the safe box when upscaling is allowed
- A small logo keeps its own size when upscaling is off
- A logo larger than the canvas is shrunk even with upscaling off
- A horizontal nudge moves the frame without resizing it
- A scale override multiplies the scale the rules produced
- An untouched override changes nothing
- Zero-sized content produces a degenerate placement, not a crash
- Non-finite content produces a degenerate placement, not a NaN
- Padding wider than the canvas squeezes rather than inverting
- Extreme aspect ratios stay finite and positive
- Asymmetric padding produces an asymmetric safe box

### `CanvasSettingsTests`（18）— 比例鎖與等比縮放（無標題，列函數名）

- edgeIsClampedToTheAllowedRange
- settersClampInsteadOfStoringNonsense
- dimensionsMoveIndependentlyWhenUnlocked
- lockCapturesTheCurrentProportions
- widthCarriesHeightWhileLocked
- heightCarriesWidthWhileLocked
- ratioSurvivesRepeatedEdits
- unlockingLetsDimensionsSeparateAgain
- thumbnailKeepsCanvasProportions
- thumbnailScalesPaddingWithTheCanvas
- thumbnailDropsTheOutputMultiplier
- thumbnailLeavesAnAlreadySmallCanvasAlone
- thumbnailConvertsNudgesToItsOwnScale
- outputMultiplierConvertsNudgesToo
- nudgeConversionLeavesScaleAndTrimAlone
- nudgeConversionIsIdentityAtOneToOne
- nudgedArtworkLandsAtTheSameRelativeSpotAtEverySize
- carriedDimensionStaysInRange

> 後半那批是 v1.2.1「位移沒跟著等比縮放」那個 bug 補出來的。`nudgedArtworkLandsAtTheSameRelativeSpotAtEverySize` 是其中的關鍵斷言。

### `CanvasRendererTests`（16）— 算圖與寫檔

- Artwork lands where the placement says, measured from the top
- Top-left alignment puts artwork in the top-left of the output
- Centred artwork leaves the canvas edges empty
- A transparent background leaves the canvas clear
- A solid background fills the whole canvas
- The composed image is exactly the canvas size
- Cropping keeps the artwork, not the transparent area beside it
- Trimming off leaves the image untouched
- A per-item override can turn trimming off for one image
- An image with nothing in it fails rather than producing a blank canvas
- A full render writes a canvas-sized PNG beside the source
- **Rendering never touches the source file**
- **A second render of the same source does not overwrite the first**
- Built-in padding is removed, so the artwork fills the safe box
- Working resolution has headroom over the output but stays bounded
- A 2× multiplier scales the canvas and the padding together

### `CanvasArtworkCacheTests`（10）— 快取 key 的雙向驗證（無標題，列函數名）

正向（這些必須讓 key 改變）：

- trimToggleChangesTheKey
- trimModeChangesTheKey
- trimToleranceChangesTheKey
- perImageTrimOverrideChangesTheKey
- differentFilesGetDifferentKeys
- rewritingTheFileChangesTheKey

反向（這些**不該**讓 key 改變）：

- redundantOverrideKeepsTheSameKey
- placementControlsDoNotChangeTheKey
- nudgingOneImageDoesNotChangeTheKey
- canvasSizeDoesNotChangeTheThumbnailKey

> 反向案例跟正向一樣重要：key 太敏感＝快取沒用，key 不夠敏感＝顯示過期內容，而後者看起來像「隨機有幾張沒反應」。`rewritingTheFileChangesTheKey` 是抓到「`URL` 會快取 resource values」那個 bug 的那一個。

### `ContentBoundsTests`（10）— 內容邊界偵測

- A shape on a transparent background is located exactly
- The vertical origin is the top of the image, not the bottom
- Artwork already flush to the edges returns the whole image
- A fully transparent image has no artwork
- A single opaque pixel is found
- A dark shape on white is located when trimming near-white
- An all-white image has no artwork
- Tolerance decides how close to white still counts as background
- Auto uses the alpha channel when the file has one
- Auto falls back to near-white for a file with no alpha channel

---

## `Modules/Rename` — 20 個

### `RenameConflictTests`（9）— 衝突偵測與檔名驗證

- Format mode assigns distinct sequential names
- Extensions are preserved when renaming
- Two files reduced to the same name are flagged as conflicting
- ⚠️ Case-only differences are treated as conflicting on a case-insensitive volume
- Slash and colon in the produced name are rejected
- Filename length limit counts UTF-8 bytes, not characters
- A name just under the byte limit is accepted
- A name that does not change is marked unchanged, not conflicting
- Reducing a name to nothing is flagged as empty

> ⚠️ **那一項的標題騙人，而且現在與實際行為相反。** 它的 body 沒有測「大小寫只差一字的目標會衝突」—— 實際斷言的是「序號模式對大小寫變體來源仍給出相異名稱」。v1.2.2 之後純大小寫改名**是允許的**（見下方 `RenameCaseOnlyTests`），所以這個標題會誤導讀的人。**待改名，見末節。**

### `RenameCaseOnlyTests`（6）— 只改大小寫（v1.2.2 新增）

- A case-only rename is not reported as an existing file
- A case-only rename actually lands on disk
- A case change in part of a longer name is allowed too
- Renaming back down to lower case works as well
- A target that is a genuinely different file is still flagged
- A blocked rename leaves both files untouched

### `RenameSourceCollisionTests`（3）— 目標被批次成員佔住（v1.2.2 新增）

- A target held by an unchanged source is reported as existing
- The preview verdict matches what execution actually does
- A target held by a source that moves away is not flagged

### `RenameOutcomeTests`（2）— 結構化錯誤的訊息完整性

- Every skip reason produces a non-empty message
- Every failure produces a non-empty message

---

## `Modules/Compression` — 20 個

### `ProcessingFailureTests`（6）— **只有錯誤型別，沒有影像管線**

- Wrapping preserves our own failure cases
- Wrapping a foreign error produces .underlying
- Every failure case produces a non-empty message
- webpEncodingFailed includes the underlying detail
- underlying passes its message through unchanged
- localizedDescription works when the failure escapes as a generic Error

### `AnimationOutputTests`（14）— 動畫與新格式：**實際編出檔案，再用 ImageIO 解碼回來檢查**

2026-10-18 新增，是壓縮模組第一批碰到編碼管線的測試。檢查的是幀數、每幀時間、循環次數、尺寸、透明度、輸出格式與檔名，**不檢查視覺品質**。新增時做過反測：故意拿掉「還原半透明像素」「保留每幀時間」「偵測動畫」「寫入循環次數」四個判斷，對應的測試都會失敗。

- Animated WebP keeps every frame, its timing and its loop count
- GIF sink writes every frame with its delay
- Finishing a sink that never received a frame fails instead of writing an empty file
- Half-transparent pixels reach libwebp with straight, not premultiplied, alpha
- A multi-frame GIF is an animation; a single-frame GIF stays a still
- An animated GIF converts to animated WebP with its own timing and loop count, source untouched
- An animated GIF re-encodes to a smaller GIF when GIF and a max width are chosen
- A video converts to animated WebP at the chosen frame rate
- A video still converts to GIF when GIF is chosen
- The still formats on offer are exactly those this Mac can write
- AVIF and JPEG XL files are accepted exactly when this Mac can read them
- HEIC and AVIF outputs decode back as that format at full size, transparency kept（參數化，HEIC／AVIF 各一次；系統寫不出的格式略過）
- A large animation runs alone; a small one may share the machine（v1.3.1，深掃發現；用 3000² 的 APNG，因為 ImageIO 解不開這麼大的 GIF）
- Absurd frame delays and loop counts are clamped instead of overflowing（v1.3.1，深掃發現；修正前會讓測試程式直接當掉）

---

## 沒有測試的地方

按風險排序。**這一節比上面的清單重要** —— 上面說的是防住了什麼，這裡說的是沒防住什麼。

1. **壓縮的靜態圖管線（JPEG／PNG／WebP）仍然沒有測試。** 品質設定、EXIF 移除、靜態 WebP 編碼、浮水印、影片截斷偵測（碰到幀數上限或記憶體保護）都沒有。2026-10-18 起有測試的只有動畫輸出與 HEIC／AVIF 輸出。
2. **ViewModel 層完全沒有測試。** v1.2.2 修的那個 bug，讓「整批不能開始」的 guard 就在 `RenameViewModel`，service 層測試打不到它 —— 所以那次修復的**按鈕狀態**至今只能靠 GUI 驗。
3. **`WatermarkService` 的尺寸與 anchor 計算測不到** —— 是 `private static`，要測得先放寬可見性。
4. **CoreGraphics 實際輸出的視覺品質不在測試涵蓋範圍。** 編碼品質、浮水印外觀只能人工看（動畫的幀數與每幀時間已經有測試）。**「測試通過」不等於「功能正確」**，涉及編碼輸出的改動仍必須實際開 app 驗證。
5. **沒有 UI 測試。**
6. **Release 組態跑不了測試** —— `@testable import` 需要 `ENABLE_TESTABILITY`，Release 預設關閉。繞法是用 `swiftc -O` 直接編原始檔驗純邏輯。

## 待辦

- **`RenameConflictTests` 那個標題騙人的測試要改名**（見上方 ⚠️）。它是全庫唯一一個標題與行為相反的測試，而且就在剛改過的區域。
