#!/bin/bash

# -- START sh test
#
trap 'echo Error: $0: stopped; exit 1' ERR INT

. "$DOTPATH"/etc/lib/vital.sh

ERR=0
export ERR
#
# -- END

# miseスクリプトの存在・構文確認
unit1() {
    e_header "Windows mise スクリプトの存在確認"

    local script="$DOTPATH/etc/init/win/20_mise.ps1"
    if [ -f "$script" ]; then
        e_success "スクリプトが存在します: $(basename "$script")"
    else
        e_failure "スクリプトが存在しません: $script"
        ERR=1
        return
    fi
}

# miseコマンドの確認
unit2() {
    e_header "mise の確認"

    if has "mise"; then
        e_success "mise が利用可能です"
        mise --version 2>/dev/null || true
    else
        e_warning "mise がインストールされていません（20_mise.ps1 実行後に確認してください）"
    fi
}

# Node.js の確認
unit3() {
    e_header "Node.js の確認"

    if has "node"; then
        local node_version
        node_version=$(node --version 2>/dev/null || echo "unknown")
        e_success "Node.js が利用可能です: $node_version"
    else
        e_warning "Node.js がインストールされていません（20_mise.ps1 実行後に確認してください）"
    fi
}

# npm / ni の確認
unit4() {
    e_header "npm / ni の確認"

    if has "npm"; then
        local npm_version
        npm_version=$(npm --version 2>/dev/null || echo "unknown")
        e_success "npm が利用可能です: $npm_version"
    else
        e_warning "npm が見つかりません"
    fi

    if has "ni"; then
        e_success "ni が利用可能です"
    else
        e_warning "ni がインストールされていません（20_mise.ps1 実行後に確認してください）"
    fi
}

# 外部コマンドの失敗を検出しているか（静的チェック）。
# PowerShell では外部コマンドが非ゼロで終了しても try/catch に入らないため、
# 実行した次の行で $LASTEXITCODE を確認していることを検査する。
unit5() {
    e_header "外部コマンドの終了コード確認"
    local script="$DOTPATH/etc/init/win/20_mise.ps1"
    local unchecked
    unchecked=$(awk '
        function is_cmd(line) {
            return line ~ /^[[:space:]]*(mise (use|install|exec)|winget install)/
        }
        pending && !/^[[:space:]]*(#|--)/ && !/^[[:space:]]*$/ {
            if ($0 !~ /LASTEXITCODE/) print cmd
            pending = 0
        }
        is_cmd($0) { pending = 1; cmd = NR ": " $0 }
        END { if (pending) print cmd }
    ' "$script")
    if [ -z "$unchecked" ]; then
        e_success "mise / winget の実行直後に \$LASTEXITCODE を確認しています"
    else
        e_failure "終了コードを確認していない外部コマンドがあります:"
        echo "$unchecked"
        ERR=1
    fi
}

# メイン処理
main() {
    unit1
    unit2
    unit3
    unit4
    unit5

    if [ "$ERR" -eq 0 ]; then
        e_success "すべてのWindows mise テストが成功しました"
    else
        e_failure "一部のWindows mise テストが失敗しました"
    fi
}

# メイン処理の実行
main
exit "$ERR"
