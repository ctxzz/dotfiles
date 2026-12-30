#!/bin/bash

# -- START sh test
#
trap 'echo Error: $0: stopped; exit 1' ERR INT

. "$DOTPATH"/etc/lib/vital.sh
. "$DOTPATH"/etc/test/test_lib.sh

ERR=0
export ERR
#
# -- END

# etc/init/ の静的テスト（docs/design/03b-test-runner.md 3.7 節）。
# どの OS でも、全 OS 分のファイルを調べる。ファイルを読むだけで、初期化は実行しない。
# 実行中のマシンに何が入っているかは調べない（それは make doctor の役割）。

INIT="$DOTPATH/etc/init"

LINUX_SCRIPTS=(
    "$INIT/linux/10_install.sh"
    "$INIT/linux/20_mise.sh"
    "$INIT/linux/30_zsh.sh"
    "$INIT/linux/40_settings.sh"
)
OSX_SCRIPTS=(
    "$INIT/osx/10_brew.sh"
    "$INIT/osx/20_bundle.sh"
    "$INIT/osx/30_workspace.sh"
    "$INIT/osx/40_mise.sh"
    "$INIT/osx/50_aerospace.sh"
    "$INIT/osx/60_sketchybar.sh"
    "$INIT/osx/70_zsh.sh"
    "$INIT/osx/macos_defaults.sh"
)
COMMON_SCRIPTS=(
    "$INIT/init.sh"
    "$INIT/login_shell.sh"
    "$INIT/upgrade.sh"
    "$INIT/ws_setup.sh"
    "$INIT/zinit_lock.sh"
    "$INIT/zinit_sync.sh"
)
WIN_SCRIPTS=(
    "$INIT/win/10_install.ps1"
    "$INIT/win/20_mise.ps1"
    "$INIT/win/30_settings.ps1"
)
BREWFILE="$INIT/osx/Brewfile"

# 初期化スクリプトと Brewfile の存在確認
unit1() {
    e_header "初期化に使うファイルの存在確認"
    local file
    for file in "${COMMON_SCRIPTS[@]}" "${OSX_SCRIPTS[@]}" "$BREWFILE" \
        "${LINUX_SCRIPTS[@]}" "${WIN_SCRIPTS[@]}"; do
        if [ -f "$file" ]; then
            e_success "存在します: ${file#"$INIT"/}"
        else
            e_failure "存在しません: $file"
            ERR=1
        fi
    done
}

# bash スクリプトの構文チェック（ファイルが無い場合も失敗になる）
unit2() {
    e_header "bash スクリプトの構文チェック"
    local file output
    for file in "${COMMON_SCRIPTS[@]}" "${OSX_SCRIPTS[@]}" "${LINUX_SCRIPTS[@]}"; do
        if output="$(bash -n "$file" 2>&1)"; then
            e_success "構文OK: ${file#"$INIT"/}"
        else
            e_failure "構文エラー: $file"
            printf '%s\n' "$output" | e_indent
            ERR=1
        fi
    done
}

# Brewfile の書式
unit3() {
    e_header "Brewfile の書式"
    if [ ! -f "$BREWFILE" ]; then
        e_failure "存在しません: $BREWFILE"
        ERR=1
    elif [ ! -s "$BREWFILE" ]; then
        e_warning "Brewfileが空です"
    elif grep -q "^brew \|^cask \|^tap \|^mas " "$BREWFILE"; then
        e_success "Brewfileの構文が正しいようです"
    else
        e_warning "Brewfileに有効なコマンドが見つかりません"
    fi
}

# ほかのスクリプトや hook が、Brewfile で導入されることを前提にしている項目。
# Brewfile から消えると、導入するものが無くなる。Brewfile の全項目は書かない。
unit7() {
    e_header "Brewfile だけが導入を担当する項目"
    local entry
    for entry in 'cask "font-sketchybar-app-font"' 'brew "shellcheck"'; do
        if grep -qE "^${entry}([[:space:]]|\$)" "$BREWFILE"; then
            e_success "Brewfile にあります: $entry"
        else
            e_failure "Brewfile にありません: $entry"
            ERR=1
        fi
    done
}

# SketchyBar の導入は make init だけが行う（docs/design/05a-init-upgrade.md 10.5 節の (b)）。
# フォントを直接ダウンロードすると、cask が「別の内容のフォントがある」として導入を拒否する。
unit8() {
    e_header "SketchyBar の古い導入手順が無いこと"
    local old=".config/sketchybar/install.sh" label="フォントを直接ダウンロードする手順の検査" found rc=0
    # このファイル自身が一致しないよう、URL を分けて書く
    local url="kvndrsslr/sketchybar-app-font/releases/""download"
    if [ -e "$DOTPATH/$old" ] || [ -L "$DOTPATH/$old" ]; then
        e_failure "古い導入スクリプトがあります: $old"
        ERR=1
    else
        e_success "ありません: $old"
    fi

    # 追跡しているファイルだけを調べる（コンテナのテストには .git が無い）
    if [ ! -e "$DOTPATH/.git" ]; then
        test_skip "$label" ".git が無いため、追跡対象を確認できない"
        return 0
    fi
    test_require git "$label" || return 0
    # docs/design/ には、経緯の記録として URL が出てくることがある
    found="$(git -C "$DOTPATH" grep -nIF -e "$url" -- . ':(exclude)docs/design' 2>&1)" || rc=$?
    if [ "$rc" -eq 1 ] && [ -z "$found" ]; then
        e_success "フォントを直接ダウンロードする手順がありません"
    else
        e_failure "フォントを直接ダウンロードする手順があるか、検査できません（終了コード ${rc}）"
        printf '%s\n' "$found" | e_indent
        ERR=1
    fi
}

# 外部コマンドの失敗を検出しているか。
# PowerShell では外部コマンドが非ゼロで終了しても try/catch に入らないため、
# 実行した次の行で $LASTEXITCODE を確認していることを検査する。
unit4() {
    e_header "PowerShell の外部コマンドの終了コード確認"
    local script="$INIT/win/20_mise.ps1"
    local unchecked
    if ! unchecked=$(awk '
        function is_cmd(line) {
            return line ~ /^[[:space:]]*(mise (use|install|exec)|winget install)/
        }
        pending && !/^[[:space:]]*(#|--)/ && !/^[[:space:]]*$/ {
            if ($0 !~ /LASTEXITCODE/) print cmd
            pending = 0
        }
        is_cmd($0) { pending = 1; cmd = NR ": " $0 }
        END { if (pending) print cmd }
    ' "$script"); then
        e_failure "検査できません: $script"
        ERR=1
    elif [ -z "$unchecked" ]; then
        e_success "mise / winget の実行直後に \$LASTEXITCODE を確認しています"
    else
        e_failure "終了コードを確認していない外部コマンドがあります:"
        echo "$unchecked"
        ERR=1
    fi
}

# PowerShell の構文チェック。CI の Linux では必ず実行し、ほかの環境では
# PowerShell が無ければスキップする（test_require を使うと、macOS の CI でも必須になる）。
unit5() {
    e_header "PowerShell スクリプトの構文チェック"
    local pwsh="" script label="PowerShell の構文チェック"
    if has "pwsh"; then
        pwsh="pwsh"
    elif has "powershell.exe"; then
        pwsh="powershell.exe"
    elif [ "${CI:-}" = "true" ] && [ "$(get_os)" = "linux" ]; then
        e_failure "$label: PowerShell がありません（Linux の CI では必須）"
        ERR=1
        return 0
    else
        test_skip "$label" "PowerShell がありません"
        return 0
    fi
    echo "使用するコマンド: $pwsh"

    # エラーの数をそのまま終了コードにすると、下位 8 ビットだけが残り、
    # 256 の倍数のときに 0（成功）になるため、0 か 1 に限定する。

    for script in "${WIN_SCRIPTS[@]}"; do
        if [ ! -f "$script" ]; then
            e_failure "存在しません: $script"
            ERR=1
        elif "$pwsh" -NoProfile -NonInteractive -Command "
            \$errors = \$null
            \$null = [System.Management.Automation.Language.Parser]::ParseFile(
                '$script', [ref]\$null, [ref]\$errors)
            if (\$errors.Count -gt 0) { exit 1 }
            exit 0
        " 2>/dev/null; then
            e_success "構文OK: ${script#"$INIT"/}"
        else
            e_failure "構文エラー: $script"
            ERR=1
        fi
    done
}

# find_stdin_reads FILE: 標準入力から読む read の行を「行番号: 内容」で出力する。
# 行の中、または対応する done に「<」がある read は、ファイルから読むものとして除く。
# ループは、行のはじめにある for / while / until / select と done で対応付ける。
find_stdin_reads() {
    awk '
        /^[[:space:]]*#/ { next }
        {
            is_read = ($0 ~ /(^|[;&|({]|then|do|else|if|while|until|!|=[^ ]*)[[:space:]]*read([[:space:]]|;|$)/)
            opens = ($0 ~ /^[[:space:]]*(for|while|until|select)[[:space:]]/)
            closes = ($0 ~ /(^|;)[[:space:]]*done([^[:alnum:]_]|$)/)
        }
        is_read && !/</ {
            if (opens && !closes) { loop[++depth] = NR ": " $0; next }
            print NR ": " $0
        }
        opens && !closes { loop[++depth] = "" }
        closes && !opens && depth > 0 {
            if (loop[depth] != "" && !/</) print loop[depth]
            depth--
        }
        END { while (depth > 0) { if (loop[depth] != "") print loop[depth]; depth-- } }
    ' "$1"
}

# IN-20（docs/design/05a-init-upgrade.md 4.2 節）: 初期化は入力を求めない
unit6() {
    e_header "IN-20: 標準入力から読む read が無いこと"
    local file found expected
    # はじめに、検査そのものが検出できることを確かめる
    # shellcheck disable=SC2016
    found="$(find_stdin_reads <(printf '%s\n' \
        'read -p "ok? " -n 1 -r' \
        '# read -r comment' \
        'while IFS= read -r a; do' '    for b in c; do' '        echo' '    done' 'done < "$file"' \
        'while read -r d; do' '    echo' 'done' \
        'echo "already read"') | cut -d : -f 1 | tr '\n' ' ')"
    expected="1 8 "
    if [ "$found" = "$expected" ]; then
        e_success "検査の例を正しく判定します"
    else
        e_failure "検査の例の判定が違います: 期待 ${expected}/ 実際 $found"
        ERR=1
    fi

    for file in "$INIT"/*.sh "$INIT"/osx/*.sh "$INIT"/linux/*.sh; do
        if ! found="$(find_stdin_reads "$file")"; then
            e_failure "検査できません: $file"
            ERR=1
        elif [ -z "$found" ]; then
            e_success "入力を求めません: ${file#"$INIT"/}"
        else
            e_failure "標準入力から読む read があります: $file"
            printf '%s\n' "$found" | e_indent
            ERR=1
        fi
    done
}

# メイン処理
main() {
    unit1
    unit2
    unit3
    unit4
    unit5
    unit6
    unit7
    unit8

    if [ "$ERR" -eq 0 ]; then
        e_success "失敗した静的テストはありません"
    else
        e_failure "一部の静的テストが失敗しました"
    fi
}

main
exit "$ERR"
