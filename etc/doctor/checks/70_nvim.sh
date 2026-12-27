#!/bin/bash
# nvim: バージョン、プラグイン、LSP サーバー（01-doctor.md 12.7 節）
# nvim --version 以外は実行しない（起動すると lazy.nvim の git clone が走る）。

# nvim_lock_plugins FILE: lazy-lock.json のプラグイン名を 1 行ずつ出力する
nvim_lock_plugins() {
    if has jq; then
        jq -r 'keys[]' "$1" 2>/dev/null
    else
        sed -n 's/^[[:space:]]*"\([^"]*\)":[[:space:]]*{.*/\1/p' "$1"
    fi
}

# nvim_lsp_servers FILE: ensure_installed のサーバー名を 1 行ずつ出力する
nvim_lsp_servers() {
    sed -n 's/^[[:space:]]*ensure_installed[[:space:]]*=[[:space:]]*{\(.*\)}.*/\1/p' "$1" \
        | awk -F'"' '{ for (i = 2; i <= NF; i += 2) print $i }'
}

# nvim_lsp_command NAME: サーバーの実行ファイル名を出力する。対応表に無ければ 1 を返す
nvim_lsp_command() {
    case "$1" in
        lua_ls)  echo "lua-language-server" ;;
        bashls)  echo "bash-language-server" ;;
        pyright) echo "pyright-langserver" ;;
        ts_ls)   echo "typescript-language-server" ;;
        gopls)   echo "gopls" ;;
        *)       return 1 ;;
    esac
}

# NVM-02, NVM-03
nvim_plugins() {
    local name missing="" total=0
    if [ ! -d "$1/lazy/lazy.nvim" ]; then
        doc_warn "lazy.nvim が未導入です" "" "nvim を起動すると自動で取得されます"
        doc_skip "Neovim のプラグイン" "lazy.nvim が未導入のため"
        return 0
    fi
    doc_pass "lazy.nvim"

    while IFS= read -r name; do
        total=$((total + 1))
        [ -d "$1/lazy/$name" ] || missing="$missing $name"
    done < <(nvim_lock_plugins "$DOTPATH/nvim/lazy-lock.json")
    if [ -n "$missing" ]; then
        doc_warn "Neovim のプラグインが未導入です" "${missing# }" "nvim で :Lazy restore を実行してください"
    elif [ "$total" -eq 0 ]; then
        doc_skip "Neovim のプラグイン" "lazy-lock.json を読み取れません"
    else
        doc_pass "Neovim のプラグイン" "$total 件"
    fi
}

# NVM-04
nvim_build_tools() {
    local cmd missing="" cc=0 hint
    for cmd in tree-sitter tar curl; do
        has "$cmd" || missing="$missing $cmd"
    done
    for cmd in cc gcc clang; do
        has "$cmd" && cc=1
    done
    if [ -z "$missing" ] && [ "$cc" -eq 1 ]; then
        doc_pass "Treesitter のビルドに必要なコマンド"
        return 0
    fi
    hint=""
    # 引用符なしで単語に分割する（コマンド名に空白は含まれない）
    [ -z "$missing" ] || hint="$(doc_install_hint $missing)"
    if [ "$cc" -eq 0 ]; then
        missing="$missing cc"
        if is_osx; then
            hint="${hint:+$hint / }xcode-select --install"
        else
            hint="${hint:-$(doc_install_hint cc)}"
        fi
    fi
    doc_warn "Treesitter のビルドに必要なコマンドがありません" "${missing# }" "$hint"
}

# NVM-05
nvim_lsp() {
    local name cmd missing="" total=0
    while IFS= read -r name; do
        if ! cmd="$(nvim_lsp_command "$name")"; then
            doc_info "LSP サーバー $name" "対応表に無いため確認できません"
            continue
        fi
        total=$((total + 1))
        has "$cmd" || [ -x "$1/mason/bin/$cmd" ] || missing="$missing $name"
    done < <(nvim_lsp_servers "$DOTPATH/nvim/lua/plugins/lsp.lua")
    if [ -z "$missing" ]; then
        doc_pass "LSP サーバー" "$total 件"
    else
        doc_warn "LSP サーバーが未導入です" "${missing# }" "nvim で :Mason を実行してください"
    fi
}

check_nvim() {
    local rc=0 ver data cmd missing=""
    if ! has nvim; then
        doc_skip "Neovim の診断" "nvim がありません"
        return 0
    fi
    data="$(doc_data_home)/nvim"

    # NVM-01
    # nvim は --version でも、引数を読む前にログのファイルを作る。ふだんの場所（~/.local/state/nvim）に
    # 書けなければ、現在のディレクトリに nvim.log を作る。doctor は何も変更しないので、ログを捨てる
    NVIM_LOG_FILE=/dev/null doc_capture 5 nvim --version || rc=$?
    ver="$(doc_version_number "$(doc_first_line)")"
    if [ "$rc" -ne 0 ]; then
        doc_warn_command "nvim --version" "$rc"
    elif doc_version_ge "$ver" 0.12; then
        doc_pass "nvim $ver"
    else
        doc_warn "Neovim が古いため設定が動作しません" "$ver" "Neovim を 0.12 以上に更新してください"
    fi

    nvim_plugins "$data"
    nvim_build_tools
    nvim_lsp "$data"

    # NVM-06
    for cmd in npm go; do
        has "$cmd" || missing="$missing $cmd"
    done
    if [ -z "$missing" ]; then
        doc_pass "LSP サーバーの導入に必要なコマンド" "npm, go"
    else
        doc_warn "LSP サーバーの導入に必要なコマンドがありません" "${missing# }" "mise install"
    fi
}
