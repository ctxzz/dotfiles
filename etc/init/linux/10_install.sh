#!/bin/bash

# Linux package installation script
# Installs missing developer tools via the system package manager (apt/dnf/pacman).
#
# 不足しているものだけを入れる。不足が無ければ、sudo も一覧の更新も実行しない。
# 導入済みのパッケージは更新しない。設計: docs/design/05a-init-upgrade.md 3.9 節

trap 'echo Error: $0:$LINENO stopped; exit 1' ERR INT
set -eu

. "$DOTPATH"/etc/lib/vital.sh
. "$DOTPATH"/etc/lib/verify_source.sh

if ! is_linux; then
    e_failure "error: this script is only supported on Linux"
    exit 1
fi

# Detect package manager
if has "apt-get"; then
    PM="apt"
elif has "dnf"; then
    PM="dnf"
elif has "pacman"; then
    PM="pacman"
else
    e_failure "No supported package manager found (apt, dnf, or pacman)"
    exit 1
fi

e_header "Package manager: $PM"

# Essential build tools。gcc や make のコマンドの有無ではなく、このパッケージ名で判定する。
# dnf でグループ（Development Tools）を使わないのは、導入済みかを個別のパッケージと同じ
# 方法では確かめられないためである。
case "$PM" in
    apt)    REQUIRED=(build-essential) ;;
    dnf)    REQUIRED=(gcc gcc-c++ make) ;;
    pacman) REQUIRED=(base-devel) ;;
esac
# 取得したものの検証に使う gpg（下の add_gh_apt_repo と 20_mise.sh）。最小の構成のイメージには無い
case "$PM" in
    apt|pacman) REQUIRED+=(gnupg) ;;
    dnf)        REQUIRED+=(gnupg2) ;;
esac
# NOTE: neovim / ripgrep / fd / bat / eza / delta / fzf / zoxide は、ディストリ
# 標準パッケージが古い・名前が違う（fdfind / batcat）ことが多いため、
# 20_mise.sh が mise で最新版を入れる（etc/init/linux/mise-tools.toml）。
REQUIRED+=(git curl wget zsh tmux jq tree htop direnv)
# 無くても続けられるもの。既定リポジトリに無い環境もある。
# mosh: ローミング対応のリモートシェル / shellcheck: Claude Code の hook と make test が使う
OPTIONAL=(mosh git-lfs shellcheck)

# query_pkg PKG: 導入済みなら 0、未導入なら 1、問い合わせ自体の失敗なら 2 を返す。
# QUERY_OUT に問い合わせの出力を入れる。
# 未導入だと分かる結果だけを 1 とし、それ以外はすべて 2 にする。取り違えて未導入とみなすと、
# 原因の分からないまま sudo で導入を始めてしまうためである。
#   apt    一致する記録が無ければ終了コード 1、データベースを読めないなどの致命的な失敗なら 2
#          （dpkg-query(1)）。記録があれば 0 で、状態が出力される。削除後に設定だけが残った
#          config-files や、not-installed もここに入るため、installed の行があるかで判定する
#          （同じ名前で別のアーキテクチャの記録があると、複数の行になる）。
#          なお、データベースのファイルが無い場合は、dpkg-query が空とみなすため区別できない。
#   dnf    rpm は、データベースを開けないときも「no package provides ...」を出し、未導入と同じ
#          終了コードで終わる（rpm の lib/query.cc と lib/rpmts.cc）。違いは、その前に「error: ...」が
#          出ることである。名前だけでなく --whatprovides で問い合わせるのは、Fedora 40 以降の
#          wget を wget2-wget が提供するように、別の名前のパッケージが入る場合があるためである。
#          名前で問い合わせると、導入しても未導入のままになり、毎回 sudo が要る。
#   pacman 未導入でも、データベースを開けないときでも、終了コードは 1 になる。未導入のときだけ
#          出る「error: package '...' was not found」と、ほかの error の有無で区別する。
#          データベースの一部（desc など）を読めないときは、error を出しても終了コードが 0 になる。
# dnf と pacman では、終了コードが 0 でも error の行があれば失敗とする。warning の行は許容する。
# メッセージで判定するため、LC_ALL=C で翻訳を止める。
QUERY_OUT=""
has_error_line() { grep -q "^error: "; }
query_pkg() {
    local pkg="$1" rc=0 not_found
    case "$PM" in
        apt)
            # shellcheck disable=SC2016
            QUERY_OUT="$(env LC_ALL=C dpkg-query -W -f='${db:Status-Status}\n' "$pkg" 2>&1)" || rc=$?
            if [ "$rc" -eq 0 ] && [ -n "$QUERY_OUT" ]; then
                if printf '%s\n' "$QUERY_OUT" | grep -Fxq "installed"; then return 0; fi
                return 1
            fi
            if [ "$rc" -eq 1 ]; then return 1; fi
            return 2
            ;;
        dnf)
            QUERY_OUT="$(env LC_ALL=C rpm -q --whatprovides "$pkg" 2>&1)" || rc=$?
            if printf '%s\n' "$QUERY_OUT" | has_error_line; then return 2; fi
            if [ "$rc" -eq 0 ]; then return 0; fi
            if [ "$rc" -eq 1 ] && printf '%s\n' "$QUERY_OUT" | grep -Fxq "no package provides $pkg"; then
                return 1
            fi
            return 2
            ;;
        pacman)
            QUERY_OUT="$(env LC_ALL=C pacman -Qi "$pkg" 2>&1)" || rc=$?
            not_found="error: package '$pkg' was not found"
            if printf '%s\n' "$QUERY_OUT" | grep -Fxv "$not_found" | has_error_line; then return 2; fi
            if [ "$rc" -eq 0 ]; then return 0; fi
            if [ "$rc" -eq 1 ] && printf '%s\n' "$QUERY_OUT" | grep -Fxq "$not_found"; then return 1; fi
            return 2
            ;;
    esac
}

# is_missing PKG: 未導入なら 0。問い合わせに失敗したら、sudo を呼ばずにスクリプトを終える
is_missing() {
    local rc=0
    query_pkg "$1" || rc=$?
    case "$rc" in
        0) return 1 ;;
        1) return 0 ;;
    esac
    e_failure "$1 が導入済みかを確認できないため、何も導入せずに中止します"
    if [ -n "$QUERY_OUT" ]; then printf '%s\n' "$QUERY_OUT" | e_indent; fi
    exit 1
}

# has_candidate PKG: 導入できる候補があれば 0。sudo は使わない
has_candidate() {
    # 入力を求められても待たないよう、標準入力を閉じる（dnf は鍵の取り込みを尋ねることがある）
    case "$PM" in
        apt)    apt-cache show "$1" ;;
        dnf)    dnf info "$1" ;;
        pacman) pacman -Si "$1" ;;
    esac < /dev/null > /dev/null 2>&1
}

# refresh_lists: パッケージ一覧を、1 回の実行で 1 度だけ更新する。
# pacman では更新しない。一覧だけを更新して個別に入れると、公式に非対応の部分更新になる
LISTS_FRESH=0
refresh_lists() {
    local rc=0
    if [ "$LISTS_FRESH" -eq 1 ]; then return 0; fi
    case "$PM" in
        apt)
            e_header "Updating package lists..."
            sudo apt-get update || return 1
            ;;
        dnf)
            e_header "Updating package lists..."
            # 更新できるパッケージがあると 100 を返す。それ以外の 0 でない値は失敗である
            sudo dnf check-update -y || rc=$?
            if [ "$rc" -ne 0 ] && [ "$rc" -ne 100 ]; then
                e_failure "パッケージ一覧を更新できませんでした（dnf check-update の終了コード ${rc}）"
                return 1
            fi
            ;;
    esac
    LISTS_FRESH=1
}

# install_pkgs PKG...: 渡されたものだけを入れる
install_pkgs() {
    refresh_lists || return 1
    e_header "Installing $*..."
    case "$PM" in
        apt)    sudo apt-get install -y "$@" || return 1 ;;
        dnf)    sudo dnf install -y "$@" || return 1 ;;
        pacman)
            if ! sudo pacman -S --needed --noconfirm "$@"; then
                e_warning "パッケージ一覧が古い可能性があります。システム全体を更新してから、make init を再実行してください"
                e_warning "  sudo pacman -Syu"
                return 1
            fi
            ;;
    esac
    e_success "Installed: $*"
}

# add_gh_apt_repo: GitHub CLI の apt のリポジトリを、署名鍵とともに登録する。
# 鍵は、一時ファイルに取得し、中の主鍵を確かめてから置く。curl から sudo へ直接渡すと、取得の失敗が
# 見えず、空の鍵とリポジトリの設定が残って、以後の apt-get update が失敗し続ける。
# 確認には gpg を使うため、必須のパッケージの導入のあとに呼ぶ。
#
# 一時ディレクトリを消せなくても警告にとどめ、終了コードを変えない。残るのは、取得した公開鍵と、
# 検証の作業用のファイルだけで、秘密は無い
gh_tmp=""
cleanup_gh_tmp() {
    verify_end
    if [ -n "$gh_tmp" ] && ! rm -rf "$gh_tmp" 2>/dev/null; then
        e_warning "一時ディレクトリを消せませんでした: $gh_tmp" || :
    fi
}
trap cleanup_gh_tmp EXIT
add_gh_apt_repo() {
    local arch gh_key keyring="/usr/share/keyrings/githubcli-archive-keyring.gpg"
    arch="$(dpkg --print-architecture)" || return 1
    gh_tmp="$(mktemp -d "${TMPDIR:-/tmp}/dotfiles-gh-key.XXXXXXXX")" || return 1
    gh_key="$gh_tmp/keyring.gpg"
    if ! curl -fsSL -o "$gh_key" https://cli.github.com/packages/githubcli-archive-keyring.gpg \
        || [ ! -s "$gh_key" ]; then
        e_failure "GitHub CLI の署名鍵を取得できませんでした"
        return 1
    fi
    # いまの鍵を含み、ほかの主鍵も許可した一覧にあること。一覧と出どころは etc/lib/verify_source.sh にある
    if ! verify_key_set "$gh_key" "$gh_tmp" "$GH_APT_KEY_CURRENT" "$GH_APT_KEY_OLD"; then
        e_failure "GitHub CLI の署名鍵を確認できないため、配置しません: $VERIFY_MESSAGE"
        e_warning "対処: docs/troubleshooting.md の「取得元の検証に失敗したとき」"
        return 1
    fi
    # 一時ファイルは所有者しか読めないため、apt が読める権限を付けて置く
    if ! sudo install -m 0644 "$gh_key" "$keyring"; then
        e_failure "GitHub CLI の署名鍵を配置できませんでした: $keyring"
        return 1
    fi
    echo "deb [arch=$arch signed-by=$keyring] https://cli.github.com/packages stable main" \
        | sudo tee /etc/apt/sources.list.d/github-cli.list > /dev/null || return 1
}

# はじめにすべてを問い合わせる。確認できないものがあれば、sudo を使う前に止まる
missing_required=()
missing_optional=()
for pkg in "${REQUIRED[@]}"; do
    if is_missing "$pkg"; then missing_required+=("$pkg"); fi
done
for pkg in "${OPTIONAL[@]}"; do
    if is_missing "$pkg"; then missing_optional+=("$pkg"); fi
done
# GitHub CLI は、コマンドがあれば何もしない（mise など、ほかの方法で入れている場合もある）。
# コマンドが無くても、パッケージが導入済みなら入れ直さない。install が更新になりうるためである
GH_PKG="gh"
if [ "$PM" = "pacman" ]; then GH_PKG="github-cli"; fi
gh_state="command"
if ! has "gh"; then
    if is_missing "$GH_PKG"; then gh_state="missing"; else gh_state="package_only"; fi
fi

if [ "${#missing_required[@]}" -eq 0 ]; then
    e_success "Required packages: already installed"
elif ! install_pkgs "${missing_required[@]}"; then
    e_failure "必須のパッケージを導入できませんでした: ${missing_required[*]}"
    exit 1
fi

if [ "${#missing_optional[@]}" -eq 0 ]; then
    e_success "Optional packages: already installed"
else
    for pkg in "${missing_optional[@]}"; do
        if ! has_candidate "$pkg"; then
            e_warning "$pkg はこの環境のパッケージ一覧に無いため、導入を飛ばします"
        elif ! install_pkgs "$pkg"; then
            e_warning "Failed to install $pkg (skipping)"
        fi
    done
fi

# GitHub CLI
if [ "$gh_state" = "package_only" ]; then
    e_warning "$GH_PKG は導入済みですが、gh コマンドが見つかりません。PATH を確認するか、パッケージを入れ直してください"
elif [ "$gh_state" = "missing" ]; then
    e_header "Installing GitHub CLI..."
    if [ "$PM" = "apt" ]; then
        add_gh_apt_repo || exit 1
        # 追加したリポジトリの一覧を取得する
        LISTS_FRESH=0
    fi
    install_pkgs "$GH_PKG" || exit 1
    e_success "GitHub CLI installed"
fi

e_success "Package installation completed"
