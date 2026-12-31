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

# make init（macOS）、make upgrade、make macos-defaults、make login-shell のテスト。
# 番号は docs/design/05a-init-upgrade.md 4.2 節と 4.3 節に対応する（IN-20 は
# init_static_test.sh にある）。スタブと使い捨ての環境だけを使い、どの OS でも同じ内容を実行する。
# 隔離の方法は init_helpers.sh を参照。

# 追跡されているファイルだけを写すため、git の情報が要る（コンテナのテストには .git が無い）
if [ ! -e "$DOTPATH/.git" ]; then
    test_skip "make init のテスト" ".git が無いため、追跡対象を確認できない"
    exit "$ERR"
fi
test_require git "make init のテスト" || exit "$ERR"

# 削除の対象は、あとから変わらない専用の変数で持つ（deploy_test.sh と同じ形）。
TEST_HOME="$(make_test_home)" || exit 1
readonly TEST_HOME

cleanup_init_test() {
    if [ -n "$TEST_HOME" ] && [ -d "$TEST_HOME" ]; then
        rm -rf "${TEST_HOME:?}"
    fi
}
trap cleanup_init_test EXIT

FONT_REL="Library/Fonts/sketchybar-app-font.ttf"

# setup_empty [NAME]: 必要なコマンドはあるが、HOME には何も配置していないマシン。
# 最後の行のコマンドは、make init から呼ばれてはならない。
setup_empty() {
    new_sandbox "$@"
    stub_uname Darwin arm64
    stub_brew
    stub_mise
    stub_npm
    stub_noop aerospace sketchybar zsh
    set_state bundle_ok
    forbid sudo killall defaults chsh curl dscl getent apt-get
}

# setup_satisfied [NAME]: 充足している状態（設計書 2.1 節）
setup_satisfied() {
    local dir
    setup_empty "$@"
    set_state ni
    mkdir -p "$SB_HOME/.config/aerospace" "$SB_HOME/.config/mise/conf.d" "$SB_HOME/Library/Fonts"
    cp "$SB_REPO/.config/aerospace/aerospace.toml" "$SB_HOME/.config/aerospace/"
    ln -s "$SB_REPO/.config/mise/config.toml" "$SB_HOME/.config/mise/conf.d/dotfiles.toml"
    echo "font" > "$SB_HOME/$FONT_REL"
    mkdir -p "$SB_HOME/.config/sketchybar"
    for dir in sketchybarrc colors.sh icons.sh bar.sh default.sh; do
        cp -p "$SB_REPO/.config/sketchybar/$dir" "$SB_HOME/.config/sketchybar/"
    done
    for dir in plugins items; do
        mkdir -p "$SB_HOME/.config/sketchybar/$dir"
        cp -p "$SB_REPO/.config/sketchybar/$dir"/* "$SB_HOME/.config/sketchybar/$dir/"
    done
    if ! sandbox_env DOTPATH="$SB_REPO" bash "$SB_REPO/etc/init/ws_setup.sh" >/dev/null 2>&1; then
        ng "準備に失敗: ws_setup.sh"
        exit 1
    fi
}

# setup_no_brew [NAME]: 充足しているが、Homebrew だけがどこにも無いマシン
setup_no_brew() {
    setup_satisfied "$@"
    remove_stub brew
    stub_sudo
    stub_curl
}

# expect_ran SCRIPT... / expect_not_ran SCRIPT...: init.sh が表示する見出しで確かめる
ran() { printf '%s\n' "$OUT" | sed $'s/\033\\[[0-9;]*m//g' | grep -q "^[^ ]* $1\$"; }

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

# expect_file LABEL FILE CONTENT: リンクではない通常のファイルで、内容が CONTENT である
expect_file() {
    if has_content "$2" "$3"; then ok "$1"; else ng "$1"; show_run; fi
}

# expect_same_file LABEL SRC DST
expect_same_file() {
    if is_real_file "$3" && cmp -s "$2" "$3"; then ok "$1"; else ng "$1"; show_run; fi
}

NOT_IN_INIT="sudo killall defaults chsh curl"

in01_to_04() {
    local home repo cmd
    e_header "IN-01 〜 IN-04、IN-12、UP-05: 充足している状態"
    setup_satisfied
    home="$(snapshot "$SB_HOME")"
    repo="$(snapshot "$SB_REPO")"
    run_target init
    echo "IN-01"
    expect_success
    expect_ran 10_brew.sh 20_bundle.sh 30_workspace.sh 40_mise.sh 50_aerospace.sh 60_sketchybar.sh 70_zsh.sh
    echo "IN-02"
    expect_not_called "brew update" "brew upgrade" "brew doctor" "brew cleanup" "brew bundle install"
    echo "IN-03"
    for cmd in $NOT_IN_INIT; do expect_not_called "$cmd"; done
    expect_not_called "npm install" "aerospace" "sketchybar"
    echo "IN-04"
    expect_unchanged "一時 HOME" "$home" "$SB_HOME"
    expect_unchanged "リポジトリの写し" "$repo" "$SB_REPO"
    echo "IN-12"
    expect_no_output "macos_defaults.sh"
    expect_no_output "login_shell.sh"
    expect_not_called "defaults" "killall" "dscl" "getent" "chsh"
    echo "UP-05"
    expect_not_called "brew update" "brew upgrade" "mise upgrade"
    # 記録の全文（PR の説明に使う）
    e_header "充足している状態での、スタブの記録（uname を除く）"
    calls | grep -v '^uname' | sed 's/^/    /'
}

in05() {
    local cmd
    e_header "IN-05: 充足している状態で、SHELL=/bin/bash"
    setup_satisfied
    run_target init SHELL=/bin/bash
    expect_success
    for cmd in $NOT_IN_INIT; do expect_not_called "$cmd"; done
}

in06() {
    local home repo
    e_header "IN-06: 何も配置していない HOME で、2 回続けて実行"
    setup_empty
    run_target init
    expect_success
    expect_not_called "curl"
    expect_calls 1 "mise install\$"
    expect_calls 1 "mise which node\$"
    expect_calls 1 "npm ls -g --depth=0 @antfu/ni\$"
    expect_calls 1 "npm install -g @antfu/ni"
    expect_called "aerospace reload-config"
    expect_called "sketchybar --reload"
    expect_same_file "設定が配置される" "$SB_REPO/.config/aerospace/aerospace.toml" \
        "$SB_HOME/.config/aerospace/aerospace.toml"
    if [ -x "$SB_HOME/.config/sketchybar/plugins/battery.sh" ]; then
        ok "配置したファイルに実行権限がある"
    else
        ng "配置したファイルに実行権限が無い"
    fi

    home="$(snapshot "$SB_HOME")"
    repo="$(snapshot "$SB_REPO")"
    run_target init
    expect_success
    expect_unchanged "一時 HOME（2 回目）" "$home" "$SB_HOME"
    expect_unchanged "リポジトリの写し（2 回目）" "$repo" "$SB_REPO"
    expect_not_called "npm install" "aerospace reload-config" "sketchybar --reload" "curl"
}

in07() {
    e_header "IN-07: PATH に ni があるが、npm ls -g は未導入と答える"
    setup_satisfied
    clear_state ni
    stub_noop ni
    run_target init
    expect_success
    expect_calls 1 "npm install -g @antfu/ni"
}

in08() {
    e_header "IN-08: aerospace と sketchybar が無い"
    setup_satisfied
    remove_stub aerospace sketchybar
    run_target init
    expect_success
    expect_output "AeroSpace がインストールされていないため"
    expect_output "sketchybar がインストールされていないため"
    expect_ran 70_zsh.sh
}

in09() {
    local toml plugin backup
    e_header "IN-09: 設定ファイルの内容が違う"
    setup_satisfied
    toml="$SB_HOME/.config/aerospace/aerospace.toml"
    plugin="$SB_HOME/.config/sketchybar/plugins/battery.sh"
    echo "mine" > "$toml"
    echo "mine" > "$plugin"
    run_target init
    expect_success
    expect_file "aerospace.toml が変わらない" "$toml" "mine"
    expect_file "plugins のファイルが変わらない" "$plugin" "mine"
    expect_output "$toml はリポジトリと内容が違いますが、変更しません"
    expect_output "$plugin はリポジトリと内容が違いますが、変更しません"
    expect_not_called "aerospace reload-config" "sketchybar --reload"

    run_target init FORCE=1
    expect_success
    expect_same_file "FORCE=1 で aerospace.toml を上書きする" "$SB_REPO/.config/aerospace/aerospace.toml" "$toml"
    expect_same_file "FORCE=1 で plugins のファイルを上書きする" "$SB_REPO/.config/sketchybar/plugins/battery.sh" "$plugin"
    for backup in "$toml" "$plugin"; do
        # 展開した結果が 1 件で、その内容が元のものである
        set -- "$backup".bak.*
        if [ "$#" -eq 1 ]; then
            expect_file "バックアップが残る: ${backup##*/}" "$1" "mine"
        else
            ng "バックアップが 1 件ではない: ${backup##*/}"
        fi
    done
    expect_calls 1 "aerospace reload-config"
    expect_calls 1 "sketchybar --reload"
}

in10() {
    local file colors before
    e_header "IN-10: リポジトリに無い、実行権限の無いファイルがある"
    setup_satisfied
    file="$SB_HOME/.config/sketchybar/mine.sh"
    echo "mine" > "$file"
    chmod 644 "$file"
    # あとで配置し直す colors.sh を、同じ方法（cp と chmod +x）で置いておく。スクリプトが置くファイルの
    # 権限は umask に従うが、setup_satisfied は cp -p で写すので、umask 077 では、前後の権限が食い違う
    colors="$SB_HOME/.config/sketchybar/colors.sh"
    rm "${colors:?}"
    cp "$SB_REPO/.config/sketchybar/colors.sh" "$colors"
    chmod +x "$colors"
    before="$(snapshot "$SB_HOME")"
    run_target init
    expect_success
    expect_unchanged "一時 HOME（mine.sh の権限を含む）" "$before" "$SB_HOME"
    # 別のファイルを書いたときにも、権限を変えない
    rm "${colors:?}"
    run_target init
    expect_success
    expect_unchanged "colors.sh を配置し直したあとの一時 HOME" "$before" "$SB_HOME"
}

in11() {
    local target link
    e_header "IN-11: sketchybarrc が別の場所へのリンクで、FORCE=1"
    setup_satisfied
    target="$SB_HOME/my-sketchybarrc"
    link="$SB_HOME/.config/sketchybar/sketchybarrc"
    echo "mine" > "$target"
    rm "${SB_HOME:?}/.config/sketchybar/sketchybarrc"
    ln -s "$target" "$link"
    run_target init FORCE=1
    expect_success
    expect_file "リンク先の内容が変わらない" "$target" "mine"
    if links_to "$link" "$target"; then ok "リンクが残る"; else ng "リンクが変わった"; fi
    expect_output "$link はシンボリックリンクのため変更しません"
}

in13() {
    local order
    e_header "IN-13: 番号の無いスクリプトと 99_last.sh"
    setup_satisfied
    echo 'echo "marker: unnumbered"' > "$SB_REPO/etc/init/osx/unnumbered.sh"
    echo 'echo "marker: last"' > "$SB_REPO/etc/init/osx/99_last.sh"
    run_target init
    expect_success
    expect_no_output "marker: unnumbered"
    expect_not_ran unnumbered.sh
    # 見出しは色の制御文字で終わることがあるため、行末では判定しない
    order="$(printf '%s\n' "$OUT" | grep -oE '70_zsh\.sh|marker: last' | tr '\n' ',')"
    if [ "$order" = "70_zsh.sh,marker: last," ]; then
        ok "99_last.sh は 70_zsh.sh のあとに実行される"
    else
        ng "実行の順序が違う: $order"
        show_run
    fi
}

in14() {
    local env
    e_header "IN-14: Brewfile に不足があり、導入すると充足する"
    setup_satisfied
    clear_state bundle_ok
    set_state bundle_fixable
    run_target init
    expect_success
    expect_calls 1 "brew bundle install --no-upgrade\$"
    env="$(awk -F '\t' '$1 ~ /^brew bundle install/ { print $2 }' "$SB_LOG")"
    if [ "$env" = "1 1" ]; then
        ok "HOMEBREW_NO_AUTO_UPDATE=1 と HOMEBREW_NO_INSTALL_CLEANUP=1 が渡る"
    else
        ng "Homebrew の環境変数が違う: $env"
    fi
}

# expect_listed_as_failed SCRIPT: 最後に表示される、失敗の一覧に SCRIPT がある
expect_listed_as_failed() {
    if printf '%s\n' "$OUT" | sed -n '/失敗したスクリプトがあります/,$p' | grep -Fq " $1"; then
        ok "失敗の一覧に $1 がある"
    else
        ng "失敗の一覧に $1 が無い"
        show_run
    fi
}

in15() {
    e_header "IN-15: 導入のあとも、Brewfile に不足が残る"
    setup_satisfied
    clear_state bundle_ok
    run_target init
    expect_failure
    expect_output "stub-package needs to be installed"
    expect_ran 30_workspace.sh 40_mise.sh 50_aerospace.sh 60_sketchybar.sh 70_zsh.sh
    expect_listed_as_failed 20_bundle.sh
}

# expect_brew_in_prefix: 記録にある brew の場所が、すべて疑似プレフィックスの中である
expect_brew_in_prefix() {
    local paths
    paths="$(awk -F '\t' '$1 ~ /^brew( |$)/ { print $3 }' "$SB_LOG" | sort -u)"
    if [ "$paths" = "$SB_PREFIX/bin/brew" ]; then
        ok "使った brew は、疑似プレフィックスのものだけ"
    else
        ng "疑似プレフィックス以外の brew: $paths"
        show_run
    fi
}

# check_in16 [NAME] / check_in19 [NAME]: IN-21 では、空白を含む場所で同じことを確かめる
check_in16() {
    setup_satisfied "$@"
    remove_stub brew
    stub_brew_in_prefix
    run_target init
    expect_success
    expect_not_called "sudo" "curl"
    expect_called "brew shellenv"
    expect_called "brew bundle check"
    expect_brew_in_prefix
}

check_in19() {
    setup_no_brew "$@"
    echo "mine" > "$SB_HOME/.zprofile"
    run_target init
    expect_success
    expect_calls 1 "sudo -v\$"
    expect_calls 1 "sudo"
    expect_calls 1 "installer NONINTERACTIVE=1\$"
    expect_called "brew bundle check"
    expect_ran 20_bundle.sh 70_zsh.sh
    expect_brew_in_prefix
    if [ -z "$(ls -A "$SB_TMP")" ]; then ok "一時ファイルが残らない"; else ng "一時ファイルが残った"; fi
}

in16() {
    e_header "IN-16: brew が PATH に無く、疑似プレフィックスにある"
    check_in16
}

in17() {
    e_header "IN-17: brew がどこにも無く、sudo -v が失敗する"
    setup_no_brew
    set_state sudo_fail
    run_target init
    expect_failure
    expect_calls 1 "sudo"
    expect_not_called "curl"
    expect_not_ran 10_brew.sh 20_bundle.sh 30_workspace.sh 40_mise.sh 50_aerospace.sh 60_sketchybar.sh 70_zsh.sh
}

in18_in27() {
    e_header "IN-18、IN-27: brew がどこにも無く、インストーラの取得に失敗する"
    setup_no_brew
    set_state curl_fail
    run_target init
    echo "IN-18"
    expect_failure
    expect_called "curl"
    expect_not_called "installer"
    echo "IN-27"
    expect_calls 1 "sudo -v\$"
    expect_ran 10_brew.sh
    expect_not_ran 20_bundle.sh 30_workspace.sh 40_mise.sh 50_aerospace.sh 60_sketchybar.sh 70_zsh.sh
}

in19_in26() {
    e_header "IN-19、IN-26: brew がどこにも無く、導入する。~/.zprofile がある"
    check_in19
    echo "IN-26"
    expect_file ".zprofile が変わらない" "$SB_HOME/.zprofile" "mine"
}

in21() {
    e_header "IN-21: 空白を含む場所で、IN-16 と IN-19 の条件"
    check_in16 "a b"
    check_in19 "a b"
}

in22() {
    local target before
    e_header "IN-22: plugins が別のディレクトリへのリンクで、FORCE=1"
    setup_satisfied
    target="$SB_HOME/my-plugins"
    mkdir "$target"
    echo "mine" > "$target/battery.sh"
    rm -r "${SB_HOME:?}/.config/sketchybar/plugins"
    ln -s "$target" "$SB_HOME/.config/sketchybar/plugins"
    before="$(snapshot "$target")"
    run_target init FORCE=1
    expect_success
    expect_unchanged "リンク先のディレクトリ" "$before" "$target"
    expect_output "$SB_HOME/.config/sketchybar/plugins はシンボリックリンクのため"
}

in23() {
    local toml victim
    e_header "IN-23: バックアップの名前の場所に、別のファイルへのリンクがある"
    setup_satisfied
    toml="$SB_HOME/.config/aerospace/aerospace.toml"
    victim="$SB_HOME/victim"
    echo "mine" > "$toml"
    echo "victim" > "$victim"
    echo 'echo 20260101000000' | make_stub date
    ln -s "$victim" "$toml.bak.20260101000000"
    run_target init FORCE=1
    expect_file "リンク先のファイルが変わらない" "$victim" "victim"
    expect_file "aerospace.toml が変わらない" "$toml" "mine"
    expect_output "バックアップの名前が既に使われているため"
    expect_not_called "aerospace reload-config"
}

in24() {
    local toml
    e_header "IN-24: aerospace.toml がリンク切れのリンクである"
    setup_satisfied
    toml="$SB_HOME/.config/aerospace/aerospace.toml"
    rm "${SB_HOME:?}/.config/aerospace/aerospace.toml"
    ln -s "$SB_HOME/nowhere" "$toml"
    run_target init
    expect_success
    if links_to "$toml" "$SB_HOME/nowhere"; then ok "リンクが残る"; else ng "リンクが変わった"; fi
    if is_absent "$SB_HOME/nowhere"; then ok "リンク先が作られない"; else ng "リンク先が作られた"; fi
}

in25() {
    local state before
    e_header "IN-25: フォントが無い（ファイルが無い場合と、リンク切れのリンクである場合）"
    for state in absent dangling; do
        setup_satisfied
        rm "${SB_HOME:?}/${FONT_REL:?}"
        if [ "$state" = dangling ]; then ln -s "$SB_HOME/nowhere" "$SB_HOME/$FONT_REL"; fi
        before="$(snapshot "$SB_HOME")"
        run_target init
        expect_success
        expect_not_called "curl" "sketchybar --reload"
        expect_output "sketchybar-app-font がありません"
        expect_output "brew install --cask font-sketchybar-app-font"
        expect_unchanged "一時 HOME（フォントもリンク先も作られない）" "$before" "$SB_HOME"
    done
}

in28() {
    local dir before
    e_header "IN-28: ~/.config が、リポジトリの写しの中へのリンクである"
    # .config は対象のディレクトリが既にある場合、etc はまだ無い場合。mise の設定も未リンクである
    for dir in .config etc; do
        setup_satisfied
        rm -r "${SB_HOME:?}/.config"
        ln -s "$SB_REPO/$dir" "$SB_HOME/.config"
        before="$(snapshot "$SB_REPO")"
        run_target init FORCE=1
        expect_success
        expect_unchanged "リポジトリの写し（~/.config -> ${dir}）" "$before" "$SB_REPO"
        expect_output "$SB_HOME/.config/aerospace はリポジトリの中を指しているか"
        expect_output "$SB_HOME/.config/sketchybar はリポジトリの中を指しているか"
        expect_output "$SB_HOME/.config/mise はリポジトリの中を指しているか"
    done
}

in29() {
    local target
    e_header "IN-29: ~/.config が、リポジトリの外へのリンクである"
    setup_satisfied
    target="$SB/dot-config"
    mkdir "$target"
    rm -r "${SB_HOME:?}/.config"
    ln -s "$target" "$SB_HOME/.config"
    run_target init
    expect_success
    expect_same_file "AeroSpace の設定が配置される" "$SB_REPO/.config/aerospace/aerospace.toml" \
        "$target/aerospace/aerospace.toml"
    expect_same_file "SketchyBar の設定が配置される" "$SB_REPO/.config/sketchybar/plugins/battery.sh" \
        "$target/sketchybar/plugins/battery.sh"
    if [ -L "$target/mise/conf.d/dotfiles.toml" ]; then
        ok "mise の設定がリンクされる"
    else
        ng "mise の設定がリンクされていない"
    fi
}

in30() {
    local state
    e_header "IN-30: mise which node は成功するが、mise を有効化できない"
    # activate_fail は mise activate の失敗、activate_bad は出力の評価の失敗
    for state in activate_fail activate_bad; do
        setup_satisfied
        clear_state ni
        set_state "$state"
        run_target init
        expect_failure
        expect_calls 1 "mise which node\$"
        expect_calls 1 "mise activate bash\$"
        expect_not_called "npm"
        expect_listed_as_failed 40_mise.sh
        expect_ran 70_zsh.sh
    done
}

in31() {
    local dir before
    e_header "IN-31: ~/ws、~/ws/local、~/Cloud が、リポジトリの写しの中へのリンクである"
    for dir in ws ws/local Cloud; do
        setup_satisfied
        rm -r "${SB_HOME:?}/ws" "${SB_HOME:?}/Cloud"
        # クラウドのリンクも作ろうとする状態にする
        mkdir -p "$SB_HOME/Library/CloudStorage/GoogleDrive-omata@example.com/My Drive/01document" \
            "$SB_HOME/Library/Mobile Documents/iCloud~md~obsidian/Documents"
        if [ "$dir" = ws/local ]; then mkdir "$SB_HOME/ws"; fi
        ln -s "$SB_REPO/etc" "$SB_HOME/$dir"
        before="$(snapshot "$SB_REPO")"
        run_target init
        expect_success
        expect_unchanged "リポジトリの写し（~/${dir}）" "$before" "$SB_REPO"
        expect_output "はリポジトリの中を指しているか"
        expect_output "Workspace setup script completed"
        # 保護の対象ではない側は、通常どおり作られる
        if [ "$dir" = Cloud ]; then
            if [ -L "$SB_HOME/ws/assets" ]; then ok "ws は作られる"; else ng "ws が作られていない"; show_run; fi
        else
            if [ -L "$SB_HOME/Cloud/iCloud" ]; then ok "Cloud は作られる"; else ng "Cloud が作られていない"; show_run; fi
        fi

        # DOTPATH を渡さない単独の実行でも、同じように保護する
        RC=0
        OUT="$(sandbox_env bash "$SB_REPO/etc/init/ws_setup.sh" 2>&1)" || RC=$?
        expect_success
        expect_unchanged "リポジトリの写し（~/${dir}、単独の実行）" "$before" "$SB_REPO"
    done
}

in32() {
    e_header "IN-32: 10_brew.sh は成功するが、そのあと init.sh で Homebrew を有効にできない"
    setup_no_brew
    set_state shellenv_once
    run_target init
    expect_failure
    expect_calls 1 "installer"
    expect_calls 2 "brew shellenv"
    expect_ran 10_brew.sh
    expect_not_ran 20_bundle.sh 30_workspace.sh 40_mise.sh 50_aerospace.sh 60_sketchybar.sh 70_zsh.sh

    # DEBUG=1 は何も導入しないため、Homebrew が無いままでも最後まで進む
    setup_no_brew
    run_target init DEBUG=1
    expect_success
    expect_ran 10_brew.sh 20_bundle.sh 70_zsh.sh
    expect_not_called "curl" "installer" "mise" "npm"
}

# expect_no_temp_file: 上書きに使う一時ファイルが残っていない
expect_no_temp_file() {
    if [ -z "$(find "$SB_HOME/.config" -name '*.tmp.*')" ]; then
        ok "一時ファイルが残らない"
    else
        ng "一時ファイルが残った"
    fi
}

in33() {
    local toml plugin before
    e_header "IN-33: 設定ファイルが、リポジトリのファイルのハードリンクで、FORCE=1"
    setup_satisfied
    toml="$SB_HOME/.config/aerospace/aerospace.toml"
    plugin="$SB_HOME/.config/sketchybar/plugins/battery.sh"
    rm "${SB_HOME:?}/.config/aerospace/aerospace.toml"
    ln "$SB_REPO/README.md" "$toml"
    echo "mine" > "$plugin"
    chmod 711 "$plugin"
    before="$(snapshot "$SB_REPO")"
    echo 'echo 20260101000000' | make_stub date
    run_target init FORCE=1
    expect_success
    expect_unchanged "リポジトリの写し" "$before" "$SB_REPO"
    expect_same_file "aerospace.toml を上書きする" "$SB_REPO/.config/aerospace/aerospace.toml" "$toml"
    if [ "$(ls -ld "$plugin" | cut -c 1-10)" = "-rwx--x--x" ]; then
        ok "上書きしても、元の権限を保つ"
    else
        ng "権限が違う: $(ls -ld "$plugin")"
    fi
    expect_no_temp_file

    # 置き換えに失敗したら、元のファイルを残し、一時ファイルを片付ける。時刻を変えるのは、
    # バックアップの名前が 1 回目と重なって、置き換えの前に止まるのを防ぐためである
    echo "mine" > "$toml"
    echo 'echo 20260101000001' | make_stub date
    echo 'exit 1' | make_stub mv
    run_target init FORCE=1
    expect_failure
    expect_calls 1 "mv "
    expect_output "上書きに失敗しました"
    expect_file "aerospace.toml が変わらない" "$toml" "mine"
    expect_listed_as_failed 50_aerospace.sh
    expect_not_called "aerospace reload-config"
    expect_no_temp_file
}

empty_prefix() {
    e_header "補足: DOTFILES_BREW_PREFIX が空なら、実物を探さずに失敗する"
    setup_no_brew
    run_target init DOTFILES_BREW_PREFIX=
    expect_failure
    expect_output "DOTFILES_BREW_PREFIX が空です"
    expect_not_called "sudo" "curl"
    expect_not_ran 10_brew.sh
}

# expect_steps EXPECTED: 記録にある brew と mise の呼び出しが、この順で、ほかには無い。
# zsh の版を調べるだけの呼び出しは、手順ではないので除く（UP-10 から UP-14 で確かめる）
expect_steps() {
    local steps
    steps="$(calls | grep -E '^(brew|mise) ' | grep -vxF "$ZSH_QUERY" | tr '\n' ',')" || steps=""
    if [ "$steps" = "$1" ]; then
        ok "この順に呼ばれる: $1"
    else
        ng "呼び出しの順序が違う: 期待 ${1} 実際 $steps"
        show_run
    fi
}

UPGRADE_STEPS="brew update,brew cleanup,brew upgrade,brew cleanup,"
PRUNE_ALL="brew cleanup --prune=all"
ZSH_QUERY="brew list --versions zsh"
ZSH_NOTICE="開いているターミナルを開き直してください"

up01() {
    e_header "UP-01: macOS で make upgrade"
    setup_satisfied
    run_target upgrade
    expect_success
    expect_steps "${UPGRADE_STEPS}mise upgrade,"
    expect_not_called "sudo" "curl" "$PRUNE_ALL"
    expect_output "make doctor"
    e_header "make upgrade（macOS）のスタブの記録（uname を除く）"
    calls | grep -v '^uname' | sed 's/^/    /'

    e_header "UP-01 の補足: brew が PATH に無く、疑似プレフィックスにある。mise は無い"
    setup_satisfied
    remove_stub brew mise
    stub_brew_in_prefix
    run_target upgrade
    expect_success
    expect_steps "brew shellenv,$UPGRADE_STEPS"
    expect_brew_in_prefix
    expect_output "mise が見つからないため"
}

up02() {
    e_header "UP-02: brew upgrade が失敗する"
    setup_satisfied
    set_state upgrade_fail
    run_target upgrade
    expect_failure
    expect_steps "$UPGRADE_STEPS"
    expect_not_called "mise upgrade" "$PRUNE_ALL"
    expect_output "mise upgrade は実行していません"
    expect_output "$PRUNE_ALL"
    expect_output "make upgrade をやり直してください"
    expect_no_output "更新のあとの片付けにも失敗しました"
    expect_no_output "更新が完了しました"
    e_header "make upgrade（macOS、brew upgrade が失敗）のスタブの記録（uname を除く）"
    calls | grep -v '^uname' | sed 's/^/    /'

    e_header "UP-02 の補足: brew upgrade も、そのあとの brew cleanup も失敗する"
    setup_satisfied
    set_state upgrade_fail
    set_state cleanup_fail 2
    run_target upgrade
    expect_failure
    expect_steps "$UPGRADE_STEPS"
    expect_output "更新のあとの片付けにも失敗しました"
    expect_output "$PRUNE_ALL"
}

up03() {
    e_header "UP-03: Linux で make upgrade。mise は ~/.local/bin にだけある"
    setup_satisfied
    stub_uname Linux x86_64
    remove_stub mise
    mkdir -p "$SB_HOME/.local/bin"
    stub_mise "$SB_HOME/.local/bin"
    run_target upgrade
    expect_success
    expect_steps "mise upgrade,"
    expect_not_called "sudo" "apt-get"
    expect_output "sudo apt-get update && sudo apt-get upgrade"
}

up04() {
    e_header "UP-04: macOS で make upgrade。brew がどこにも無い"
    setup_no_brew
    run_target upgrade
    expect_failure
    expect_output "Homebrew が見つかりません"
    expect_not_called "sudo" "curl" "mise upgrade"
}

up06_up07() {
    e_header "UP-06: 更新の前の brew cleanup が失敗する"
    setup_satisfied
    set_state cleanup_fail 1
    run_target upgrade
    expect_success
    expect_steps "${UPGRADE_STEPS}mise upgrade,"
    expect_output "更新の前の片付けに失敗しました"

    e_header "UP-07: brew upgrade は成功し、更新のあとの brew cleanup が失敗する"
    setup_satisfied
    set_state cleanup_fail 2
    run_target upgrade
    expect_failure
    expect_steps "$UPGRADE_STEPS"
    expect_not_called "mise upgrade"
    expect_no_output "更新が完了しました"
}

up08() {
    e_header "UP-08: brew update が失敗する"
    setup_satisfied
    set_state update_fail
    run_target upgrade
    expect_failure
    expect_steps "brew update,"
    expect_not_called "brew cleanup" "brew upgrade" "mise upgrade"
}

up09() {
    e_header "UP-09: mise upgrade が失敗する"
    setup_satisfied
    echo "exit 1" | make_stub mise
    run_target upgrade
    expect_failure
    expect_steps "${UPGRADE_STEPS}mise upgrade,"
    expect_no_output "更新が完了しました"
}

# expect_zsh_notice: zsh の更新の案内が、出力の終わりに 1 回だけある
expect_zsh_notice() {
    local last
    expect_output "zsh が更新されました: 5.9.2 → 5.9.3"
    expect_output "$ZSH_NOTICE"
    expect_output "tmux kill-server"
    expect_output "関数が見つからない"
    last="$(printf '%s\n' "$OUT" | grep -nE '更新が完了しました|中止します|zsh が更新されました' | tail -n 1)"
    case "$last" in
        *"zsh が更新されました"*) ok "案内は、ほかの手順の結果のあとに出る" ;;
        *) ng "案内のあとに、ほかの手順の結果がある: $last"; show_run ;;
    esac
    if [ "$(printf '%s\n' "$OUT" | grep -cF "$ZSH_NOTICE")" -eq 1 ]; then
        ok "案内は 1 回だけ出る"
    else
        ng "案内が 1 回ではない"; show_run
    fi
}

up10_up11() {
    e_header "UP-10: Homebrew の zsh の版が変わる"
    setup_satisfied
    set_state zsh_before "zsh 5.9.2"
    set_state zsh_after "zsh 5.9.3"
    run_target upgrade
    expect_success
    expect_steps "${UPGRADE_STEPS}mise upgrade,"
    expect_zsh_notice

    e_header "UP-11: Homebrew の zsh の版が変わらない"
    setup_satisfied
    set_state zsh_before "zsh 5.9.3"
    set_state zsh_after "zsh 5.9.3"
    run_target upgrade
    expect_success
    expect_called "$ZSH_QUERY"
    expect_no_output "zsh が更新されました"
    expect_no_output "$ZSH_NOTICE"
}

up12() {
    e_header "UP-12: zsh が Homebrew に無い、または版を調べるコマンドが失敗する"
    local state
    for state in none before after; do
        echo "版を調べられるのは: ${state}（none は、前もあとも失敗する）"
        setup_satisfied
        if [ "$state" != "none" ]; then set_state "zsh_$state" "zsh 5.9.2"; fi
        run_target upgrade
        expect_success
        expect_steps "${UPGRADE_STEPS}mise upgrade,"
        expect_no_output "zsh が更新されました"
        expect_no_output "$ZSH_NOTICE"
    done
}

up13_up14() {
    e_header "UP-13: brew upgrade が失敗し、zsh の版は変わっている"
    setup_satisfied
    set_state upgrade_fail
    set_state zsh_before "zsh 5.9.2"
    set_state zsh_after "zsh 5.9.3"
    run_target upgrade
    expect_failure
    expect_steps "$UPGRADE_STEPS"
    expect_output "mise upgrade は実行していません"
    expect_zsh_notice

    e_header "UP-14: zsh の版が変わり、そのあとの手順（mise upgrade、brew cleanup）が失敗する"
    setup_satisfied
    set_state zsh_before "zsh 5.9.2"
    set_state zsh_after "zsh 5.9.3"
    echo "exit 1" | make_stub mise
    run_target upgrade
    expect_failure
    expect_steps "${UPGRADE_STEPS}mise upgrade,"
    expect_zsh_notice
    setup_satisfied
    set_state zsh_before "zsh 5.9.2"
    set_state zsh_after "zsh 5.9.3"
    set_state cleanup_fail 2
    run_target upgrade
    expect_failure
    expect_steps "$UPGRADE_STEPS"
    expect_zsh_notice
}

md01() {
    e_header "MD-01: macOS で make macos-defaults"
    setup_satisfied
    stub_noop defaults killall
    run_target macos-defaults
    expect_success
    expect_called "defaults write"
    expect_called "killall Finder"
    expect_not_called "defaults .*LSQuarantine" "sudo"
    expect_output "Finder、Dock、メニューバーを再起動します"
}

md02() {
    e_header "MD-02: Linux で make macos-defaults"
    setup_satisfied
    stub_uname Linux x86_64
    run_target macos-defaults
    expect_failure
    expect_not_called "defaults" "killall"
}

ls01() {
    e_header "LS-01: macOS で make login-shell。既に zsh"
    setup_satisfied
    stub_login_shell /bin/zsh
    run_target login-shell SHELL=/bin/bash
    expect_success
    expect_called "dscl . -read /Users/$(id -un) UserShell\$"
    expect_not_called "sudo" "chsh"
}

ls02() {
    e_header "LS-02: macOS で make login-shell。bash から変更する"
    setup_satisfied
    stub_login_shell /bin/bash
    stub_sudo
    stub_noop chsh
    # スタブの zsh は一時ディレクトリにあるため、実物の /etc/shells には無い
    run_target login-shell
    expect_success
    expect_calls 1 "sudo tee -a /etc/shells\$"
    expect_calls 1 "sudo-stdin $SB_STUB/zsh\$"
    expect_calls 1 "chsh -s $SB_STUB/zsh "
}

ls03() {
    e_header "LS-03: Linux で make login-shell。既に zsh"
    setup_satisfied
    stub_uname Linux x86_64
    stub_login_shell /usr/bin/zsh
    run_target login-shell SHELL=/bin/bash
    expect_success
    expect_called "getent passwd $(id -un)\$"
    expect_not_called "sudo" "chsh" "dscl"
}

login_shell_unknown() {
    local os
    e_header "補足: ログインシェルを確認できないか、zsh が無ければ、変更しない"
    for os in Darwin Linux; do
        setup_satisfied
        stub_uname "$os" x86_64
        stub_login_shell ""
        run_target login-shell
        expect_failure
        expect_not_called "sudo" "chsh"
    done
    stub_login_shell /bin/bash
    remove_stub zsh
    run_target login-shell
    expect_failure
    expect_not_called "sudo" "chsh"
}

main() {
    init_harness

    in01_to_04
    in05
    in06
    in07
    in08
    in09
    in10
    in11
    in13
    in14
    in15
    in16
    in17
    in18_in27
    in19_in26
    in21
    in22
    in23
    in24
    in25
    in28
    in29
    in30
    in31
    in32
    in33
    empty_prefix
    up01
    up02
    up03
    up04
    up06_up07
    up08
    up09
    up10_up11
    up12
    up13_up14
    md01
    md02
    ls01
    ls02
    ls03
    login_shell_unknown

    if [ "$ERR" -eq 0 ]; then
        ok "すべての make init のテストが成功しました"
    else
        e_failure "一部の make init のテストが失敗しました"
    fi
}

main
cleanup_init_test
exit "$ERR"
