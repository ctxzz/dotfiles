#!/bin/bash
# tmux: バージョンと TPM のプラグイン（01-doctor.md 12.5 節）
# サーバーを起動しないよう、tmux -V 以外は実行しない。

# tmux_plugins FILE: @plugin の <owner>/<repo> を 1 行ずつ出力する（tpm 自身を除く）
tmux_plugins() {
    sed -n "s/^[[:space:]]*set -g @plugin ['\"]\([^'\"#]*\).*/\1/p" "$1" | grep -v '/tpm$'
}

check_tmux() {
    local rc=0 ver conf plugin missing="" total=0
    if ! has tmux; then
        doc_skip "Tmux の診断" "tmux がありません"
        return 0
    fi

    # TMX-01
    doc_capture 5 tmux -V || rc=$?
    ver="$(doc_version_number "$(doc_first_line)")"
    if [ "$rc" -ne 0 ]; then
        doc_warn_command "tmux -V" "$rc"
    elif doc_version_ge "$ver" 3.2; then
        doc_pass "$(doc_first_line)"
    else
        doc_warn "tmux が古いため一部の設定が使えません" "$ver" "tmux を 3.2 以上に更新してください"
    fi

    # TMX-02
    if [ -e "$HOME/.tmux/plugins/tpm/tpm" ]; then
        doc_pass "TPM"
    else
        doc_warn "TPM が未導入です" "" "git -C $(doc_tilde "$DOTPATH") submodule update --init"
    fi

    # TMX-03: リンクの欠落は dotfiles セクションが報告する
    conf="$HOME/.tmux.conf"
    if [ ! -f "$conf" ] || [ ! -r "$conf" ]; then
        conf="$DOTPATH/.tmux.conf"
    fi
    while IFS= read -r plugin; do
        total=$((total + 1))
        [ -d "$HOME/.tmux/plugins/${plugin##*/}" ] || missing="$missing $plugin"
    done < <(tmux_plugins "$conf")
    if [ -z "$missing" ]; then
        doc_pass "tmux のプラグイン" "$total 件"
    else
        doc_warn "tmux のプラグインが未導入です" "${missing# }" "tmux 内で prefix + I を押してください"
    fi
}
