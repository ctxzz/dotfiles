#!/bin/bash
# git: ~/.gitconfig の読み込みと、設定が参照するコマンド（01-doctor.md 12.3 節）

# git_get KEY: グローバル設定の値を出力する。未設定なら 1 を返す。
# リポジトリの設定が混ざらないよう $HOME で実行する（check_git が移動済み）。
git_get() {
    git config --global --includes --get "$1" 2>/dev/null
}

# git_is_true KEY: 真偽値の設定が真なら 0（値なしのキーも真）
git_is_true() {
    local value
    value="$(git_get "$1")" || return 1
    case "$value" in
        ""|[Tt]rue|TRUE|[Yy]es|YES|[Oo]n|ON|1) return 0 ;;
    esac
    return 1
}

# GIT-07
git_signing() {
    local hint="署名の設定を ~/.gitconfig.local で確認してください" program
    if ! git_is_true commit.gpgsign; then
        doc_skip "コミット署名" "署名は未設定（任意）"
        return 0
    fi
    if ! git_get user.signingkey >/dev/null; then
        doc_warn "コミット署名が有効ですが user.signingkey が未設定です" "" "$hint"
        return 0
    fi
    if [ "$(git_get gpg.format)" = "ssh" ] && program="$(git_get gpg.ssh.program)"; then
        case "$program" in
            "~/"*) program="$HOME/${program#"~/"}" ;;
        esac
        if ! command -v "$program" >/dev/null 2>&1; then
            doc_warn "署名プログラム（gpg.ssh.program）を実行できません" "$(doc_tilde "$program")" "$hint"
            return 0
        fi
    fi
    doc_pass "コミット署名" "設定済み"
}

check_git() {
    local key pager missing=""
    if ! has git; then
        doc_skip "Git の診断" "git がありません"
        return 0
    fi
    cd "$HOME" || return 0

    # GIT-01
    doc_pass "$(git --version 2>/dev/null)"

    # GIT-02
    if ! git config --global --includes --list >/dev/null 2>&1; then
        if [ -e "$HOME/.gitconfig" ]; then
            doc_fail "Git の設定を読み込めません" "" "~/.gitconfig または ~/.gitconfig.local に構文エラーがあります"
        else
            doc_fail "Git の設定を読み込めません" "~/.gitconfig がありません" "make deploy"
        fi
        doc_skip "Git の設定の診断" "設定を読み込めないため"
        return 0
    fi
    doc_pass "Git の設定" "読み込み可能"

    # GIT-03
    for key in user.name user.email; do
        git_get "$key" >/dev/null || missing="$missing $key"
    done
    if [ -z "$missing" ]; then
        doc_pass "user.name、user.email" "設定済み"
    else
        doc_warn "未設定の項目があります" "${missing# }" "~/.gitconfig.local で設定してください"
    fi

    # GIT-04
    pager="$(git_get core.pager)"
    case "$pager" in
        delta*)
            if has delta; then
                doc_pass "core.pager" "delta"
            else
                doc_warn "core.pager の delta が見つかりません" "" "$(doc_install_hint delta)"
            fi
            ;;
    esac

    # GIT-05
    if git_is_true filter.lfs.required; then
        if has git-lfs; then
            doc_pass "git-lfs"
        else
            doc_warn "git-lfs が見つかりません" "" "$(doc_install_hint git-lfs)"
        fi
    fi

    # GIT-06
    if [ -e "$HOME/.gitconfig.local" ]; then
        doc_pass "~/.gitconfig.local" "あり"
    else
        doc_skip "~/.gitconfig.local" "任意"
    fi

    # GIT-07
    git_signing
}
