#!/bin/bash
#
# Architecture guard. The dependency rules are not enforced by the compiler —
# every file is in one target — so they are enforced here instead.
#
#   Core/       may depend on system frameworks only
#   Modules/X/  may depend on Core/
#   App/        may depend on Core/ and Modules/
#
# Run from the repo root. Exits non-zero on any violation.
# 建議納入程式碼審查的固定檢查項，或掛進 CI。
#
# 這支 script 的規則**不寫死模組名稱** —— 模組清單與模組型別都是掃出來的。
# 加一個新模組不需要修改這個檔案，它自動被納入檢查。

cd "$(dirname "$0")/.." || exit 2

fail=0
report() { echo "❌ $1"; fail=1; }

# --- 0. Discover the modules -----------------------------------------------
# 從目錄結構讀，不從清單讀。寫死清單的守門會在加模組時靜默失效 —— 新模組不在
# 清單裡就完全不受檢查，而且沒有人會收到通知。
modules=()
for dir in Jetiny/Modules/*/; do
    [ -d "$dir" ] || continue
    modules+=("$(basename "$dir")")
done

if [ ${#modules[@]} -eq 0 ]; then
    report "Jetiny/Modules/ 底下找不到任何模組 —— 守門無法運作"
    exit 1
fi

module_names=$(IFS='|'; echo "${modules[*]}")

# 模組宣告的型別。同樣是掃出來的，不是列舉出來的。
#
# **只掃頂層宣告**（行首不縮排）。巢狀型別不可能被未加前綴地引用 —— Core 要碰
# `CanvasRenderer.Output` 就得寫出 `CanvasRenderer`，而那個在清單裡 —— 所以拿
# 巢狀型別的裸名去 grep 只會製造誤報：`Output`、`Placement`、`Key` 這種名字在
# 任何一份文件裡都找得到。涵蓋範圍一點都沒少。
module_types=$(grep -rhoE \
    '^(public |internal |private |fileprivate )?(final )?(class|struct|enum|protocol|actor) [A-Za-z_][A-Za-z0-9_]*' \
    --include='*.swift' Jetiny/Modules/ 2>/dev/null | awk '{print $NF}' | sort -u)

# --- 1. Core must not know any module exists -------------------------------
# 模組目錄名 ＋ 跨模組的領域詞彙。後者無法從目錄結構推導，只能手動維護。
# `jetiny_` 曾在這裡：輸出檔名的後綴一度是模組專屬的。它已經上升到
# `Core/Files/OutputPath`，是全 app 共用的安全機制，留著會擋掉它自己。
domain_vocabulary='watermark'

if grep -rniE "${module_names}|${domain_vocabulary}" Jetiny/Core/ 2>/dev/null; then
    report "Core/ 出現模組名稱或模組專屬詞彙（上方為命中處）。若命中的是毫不相關的普通識別字，代表這個模組名稱是常見英文字，不適合當模組名 —— 換一個"
fi

# --- 2. Core must not reference module types -------------------------------
for t in $module_types; do
    if grep -rn --include='*.swift' "\\b${t}\\b" Jetiny/Core/ 2>/dev/null; then
        report "Core/ 引用了模組型別 ${t}"
    fi
done

# --- 3. Modules must not reference each other ------------------------------
for a in "${modules[@]}"; do
    for b in "${modules[@]}"; do
        [ "$a" = "$b" ] && continue
        if grep -rniE "$b" "Jetiny/Modules/$a/" 2>/dev/null; then
            report "Modules/${a}/ 引用了 ${b} 模組"
        fi
    done
done

# --- 4. Modules must not reach up into the assembly layer ------------------
# 依賴規則是 Modules → Core，不是 Modules → App。這條最容易在「某個模組想知道
# 別的模組在不在」時被打破，而伸手的第一個對象就是 ModuleRegistry。
for t in ModuleRegistry AppShell JetinyApp; do
    if grep -rn --include='*.swift' "\\b${t}\\b" Jetiny/Modules/ 2>/dev/null; then
        report "Modules/ 引用了組裝層型別 ${t}"
    fi
done

# --- 5. Core must not depend on the assembly layer either ------------------
# 依賴是單向的：App → Core，不是雙向。這條連註解都不放行 —— Core 的文件提到
# 上層的具體型別，代表寫的人心裡有那個依賴，程式碼遲早會跟上。
for t in ModuleRegistry AppShell JetinyApp; do
    if grep -rn --include='*.swift' "\\b${t}\\b" Jetiny/Core/ 2>/dev/null; then
        report "Core/ 引用了組裝層型別 ${t}"
    fi
done

# --- 6. The shell must not know any module type ----------------------------
# 規則 7 只看字面上的模組名稱，抓不到「殼層直接呼叫某個模組的 service」——
# FileService.cleanupTempFiles() 一個模組名的字都不含，就這樣躲了整個 v1.1。
# 這裡改成拿模組實際宣告的型別去比對。
# ModuleRegistry 是唯一例外：知道有哪些模組就是它的職責。
shell_files=$(find Jetiny/App -name '*.swift' ! -name 'ModuleRegistry.swift')

for t in $module_types; do
    if grep -n "\\b${t}\\b" $shell_files 2>/dev/null; then
        report "組裝層引用了模組型別 ${t} —— 應該透過 AppModule 協定"
    fi
done

# --- 7. Only EditionConfig may branch on the edition ------------------------
# (Edition is a trigger-based item; the guard is in place ahead of it.)
if grep -rn --include='*.swift' 'EDITION_' Jetiny/ 2>/dev/null \
    | grep -v 'Core/Edition/EditionConfig.swift'; then
    report "#if EDITION_* 洩漏到 EditionConfig.swift 之外"
fi

# --- 8. The shell must stay generic in its wording too ---------------------
if grep -rniE "${module_names}|${domain_vocabulary}" \
    Jetiny/App/AppShell.swift Jetiny/App/JetinyApp.swift \
    Jetiny/Core/Module/AppModule.swift 2>/dev/null; then
    report "shell 或 AppModule 協定提到了具體模組"
fi

# ModuleRegistry is the one exception: naming the modules is its entire job.

# --- 9. No two modules may share a UserDefaults key ------------------------
# 碰撞會靜默改掉另一個模組的設定，沒有任何徵兆 —— 目前唯一「無心之過就弄壞
# 別的模組」的路徑。只擋碰撞，不強迫既有 key 改名：那些已經發布，是 API。
# 認得兩種寫法：`static let x = "key"`（現行慣例）與行內的 `forKey: "key"`。
key_owners=$(
    for f in $(grep -rl 'UserDefaults' --include='*.swift' Jetiny/ 2>/dev/null); do
        # 分隔符不能用 `|`，regex 裡的交替符會跟它打架（會靜默失效）。
        owner=$(echo "$f" | sed -E 's#^Jetiny/(Modules/[^/]+|Core|App)/.*#\1#')
        grep -ohE '(static let [A-Za-z_][A-Za-z0-9_]* *= *"[^"]+"|forKey: *"[^"]+")' "$f" \
            | grep -oE '"[^"]+"' | tr -d '"' | sed "s|^|${owner} |"
    done | sort -u
)

for k in $(echo "$key_owners" | awk 'NF {print $2}' | sort | uniq -d); do
    echo "$key_owners" | awk -v k="$k" '$2 == k { print "   " $1 " → " $2 }'
    report "UserDefaults key「${k}」被一個以上的層／模組使用"
done

if [ $fail -eq 0 ]; then
    echo "✅ 架構規則全部通過（模組：${modules[*]}）"
fi
exit $fail
