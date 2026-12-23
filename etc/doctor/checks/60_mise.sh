#!/bin/bash
# mise: 設定の配置と導入済みツール（01-doctor.md 12.6 節）
# リポジトリの .config/mise/config.toml がプロジェクト設定として読まれないよう、
# 必ず $HOME へ移動し、MISE_OFFLINE=1 を付けて実行する。

# mise_run ARGS...: 出力を DOC_OUT に入れ、mise の終了コードを返す
mise_run() {
    MISE_OFFLINE=1 doc_capture 5 mise "$@"
}

# mise_tool_command TOOL: ツールが提供するコマンド名を出力する
mise_tool_command() {
    case "$1" in
        python)  echo "python3" ;;
        neovim)  echo "nvim" ;;
        ripgrep) echo "rg" ;;
        *)       echo "$1" ;;
    esac
}

# mise_repo_tools: make init が渡しているのと同じ設定ファイルのツール名を出力する
mise_repo_tools() {
    if is_linux; then
        mise_config_tools "$DOTPATH/.config/mise/config.toml" "$DOTPATH/etc/init/linux/mise-tools.toml"
    else
        mise_config_tools "$DOTPATH/.config/mise/config.toml"
    fi
}

# MIS-02
mise_config_link() {
    local dst="$HOME/.config/mise/conf.d/$2"
    if [ "$(link_state "$1" "$dst")" = "ok" ]; then
        doc_pass "mise の設定" "$(doc_tilde "$dst")"
    else
        doc_warn "mise の設定がリンクされていません" "$(doc_tilde "$dst")" "make init"
    fi
}

# MIS-03
mise_legacy_config() {
    local file="$HOME/.config/mise/config.toml" crc="" size="" legacy=0
    if [ -L "$file" ]; then
        [ "$file" -ef "$DOTPATH/.config/mise/config.toml" ] && legacy=1
    elif [ -f "$file" ]; then
        read -r crc size _ < <(cksum 2>/dev/null < "$file")
        [ "$crc $size" = "$LEGACY_MISE_CONFIG_CKSUM" ] && legacy=1
    fi
    if [ "$legacy" -eq 1 ]; then
        doc_warn "旧方式の mise 設定があります" "$(doc_tilde "$file")" \
            "旧方式の設定が残っています。make init で移行されます"
    else
        doc_pass "旧方式の mise 設定" "なし"
    fi
}

# MIS-05, MIS-06。引数は mise ls の 1 列目を空白区切りにしたもの
mise_tools() {
    local installed=" $1 " data="$2" tool cmd path missing="" total=0 outside=0
    while IFS= read -r tool; do
        case "$installed" in
            *" $tool "*) ;;
            *) missing="$missing $tool"; continue ;;
        esac
        total=$((total + 1))
        cmd="$(mise_tool_command "$tool")"
        path="$(command -v "$cmd")" || path=""
        case "$path" in
            "$data"/*) ;;
            *)
                outside=1
                doc_warn "$cmd が mise の管理外です" "$(doc_tilde "${path:-PATH に見つかりません}")" \
                    "mise 管理外のものが優先されています。PATH の順序を確認してください"
                ;;
        esac
    done < <(mise_repo_tools)

    if [ -z "$missing" ]; then
        doc_pass "mise のツール" "$total 件すべて導入済み"
    else
        doc_warn "mise のツールが未導入です" "${missing# }" "mise install"
    fi
    if [ "$outside" -eq 0 ] && [ "$total" -gt 0 ]; then
        doc_pass "ツールの参照先" "すべて mise の管理下"
    fi
}

# MIS-07
mise_path() {
    local dir
    while IFS= read -r dir; do
        case "$dir" in
            "$1/shims"|"$1/installs"/*)
                doc_pass "PATH" "mise のディレクトリを含む"
                return 0
                ;;
        esac
    done < <(doc_path_entries)
    doc_warn "PATH に mise のディレクトリがありません" "" "新しいシェルを開くか、.zshenv のリンクを確認してください"
}

check_mise() {
    local rc=0 present=0 data installed
    data="${MISE_DATA_DIR:-$(doc_data_home)/mise}"
    cd "$HOME" || return 0

    # MIS-01
    if has mise; then
        present=1
        mise_run --version || rc=$?
        if [ "$rc" -eq 0 ]; then
            doc_pass "mise $(doc_first_line)"
        else
            doc_warn_command "mise --version" "$rc"
        fi
    fi
    if is_win; then
        doc_skip "mise の設定とツール" "Windows では配置方式が異なるため"
        return 0
    fi

    mise_config_link "$DOTPATH/.config/mise/config.toml" dotfiles.toml
    if is_linux; then
        mise_config_link "$DOTPATH/etc/init/linux/mise-tools.toml" linux-tools.toml
    fi
    mise_legacy_config

    if [ "$present" -eq 0 ]; then
        doc_skip "mise のツールの診断" "mise がありません"
        return 0
    fi

    # MIS-04
    rc=0
    mise_run ls --installed --no-header || rc=$?
    if [ "$rc" -eq "$DOC_TIMEOUT_RC" ]; then
        doc_warn_command "mise ls" "$rc"
        doc_skip "mise のツールの診断" "導入済みツールを取得できないため"
        return 0
    elif [ "$rc" -ne 0 ]; then
        doc_fail "mise が設定を読み込めません" "" "mise が設定を読み込めません。mise doctor で確認してください"
        doc_skip "mise のツールの診断" "導入済みツールを取得できないため"
        return 0
    fi
    doc_pass "mise ls" "設定を読み込み可能"

    installed="$(printf '%s\n' "$DOC_OUT" | awk '{ printf "%s ", $1 }')"
    mise_tools "$installed" "$data"
    mise_path "$data"
}
