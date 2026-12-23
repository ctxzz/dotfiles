#!/bin/bash
# claude: Claude Code の設定と、hook・skill が使うコマンド（01-doctor.md 12.8 節）
# claude は実行しない（自動更新の確認が走りうるため、存在だけを確認する）。

# CLD-02
claude_settings() {
    local file="$HOME/.claude/settings.json" rc=0
    if [ ! -e "$file" ]; then
        doc_skip "~/.claude/settings.json" "ファイルがありません"
        return 0
    fi
    if has jq; then
        jq empty "$file" >/dev/null 2>&1 || rc=$?
    elif has python3; then
        python3 -m json.tool "$file" >/dev/null 2>&1 || rc=$?
    else
        doc_skip "~/.claude/settings.json" "jq も python3 も無いため構文を確認できません"
        return 0
    fi
    if [ "$rc" -eq 0 ]; then
        doc_pass "~/.claude/settings.json" "JSON として正しい"
    else
        doc_fail "~/.claude/settings.json が不正な JSON です" "" "JSON の構文エラーを修正してください"
    fi
}

check_claude() {
    local cmd missing=""

    # CLD-01
    if has claude; then
        doc_pass "claude"
    else
        doc_warn "claude が見つかりません" "" "Claude Code を導入してください"
    fi

    claude_settings

    # CLD-03
    for cmd in jq shellcheck zsh; do
        has "$cmd" || missing="$missing $cmd"
    done
    if [ -z "$missing" ]; then
        doc_pass "hook が使うコマンド" "jq, shellcheck, zsh"
    else
        # 引用符なしで単語に分割する（コマンド名に空白は含まれない）
        doc_warn "hook が使うコマンドがありません" "${missing# }" "$(doc_install_hint $missing)"
    fi

    # CLD-04
    missing=""
    for cmd in op python3; do
        has "$cmd" || missing="$missing $cmd"
    done
    if [ -z "$missing" ]; then
        doc_pass "画像 skill が使うコマンド" "op, python3"
    else
        doc_skip "画像 skill" "画像 skill を使う場合に必要:$missing"
    fi

    # CLD-05
    if [ -e "$HOME/.claude/settings.local.json" ]; then
        doc_info "~/.claude/settings.local.json" "あり"
    else
        doc_info "~/.claude/settings.local.json" "なし"
    fi
}
