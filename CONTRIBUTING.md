# Contributing to Jetiny / 貢獻指南

Thanks for your interest in Jetiny. Please read this document before opening a pull request.

感謝你對 Jetiny 的興趣。送出 pull request 之前請先閱讀本文件。

---

## Contributor License Agreement (CLA)

> **The English text in this section is the controlling version.** A Chinese summary follows for convenience only and has no legal effect.

**By submitting a pull request, issue with code, patch, or any other contribution to this repository, you agree to the following terms.**

### 1. Definitions

"Contribution" means any original work of authorship, including any modifications or additions to existing work, that you intentionally submit to this project.

"Copyright Holder" means Jefflee (Jetalk), the owner and maintainer of this project.

### 2. Grant of Copyright License

You retain ownership of the copyright in your Contribution.

You hereby grant to the Copyright Holder a perpetual, worldwide, non-exclusive, royalty-free, irrevocable license to use, reproduce, modify, prepare derivative works of, publicly display, publicly perform, sublicense, and distribute your Contribution and such derivative works, **under any license terms, including proprietary or commercial terms**.

This means the Copyright Holder may distribute your Contribution as part of Jetiny under the GNU GPL v3.0, under a separate commercial license, or both.

### 3. Grant of Patent License

You grant to the Copyright Holder and to recipients of software distributed by the Copyright Holder a perpetual, worldwide, non-exclusive, royalty-free, irrevocable patent license to make, use, sell, offer for sale, import, and otherwise transfer your Contribution, limited to those patent claims licensable by you that are necessarily infringed by your Contribution alone or by combination of your Contribution with the project.

### 4. Representations

You represent that:

- You are legally entitled to grant the above licenses.
- Each of your Contributions is your original creation.
- If your employer has rights to intellectual property that you create, you have received permission to make the Contribution on behalf of that employer, or your employer has waived such rights.
- Your Contribution does not knowingly include third-party code subject to a license incompatible with the terms above (in particular, code under GPL, LGPL, AGPL, or any other copyleft license from a third party).

### 5. Third-Party Code

If your Contribution includes or depends on third-party code, you **must** disclose this in the pull request description, including the source and its license. Contributions containing undisclosed third-party code will be rejected.

### 6. No Obligation

The Copyright Holder is under no obligation to accept or merge any Contribution.

---

### 中文摘要（僅供參考，不具法律效力）

送出 pull request 即表示你同意：

- **你保留你貢獻部分的著作權**，不需要轉讓
- 你授予專案作者（Jefflee / Jetalk）永久、全球、非專屬、免授權金、不可撤回的授權，可以用**任何條款**使用、修改、再授權與散布你的貢獻，**包含商業或閉源條款**
- 這表示你的貢獻可能同時以 GPL-3.0 發行、以及作為商業授權版本的一部分發行
- 你保證你有權授予上述授權、貢獻是你的原創、且不含未揭露的第三方程式碼
- 若貢獻含第三方程式碼，**必須**在 PR 說明中揭露來源與授權
- 作者沒有義務接受任何貢獻

**為什麼需要這份 CLA**：Jetiny 以 GPL-3.0 開源，同時保留未來以商業授權販售的可能。若沒有這份授權，任何合併進來的外部貢獻都會讓商業授權需要逐一取得貢獻者同意 —— 聯絡不到的人就必須重寫那部分程式碼。這份 CLA 讓開源與商業並存成為可能，同時你保留自己的著作權。

不接受這些條款也完全沒問題 —— 歡迎開 issue 討論、回報問題、提出建議，這些都不需要 CLA。

---

## Before You Start / 動手之前

**Open an issue first for anything non-trivial.** A PR that changes architecture, adds a dependency, or adds a feature without prior discussion is likely to be rejected regardless of code quality.

**非小幅改動請先開 issue 討論。** 未經討論就改架構、加依賴、加功能的 PR，不論程式碼品質都很可能不會被接受。

---

## Highest Priority / 最高準則

**User's original files must never be damaged ＞ Correct output ＞ Privacy (EXIF/GPS) ＞ Memory & performance ＞ Fewer bugs**

**使用者原始檔案不可損毀 ＞ 輸出結果正確 ＞ 隱私（EXIF／GPS）＞ 記憶體與效能 ＞ 降低 Bug**

Jetiny moves, renames, and writes into the directories where users keep their photos. Users have no backup — damage is permanent. A silently corrupted output file is worse than a crash: a crash is visible, a bad file may only be discovered after the original has been deleted.

Jetiny 會移動、改名、寫入使用者存放照片的目錄。使用者沒有備份，弄壞是永久的。靜默產生壞檔比崩潰更嚴重 —— 崩潰使用者會知道，壞檔可能等到原圖刪掉之後才發現。

Any PR touching file write / move / rename / delete paths will be reviewed at the highest scrutiny.

任何觸及檔案寫入／移動／改名／刪除的 PR 會以最高標準審查。

---

## Hard Rules / 硬規則

These will cause a PR to be rejected. 違反以下任一項的 PR 不會被接受。

### 1. Run `xcodegen generate` after adding, removing, or moving any `.swift` file

`project.yml` uses a directory glob (`sources: - Jetiny`) expanded at generate time. **A file that was not regenerated is not in the build — it silently does not compile and produces no error.** This is the single easiest mistake to make in this project.

`project.yml` 用目錄 glob，在 generate 時才展開。**沒重新 generate 的檔案不在 build 裡，靜默不編譯且不報錯。** 這是本專案最容易踩的坑。

### 2. Both Debug and Release must build

```bash
xcodegen generate
xcodebuild -project Jetiny.xcodeproj -scheme Jetiny -configuration Debug build
xcodebuild -project Jetiny.xcodeproj -scheme Jetiny -configuration Release build
```

Release enables optimization and changes concurrency timing. This project mixes `actor`, `TaskGroup`, `@MainActor`, and `@Observable` — some issues only appear in Release.

Release 開最佳化會改變併發時序。本專案混用四種併發模型，有些問題只在 Release 現形。

### 3. No network calls

Jetiny is fully offline. It makes no network requests and has no telemetry or update check. **Adding any network call is a major architectural change** and requires prior discussion in an issue.

Jetiny 完全離線，不發任何網路請求、沒有遙測、沒有更新檢查。**新增任何網路呼叫都是重大架構變更**，必須先開 issue 討論。

### 4. No new third-party dependencies without discussion

The project currently has one direct dependency (Swift-WebP) and one transitive dependency (libwebp-Xcode). This is deliberate. Every dependency is code outside your control, statically linked into users' machines.

目前是 1 個直接依賴 ＋ 1 個間接依賴，這是刻意維持的。每個依賴都是不受控制的程式碼，會被靜態連結進使用者的機器。

### 5. All user-visible strings must be localized

Add them to the String Catalog (`.xcstrings`). This includes error messages surfaced to the user from the service layer.

所有使用者可見字串都要進 String Catalog，包含從 service 層冒出來給使用者看的錯誤訊息。

### 6. Version bumps must update all four places

1. `project.yml` → `MARKETING_VERSION`
2. `Jetiny/JetinyApp.swift` → fallback version string
3. `Jetiny/CHANGELOG.md`
4. Re-run `xcodegen generate`

Missing any one causes the About panel to show a stale version.

缺一處就會讓「關於」面板顯示舊版本。

---

## Code Style / 程式碼風格

**Match the surrounding code.** Comment density, naming, and idiom should be indistinguishable from the file you are editing. Do not introduce a new style, even a better one, in a PR that is about something else.

**與周圍的程式碼一致。** 註解密度、命名、慣用寫法應該和你正在改的檔案看不出差別。不要在一個做別的事的 PR 裡引入新風格，即使那個風格更好。

**One PR, one concern.** No drive-by renames, reformatting, or "while I was in there" optimizations.

**一個 PR 只做一件事。** 不要順手重新命名、重排版、或做「反正都進來了」的優化。

---

## Building / 編譯

```bash
brew install xcodegen
git clone https://github.com/Jefflee714/Jetiny.git
cd Jetiny
xcodegen generate
open Jetiny.xcodeproj
```

Requires Xcode 16+ and macOS 14.0+.

### Testing / 測試

```bash
xcodebuild -project Jetiny.xcodeproj -scheme Jetiny -destination 'platform=macOS' test
```

The `JetinyTests` target uses **Swift Testing** (`import Testing`, not XCTest). Tests must pass before a PR is considered.

**Tests cover pure logic only** — rename conflict detection, output path collision, structured errors. They do **not** cover CoreGraphics output: image encoding quality, watermark appearance, and GIF frame rate cannot be asserted. So "tests pass" is not the same as "this change is correct".

`JetinyTests` 使用 **Swift Testing**（`import Testing`，非 XCTest）。PR 送出前測試必須通過。

**測試只涵蓋純邏輯** —— 改名衝突偵測、輸出路徑碰撞、結構化錯誤。**不涵蓋** CoreGraphics 的輸出：影像編碼品質、浮水印外觀、GIF 幀率都測不到。所以「測試通過」不等於「這個改動是對的」。

If your change touches image or video encoding, you must also verify by running the app and looking at the output.

如果你的改動涉及影像或影片編碼，還必須實際開 app 看輸出結果。

Minimum manual check before submitting:

送出前的最小人工檢查：

- Drop in mixed formats (JPEG / PNG / HEIC / RAW / MP4) and run one batch
- Run one batch rename, then undo — confirm filenames return to original
- Output to a read-only directory — confirm a proper error, not a crash
- Switch language — confirm new strings are translated

---

## Reporting Issues / 回報問題

No CLA needed for issues. 開 issue 不需要 CLA。

Please include:

- macOS version and Mac model (Apple Silicon / Intel, RAM)
- Jetiny version (from **Jetiny > About**)
- File format and approximate size involved
- Steps to reproduce

**Do not paste full file paths** — they contain your username. Redact to `/Users/<me>/...`.

**請不要貼完整檔案路徑** —— 裡面有你的使用者名稱，請改成 `/Users/<me>/...`。
