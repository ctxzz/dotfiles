#!/bin/bash
# system: OS、シェル、必須・推奨コマンド、環境変数（01-doctor.md 12.1 節）

# OS の名前とバージョンを出力する
system_os_label() {
    local name="" ver=""
    case "$(get_os)" in
        osx)
            ver="$(awk '/<key>ProductVersion<\/key>/ {
                getline; gsub(/<[^>]*>|[[:space:]]/, ""); print; exit
            }' /System/Library/CoreServices/SystemVersion.plist 2>/dev/null)"
            name="macOS${ver:+ $ver}"
            ;;
        linux)
            name="$(sed -n 's/^PRETTY_NAME="\{0,1\}\([^"]*\)"\{0,1\}$/\1/p' /etc/os-release 2>/dev/null)"
            name="${name:-Linux}"
            ;;
        unknown) name="$(uname)" ;;
        *)       name="$(doc_os_name)" ;;
    esac
    printf '%s (%s)\n' "$name" "$(uname -m)"
}

system_required() {
    local cmd ng=0
    for cmd in git zsh make; do
        if ! has "$cmd"; then
            ng=1
            doc_fail "$cmd が見つかりません" "" "$(doc_install_hint "$cmd")"
        fi
    done
    [ "$ng" -eq 1 ] || doc_pass "必須コマンド" "git, zsh, make"
}

system_recommended() {
    local all="tmux jq direnv gh ghq curl mise nvim fzf zoxide bat eza fd rg delta"
    local cmd missing="" total=0 i=0 hint
    for cmd in $all; do
        if ! has "$cmd"; then
            missing="$missing $cmd"
            total=$((total + 1))
        fi
    done
    if [ "$total" -eq 0 ]; then
        doc_pass "推奨コマンド" "${all// /, }"
        return 0
    fi
    for cmd in $missing; do
        i=$((i + 1))
        hint="$(doc_install_hint "$cmd")"
        if is_osx && [ "$total" -ge 3 ] && [ "$i" -eq "$total" ]; then
            hint="${hint}（まとめて導入するには make init）"
        fi
        doc_warn "$cmd が見つかりません" "" "$hint"
    done
}

check_system() {
    local dir editor

    # SYS-01
    if [ "$(get_os)" = "unknown" ]; then
        doc_warn "OS" "$(system_os_label)" "未対応の OS です。共通項目だけを診断します"
    else
        doc_pass "OS" "$(system_os_label)"
    fi

    # SYS-02
    doc_info "bash" "$BASH_VERSION"

    # SYS-03
    local shell="${SHELL:-}"
    if [ "${shell##*/}" = "zsh" ]; then
        doc_pass "ログインシェル" "zsh"
    else
        doc_warn "ログインシェルが zsh ではありません" "${shell:-未設定}" "chsh -s \"\$(command -v zsh)\""
    fi

    # SYS-04, SYS-05
    system_required
    system_recommended

    # SYS-06
    if doc_in_path "$HOME/bin"; then
        doc_pass "PATH" "~/bin を含む"
    else
        doc_warn "PATH に ~/bin がありません" "" "新しいシェルを開くか、.zshenv のリンクを確認してください"
    fi

    # SYS-07
    editor="${EDITOR:-}"
    editor="${editor%% *}"
    if [ -n "$editor" ] && has "$editor"; then
        doc_pass "EDITOR" "$(doc_tilde "$editor")"
    else
        doc_warn "EDITOR が未設定か、コマンドが見つかりません" "$editor" ".zshenv が読み込まれているか確認してください"
    fi

    # SYS-08
    while IFS= read -r dir; do
        if [ -n "$dir" ] && [ ! -d "$dir" ]; then
            doc_info "PATH に存在しないディレクトリがあります" "$(doc_tilde "$dir")"
        fi
    done < <(doc_path_entries)
}
