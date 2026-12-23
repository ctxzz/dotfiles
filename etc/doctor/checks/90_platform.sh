#!/bin/bash
# platform: OS 固有の診断（01-doctor.md 12.9 節）

# OSX-02
platform_brew_prefix() {
    local want
    case "$(uname -m)" in
        arm64) want="/opt/homebrew/bin/brew" ;;
        *)     want="/usr/local/bin/brew" ;;
    esac
    if [ -x "$want" ]; then
        doc_pass "Homebrew の場所" "アーキテクチャと一致"
    else
        doc_warn "Homebrew の場所が想定と異なります" "$(command -v brew)" \
            "アーキテクチャと異なる Homebrew が使われています"
    fi
}

# OSX-03, OSX-04
platform_brewfile() {
    local brewfile="$DOTPATH/etc/init/osx/Brewfile" rc=0
    if [ ! -f "$brewfile" ]; then
        doc_fail "Brewfile がありません" "$(doc_tilde "$brewfile")" "リポジトリ側のファイルがありません"
        return 0
    fi
    doc_pass "Brewfile"
    if ! doc_is_deep; then
        doc_skip "Brewfile の充足確認" "--deep を付けると実行します"
        return 0
    fi
    HOMEBREW_NO_AUTO_UPDATE=1 doc_capture 60 brew bundle check --no-upgrade --file="$brewfile" || rc=$?
    if [ "$rc" -eq 0 ]; then
        doc_pass "Brewfile の充足確認" "すべて導入済み"
    elif [ "$rc" -eq "$DOC_TIMEOUT_RC" ]; then
        doc_warn_command "brew bundle check" "$rc" 60
    else
        doc_warn "Brewfile に未導入のものがあります" "" "make init"
    fi
}

# OSX-05
platform_aerospace() {
    local dst="$HOME/.config/aerospace/aerospace.toml"
    if ! has aerospace; then
        doc_skip "AeroSpace" "aerospace がありません"
    elif cmp -s "$DOTPATH/.config/aerospace/aerospace.toml" "$dst"; then
        doc_pass "AeroSpace の設定"
    else
        doc_warn "AeroSpace の設定がリポジトリと異なります" "$(doc_tilde "$dst")" \
            "FORCE=1 bash $(doc_tilde "$DOTPATH")/etc/init/osx/50_aerospace.sh"
    fi
}

# OSX-06, OSX-07
platform_sketchybar() {
    local src="$DOTPATH/.config/sketchybar" dst="$HOME/.config/sketchybar"
    local file rel total=0 differ=0 missing=0
    if ! has sketchybar; then
        doc_skip "SketchyBar" "sketchybar がありません"
        return 0
    fi
    for file in "$src"/* "$src"/items/* "$src"/plugins/*; do
        [ -f "$file" ] || continue
        rel="${file#"$src"/}"
        case "$rel" in
            README.md|install.sh) continue ;;
        esac
        total=$((total + 1))
        if [ ! -e "$dst/$rel" ]; then
            missing=$((missing + 1))
        elif ! cmp -s "$file" "$dst/$rel"; then
            differ=$((differ + 1))
        fi
    done
    if [ $((missing + differ)) -eq 0 ]; then
        doc_pass "SketchyBar の設定" "$total ファイル"
    else
        doc_warn "SketchyBar の設定がリポジトリと異なります" "不一致 $differ 件、欠落 $missing 件" \
            "FORCE=1 bash $(doc_tilde "$DOTPATH")/etc/init/osx/60_sketchybar.sh"
    fi

    if [ -f "$HOME/Library/Fonts/sketchybar-app-font.ttf" ]; then
        doc_pass "sketchybar-app-font"
    else
        doc_warn "sketchybar-app-font がありません" "" "brew install --cask font-sketchybar-app-font"
    fi
}

platform_osx() {
    if ! has brew; then
        doc_fail "Homebrew が見つかりません" "" "make init"
        doc_skip "macOS 固有の診断" "Homebrew がないため"
        return 0
    fi
    # OSX-01
    doc_pass "Homebrew" "$(command -v brew)"
    platform_brew_prefix
    platform_brewfile
    platform_aerospace
    platform_sketchybar
}

platform_linux() {
    local pm found=""
    # LNX-01
    for pm in apt-get dnf pacman; do
        has "$pm" && found="$found $pm"
    done
    if [ -n "$found" ]; then
        doc_pass "パッケージマネージャー" "${found# }"
    else
        doc_warn "対応するパッケージマネージャーがありません" "" \
            "make init は apt、dnf、pacman のいずれかを必要とします"
    fi

    # LNX-02
    if grep -qi microsoft /proc/version 2>/dev/null; then
        doc_info "WSL" "WSL 上で動作しています"
    fi

    # LNX-03
    if [ -d "$HOME/.local/bin" ]; then
        if doc_in_path "$HOME/.local/bin"; then
            doc_pass "PATH" "~/.local/bin を含む"
        else
            doc_warn "PATH に ~/.local/bin がありません" "" \
                "新しいシェルを開くか、.zshenv のリンクを確認してください"
        fi
    fi
}

platform_win() {
    # WIN-01, WIN-02
    doc_skip "Windows 固有の診断" "Windows ネイティブは限定対応です。WSL での利用を推奨します"
    if has pwsh || has powershell.exe; then
        doc_pass "PowerShell"
    else
        doc_warn "PowerShell が見つかりません" "" "make init は PowerShell を必要とします"
    fi
}

check_platform() {
    case "$(get_os)" in
        osx)   platform_osx ;;
        linux) platform_linux ;;
        win)   platform_win ;;
        *)     doc_skip "OS 固有の診断" "OS 固有の診断はありません" ;;
    esac
}
