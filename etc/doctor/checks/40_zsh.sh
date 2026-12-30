#!/bin/bash
# zsh: 構文と zinit のプラグイン（01-doctor.md 12.4 節）
# zsh -i / -l / -c は使わない（zinit の git clone と .zcompdump の書き込みが起きる）。

# zinit_plugins FILE: zinit light "<owner>/<repo>" の <owner>/<repo> を 1 行ずつ出力する
zinit_plugins() {
    sed -n 's/^[[:space:]]*zinit light "\([^"]*\)".*/\1/p' "$1" | sort -u
}

# ZSH-02
zsh_syntax() {
    local file out rc total=0 bad=0
    while IFS= read -r file; do
        total=$((total + 1))
        rc=0
        out="$(doc_timeout 5 zsh -f -n "$file" 2>&1)" || rc=$?
        [ "$rc" -eq 0 ] && continue
        bad=1
        if doc_is_timeout "$rc"; then
            doc_warn_command "zsh -n $(doc_tilde "$file")" "$rc"
            continue
        fi
        # 最初のエラー行から、行番号とメッセージだけを取り出す
        out="${out%%"$DOC_NL"*}"
        out="${out#"$file":}"
        doc_fail "構文エラー: $(doc_tilde "$file")" "$out" "構文エラーを修正してください"
    done < <(list_zsh_targets)
    [ "$bad" -eq 1 ] || doc_pass "構文チェック" "$total ファイル"
}

# ZSH-03, ZSH-04
zsh_plugins() {
    local base plugin missing="" total=0
    base="$(doc_data_home)/zinit"
    if [ ! -f "$base/zinit.git/zinit.zsh" ]; then
        doc_warn "zinit が未導入です" "" "対話シェルの初回起動時に自動で取得されます"
        doc_skip "zinit のプラグイン" "zinit が未導入のため"
        return 0
    fi
    doc_pass "zinit"

    while IFS= read -r plugin; do
        total=$((total + 1))
        [ -d "$base/plugins/${plugin%%/*}---${plugin#*/}" ] || missing="$missing $plugin"
    done < <(zinit_plugins "$DOTPATH/.zsh/60_zinit.zsh")
    if [ -z "$missing" ]; then
        doc_pass "zinit のプラグイン" "$total 件"
    else
        doc_warn "zinit のプラグインが未導入です" "${missing# }" "対話シェルを起動すると取得されます"
    fi
}

# ZSH-09: 固定の記録（.zsh/zinit.lock）が正しく、導入済みの本体とプラグインが、そのコミットである。
# 切り替えは make init が行う。ここでは読み取るだけで、取得元には接続しない
zsh_zinit_lock() {
    local file repo commit head dir rows errors missing="" differ="" broken="" total=0
    file="$(zinit_lock_file)"
    if ! zinit_lock_readable "$file"; then
        doc_fail "zinit の固定の記録を読めません" ".zsh/zinit.lock" "git status で、ファイルの有無と変更を確認してください"
        return 0
    fi
    errors="$(zinit_lock_errors "$file")"
    rows="$(zinit_lock_rows "$file")"
    while IFS= read -r repo; do
        case "$DOC_NL$rows" in
            *"$DOC_NL$repo "*) ;;
            *) missing="${missing}、$repo" ;;
        esac
    done < <(echo "$ZINIT_REPO"; zinit_plugins "$DOTPATH/.zsh/60_zinit.zsh")
    if [ -n "$errors" ]; then
        doc_fail "zinit の固定の記録に、正しくない行があります" "${errors//$DOC_NL/、}" \
            ".zsh/zinit.lock を「<owner>/<repo> <40 桁のコミット>」の形に直してください"
    fi
    if [ -n "$missing" ]; then
        doc_fail "zinit の固定の記録に、行がありません" "${missing#、}" ".zsh/zinit.lock に行を足してください"
    fi

    if [ ! -f "$(zinit_dir "$ZINIT_REPO")/zinit.zsh" ]; then
        doc_skip "zinit の固定" "zinit が未導入のため"
        return 0
    fi
    while read -r repo commit; do
        [ -n "$repo" ] || continue
        dir="$(zinit_dir "$repo")"
        [ -e "$dir" ] || continue
        total=$((total + 1))
        if ! head="$(zinit_head "$dir")"; then
            broken="${broken}、$repo"
        elif [ "$head" != "$commit" ]; then
            differ="${differ}、$repo"
        fi
    done < <(printf '%s\n' "$rows")
    if [ -n "$differ" ]; then
        doc_warn "zinit の固定と違う版が入っています" "${differ#、}" \
            "make init を実行してください。切り替わらなければ、README の「zinit の固定」を見てください"
    fi
    if [ -n "$broken" ]; then
        doc_warn "zinit が取得したものの版を確かめられません" "${broken#、}" \
            "git のリポジトリではありません。README の「zinit の固定」の手順で退避してください"
    fi
    if [ -z "$errors$missing$differ$broken" ]; then
        doc_pass "zinit の固定" "$total 件が記録と同じ"
    fi
}

# ZSH-08: .zsh/10_functions.zsh が使う fzf-tmux は、zinit が取得したリポジトリの写しの中にある。
# 以前の設定が取得したリリースのバイナリだけのディレクトリが残っていると、zinit は取得し直さず、その
# ディレクトリを PATH の先頭に入れる（古い fzf が優先される）。別の fzf-tmux が PATH にあっても警告する
zsh_fzf_tmux() {
    local dir
    dir="$(doc_data_home)/zinit/plugins/junegunn---fzf"
    # -x はディレクトリでも真になるので、通常のファイルであることも調べる
    if [ -d "$dir" ] && { [ ! -f "$dir/bin/fzf-tmux" ] || [ ! -x "$dir/bin/fzf-tmux" ]; }; then
        doc_warn "zinit の fzf のプラグインに fzf-tmux がありません" "$(doc_tilde "$dir")" \
            "README の「fzf-tmux が無いとき」の手順でこのディレクトリを退避して、対話シェルを開き直してください"
    elif [ -d "$dir" ] || has fzf-tmux; then
        doc_pass "fzf-tmux"
    else
        doc_skip "fzf-tmux" "zinit のプラグインが未導入のため"
    fi
}

# ZSH-07: 引き継いだ FPATH に、更新で消えた Homebrew の zsh の場所があるか。
# zsh は、組み込みの既定値として、存在しない場所（/usr/local/share/zsh/site-functions など）も
# fpath に入れるため、Homebrew の版ごとの場所（Cellar/zsh）だけを対象にする。
zsh_inherited_fpath() {
    local dir missing=""
    [ -n "${FPATH:-}" ] || return 0
    while IFS= read -r dir; do
        case "$dir" in
            */Cellar/zsh/*) [ -d "$dir" ] || missing="$missing, $(doc_tilde "$dir")" ;;
        esac
    done < <(printf '%s\n' "${FPATH//:/$DOC_NL}")
    if [ -z "$missing" ]; then
        doc_pass "FPATH" "消えた zsh の場所はありません"
    else
        doc_warn "FPATH に、消えた zsh の場所があります" "${missing#, }" \
            "zsh の更新前の環境を引き継いでいる可能性があります。ターミナルを開き直してください（tmux を使っている場合は、サーバーの環境も確認してください）。解消しない場合は、~/.zprofile などの FPATH の設定を確認してください"
    fi
}

check_zsh() {
    local rc=0 ver
    if ! has zsh; then
        doc_skip "Zsh の診断" "zsh がありません"
        return 0
    fi

    # ZSH-01
    doc_capture 5 zsh --version || rc=$?
    if [ "$rc" -eq 0 ]; then
        doc_pass "$(doc_first_line)"
    else
        doc_warn_command "zsh --version" "$rc"
    fi

    zsh_syntax
    zsh_plugins

    # ZSH-05: .zshrc が fzf --zsh を使う
    if has fzf; then
        rc=0
        doc_capture 5 fzf --version || rc=$?
        ver="$(doc_version_number "$(doc_first_line)")"
        if [ "$rc" -ne 0 ]; then
            doc_warn_command "fzf --version" "$rc"
        elif doc_version_ge "$ver" 0.48; then
            doc_pass "fzf $ver"
        else
            doc_warn "fzf が古いため fzf --zsh を使えません" "$ver" "fzf を 0.48 以上に更新してください"
        fi
    fi

    zsh_fzf_tmux
    zsh_zinit_lock

    # ZSH-06
    if [ -e "$HOME/.zshrc.local" ]; then
        doc_pass "~/.zshrc.local" "あり"
    else
        doc_skip "~/.zshrc.local" "任意"
    fi

    zsh_inherited_fpath
}
