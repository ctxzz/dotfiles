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
    # 空のファイルや、複数の値が並んだファイルも異常とする
    if has jq; then
        doc_capture 5 jq -e -s 'length == 1 and (.[0] | type == "object")' "$file" || rc=$?
    elif has python3; then
        doc_capture 5 python3 -c 'import json,sys
try:
    d=json.load(open(sys.argv[1]))
except Exception:
    sys.exit(1)
sys.exit(0 if isinstance(d,dict) else 1)' "$file" || rc=$?
    else
        doc_skip "~/.claude/settings.json" "jq も python3 も無いため構文を確認できません"
        return 0
    fi
    if [ "$rc" -eq 0 ]; then
        doc_pass "~/.claude/settings.json" "JSON として正しい"
    elif doc_is_timeout "$rc"; then
        doc_warn_command "~/.claude/settings.json の検査" "$rc"
    else
        doc_fail "~/.claude/settings.json が不正な JSON です" "" "JSON の構文エラーを修正してください"
    fi
}

# CLD-06
# Linux の sandbox は bubblewrap（bwrap）と socat を使う。PATH に無いことだけでは
# sandbox が無効とは断定できないため、確認を促すだけにする。
claude_sandbox() {
    local cmd missing=""
    if ! is_linux; then
        doc_skip "sandbox が使うコマンド" "Linux でだけ確認します"
        return 0
    fi
    if ! has claude; then
        doc_skip "sandbox が使うコマンド" "claude がありません"
        return 0
    fi
    for cmd in bwrap socat; do
        has "$cmd" || missing="$missing $cmd"
    done
    if [ -z "$missing" ]; then
        doc_pass "sandbox が使うコマンド" "bwrap, socat"
    else
        # 引用符なしで単語に分割する（コマンド名に空白は含まれない）
        doc_warn "sandbox の OS レベルの制限が動いていない可能性があります" "${missing# } がありません" \
            "Claude Code の /sandbox で状態を確認してください。$(doc_install_hint $missing)"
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

    claude_sandbox
}
