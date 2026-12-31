#!/bin/bash

# -- START sh test
#

. "$DOTPATH"/etc/lib/vital.sh
. "$DOTPATH"/etc/test/test_lib.sh
. "$DOTPATH"/etc/test/deploy_helpers.sh
. "$DOTPATH"/etc/test/init_helpers.sh

ERR=0
export ERR

trap 'echo Error: $0: stopped; exit 1' ERR INT
#
# -- END

# make init（Linux）のテスト。番号は docs/design/05a-init-upgrade.md 4.4 節に対応する。
# スタブと使い捨ての環境だけを使い、どの OS でも同じ内容を実行する。隔離の方法は
# init_helpers.sh を参照。

# 追跡されているファイルだけを写すため、git の情報が要る（コンテナのテストには .git が無い）
if [ ! -e "$DOTPATH/.git" ]; then
    test_skip "make init（Linux）のテスト" ".git が無いため、追跡対象を確認できない"
    exit "$ERR"
fi
test_require git "make init（Linux）のテスト" || exit "$ERR"

# 削除の対象は、あとから変わらない専用の変数で持つ（deploy_test.sh と同じ形）。
TEST_HOME="$(make_test_home)" || exit 1
readonly TEST_HOME

cleanup_init_linux_test() {
    if [ -n "$TEST_HOME" ] && [ -d "$TEST_HOME" ]; then
        unlock_left "$TEST_HOME"
        rm -rf "${TEST_HOME:?}"
    fi
}
trap cleanup_init_linux_test EXIT

COMMON_PKGS="git curl wget zsh tmux jq tree htop direnv mosh git-lfs shellcheck"

# setup_linux PM [NAME]: パッケージ、mise、ni がすべて導入済みのマシン（PM は apt、dnf、pacman）。
# HOME には何も配置していない。forbid のコマンドは、呼ばれてはならない。
setup_linux() {
    local pm="$1" pkg build; shift
    new_sandbox "$@"
    stub_uname Linux x86_64
    "stub_$pm"
    case "$pm" in
        apt)    build="build-essential gnupg" ;;
        dnf)    build="gcc gcc-c++ make gnupg2" ;;
        pacman) build="base-devel gnupg" ;;
    esac
    for pkg in $build $COMMON_PKGS; do set_pkg "$pkg"; done
    stub_mise
    stub_gpg
    stub_npm
    set_state ni
    stub_noop zsh gh gsettings
    forbid sudo curl chsh getent brew
}

plain_out() { printf '%s\n' "$OUT" | sed $'s/\033\\[[0-9;]*m//g'; }

# ran SCRIPT: init.sh が表示する見出しで確かめる
ran() { plain_out | grep -q "^[^ ]* $1\$"; }

expect_ran() {
    local name
    for name in "$@"; do
        if ran "$name"; then ok "実行される: $name"; else ng "実行されていない: $name"; show_run; fi
    done
}

expect_not_ran() {
    local name
    for name in "$@"; do
        if ran "$name"; then ng "実行された: $name"; show_run; else ok "実行されない: $name"; fi
    done
}

# expect_failed_list SCRIPT...: 最後に表示される失敗の一覧が、ちょうど SCRIPT... である
expect_failed_list() {
    local got
    got="$(plain_out | sed -n '/失敗したスクリプトがあります/,$p' | grep -oE '[0-9]{2}_[a-z]+\.sh' | tr '\n' ' ')" || got=""
    if [ "$got" = "$* " ]; then
        ok "失敗の一覧: $*"
    else
        ng "失敗の一覧が違う: 期待 $* / 実際 $got"
        show_run
    fi
}

# expect_installs COMMAND...: sudo を通した導入が、ちょうど COMMAND...（この順）である
expect_installs() {
    local got want="" cmd
    for cmd in "$@"; do want="$want$cmd,"; done
    got="$(calls | grep -E '^sudo (apt-get install|dnf (install|group)|pacman)' | tr '\n' ',')" || got=""
    if [ "$got" = "$want" ]; then
        ok "導入は次のものだけ: ${want:-（無し）}"
    else
        ng "導入が違う: 期待 $want / 実際 $got"
        show_run
    fi
}

NO_PARTIAL="sudo pacman -Sy"   # -Sy、-Syu、-Syy のどれにも一致する

lx01() {
    e_header "LX-01、LX-09、LX-12: すべて導入済みで 2 回続けて実行（apt）"
    local home repo
    setup_linux apt
    run_target init
    echo "LX-01"
    expect_success
    expect_ran 10_install.sh 20_mise.sh 30_zsh.sh 40_settings.sh
    expect_not_called "sudo" "apt-get" "curl" "gpg" "chsh" "dpkg-query .* gh\$"
    expect_output "make login-shell"
    echo "LX-09"
    expect_calls 1 "npm ls -g --depth=0 @antfu/ni\$"
    expect_not_called "npm install"
    # 記録の全文（PR の説明に使う）
    e_header "充足している状態の make init（Linux、apt）のスタブの記録（uname を除く）"
    calls | grep -v '^uname' | sed 's/^/    /'

    echo "LX-12"
    if [ -d "$SB_HOME/ws/local/sandbox" ] && [ -d "$SB_HOME/ws/local/work" ] \
        && [ -L "$SB_HOME/.config/mise/conf.d/dotfiles.toml" ] \
        && [ -L "$SB_HOME/.config/mise/conf.d/linux-tools.toml" ]; then
        ok "1 回目で、設定とディレクトリが配置される"
    else
        ng "1 回目で、設定かディレクトリが配置されていない"
        show_run
    fi
    home="$(snapshot "$SB_HOME")"
    repo="$(snapshot "$SB_REPO")"
    run_target init
    expect_success
    expect_not_called "sudo" "curl" "npm install"
    expect_unchanged "一時 HOME" "$home" "$SB_HOME"
    expect_unchanged "リポジトリの写し" "$repo" "$SB_REPO"
}

lx02_lx03() {
    local id
    for id in LX-02 LX-03; do
        e_header "$id: tmux だけ未導入（LX-03 は設定だけが残っている）"
        setup_linux apt
        stub_sudo
        if [ "$id" = LX-02 ]; then unset_pkg tmux; else set_pkg tmux config-files; fi
        run_target init
        expect_success
        expect_calls 1 "sudo apt-get update"
        expect_installs "sudo apt-get install -y tmux"
    done
}

lx04() {
    e_header "LX-04: build-essential だけ未導入。gcc と make はある"
    setup_linux apt
    stub_sudo
    stub_noop gcc make
    unset_pkg build-essential
    run_target init
    expect_success
    expect_installs "sudo apt-get install -y build-essential"
}

lx05() {
    local pm
    for pm in apt dnf pacman; do
        e_header "LX-05: 導入済みかの問い合わせ自体が失敗する（${pm}）"
        setup_linux "$pm"
        set_state query_fail
        run_target init
        expect_failure
        expect_output "確認できないため、何も導入せずに中止します"
        expect_not_called "sudo"
        expect_not_ran 20_mise.sh 30_zsh.sh 40_settings.sh
    done
}

lx06_lx07() {
    e_header "LX-06: 任意の mosh が未導入で、候補が無い"
    setup_linux apt
    unset_pkg mosh
    run_target init
    expect_success
    expect_called "apt-cache show mosh\$"
    expect_output "mosh はこの環境のパッケージ一覧に無いため"
    expect_not_called "sudo"

    e_header "LX-07: 任意の mosh に候補はあるが、導入に失敗する"
    setup_linux apt
    stub_sudo
    unset_pkg mosh
    set_state candidate_mosh
    set_state sudo_fail_on "install"
    run_target init
    expect_success
    expect_installs "sudo apt-get install -y mosh"
    expect_output "Failed to install mosh"
}

# setup_without_gh: gh だけが無いマシン（apt）
setup_without_gh() {
    setup_linux apt
    remove_stub gh
    stub_sudo
    stub_curl
}

# expect_no_tmp: 一時ファイルが残っていない
expect_no_tmp() {
    if [ -z "$(ls -A "$SB_TMP")" ]; then
        ok "一時ファイルが残らない"
    else
        ng "一時ファイルが残っている: $(ls -A "$SB_TMP")"
    fi
}

lx08() {
    local got want keyring="/usr/share/keyrings/githubcli-archive-keyring.gpg"
    e_header "LX-08: gh が無い"
    setup_without_gh
    run_target init
    expect_success
    # sudo の呼び出しの全体を、順序まで確かめる（一時ファイルの名前は KEY に置き換える）
    want="sudo install -m 0644 KEY $keyring
sudo tee /etc/apt/sources.list.d/github-cli.list
sudo-stdin deb [arch=amd64 signed-by=$keyring] https://cli.github.com/packages stable main
sudo apt-get update
sudo apt-get install -y gh"
    got="$(calls | grep '^sudo' | sed 's#0644 .*/dotfiles-gh-key\.[^ ]* #0644 KEY #')" || got=""
    if [ "$got" = "$want" ]; then
        ok "鍵、リポジトリの設定、一覧の更新、gh の導入が、この順である"
    else
        ng "sudo の呼び出しが違う"
        show_run
    fi
    expect_no_tmp

    e_header "LX-08 の補足: 鍵を置けなければ、リポジトリの設定を書かない"
    setup_without_gh
    set_state sudo_fail_on "$keyring"
    run_target init
    expect_failure
    expect_calls 1 "sudo"
    expect_not_ran 20_mise.sh 30_zsh.sh 40_settings.sh
    expect_no_tmp
}

lx28_lx29() {
    local state
    for state in curl_fail curl_empty; do
        e_header "LX-28、LX-29: gh が無く、鍵を取得できない（${state}）"
        setup_without_gh
        set_state "$state"
        run_target init
        expect_failure
        expect_calls 1 "curl"
        expect_not_called "sudo"
        expect_not_ran 20_mise.sh 30_zsh.sh 40_settings.sh
        expect_no_tmp
    done
}

lx10() {
    e_header "LX-10: mise が PATH に無く、~/.local/bin にある"
    setup_linux apt
    remove_stub mise
    mkdir -p "$SB_HOME/.local/bin"
    stub_mise "$SB_HOME/.local/bin"
    run_target init
    expect_success
    expect_not_called "curl"
    expect_calls 1 "mise install\$"

    e_header "LX-10 の補足: mise がどこにも無ければ、インストーラで導入し、2 回目は導入しない"
    setup_linux apt
    remove_stub mise
    stub_curl
    clear_state ni
    run_target init
    expect_success
    expect_calls 1 "curl .*https://mise.jdx.dev/install.sh.sig\$"
    expect_calls 0 "curl .*https://mise.run"
    expect_installer_env
    expect_calls 1 "npm install -g @antfu/ni\$"
    expect_gpg_home
    expect_no_tmp
    run_target init
    expect_success
    expect_not_called "curl" "gpg" "npm install"

    e_header "LX-10 の補足: 呼び出し元の MISE_ の環境変数を、インストーラに渡さない（空白を含む場所）"
    setup_linux apt "sand box"
    remove_stub mise
    stub_curl
    run_target init MISE_VERSION=v1.0.0 MISE_MINIMUM_RELEASE_AGE=0h MISE_SELF_UPDATE_MINIMUM_RELEASE_AGE=0h \
        MISE_INSTALL_PATH="$SB_HOME/elsewhere/mise" MISE_INSTALL_OS=other MISE_TARBALL_URL=https://example.invalid/
    expect_success
    expect_installer_env
    if [ -x "$SB_HOME/.local/bin/mise" ] && is_absent "$SB_HOME/elsewhere"; then
        ok "~/.local/bin/mise に入る"
    else
        ng "~/.local/bin/mise 以外に入った"
    fi
    expect_no_tmp
}

# expect_installer_env: インストーラが受け取る MISE_ の環境変数は、決めた 2 つだけである
expect_installer_env() {
    # スタブの中では sort を使えないため、受け取った順ではなく、ここで並べ替えて比べる
    local got want="MISE_INSTALL_PATH=$SB_HOME/.local/bin/mise|MISE_SELF_UPDATE_MINIMUM_RELEASE_AGE=24h|"
    got="$(calls | sed -n 's/^mise-installer //p' | awk '{ gsub(/ MISE_/, "\nMISE_"); sub(/ $/, ""); print }' \
        | env LC_ALL=C sort | tr '\n' '|')" || got=""
    if [ "$got" = "$want" ]; then
        ok "インストーラには、決めた環境変数だけが渡る"
    else
        ng "インストーラに渡った環境変数が違う: $got"
        show_run
    fi
}

# expect_gpg_home: gpg は、/tmp の直下の一時的な GNUPGHOME だけを使い、残さない。~/.gnupg も作らない
expect_gpg_home() {
    local home homes bad=""
    homes="$(calls | sed -n 's/^gpg-home //p')"
    while IFS= read -r home; do
        case "$home" in
            /tmp/dotfiles-gpg.*/*) bad="$bad $home" ;;
            /tmp/dotfiles-gpg.*) if [ -e "$home" ]; then bad="$bad 残っている:$home"; fi ;;
            *) bad="$bad ${home:-記録なし}" ;;
        esac
    done < <(printf '%s\n' "$homes")
    if [ -z "$bad" ] && [ ! -e "$SB_HOME/.gnupg" ]; then
        ok "gpg は、一時的な GNUPGHOME だけを使い、残さない"
    else
        ng "gpg の GNUPGHOME が違うか、残っている:$bad"
        show_run
    fi
}

lx34() {
    local case_name text
    while IFS='|' read -r case_name text; do
        e_header "LX-34: mise のインストーラの検証に失敗する（${case_name}）"
        setup_linux apt
        remove_stub mise
        stub_curl
        case "$case_name" in
            no_gpg) remove_stub gpg ;;
            wrong_key_file) set_state gpg_mise_fprs "1111111111111111111111111111111111111111" ;;
            *) set_state gpg_verify "$case_name" ;;
        esac
        run_target init
        expect_failure
        expect_failed_list 20_mise.sh
        expect_not_called "mise-installer" "npm" "curl .*https://mise.run"
        expect_output "$text"
        if is_absent "$SB_HOME/.local/bin/mise"; then ok "mise が入らない"; else ng "mise が入った"; fi
        expect_no_tmp
    done < <(printf '%s\n' "unsigned|署名がありません" "other|期待した鍵" \
        "expired|etc/init/linux/keys/README.md" "wrong_key_file|公開鍵のファイルの指紋が" "no_gpg|gnupg2")

    e_header "LX-34 の補足: 検証の途中で中断されても、一時ファイルを残さない"
    setup_linux apt
    remove_stub mise
    stub_curl
    set_state gpg_interrupt
    run_target init
    expect_failure
    expect_not_called "mise-installer"
    expect_gpg_home
    expect_no_tmp
}

lx35() {
    local new="7F38BBB59D064DBCB3D84D725612B36462313325" old="2C6106201985B60E6C7AC87323F3D4EA75716059"
    local other="1111111111111111111111111111111111111111" keys
    for keys in "$old" "$new $other" "$old $new $other" ""; do
        e_header "LX-35: GitHub CLI の鍵が条件を満たさない（主鍵: ${keys:-無し}）"
        setup_without_gh
        set_state gpg_gh_fprs "$keys"
        run_target init
        expect_failure
        expect_output "GitHub CLI の署名鍵を確認できないため、配置しません"
        expect_not_called "sudo"
        expect_not_ran 20_mise.sh 30_zsh.sh 40_settings.sh
        expect_no_tmp
        expect_gpg_home
    done
    e_header "LX-35 の補足: 新しい鍵だけなら、置く"
    setup_without_gh
    set_state gpg_gh_fprs "$new"
    run_target init
    expect_success
    expect_calls 1 "sudo install -m 0644"
    expect_gpg_home
}

lx36() {
    local pm pkg cmd
    while read -r pm pkg cmd; do
        e_header "LX-36: ${pkg} だけ未導入（${pm}）"
        setup_linux "$pm"
        stub_sudo
        unset_pkg "$pkg"
        run_target init
        expect_success
        expect_installs "$cmd $pkg"
    done < <(printf '%s\n' "apt gnupg sudo apt-get install -y" "dnf gnupg2 sudo dnf install -y" \
        "pacman gnupg sudo pacman -S --needed --noconfirm")

    e_header "LX-36 の補足: gnupg と gh が未導入なら、gnupg の導入のあとに、鍵を確かめる"
    setup_without_gh
    unset_pkg gnupg
    run_target init
    expect_success
    if [ "$(calls | grep -E '^(sudo apt-get install|gpg-home|sudo install)' | sed 's/^gpg-home.*/gpg/; s/^sudo install.*/key/' | tr '\n' ',')" \
        = "sudo apt-get install -y gnupg,gpg,key,sudo apt-get install -y gh," ]; then
        ok "gnupg、鍵の確認、鍵の配置、gh の順である"
    else
        ng "順番が違う"
        show_run
    fi
}

lx11() {
    e_header "LX-11: SHELL が bash で、すべて導入済み"
    setup_linux apt
    run_target init SHELL=/bin/bash
    expect_success
    expect_not_called "sudo" "chsh"
}

lx13() {
    e_header "LX-13: 番号の無いスクリプトは実行されない"
    setup_linux apt
    echo 'mkdir "$HOME/extra-was-run"' > "$SB_REPO/etc/init/linux/extra.sh"
    run_target init
    expect_success
    expect_not_ran extra.sh
    if [ -e "$SB_HOME/extra-was-run" ]; then ng "extra.sh が実行された"; else ok "extra.sh の処理が行われない"; fi
}

lx14_lx15() {
    local pm
    for pm in dnf pacman; do
        e_header "LX-14、LX-15: すべて導入済み（${pm}）"
        setup_linux "$pm"
        run_target init
        expect_success
        expect_ran 10_install.sh 20_mise.sh 30_zsh.sh 40_settings.sh
        expect_not_called "sudo" "dnf (install|group|check-update)" "pacman -S" "apt-get"
    done
}

lx16_lx17() {
    e_header "LX-16: tmux だけ未導入（pacman）"
    setup_linux pacman
    stub_sudo
    unset_pkg tmux
    run_target init
    expect_success
    expect_installs "sudo pacman -S --needed --noconfirm tmux"
    expect_not_called "$NO_PARTIAL"

    e_header "LX-17: 導入に失敗する（pacman）"
    setup_linux pacman
    stub_sudo
    unset_pkg tmux
    set_state sudo_fail_on "pacman -S "
    run_target init
    expect_failure
    expect_output "sudo pacman -Syu"
    expect_not_called "$NO_PARTIAL"
    expect_not_ran 20_mise.sh 30_zsh.sh 40_settings.sh
}

lx18() {
    e_header "LX-18: 問い合わせ自体が失敗し、zsh も無い"
    setup_linux apt
    remove_stub zsh
    set_state query_fail
    run_target init
    expect_failure
    expect_not_called "sudo" "chsh" "gsettings"
    expect_not_ran 20_mise.sh 30_zsh.sh 40_settings.sh
}

lx19() {
    e_header "LX-19: パッケージは導入済みと答えるが、zsh のコマンドが無い"
    setup_linux apt
    remove_stub zsh
    run_target init
    expect_failure
    expect_failed_list 30_zsh.sh
    expect_ran 40_settings.sh
    expect_not_called "sudo" "chsh"
}

lx20() {
    e_header "LX-20: mise が無く、インストーラの取得に失敗する"
    setup_linux apt
    remove_stub mise
    stub_curl
    set_state curl_fail
    run_target init
    expect_failure
    expect_ran 30_zsh.sh 40_settings.sh
    expect_failed_list 20_mise.sh
    expect_not_called "npm"
}

lx21_lx22() {
    e_header "LX-21: 任意の shellcheck が未導入で、候補がある"
    setup_linux apt
    stub_sudo
    unset_pkg shellcheck
    set_state candidate_shellcheck
    run_target init
    expect_success
    expect_calls 1 "sudo apt-get update"
    expect_installs "sudo apt-get install -y shellcheck"

    e_header "LX-22: 任意の shellcheck が未導入で、候補が無い"
    setup_linux apt
    unset_pkg shellcheck
    run_target init
    expect_success
    expect_output "shellcheck はこの環境のパッケージ一覧に無いため"
    expect_not_called "sudo"
}

# expect_repo_untouched LINK: ~/LINK がリポジトリの写しの中を指すとき、写しが変わらない
expect_repo_untouched() {
    local repo
    setup_linux apt
    mkdir -p "$SB_REPO/inside"
    mkdir -p "$(dirname "$SB_HOME/$1")"
    ln -s "$SB_REPO/inside" "$SB_HOME/$1"
    repo="$(snapshot "$SB_REPO")"
    run_target init
    expect_success
    expect_output "リポジトリの中を指しているか、場所を確認できないため"
    expect_unchanged "リポジトリの写し" "$repo" "$SB_REPO"
}

lx23_lx24() {
    local link
    for link in ws ws/local; do
        e_header "LX-23: ~/$link が、リポジトリの中へのリンクである"
        expect_repo_untouched "$link"
        expect_output "ws/local/work はリポジトリの中を"
    done
    for link in .config .config/mise .config/mise/conf.d; do
        e_header "LX-24: ~/$link が、リポジトリの中へのリンクである"
        expect_repo_untouched "$link"
        if [ -e "$SB_HOME/.config/mise/conf.d/dotfiles.toml" ] \
            || [ -e "$SB_HOME/.config/mise/conf.d/linux-tools.toml" ]; then
            ng "mise の設定がリンクされた"
        else
            ok "mise の設定がリンクされない"
        fi
    done
}

lx25() {
    local state
    for state in activate_fail activate_bad; do
        e_header "LX-25: mise activate に失敗する（${state}）"
        setup_linux apt
        set_state "$state"
        run_target init
        expect_failure
        expect_not_called "npm"
        expect_failed_list 20_mise.sh
    done
}

lx26() {
    e_header "LX-26: gcc-c++ だけ未導入（dnf）"
    setup_linux dnf
    stub_sudo
    unset_pkg gcc-c++
    run_target init
    expect_success
    expect_installs "sudo dnf install -y gcc-c++"
}

lx27() {
    e_header "LX-27: gh が無い（pacman）"
    setup_linux pacman
    remove_stub gh
    stub_sudo
    run_target init
    expect_success
    expect_installs "sudo pacman -S --needed --noconfirm github-cli"
    expect_not_called "$NO_PARTIAL" "curl"
}

lx30() {
    local pm
    for pm in pacman dnf; do
        e_header "LX-30: 問い合わせがエラーを出すのに、終了コードは 0（${pm}）。tmux は未導入"
        setup_linux "$pm"
        stub_sudo
        unset_pkg tmux
        set_state query_error_git
        run_target init
        expect_failure
        expect_output "git が導入済みかを確認できないため、何も導入せずに中止します"
        expect_not_called "sudo"
        expect_not_ran 20_mise.sh 30_zsh.sh 40_settings.sh

        e_header "LX-30 の補足: 警告だけなら、導入済みと未導入を判定できる（${pm}）"
        setup_linux "$pm"
        stub_sudo
        unset_pkg tmux
        set_state query_warning
        run_target init
        expect_success
        case "$pm" in
            pacman) expect_installs "sudo pacman -S --needed --noconfirm tmux" ;;
            dnf)    expect_installs "sudo dnf install -y tmux" ;;
        esac
    done
}

lx31_lx32() {
    local pm pkg
    for pm in apt dnf pacman; do
        pkg=gh
        if [ "$pm" = pacman ]; then pkg=github-cli; fi
        e_header "LX-31: gh のコマンドだけが無く、パッケージは導入済み（${pm}）"
        setup_linux "$pm"
        remove_stub gh
        set_pkg "$pkg"
        run_target init
        expect_success
        expect_output "$pkg は導入済みですが、gh コマンドが見つかりません"
        expect_not_called "sudo" "curl"
        expect_ran 20_mise.sh 30_zsh.sh 40_settings.sh

        e_header "LX-32: gh のコマンドが無く、パッケージの問い合わせに失敗する（${pm}）。tmux は未導入"
        setup_linux "$pm"
        remove_stub gh
        stub_sudo
        unset_pkg tmux
        set_state "query_fail_$pkg"
        run_target init
        expect_failure
        expect_output "$pkg が導入済みかを確認できないため、何も導入せずに中止します"
        expect_not_called "sudo" "curl"
        expect_not_ran 20_mise.sh 30_zsh.sh 40_settings.sh
    done
}

lx33() {
    local rc
    for rc in 0 100 1; do
        e_header "LX-33: gcc が未導入で、dnf check-update の終了コードが $rc"
        setup_linux dnf
        stub_sudo
        unset_pkg gcc
        set_state check_update_rc "$rc"
        run_target init
        expect_calls 1 "sudo dnf check-update"
        if [ "$rc" -eq 1 ]; then
            expect_failure
            expect_installs
            expect_not_ran 20_mise.sh 30_zsh.sh 40_settings.sh
        else
            expect_success
            expect_installs "sudo dnf install -y gcc"
        fi
    done
}

# unlock_left DIR: LX-37 が書き込めなくしたディレクトリを、書き込めるように戻す。もとの権限は umask で
# 変わるため、決まった値にせず、外した u+w だけを戻す
unlock_left() {
    find "$1" -type d -name locked-by-test -exec chmod u+w {} +
}

# stub_curl_locking: 一時ディレクトリの中に、消せないディレクトリを作る curl。ほかは stub_curl と同じ
stub_curl_locking() {
    stub_curl
    cat >> "$SB_STUB/curl" <<'STUB'
if has_state lock_tmp; then
    mkdir "${out%/*}/locked-by-test" && : > "${out%/*}/locked-by-test/file" && chmod u-w "${out%/*}/locked-by-test"
fi
STUB
}

# run_script NAME: make を通さずに、リポジトリの写しの etc/init/linux/NAME を実行する。make は、
# スクリプトの終了コードをそのまま返さないためである。OUT と RC に入れる
run_script() {
    RC=0
    : > "$SB_LOG"
    OUT="$(sandbox_env DOTPATH="$SB_REPO" bash "$SB_REPO/etc/init/linux/$1" 2>&1)" || RC=$?
    check_isolation
}

# setup_leftover SCRIPT CASE: SCRIPT が一時ディレクトリを使う環境。CASE は、good（導入に成功）、
# bad（検証に失敗）、stop（検証の途中で止められる）
setup_leftover() {
    setup_linux apt
    stub_curl_locking
    case "$1" in
        10_install.sh)
            remove_stub gh
            stub_sudo
            [ "$2" != bad ] || set_state gpg_gh_fprs "1111111111111111111111111111111111111111" ;;
        20_mise.sh)
            remove_stub mise
            [ "$2" != bad ] || set_state gpg_verify unsigned
            [ "$2" != stop ] || set_state gpg_interrupt ;;
    esac
}

lx37() {
    local script name want_rc want_out left got
    new_tmp_dir
    chmod u-w "$NEW_DIR"
    if ( : > "$NEW_DIR/file" ) 2>/dev/null; then
        chmod u+w "$NEW_DIR"
        test_skip "LX-37" "権限を外しても書き込める（root など）ため確認できない"
        return 0
    fi
    chmod u+w "$NEW_DIR"
    # 10_install.sh は、鍵を取り込まないので、stop の場面を作れない
    while read -r script name want_rc; do
        e_header "LX-37: 一時ディレクトリを消せない（${script}、${name}）"
        # 消せる場合の終了コードと出力を、期待する値にする
        setup_leftover "$script" "$name"
        run_script "$script"
        want_out="${OUT//"$SB"/SB}"
        if [ "$RC" -eq "$want_rc" ]; then ok "前提: 消せる場合の終了コードは $want_rc"; else ng "前提が違う: $RC"; show_run; fi
        expect_no_output "消せませんでした"
        expect_no_tmp

        setup_leftover "$script" "$name"
        set_state lock_tmp
        run_script "$script"
        left="$(find "$SB_TMP" -mindepth 1 -maxdepth 1)"
        unlock_left "$SB_TMP"
        if [ -d "$left/locked-by-test" ]; then ok "一時ディレクトリが 1 つ残る"; else ng "残ったものが違う: $left"; fi
        if [ "$RC" -eq "$want_rc" ]; then ok "終了コードが変わらない: $RC"; else ng "終了コードが変わった: $RC"; show_run; fi
        got="$(plain_out | grep -F '消せませんでした')" || got=""
        # stop は、gpg の出力を捨てている間に止められるので、警告も捨てられることがある
        if [ "$name" = stop ]; then
            :
        elif [ "$got" = "! 一時ディレクトリを消せませんでした: $left" ]; then
            ok "残った場所を、1 行で警告する"
        else
            ng "警告が違う: $got"
            show_run
        fi
        got="$(printf '%s\n' "${OUT//"$SB"/SB}" | grep -vF '消せませんでした')" || got=""
        if [ "$got" = "$want_out" ]; then
            ok "ほかの出力は変わらない"
        else
            ng "ほかの出力が変わった"
            diff <(printf '%s\n' "$want_out") <(printf '%s\n' "$got") | e_indent || true
        fi
        # ERR の trap の表示
        expect_no_output "stopped"
    done <<'CASES'
10_install.sh good 0
10_install.sh bad 1
20_mise.sh good 0
20_mise.sh bad 1
20_mise.sh stop 143
CASES
}

required_failure() {
    e_header "補足: 必須のパッケージの導入に失敗したら、残りを実行しない（apt、空白を含む場所）"
    setup_linux apt "sand box"
    stub_sudo
    unset_pkg jq
    unset_pkg tree
    set_state sudo_fail_on "install"
    run_target init
    expect_failure
    expect_installs "sudo apt-get install -y jq tree"
    expect_not_ran 20_mise.sh 30_zsh.sh 40_settings.sh
}

main() {
    # sh は、mise のインストーラを実行するために使う
    init_harness sh

    lx01
    lx02_lx03
    lx04
    lx05
    lx06_lx07
    lx08
    lx10
    lx11
    lx13
    lx14_lx15
    lx16_lx17
    lx18
    lx19
    lx20
    lx21_lx22
    lx23_lx24
    lx25
    lx26
    lx27
    lx28_lx29
    lx30
    lx31_lx32
    lx33
    lx34
    lx35
    lx36
    lx37
    required_failure

    if [ "$ERR" -eq 0 ]; then
        ok "すべての make init（Linux）のテストが成功しました"
    else
        e_failure "一部の make init（Linux）のテストが失敗しました"
    fi
}

main
cleanup_init_linux_test
exit "$ERR"
