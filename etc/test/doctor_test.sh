#!/bin/bash

# -- START sh test
#
trap 'echo Error: $0: stopped; exit 1' ERR INT

. "$DOTPATH"/etc/lib/vital.sh
. "$DOTPATH"/etc/test/test_lib.sh
. "$DOTPATH"/etc/lib/mise.sh
. "$DOTPATH"/etc/lib/zinit.sh
. "$DOTPATH"/etc/doctor/lib.sh
. "$DOTPATH"/etc/test/deploy_helpers.sh

ERR=0
export ERR
#
# -- END

# make doctor（etc/doctor/）と make list-links のテスト。
# 番号（T-NN）は docs/design/01-doctor.md 15.3 節に対応する。
# 実 $HOME と実際のツールには触れない。HOME は一時ディレクトリに差し替え、
# 外部コマンドはスタブ（呼び出しを calls.log に記録する）に置き換える。

DOTPATH="$(cd "$DOTPATH" && pwd)"
DOCTOR="$DOTPATH/etc/doctor/doctor.sh"

# macOS では標準の bash 3.2 で実行する
DOCTOR_BASH="/bin/bash"
[ -x "$DOCTOR_BASH" ] || DOCTOR_BASH="$(command -v bash)"

# doctor が使ってよい基本コマンド（01-doctor.md 11 章）と、vital.sh の ostype が
# 使う tr、list_zsh_targets が使う head。これ以外を doctor が呼ぶと失敗する。
BASE_COMMANDS="env uname readlink cksum cmp sed awk grep sort ls sleep tr head"

# 存在だけを確認するコマンド。実行されると calls.log に残り、T-07 が検出する。
PRESENCE_COMMANDS="gh ghq curl direnv zoxide bat eza fd rg delta git-lfs claude shellcheck
    node bun go uv op npm tree-sitter tar cc bwrap socat"

ALL_MISE_TOOLS="node bun python go uv neovim tree-sitter ripgrep fd bat eza delta fzf zoxide"

TMP=""
T_HOME=""
OUT=""
RC=0

ok() {
    e_success "$1"
}

ng() {
    e_failure "$1"
    ERR=1
}

# make_sandbox_path: 基本コマンドだけをリンクした $TMP/base を作る
make_sandbox_path() {
    local cmd path
    mkdir "$TMP/base"
    for cmd in $BASE_COMMANDS; do
        path="$(command -v "$cmd")" || path=""
        case "$path" in
            /*) ln -s "$path" "$TMP/base/$cmd" ;;
            *)  ng "テストの前提となるコマンドがありません: $cmd" ;;
        esac
    done
}

# make_stub NAME: 標準入力の内容を、呼び出しを記録するスタブにする
make_stub() {
    {
        cat <<'STUB'
#!/bin/bash
nl=$'\n'
args="$*"
printf '%s\t%s %s\t%s\t%s\t%s\t%s\n' "${0##*/}" "MISE_OFFLINE=${MISE_OFFLINE:-}" \
    "MISE_AUTO_INSTALL=${MISE_AUTO_INSTALL:-}" "HOMEBREW_NO_AUTO_UPDATE=${HOMEBREW_NO_AUTO_UPDATE:-}" \
    "GIT_OPTIONAL_LOCKS=${GIT_OPTIONAL_LOCKS:-}" "$PWD" "${args//$nl/ }" >> "$DOCTOR_TEST_LOG"
STUB
        cat
    } > "$TMP/stub/$1"
    chmod +x "$TMP/stub/$1"
}

# make_passthrough NAME: 記録したうえで本物を実行するスタブを作る
make_passthrough() {
    command -v "$1" >/dev/null 2>&1 || return 0
    make_stub "$1" <<'STUB'
export PATH="$DOCTOR_TEST_REAL_PATH"
exec "${0##*/}" "$@"
STUB
}

make_stubs() {
    local cmd
    mkdir "$TMP/stub"
    for cmd in $PRESENCE_COMMANDS; do
        echo "exit 0" | make_stub "$cmd"
    done
    # 読み取りだけに使うため、一時 HOME に対して本物を実行する
    for cmd in git make jq python3; do
        make_passthrough "$cmd"
    done
    make_stub zsh <<'STUB'
case "$1" in
    --version) echo "zsh 5.9 (stub)" ;;
    -f)
        case "$3" in
            *"${DOCTOR_TEST_ZSH_BAD:-//}")
                echo "$3:12: parse error near \`}'" >&2
                exit 1
                ;;
        esac
        ;;
esac
STUB
    echo 'echo "tmux 3.4"' | make_stub tmux
    echo 'echo "0.56.0 (stub)"' | make_stub fzf
    make_stub nvim <<'STUB'
echo "NVIM v0.12.1"
echo "Build type: Release"
STUB
    make_stub mise <<'STUB'
# 子プロセスとして sleep を起動する（親だけを止めても出力のパイプが閉じない）
[ -z "${DOCTOR_TEST_MISE_SLEEP:-}" ] || { sleep "$DOCTOR_TEST_MISE_SLEEP"; exit 0; }
[ -z "${DOCTOR_TEST_MISE_FAIL:-}" ] || [ "$1" != "ls" ] || exit 1
case "$1" in
    --version) echo "2026.12.15 stub" ;;
    ls) for tool in $DOCTOR_TEST_MISE_TOOLS; do echo "$tool  1.0.0"; done ;;
esac
STUB
}

# stub_uname SYSTEM MACHINE
stub_uname() {
    rm -f "$TMP/base/uname"
    cat > "$TMP/stub/uname" <<STUB
#!/bin/bash
if [ "\${1:-}" = "-m" ]; then echo "$2"; else echo "$1"; fi
STUB
    chmod +x "$TMP/stub/uname"
}

# setup [HOME_NAME]: 空の一時 HOME とスタブを用意する。
# 実行環境の OS で結果が変わらないよう、uname は Linux に固定する。
# OS 固有の診断は、テストの中で stub_uname を呼んで切り替える。
# 一時ディレクトリのパスに扱えない文字があれば、make を実行する前にテスト全体を失敗させる。
setup() {
    TMP="$(make_test_home)" || exit 1
    T_HOME="$TMP/${1:-home}"
    mkdir "$T_HOME"
    : > "$TMP/calls.log"
    make_sandbox_path
    make_stubs
    stub_uname Linux x86_64
}

# setup_deployed: make deploy 済みの一時 HOME を用意する
setup_deployed() {
    setup
    if ! run_make "$DOTPATH" "$T_HOME" deploy >/dev/null 2>&1; then
        ng "一時 HOME への make deploy に失敗しました"
    fi
}

teardown() {
    [ -n "$TMP" ] && [ -d "$TMP" ] && rm -rf "$TMP"
    TMP=""
}

# remove_link PATH: 一時 HOME のリンクを消す。消えていなければ失敗を記録して 1 を返す。
# リンクが残ったまま同じパスに書くと、リンク先のリポジトリのファイルを上書きしてしまう
remove_link() {
    if rm "$1" && is_absent "$1"; then
        return 0
    fi
    ng "リンクを消せないため、この検査を中止します: $1"
    return 1
}

# run_doctor [VAR=VALUE...] [-- OPTIONS...]
# 環境変数を引き継がずに doctor を実行し、出力を OUT、終了コードを RC に入れる
run_doctor() {
    local vars=()
    while [ "$#" -gt 0 ] && [ "$1" != "--" ]; do
        vars+=("$1")
        shift
    done
    [ "$#" -eq 0 ] || shift
    RC=0
    OUT="$(env -i HOME="$T_HOME" PATH="$TMP/stub:$TMP/base:$T_HOME/bin" LANG="en_US.UTF-8" \
        SHELL="/bin/zsh" EDITOR="nvim" DOTPATH="$DOTPATH" \
        DOCTOR_TEST_LOG="$TMP/calls.log" DOCTOR_TEST_REAL_PATH="$PATH" \
        DOCTOR_TEST_MISE_TOOLS="$ALL_MISE_TOOLS" \
        ${vars[@]+"${vars[@]}"} "$DOCTOR_BASH" "$DOCTOR" "$@" 2>&1)" || RC=$?
}

# expect_rc WANT DESCRIPTION
expect_rc() {
    if [ "$RC" -eq "$1" ]; then
        ok "$2: 終了コード $1"
    else
        ng "$2: 終了コードが ${RC}（期待 ${1}）"
        printf '%s\n' "$OUT" | e_indent 6
    fi
}

# out_has REGEX: 出力に一致する行があるか
out_has() {
    printf '%s\n' "$OUT" | grep -q -e "$1"
}

# expect_out REGEX DESCRIPTION
expect_out() {
    if out_has "$1"; then
        ok "$2"
    else
        ng "$2（出力に $1 がありません）"
        printf '%s\n' "$OUT" | e_indent 6
    fi
}

# reject_out REGEX DESCRIPTION
reject_out() {
    if out_has "$1"; then
        ng "$2（出力に $1 があります）"
        printf '%s\n' "$OUT" | e_indent 6
    else
        ok "$2"
    fi
}

unit1() {
    e_header "T-01: デプロイ済みの環境"
    setup_deployed
    run_doctor
    expect_rc 0 "FAIL なし"
    reject_out "✗" "FAIL が表示されない"
    expect_out "✓ リンク: [0-9]* 件すべて正常" "リンクがすべて正常"
    teardown
}

unit2() {
    e_header "T-02: 空の HOME"
    setup
    run_doctor
    expect_rc 1 "FAIL あり"
    expect_out "→ make deploy" "対処方法に make deploy が出る"
    local title
    for title in System Dotfiles Git Zsh Tmux Mise Neovim "Claude Code" "Platform.*"; do
        expect_out "^${title}\$" "見出し: $title"
    done
    teardown
}

unit3() {
    e_header "T-03: 壊れたリンク"
    setup_deployed
    rm "$T_HOME/.zshrc"
    ln -s "$TMP/none" "$T_HOME/.zshrc"
    run_doctor
    expect_rc 1 "壊れたリンク"
    expect_out "✗ リンクが壊れています: ~/.zshrc" ".zshrc の FAIL"
    teardown
}

unit4() {
    e_header "T-04: リンクではない実ファイル"
    setup_deployed
    remove_link "$T_HOME/.gitconfig" || { teardown; return 0; }
    printf '[user]\n\tname = x\n' > "$T_HOME/.gitconfig"
    run_doctor
    expect_rc 1 "実ファイル"
    expect_out "✗ リンクではなく実ファイルがあります: ~/.gitconfig" ".gitconfig の FAIL"
    teardown
}

unit5() {
    e_header "T-05: 別の場所を指すリンク、同名の実ディレクトリがある skill"
    setup_deployed
    rm "$T_HOME/.tmux.conf"
    ln -s /dev/null "$T_HOME/.tmux.conf"
    rm "$T_HOME/.claude/skills/commit"
    mkdir "$T_HOME/.claude/skills/commit"
    run_doctor
    expect_rc 1 "別の場所へのリンク"
    expect_out "✗ .*~/.tmux.conf -> /dev/null" ".tmux.conf の FAIL に現在のリンク先が出る"
    expect_out "! リポジトリの skill が使われていません: ~/.claude/skills/commit" "同名の skill は WARN"
    teardown
}

# snapshot WITH_REPO: 一時 HOME の一覧と、WITH_REPO が 1 ならリポジトリの git status を出力する
snapshot() {
    ls -lAR "$T_HOME" || return 1
    [ "$1" -eq 0 ] || git -C "$DOTPATH" status --porcelain
}

unit6() {
    e_header "T-06: 読み取り専用"
    local state opt before after with_repo=1 target="HOME とリポジトリ"
    # git status が失敗すると、前後の出力がどちらも空になり、何も確かめずに一致する
    if [ ! -e "$DOTPATH/.git" ] || ! has git; then
        test_skip "T-06 リポジトリの変化" ".git または git が無いため、git status で確認できない"
        with_repo=0
        target="HOME "
    fi
    for state in setup_deployed setup; do
        "$state"
        if ! before="$(snapshot "$with_repo")"; then
            ng "${target}の状態を調べられない（${state}、実行前）"
            teardown
            continue
        fi
        for opt in "" --verbose --quiet; do
            run_doctor -- ${opt:+"$opt"}
        done
        if ! after="$(snapshot "$with_repo")"; then
            ng "${target}の状態を調べられない（${state}、実行後）"
        elif [ "$before" = "$after" ]; then
            ok "${target}が変化しない（${state}）"
        else
            ng "${target}が変化した（${state}）"
        fi
        teardown
    done
}

# check_calls: calls.log が 01-doctor.md 11 章の許可リストに収まるか調べる
check_calls() {
    local name mise_env brew_env locks cwd args bad=0 count=0
    while IFS=$'\t' read -r name mise_env brew_env locks cwd args; do
        count=$((count + 1))
        # mise の shims 経由で起動されても自動インストールが起きないこと
        [ "$mise_env" = "MISE_OFFLINE=1 MISE_AUTO_INSTALL=0" ] || bad=1
        [ "$brew_env" = "HOMEBREW_NO_AUTO_UPDATE=1" ] || bad=1
        case "$name $args" in
            "git --version") ;;
            "git config --global --includes --get "*|"git config --global --includes --list") ;;
            "git -C $DOTPATH rev-parse "*|"git -C $DOTPATH submodule status") ;;
            # 取得済みの zinit の HEAD を読む（ZSH-09）。設定の指定は etc/lib/zinit.sh の zinit_git のもの
            "git -c core.hooksPath=/dev/null "*" --git-dir=$T_HOME/.local/share/zinit/"*" rev-parse --verify --quiet HEAD")
                [ "$locks" = "GIT_OPTIONAL_LOCKS=0" ] || bad=1 ;;
            "git -C $DOTPATH status --porcelain")
                [ "$locks" = "GIT_OPTIONAL_LOCKS=0" ] || bad=1 ;;
            "make -s --no-print-directory -C $DOTPATH list-links") ;;
            "zsh --version"|"zsh -f -n "*) ;;
            "tmux -V"|"nvim --version"|"fzf --version") ;;
            "mise --version"|"mise ls --installed --no-header")
                # 一時 HOME の実体（macOS の /private/var など）と比べる
                [ "$cwd" -ef "$T_HOME" ] || bad=1 ;;
            "brew bundle check --no-upgrade --file=$DOTPATH/etc/init/osx/Brewfile") ;;
            "jq -e -s length == 1 and "*|"jq -r keys[] "*|"python3 -c import json,sys "*) ;;
            *) bad=1 ;;
        esac
        if [ "$bad" -ne 0 ]; then
            ng "許可されていない呼び出し: $name ${args}（${mise_env}、${brew_env}、${locks}、${cwd}）"
            return 0
        fi
    done < "$TMP/calls.log"
    if [ "$count" -gt 0 ]; then
        ok "$1: ${count} 件の呼び出しがすべて許可リストの範囲"
    else
        ng "$1: 呼び出しが記録されていない"
    fi
}

unit7() {
    e_header "T-07: 外部コマンドの許可リスト"
    setup_deployed
    run_doctor -- --verbose
    check_calls "既定の診断"
    reject_out "command not found" "許可していない基本コマンドを使わない"
    teardown
}

# make_fake_checks: 9 セクション分の簡単な診断ファイルを $TMP/checks に作る
make_fake_checks() {
    local i=10 name
    mkdir "$TMP/checks"
    for name in system dotfiles git zsh tmux mise nvim claude platform; do
        printf 'check_%s() { doc_pass "%s-ok"; }\n' "$name" "$name" > "$TMP/checks/${i}_$name.sh"
        i=$((i + 10))
    done
}

unit8() {
    e_header "T-08: 診断の異常終了を分離する"
    setup
    make_fake_checks
    cat > "$TMP/checks/20_dotfiles.sh" <<'CHECK'
check_dotfiles() { doc_pass "before"; echo "$doctor_undefined"; doc_pass "after"; }
CHECK
    printf 'check_zsh() { exit 3; }\n' > "$TMP/checks/40_zsh.sh"
    printf 'check_mise() { if\n' > "$TMP/checks/60_mise.sh"
    run_doctor DOCTOR_CHECKS_DIR="$TMP/checks"
    expect_rc 1 "異常終了した診断"
    expect_out "✗ 診断が異常終了しました: dotfiles" "未定義変数の参照を検出"
    expect_out "✗ 診断が異常終了しました: zsh" "exit 3 を検出"
    expect_out "✗ 診断ファイルを読み込めません: mise" "構文エラーのある診断ファイルを検出"
    expect_out "✓ before" "異常終了の前の結果は残る"
    expect_out "✓ git-ok" "後続のセクションが実行される（git）"
    expect_out "✓ platform-ok" "後続のセクションが実行される（platform）"
    expect_out " 7 passed, 0 warnings, 3 failed, 0 skipped " "集計が正しい"
    teardown
}

unit9() {
    e_header "T-09: 未対応の OS"
    setup_deployed
    stub_uname SunOS sun4v
    run_doctor
    if [ "$RC" -eq 0 ] || [ "$RC" -eq 1 ]; then
        ok "終了コードは 0 または 1"
    else
        ng "終了コードが $RC"
    fi
    expect_out "! OS: SunOS" "OS が WARN"
    expect_out "- OS 固有の診断: OS 固有の診断はありません" "platform が SKIP"
    teardown
}

unit10() {
    e_header "T-10: Git Bash"
    setup
    stub_uname MSYS_NT-10.0 x86_64
    run_doctor
    expect_out "- リンク: Windows ネイティブの deploy は未対応" "リンクの診断が SKIP"
    reject_out "リンクがありません" "リンクの FAIL が出ない"
    expect_out "Windows ネイティブは限定対応です" "WIN-01 が出る"
    teardown
}

unit11() {
    e_header "T-11: 色の制御"
    local esc=$'\033'
    setup
    make_fake_checks
    run_doctor DOCTOR_CHECKS_DIR="$TMP/checks" TERM=xterm
    reject_out "$esc" "端末以外では色を付けない"
    run_doctor DOCTOR_CHECKS_DIR="$TMP/checks" TERM=xterm -- --color
    expect_out "$esc" "--color で色を付ける"
    run_doctor DOCTOR_CHECKS_DIR="$TMP/checks" TERM=xterm NO_COLOR=1
    reject_out "$esc" "NO_COLOR=1 で色を付けない"
    run_doctor DOCTOR_CHECKS_DIR="$TMP/checks" LANG=C
    expect_out "\\[OK\\] git-ok" "UTF-8 以外のロケールでは ASCII の記号を使う"
    teardown
}

unit12() {
    e_header "T-12: オプションと終了コード"
    setup
    run_doctor -- --help
    expect_rc 0 "--help"
    run_doctor -- --list
    expect_rc 0 "--list"
    if [ "$(printf '%s\n' "$OUT" | tr '\n' ' ')" = "system dotfiles git zsh tmux mise nvim claude platform " ]; then
        ok "--list は 9 つの名前を出力する"
    else
        ng "--list の出力が期待と異なる: $OUT"
    fi
    run_doctor -- --nosuch
    expect_rc 2 "未知のオプション"
    run_doctor -- --only nosuch
    expect_rc 2 "--only nosuch"
    run_doctor -- --verbose --quiet
    expect_rc 2 "--verbose --quiet"
    run_doctor DOTPATH="$TMP"
    expect_rc 2 "不正な DOTPATH"
    teardown
}

unit13() {
    e_header "T-13: --only"
    local got
    setup
    make_fake_checks
    run_doctor DOCTOR_CHECKS_DIR="$TMP/checks" -- --only git,mise
    got="$(printf '%s\n' "$OUT" | grep -E '^[A-Z]' | grep -v '^Dotfiles Doctor' | tr '\n' ' ')"
    if [ "$got" = "Git Mise Summary " ]; then
        ok "見出しは Git と Mise だけ"
    else
        ng "見出しが期待と異なる: $got"
    fi
    teardown
}

unit14() {
    e_header "T-14: WARN だけなら成功"
    setup_deployed
    rm "$TMP/stub/delta"
    run_doctor
    expect_rc 0 "WARN のみ"
    expect_out "! delta が見つかりません" "delta の WARN"
    expect_out " [1-9][0-9]* warnings*, 0 failed" "集計の warnings が 1 以上"
    teardown
}

unit15() {
    e_header "T-15: 不正な settings.json"
    setup_deployed
    remove_link "$T_HOME/.claude/settings.json" || { teardown; return 0; }
    echo '{ "a": 1, ' > "$T_HOME/.claude/settings.json"
    # doctor は jq か python3 のどちらかで検査する
    if has jq || test_require python3 "T-15 不正な JSON の検出（jq か python3 が必要）"; then
        run_doctor -- --only claude
        expect_rc 1 "不正な JSON"
        expect_out "✗ ~/.claude/settings.json が不正な JSON です" "CLD-02 が FAIL"
    fi

    # jq が無ければ python3 で検査し、どちらも無ければ SKIP
    rm -f "$TMP/stub/jq"
    if test_require python3 "T-15 python3 での検出"; then
        run_doctor -- --only claude
        expect_out "✗ ~/.claude/settings.json が不正な JSON です" "python3 でも検出する"
    fi
    rm -f "$TMP/stub/python3"
    run_doctor -- --only claude
    expect_rc 0 "検査できない場合"
    expect_out "- ~/.claude/settings.json: jq も python3 も無い" "検査できなければ SKIP"
    teardown
}

unit16() {
    e_header "T-16: 旧方式の mise 設定"
    setup_deployed
    run_doctor -- --only mise
    expect_out "✓ 旧方式の mise 設定: なし" "通常は PASS"
    mkdir -p "$T_HOME/.config/mise"
    cp "$DOTPATH/etc/test/fixtures/mise/legacy-config.toml" "$T_HOME/.config/mise/config.toml"
    run_doctor -- --only mise
    expect_out "! 旧方式の mise 設定があります" "未変更の旧設定が WARN"
    rm "$T_HOME/.config/mise/config.toml"
    ln -s "$DOTPATH/.config/mise/config.toml" "$T_HOME/.config/mise/config.toml"
    run_doctor -- --only mise
    expect_out "! 旧方式の mise 設定があります" "リポジトリへのリンクが WARN"
    teardown
}

# count_plugins FUNCTION FILE DESCRIPTION
count_plugins() {
    local n
    n="$("$1" "$2" | wc -l | tr -d ' ')"
    if [ "$n" -ge 1 ]; then
        ok "$3: $n 件"
    else
        ng "$3: 1 件も取り出せない"
    fi
}

unit17() {
    e_header "T-17: 設定ファイルからの抽出と対応表"
    . "$DOTPATH/etc/lib/zinit.sh"
    . "$DOTPATH/etc/doctor/checks/40_zsh.sh"
    . "$DOTPATH/etc/doctor/checks/50_tmux.sh"
    count_plugins tmux_plugins "$DOTPATH/.tmux.conf" ".tmux.conf のプラグイン"
    count_plugins zinit_plugins "$DOTPATH/.zsh/60_zinit.zsh" "60_zinit.zsh のプラグイン"
    . "$DOTPATH/etc/doctor/checks/70_nvim.sh"
    count_plugins nvim_lock_plugins "$DOTPATH/nvim/lazy-lock.json" "lazy-lock.json のプラグイン"
    count_plugins nvim_lsp_servers "$DOTPATH/nvim/lua/plugins/lsp.lua" "lsp.lua のサーバー"
    local name
    while IFS= read -r name; do
        if nvim_lsp_command "$name" >/dev/null; then
            ok "対応表にある: $name"
        else
            ng "70_nvim.sh の対応表にありません: $name"
        fi
    done < <(nvim_lsp_servers "$DOTPATH/nvim/lua/plugins/lsp.lua")
}

unit18() {
    e_header "T-18: 秘密情報を出力しない"
    setup_deployed
    printf '[user]\n\tsigningkey = doctor-secret-key\n[commit]\n\tgpgsign = true\n' > "$T_HOME/.gitconfig.local"
    run_doctor FAKE_TOKEN=doctor-secret-env -- --verbose
    expect_out "✓ コミット署名: 設定済み" "署名の設定を読み取れている"
    reject_out "doctor-secret-env" "環境変数の値が出ない"
    reject_out "doctor-secret-key" "signingkey の値が出ない"
    echo '{ "token": "doctor-secret-json" }' > "$T_HOME/.claude/settings.local.json"
    run_doctor FAKE_TOKEN=doctor-secret-env -- --verbose
    expect_out "~/.claude/settings.local.json: あり" "settings.local.json の有無は出る"
    reject_out "doctor-secret-" "3 つの秘密情報がどれも出ない"
    teardown
}

unit19() {
    e_header "T-19: 空白を含む HOME"
    setup "ho me"
    if ! run_make "$DOTPATH" "$T_HOME" deploy >/dev/null 2>&1; then
        ng "空白を含む HOME への make deploy に失敗しました"
    fi
    run_doctor
    expect_rc 0 "空白を含む HOME"
    expect_out "✓ リンク: [0-9]* 件すべて正常" "リンクがすべて正常"
    teardown
}

unit20() {
    e_header "T-20: 応答しないコマンド"
    local start=$SECONDS
    setup_deployed
    run_doctor DOCTOR_TEST_MISE_SLEEP=10
    expect_rc 0 "mise が応答しない"
    expect_out "! mise --version: 応答がありません（5 秒）" "mise --version が WARN"
    expect_out "! mise ls: 応答がありません（5 秒）" "mise ls が WARN"
    expect_out "^Platform" "後続のセクションが実行される"
    if [ $((SECONDS - start)) -lt 20 ]; then
        ok "時間切れで打ち切られる（$((SECONDS - start)) 秒）"
    else
        ng "打ち切られていない（$((SECONDS - start)) 秒）"
    fi
    teardown
}

unit21() {
    e_header "T-21: mise のツールの不足"
    setup_deployed
    run_doctor DOCTOR_TEST_MISE_TOOLS=node -- --only mise
    expect_out "! mise のツールが未導入です: bun python go uv" "不足したツールを表示する"
    run_doctor DOCTOR_TEST_MISE_FAIL=1 -- --only mise
    expect_rc 1 "mise が設定を読み込めない"
    expect_out "✗ mise が設定を読み込めません" "MIS-04 が FAIL"
    expect_out "→ mise doctor で確認してください" "対処方法は見出しを繰り返さない"

    # shims から実行されていれば参照先は正常
    local data="$T_HOME/.local/share/mise" tool
    run_doctor -- --only mise
    expect_out "! node が mise の管理外です" "管理外のコマンドが WARN"
    mkdir -p "$data/shims"
    for tool in $ALL_MISE_TOOLS python3 nvim rg; do
        ln -s "$TMP/stub/node" "$data/shims/$tool"
    done
    run_doctor PATH="$data/shims:$TMP/stub:$TMP/base" -- --only mise
    expect_out "✓ ツールの参照先" "shims を参照していれば PASS"
    expect_out "✓ PATH: mise のディレクトリを含む" "PATH の shims を認識する"
    teardown
}

unit22() {
    e_header "T-22: --quiet"
    setup_deployed
    run_doctor -- --quiet
    reject_out "✓" "PASS が出ない"
    expect_out "passed, .* skipped" "集計は出る"
    make_fake_checks
    printf 'check_tmux() { doc_warn "w"; doc_skip "s"; doc_info "i"; }\n' > "$TMP/checks/50_tmux.sh"
    run_doctor DOCTOR_CHECKS_DIR="$TMP/checks" -- --quiet
    expect_out "^Tmux\$" "WARN のあるセクションの見出しは出る"
    reject_out "^Git\$" "WARN も FAIL もないセクションの見出しは出ない"
    reject_out "- s" "SKIP が出ない"
    teardown
}

unit23() {
    e_header "T-23: macOS 標準の bash 3.2"
    local ver="none"
    if [ -x /bin/bash ]; then
        ver="$(/bin/bash -c "echo \"\$BASH_VERSION\"")"
    fi
    case "$ver" in
        3.*)
            if /bin/bash "$DOCTOR" --list >/dev/null; then
                ok "/bin/bash $ver で実行できる"
            else
                ng "/bin/bash $ver で実行できない"
            fi
            ;;
        *) test_skip "T-23" "/bin/bash は 3.x ではありません（${ver}）" ;;
    esac
}

unit24() {
    e_header "T-24: make list-links"
    local out kind src dst rest bad=0 n=0 want
    ok "make: $(make --version | sed -n 1p)"
    out="$(run_make "$DOTPATH" /home-dir list-links)" || ng "make list-links が失敗した"
    while IFS=$'\t' read -r kind src dst rest; do
        n=$((n + 1))
        case "$kind" in
            file|skill) ;;
            *) bad=1 ;;
        esac
        if [ -z "$src" ] || [ -z "$dst" ] || [ -n "$rest" ]; then
            bad=1
        fi
    done < <(printf '%s\n' "$out")
    if [ "$bad" -eq 0 ]; then
        ok "$n 行すべてがタブ区切りの 3 フィールド"
    else
        ng "形式が不正な行がある"
        printf '%s\n' "$out" | e_indent 6
    fi
    for want in .zshrc claude/settings.json nvim; do
        if printf '%s\n' "$out" | grep -q "	$DOTPATH/$want	"; then
            ok "対象に含まれる: $want"
        else
            ng "対象に含まれない: $want"
        fi
    done
}

unit25() {
    e_header "T-25: doc_version_ge によるバージョンの比較"
    local a want b got
    while read -r a want b; do
        if doc_version_ge "$a" "$b"; then got="ge"; else got="lt"; fi
        if [ "$got" = "$want" ]; then
            ok "$a $want $b"
        else
            ng "$a と $b の比較が ${got}（期待 ${want}）"
        fi
    done < <(printf '%s\n' "3.4a ge 3.2" "3.2 ge 3.2" "3.1c lt 3.2" "0.12.0-dev ge 0.12" \
        "0.9.5 lt 0.12" "0.100.0 ge 0.48" "1 ge 0.48" "v0.08 lt 0.48")
}

unit26() {
    e_header "T-26: 構文エラーの検出（zsh、git）"
    setup_deployed
    run_doctor DOCTOR_TEST_ZSH_BAD=.zshrc -- --only zsh
    expect_rc 1 "zsh の構文エラー"
    expect_out "✗ 構文エラー: .*/.zshrc: 12: parse error" "行番号とメッセージを表示する"
    printf '[user\n' > "$T_HOME/.gitconfig.local"
    run_doctor -- --only git
    expect_rc 1 "git の構文エラー"
    expect_out "✗ Git の設定を読み込めません" "GIT-02 が FAIL"
    teardown
}

unit27() {
    e_header "T-27: コピー配置の設定（AeroSpace、SketchyBar）"
    local conf="$DOTPATH/.config" cmd
    setup_deployed
    stub_uname Darwin arm64
    for cmd in brew aerospace sketchybar; do
        echo "exit 0" | make_stub "$cmd"
    done
    mkdir -p "$T_HOME/.config/aerospace" "$T_HOME/.config/sketchybar"
    cp "$conf/aerospace/aerospace.toml" "$T_HOME/.config/aerospace/"
    cp -R "$conf/sketchybar/." "$T_HOME/.config/sketchybar/"
    run_doctor -- --only platform
    expect_out "✓ AeroSpace の設定" "一致していれば PASS（AeroSpace）"
    expect_out "✓ SketchyBar の設定" "一致していれば PASS（SketchyBar）"
    echo "# local" >> "$T_HOME/.config/aerospace/aerospace.toml"
    echo "# local" >> "$T_HOME/.config/sketchybar/bar.sh"
    rm "$T_HOME/.config/sketchybar/items/spaces.sh"
    run_doctor -- --only platform
    expect_rc 0 "差分は WARN にとどめる"
    expect_out "! AeroSpace の設定がリポジトリと異なります" "差分が WARN（AeroSpace）"
    expect_out "! SketchyBar .*: 不一致 1 件、欠落 1 件" "差分が WARN（SketchyBar）"
    teardown
}

unit28() {
    e_header "T-28: macOS の Homebrew"
    setup_deployed
    stub_uname Darwin arm64
    run_doctor
    expect_rc 1 "brew が無い"
    expect_out "✗ Homebrew が見つかりません" "OSX-01 が FAIL"
    expect_out "- macOS 固有の診断: Homebrew がないため" "以降は SKIP"

    echo "exit 0" | make_stub brew
    : > "$TMP/calls.log"
    run_doctor -- --verbose
    expect_rc 0 "brew がある"
    expect_out "✓ Homebrew: $TMP/stub/brew" "OSX-01 が PASS"
    expect_out "- Brewfile の充足確認: --deep" "--deep なしでは SKIP"
    if grep -q "^brew" "$TMP/calls.log"; then
        ng "--deep なしで brew が実行された"
    else
        ok "--deep なしでは brew を実行しない"
    fi

    run_doctor -- --verbose --deep
    if grep -q "^brew.*HOMEBREW_NO_AUTO_UPDATE=1.*bundle check" "$TMP/calls.log"; then
        ok "--deep では HOMEBREW_NO_AUTO_UPDATE=1 で brew bundle check を実行する"
    else
        ng "--deep で brew bundle check が期待どおりに実行されていない"
    fi
    check_calls "macOS の診断"
    reject_out "command not found" "許可していない基本コマンドを使わない"
    teardown
}

unit29() {
    e_header "T-29: mise の自動インストールを防ぐ環境変数"
    local name bad
    setup_deployed
    run_doctor
    # python3 は jq が無いときだけ使われる
    if [ -e "$TMP/stub/jq" ]; then
        mv "$TMP/stub/jq" "$TMP/jq.off"
    fi
    run_doctor -- --only claude
    for name in nvim fzf zsh git python3 jq; do
        # 本物を呼ぶスタブは、本物があるときだけ作られる（make_stubs）
        case "$name" in
            git|python3|jq) test_require "$name" "T-29 $name に渡す環境変数" || continue ;;
        esac
        if ! grep -q "^$name	" "$TMP/calls.log"; then
            ng "$name の呼び出しが記録されていない"
            continue
        fi
        bad="$(grep "^$name	" "$TMP/calls.log" | grep -v "	MISE_OFFLINE=1 MISE_AUTO_INSTALL=0	")" || true
        if [ -z "$bad" ]; then
            ok "$name のすべての呼び出しで MISE_OFFLINE=1、MISE_AUTO_INSTALL=0"
        else
            ng "$name に環境変数が渡っていない: $bad"
        fi
    done
    teardown
}

# capture_case SHELL MAX_SECS WANT DESCRIPTION SECS CMD...
# SHELL で doc_capture を実行し、「終了コード|時間切れか|出力」と所要時間を確かめる
capture_case() {
    local sh="$1" max="$2" want="$3" desc="$4" start got
    shift 4
    start=$SECONDS
    got="$("$sh" "$TMP/capture.sh" "$@" 2>&1)" || true
    if [ "$got" = "$want" ] && [ $((SECONDS - start)) -le "$max" ]; then
        ok "$desc: ${got}（$((SECONDS - start)) 秒）"
    else
        ng "$desc: ${got}（$((SECONDS - start)) 秒、期待は ${want}、${max} 秒以内）"
    fi
}

unit30() {
    e_header "T-30: doc_timeout の時間切れ"
    local sh ver done_vers=" "
    TMP="$(make_test_home)" || exit 1
    cat > "$TMP/capture.sh" <<'CASE'
set -u
. "$DOTPATH/etc/lib/vital.sh"
. "$DOTPATH/etc/doctor/lib.sh"
rc=0
doc_capture "$@" || rc=$?
if doc_is_timeout "$rc"; then state="timeout"; else state="exit"; fi
printf '%s|%s|%s\n' "$rc" "$state" "$DOC_OUT"
CASE
    cat > "$TMP/mixed.sh" <<'CASE'
set -u
. "$DOTPATH/etc/lib/vital.sh"
. "$DOTPATH/etc/doctor/lib.sh"
doc_timeout 2 bash -c 'echo out; echo err >&2; exit 7' 2>&1
CASE
    # テストを実行している bash と、/bin/bash（macOS では 3.2）の両方で確かめる
    for sh in "$BASH" /bin/bash; do
        [ -x "$sh" ] || continue
        ver="$("$sh" -c "echo \"\$BASH_VERSION\"")"
        case "$done_vers" in *" $ver "*) continue ;; esac
        done_vers="$done_vers$ver "
        ok "対象: $sh $ver"
        capture_case "$sh" 2 "143|timeout|" "子プロセスを持つコマンド" 1 bash -c 'sleep 3; echo done'
        capture_case "$sh" 3 "137|timeout|" "TERM を無視するコマンド" 1 bash -c 'trap "" TERM; sleep 4; echo ignored'
        capture_case "$sh" 2 "143|timeout|" "親だけが TERM で終わるコマンド" 1 bash -c '(trap "" TERM; sleep 4; echo x) & wait'
        capture_case "$sh" 2 "0|exit|fast" "すぐ終わるコマンド" 2 echo fast
        capture_case "$sh" 2 "7|exit|a" "失敗するコマンド" 2 bash -c 'echo a; exit 7'
        if [ "$("$sh" "$TMP/mixed.sh" 2>&1 | tr '\n' ' ')" = "out err " ]; then
            ok "標準エラーを含めても、ジョブの通知が混ざらない"
        else
            ng "出力に余分な行が混ざる: $("$sh" "$TMP/mixed.sh" 2>&1 | tr '\n' ' ')"
        fi
    done
    teardown
}

# json_case CONTENT WANT_RC DESCRIPTION
json_case() {
    printf '%s' "$1" > "$T_HOME/.claude/settings.json"
    run_doctor -- --only claude
    if [ "$2" -eq 0 ]; then
        expect_rc 0 "$3"
        expect_out "✓ ~/.claude/settings.json: JSON として正しい" "$3 は PASS"
    else
        expect_rc 1 "$3"
        expect_out "✗ ~/.claude/settings.json が不正な JSON です" "$3 は FAIL"
    fi
}

unit31() {
    e_header "T-31: settings.json は単一の JSON オブジェクト"
    local tool
    setup
    mkdir "$T_HOME/.claude"
    for tool in jq python3; do
        test_require "$tool" "T-31 $tool での検査" || continue
        : > "$TMP/calls.log"
        json_case '{}' 0 "$tool: {}"
        json_case '' 1 "$tool: 空のファイル"
        json_case '{} {}' 1 "$tool: {} {}"
        json_case '[]' 1 "$tool: []"
        json_case '{' 1 "$tool: {"
        if [ "$(grep -c "^$tool	" "$TMP/calls.log")" -eq 5 ]; then
            ok "$tool で検査している"
        else
            ng "$tool が使われていない"
        fi
        rm -f "$TMP/stub/jq"
    done
    teardown
}

unit32() {
    e_header "T-32: 集計の単数形と複数形"
    setup
    make_fake_checks
    printf 'check_git() { doc_warn "w"; }\n' > "$TMP/checks/30_git.sh"
    run_doctor DOCTOR_CHECKS_DIR="$TMP/checks"
    expect_out " 8 passed, 1 warning, 0 failed" "1 件は warning"
    printf 'check_git() { doc_warn "w"; doc_warn "w"; }\n' > "$TMP/checks/30_git.sh"
    run_doctor DOCTOR_CHECKS_DIR="$TMP/checks"
    expect_out " 8 passed, 2 warnings, 0 failed" "2 件は warnings"
    teardown
}

unit33() {
    e_header "T-33: skill の conflict だけがある場合"
    setup_deployed
    rm "$T_HOME/.claude/skills/commit"
    mkdir "$T_HOME/.claude/skills/commit"
    run_doctor
    expect_rc 0 "skill の conflict だけ"
    expect_out "! リポジトリの skill が使われていません: ~/.claude/skills/commit" "skill の conflict は WARN"
    expect_out "→ 同名の実ディレクトリがあります。不要なら削除して make deploy" "対処方法が出る"
    expect_out "✓ リンク: [0-9]* 件中 [0-9]* 件が正常" "集計行が既定の出力に PASS で出る"
    teardown
}

unit34() {
    e_header "T-34: file の conflict がある場合の集計行"
    setup_deployed
    remove_link "$T_HOME/.gitconfig" || { teardown; return 0; }
    printf '[user]\n\tname = x\n' > "$T_HOME/.gitconfig"
    run_doctor
    expect_rc 1 "file の conflict"
    reject_out "リンク: [0-9]* 件" "集計行が既定の出力に出ない"
    run_doctor -- --verbose
    expect_out "リンク: [0-9]* 件中 [0-9]* 件が正常" "集計行が --verbose で出る"
    reject_out "✓ リンク: [0-9]* 件" "--verbose の集計行は PASS ではない"
    teardown
}

# R-NN は docs/design/03a-deploy-targets.md 4.7 節に対応する。

unit35() {
    e_header "R-01: ~/.claude が実ディレクトリ"
    setup_deployed
    run_doctor -- --only dotfiles
    expect_rc 0 "dir"
    expect_out "✓ ~/.claude: 実ディレクトリ" "DOT-07 が PASS"
    teardown
}

unit36() {
    e_header "R-02: ~/.claude が存在しない"
    setup
    run_doctor -- --only dotfiles
    expect_out "- ~/.claude: Claude Code が未使用" "DOT-07 が SKIP"
    teardown
}

unit37() {
    e_header "R-03: ~/.claude がリポジトリ内を指す"
    setup_deployed
    rm -rf "$T_HOME/.claude"
    # 実リポジトリの直下には何も作らないため、追跡対象の claude/ を指す
    ln -s "$DOTPATH/claude" "$T_HOME/.claude"
    run_doctor
    expect_rc 0 "inside"
    expect_out "! ~/.claude がリポジトリ内を指しています: .*/claude\$" "DOT-07 が WARN で、物理パスが出る"
    expect_out "→ Claude Code の状態がリポジトリの中にあります。docs/migration-claude-dir.md の「~/.claude の移行」" "移行手順への案内が出る"
    expect_out "- ~/.claude/ 配下のリンク: ~/.claude の状態を先に解消してください" "配下のリンクは SKIP"
    expect_out "✓ リンク: [0-9]* 件すべて正常" "ほかのリンクは判定する"
    reject_out "~/.claude/skills が実ディレクトリではありません" "DOT-04 は出ない"
    reject_out "✗" "FAIL が無い"
    if [ "$(printf '%s\n' "$OUT" | grep -c "状態を先に解消してください")" -eq 1 ]; then
        ok "SKIP は 1 件にまとまる"
    else
        ng "SKIP が 1 件ではない"
    fi
    teardown
}

unit38() {
    e_header "R-04: ~/.claude が壊れたリンク"
    setup_deployed
    rm -rf "$T_HOME/.claude"
    ln -s "$TMP/none" "$T_HOME/.claude"
    run_doctor -- --only dotfiles
    expect_rc 0 "broken"
    expect_out "! ~/.claude が壊れたリンク" "DOT-07 が WARN"
    expect_out "→ ~/.claude のリンク先を確認してください" "対処方法が出る"
    expect_out "- ~/.claude/ 配下のリンク: ~/.claude の状態を先に解消してください" "配下のリンクは SKIP"
    teardown
}

unit39() {
    e_header "R-05: ~/.claude がリポジトリ外を指す"
    setup_deployed
    mv "$T_HOME/.claude" "$T_HOME/claude-home"
    ln -s "$T_HOME/claude-home" "$T_HOME/.claude"
    run_doctor -- --only dotfiles
    expect_rc 0 "outside"
    expect_out "✓ ~/.claude: リポジトリ外へのリンク" "DOT-07 が PASS"
    reject_out "~/.claude のリンク先" "既定ではリンク先が出ない"
    run_doctor -- --only dotfiles --verbose
    expect_out "~/.claude のリンク先: .*claude-home" "--verbose でリンク先が出る"
    teardown
}

unit40() {
    e_header "T-35: Linux で shellcheck が無い場合の案内"
    setup
    # hook が使うほかのコマンドは、あることにする（settings.json が無いので、jq は実行されない）
    echo "exit 0" | make_stub jq
    rm "$TMP/stub/shellcheck"
    run_doctor -- --only claude
    expect_out "! hook が使うコマンドがありません: shellcheck" "CLD-03 が WARN"
    expect_out "→ make init\$" "make init を案内する"
    reject_out "手動で導入してください" "手動での導入を案内しない"
    teardown
}

# expect_count N REGEX DESCRIPTION: 一致する行がちょうど N 行
expect_count() {
    local got
    got="$(printf '%s\n' "$OUT" | grep -c -e "$2")" || true
    if [ "$got" -eq "$1" ]; then
        ok "$3"
    else
        ng "$3（$2 が ${got} 行。期待 ${1}）"
        printf '%s\n' "$OUT" | e_indent 6
    fi
}

# hooks_blocked LABEL: ~/.claude/hooks にリンクを張れない状態での表示を確かめる。
# ほかのリンクは正常なので、集計は、配置した全件から hook の分を除いた件数になる
hooks_blocked() {
    local total
    total="$(make -s --no-print-directory -C "$DOTPATH" HOME="$T_HOME" list-links | grep -vc "/.claude/hooks/")"
    run_doctor -- --only dotfiles
    expect_rc 0 "$1"
    # submodule の WARN はリポジトリの状態によるので数えない
    expect_count 1 "^ *! .*~/.claude" "$1: ~/.claude についての WARN は 1 件"
    expect_out "! ~/.claude/hooks が$2" "$1: DOT-08 が WARN"
    expect_out "→ この状態では hook のスクリプトが配置されず、Claude Code の hook は何も実行しません。実ディレクトリに変えてから make deploy" \
        "$1: 先に状態を直すよう案内する"
    reject_out "→ make deploy" "$1: make deploy だけを勧めない"
    reject_out "✗" "$1: hook のリンクの FAIL が出ない"
    expect_out "✓ リンク: ${total} 件すべて正常" "$1: hook のリンクを件数に数えない"
}

unit41() {
    e_header "T-36: ~/.claude/hooks の状態（DOT-08）"
    setup_deployed
    run_doctor -- --only dotfiles
    expect_rc 0 "実ディレクトリ"
    expect_out "✓ ~/.claude/hooks: 実ディレクトリ" "実ディレクトリ: DOT-08 が PASS"
    rm "$T_HOME/.claude/hooks/check-shell.sh"
    run_doctor -- --only dotfiles
    expect_rc 1 "実ディレクトリで hook のリンクが無い"
    expect_out "✗ リンクがありません: ~/.claude/hooks/check-shell.sh" "実ディレクトリ: hook のリンクを判定する"

    rmdir "$T_HOME/.claude/hooks"
    run_doctor -- --only dotfiles
    expect_rc 1 "無い"
    reject_out "~/.claude/hooks\(:\| が\|\$\)" "無い: DOT-08 は何も出さない"
    expect_out "✗ リンクがありません: ~/.claude/hooks/check-shell.sh" "無い: hook のリンクは FAIL"
    expect_out "→ make deploy" "無い: make deploy を案内する"

    mkdir "$TMP/other"
    ln -s "$TMP/other" "$T_HOME/.claude/hooks"
    hooks_blocked "リンク" "リンクです"

    rm "$T_HOME/.claude/hooks"
    : > "$T_HOME/.claude/hooks"
    hooks_blocked "通常のファイル" "ディレクトリではありません"

    # ~/.claude 自体に問題があるときは、既存の 1 件の SKIP だけにする
    rm -rf "$T_HOME/.claude"
    ln -s "$TMP/none" "$T_HOME/.claude"
    run_doctor -- --only dotfiles
    reject_out "~/.claude/hooks" "~/.claude が壊れたリンク: DOT-08 は出ない"
    rm "$T_HOME/.claude"
    ln -s "$DOTPATH/claude" "$T_HOME/.claude"
    run_doctor -- --only dotfiles
    reject_out "~/.claude/hooks" "~/.claude がリポジトリ内: DOT-08 は出ない"
    teardown
}

unit42() {
    e_header "T-37: Linux の sandbox が使うコマンド（CLD-06）"
    setup
    run_doctor -- --only claude
    expect_out "✓ sandbox が使うコマンド: bwrap, socat" "両方ある: PASS"

    rm "$TMP/stub/bwrap"
    run_doctor -- --only claude
    expect_rc 0 "片方が無い"
    expect_out "! sandbox の OS レベルの制限が動いていない可能性があります: bwrap がありません" "片方が無い: WARN"
    expect_out "→ Claude Code の /sandbox で状態を確認してください。手動で導入してください: bubblewrap\$" \
        "片方が無い: /sandbox での確認と、無いほうの導入だけを案内する"
    rm "$TMP/stub/socat"
    run_doctor -- --only claude
    expect_out "手動で導入してください: bubblewrap socat\$" "両方が無い: 2 つとも案内する"

    rm "$TMP/stub/claude"
    run_doctor -- --only claude
    expect_out "- sandbox が使うコマンド: claude がありません" "claude が無い: SKIP"
    reject_out "OS レベルの制限" "claude が無い: WARN は出ない"

    echo "exit 0" | make_stub claude
    stub_uname Darwin arm64
    run_doctor -- --only claude
    expect_out "- sandbox が使うコマンド: Linux でだけ確認します" "macOS: SKIP"
    reject_out "OS レベルの制限" "macOS: WARN は出ない"
    teardown
}

# Neovim は --version でも、引数を読む前にログのファイルを作る。ふだんの場所に書けなければ、
# 現在のディレクトリに nvim.log を作る
unit43() {
    e_header "T-38: nvim がログを残さない"
    local cwd="$PWD" got before after
    setup
    make_stub nvim <<'STUB'
printf '%s\n' "${NVIM_LOG_FILE-未設定}" >> "$DOCTOR_TEST_LOG.nvim"
[ -n "${NVIM_LOG_FILE:-}" ] || : > nvim.log
echo "NVIM v0.12.1"
STUB
    mkdir "$TMP/cwd"
    # 利用者のリポジトリに以前の nvim.log が残っていても、増減と更新だけを見る
    before="$(ls -l "$DOTPATH/nvim.log" 2>/dev/null)" || true
    cd "$TMP/cwd" || exit 1
    run_doctor -- --verbose
    cd "$cwd" || exit 1
    after="$(ls -l "$DOTPATH/nvim.log" 2>/dev/null)" || true

    expect_out "✓ nvim 0.12" "nvim のバージョンを読み取れる"
    got="$(sort -u "$TMP/calls.log.nvim" 2>/dev/null)" || true
    if [ "$got" = "/dev/null" ]; then
        ok "すべての呼び出しに NVIM_LOG_FILE=/dev/null を渡す"
    else
        ng "nvim が受け取った NVIM_LOG_FILE が違う: ${got:-呼び出しの記録なし}"
    fi
    if [ -z "$(ls -A "$TMP/cwd")" ]; then
        ok "現在のディレクトリに何も作らない"
    else
        ng "現在のディレクトリにファイルが作られた: $(ls -A "$TMP/cwd")"
    fi
    if [ "$before" = "$after" ]; then
        ok "リポジトリに nvim.log を作らない"
    else
        ng "リポジトリの nvim.log が変わった"
    fi
    teardown
}

unit44() {
    e_header "T-39: FPATH に、消えた zsh の関数の場所が含まれる（ZSH-07）"
    local cellar old new
    setup
    cellar="$TMP/homebrew/Cellar/zsh"
    old="$cellar/0.0.1/share/zsh/functions"
    new="$cellar/0.0.2/share/zsh/functions"
    mkdir -p "$new"

    run_doctor -- --only zsh --verbose
    reject_out "FPATH" "FPATH が無ければ、何も表示しない"

    run_doctor FPATH="$new:$TMP/stub" -- --only zsh --verbose
    expect_out "✓ FPATH" "すべて存在すれば PASS"
    reject_out "! FPATH" "すべて存在すれば WARN は出ない"

    # zsh は、組み込みの既定値として、存在しない場所を fpath に入れることがある
    run_doctor FPATH="$TMP/none/site-functions:$new" -- --only zsh --verbose
    reject_out "! FPATH" "Homebrew の zsh の場所でなければ、存在しなくても警告しない"

    run_doctor FPATH="$TMP/stub:$old:$new" -- --only zsh --verbose
    expect_rc 0 "WARN だけでは失敗にならない"
    expect_out "! FPATH.*Cellar/zsh/0.0.1/share/zsh/functions" "消えた場所を示す"
    reject_out "Cellar/zsh/0.0.2" "存在する場所は示さない"
    expect_out "→ .*可能性があります。ターミナルを開き直してください.*tmux" "原因を断定せずに、開き直すよう案内する"
    expect_out "→ .*解消しない場合は.*~/.zprofile" "開き直しても解消しない場合の確認先を示す"
    if [ ! -e "$cellar/0.0.1" ]; then
        ok "doctor は、消えた場所を作らない"
    else
        ng "doctor が、消えた場所を作った"
    fi
    teardown
}

unit47() {
    e_header "T-42: zinit の fzf のプラグインに、fzf-tmux が無い（ZSH-08）"
    local zinit plugin
    setup
    zinit="$T_HOME/.local/share/zinit"
    plugin="$zinit/plugins/junegunn---fzf"

    run_doctor -- --only zsh --verbose
    expect_out "- fzf-tmux: zinit のプラグインが未導入のため" "プラグインが無ければ SKIP（取得の案内は ZSH-03 と ZSH-04 が出す）"

    echo "exit 0" | make_stub fzf-tmux
    run_doctor -- --only zsh --verbose
    expect_out "✓ fzf-tmux" "プラグインが無くても、PATH にあれば PASS"
    rm "$TMP/stub/fzf-tmux"

    mkdir -p "$zinit/zinit.git" "$plugin/bin"
    : > "$zinit/zinit.git/zinit.zsh"
    echo "#!/bin/bash" > "$plugin/bin/fzf-tmux"
    chmod +x "$plugin/bin/fzf-tmux"
    run_doctor -- --only zsh --verbose
    expect_out "✓ fzf-tmux" "リポジトリの写しがあれば PASS"

    chmod -x "$plugin/bin/fzf-tmux"
    run_doctor -- --only zsh
    expect_out "! zinit の fzf のプラグインに fzf-tmux がありません" "実行権限の無いファイルなら WARN"
    rm "$plugin/bin/fzf-tmux"
    mkdir "$plugin/bin/fzf-tmux"
    run_doctor -- --only zsh
    expect_out "! zinit の fzf のプラグインに fzf-tmux がありません" "ディレクトリなら WARN"

    # 以前の設定が取得した、リリースのバイナリだけのディレクトリ
    rm -r "$plugin/bin"
    echo "#!/bin/bash" > "$plugin/fzf"
    chmod +x "$plugin/fzf"
    run_doctor -- --only zsh
    expect_rc 0 "WARN だけでは失敗にならない"
    expect_out "! zinit の fzf のプラグインに fzf-tmux がありません: ~/.local/share/zinit/plugins/junegunn---fzf" "WARN に場所を示す"
    expect_out "→ docs/troubleshooting.md の「fzf-tmux が無いとき」の手順でこのディレクトリを退避して、対話シェルを開き直してください" "対処を示す"
    if [ -x "$plugin/fzf" ]; then
        ok "doctor は、プラグインのディレクトリを消さない"
    else
        ng "doctor が、プラグインのディレクトリを変えた"
    fi

    # このディレクトリは PATH の先頭に入り、そのバイナリが優先されるので、ほかの fzf-tmux があっても警告する
    echo "exit 0" | make_stub fzf-tmux
    run_doctor -- --only zsh
    expect_out "! zinit の fzf のプラグインに fzf-tmux がありません" "PATH に別の fzf-tmux があっても WARN"
    teardown
}

# fake_checkout DIR COMMIT: COMMIT を取り出した状態に見えるリポジトリを DIR に作る（HEAD だけを使う）
fake_checkout() {
    mkdir -p "$1" && git init -q "$1" && echo "$2" > "$1/.git/HEAD"
}

unit49() {
    e_header "T-44: zinit の固定の記録と、取得済みのもの（ZSH-09）"
    local repo="" zinit lock name commit before other="1111111111111111111111111111111111111111"
    setup
    # 記録を書き換えて試すので、診断の対象を使い捨てのリポジトリにする
    repo="$TMP/repo"
    zinit="$T_HOME/.local/share/zinit"
    lock="$repo/.zsh/zinit.lock"
    if ! make_fixture "$repo" || ! cp "$DOTPATH"/.zsh/*.zsh "$DOTPATH/.zsh/zinit.lock" "$repo/.zsh/"; then
        ng "使い捨てのリポジトリを作れません"
        teardown
        return 0
    fi

    run_doctor DOTPATH="$repo" -- --only zsh
    expect_rc 0 "未導入"
    expect_out "- zinit の固定: zinit が未導入のため" "未導入なら SKIP"

    while read -r name commit; do
        fake_checkout "$(HOME="$T_HOME" XDG_DATA_HOME="" zinit_dir "$name")" "$commit"
    done < <(zinit_lock_rows "$lock")
    : > "$zinit/zinit.git/zinit.zsh"
    before="$(list_tree "$zinit")"
    : > "$TMP/calls.log"
    run_doctor DOTPATH="$repo" GIT_DIR="$TMP/none" -- --only zsh
    expect_rc 0 "すべて記録と同じ"
    expect_out "✓ zinit の固定: $(zinit_lock_rows "$lock" | wc -l | tr -d ' ') 件が記録と同じ" "すべて記録と同じなら PASS"
    check_calls "zinit の固定の診断"

    echo "$other" > "$zinit/zinit.git/.git/HEAD"
    echo "$other" > "$zinit/plugins/sindresorhus---pure/.git/HEAD"
    run_doctor DOTPATH="$repo" -- --only zsh
    expect_rc 0 "記録と違うだけでは失敗にならない"
    expect_out "! zinit の固定と違う版が入っています: zdharma-continuum/zinit、sindresorhus/pure$" "違うものの名前を示して WARN"
    expect_out "→ make init を実行してください" "対処を示す"
    reject_out "✓ zinit の固定" "違うものがあれば PASS を出さない"

    # git のリポジトリではないもの（以前の設定が取得した、fzf のバイナリだけのディレクトリなど）
    rm -r "$zinit/plugins/junegunn---fzf/.git"
    run_doctor DOTPATH="$repo" -- --only zsh
    expect_rc 0 "リポジトリではないだけでは失敗にならない"
    expect_out "! zinit が取得したものの版を確かめられません: junegunn/fzf$" "リポジトリではないものを WARN"
    git init -q "$zinit/plugins/junegunn---fzf"
    if [ "$(list_tree "$zinit" | grep -vc '/\.git/')" = "$(printf '%s\n' "$before" | grep -vc '/\.git/')" ]; then
        ok "doctor は、取得済みのものを変えない"
    else
        ng "doctor が、取得済みのものを変えた"
    fi

    sed -e '/^sindresorhus\/pure /d' -e 's/^\(junegunn\/fzf .\{39\}\)./\1/' "$DOTPATH/.zsh/zinit.lock" > "$lock"
    run_doctor DOTPATH="$repo" -- --only zsh
    expect_rc 1 "記録が正しくない"
    expect_out "✗ zinit の固定の記録に、行がありません: .*sindresorhus/pure" "行が無いプラグインを FAIL"
    expect_out "✗ zinit の固定の記録に、正しくない行があります: [0-9]* 行目" "40 桁でないコミットを FAIL"

    rm "$lock"
    run_doctor DOTPATH="$repo" -- --only zsh
    expect_rc 1 "記録が無い"
    expect_out "✗ zinit の固定の記録を読めません" "記録が無ければ FAIL"
    teardown
}

# setup_nested: 使い捨てのリポジトリ $TMP/repo を作り、その doctor_test.sh を実行できるようにする。
# $TMP/fake は PATH の先頭に置くスタブ、$TMP/work は実行時の TMPDIR
setup_nested() {
    TMP="$(make_test_home)" || exit 1
    mkdir "$TMP/fake" "$TMP/work"
    if ! make_fixture "$TMP/repo" || ! mkdir "$TMP/repo/etc/test" \
        || ! cp -R "$DOTPATH/etc/doctor" "$TMP/repo/etc/doctor" \
        || ! cp "$DOTPATH/etc/test/doctor_test.sh" "$DOTPATH/etc/test/test_lib.sh" \
            "$DOTPATH/etc/test/deploy_helpers.sh" "$TMP/repo/etc/test/"; then
        ng "使い捨てのリポジトリを作れません"
        return 1
    fi
}

# run_nested UNIT: 使い捨てのリポジトリの doctor_test.sh で UNIT だけを実行し、
# 色を除いた出力を OUT、終了コードを RC に入れる
run_nested() {
    local esc=$'\033'
    RC=0
    OUT="$(env -u TEST_SKIP_LOG -u GIT_OPTIONAL_LOCKS DOTPATH="$TMP/repo" PATH="$TMP/fake:$PATH" TMPDIR="$TMP/work" \
        "$BASH" "$TMP/repo/etc/test/doctor_test.sh" "$1" 2>&1)" || RC=$?
    OUT="$(printf '%s\n' "$OUT" | sed "s/${esc}\[[0-9;]*m//g")"
    if [ -z "$(ls -A "$TMP/work")" ]; then
        ok "$1: 一時ディレクトリを残さない"
    else
        ng "$1: 一時ディレクトリが残った"
    fi
}

unit45() {
    e_header "T-40: リンクを消せないとき、リンク先のリポジトリに書き込まない"
    local item name path want mode desc
    setup_nested || { teardown; return 0; }
    # リンクの削除だけを失敗させる rm。silent があれば、消さずに成功を返す
    cat > "$TMP/fake/rm" <<'STUB'
#!/bin/bash
for arg in "$@"; do
    case "$arg" in
        */home/.gitconfig|*/home/.claude/settings.json)
            [ ! -e "${0%/*}/silent" ] || exit 0
            echo "rm: スタブによる失敗" >&2
            exit 1
            ;;
    esac
done
PATH="${PATH#*:}"
exec rm "$@"
STUB
    chmod +x "$TMP/fake/rm"
    for mode in "rm が失敗" "rm は成功を返すがリンクが残る"; do
        for item in unit4:T-04:.gitconfig unit15:T-15:claude/settings.json unit34:T-34:.gitconfig; do
            name="${item%%:*}"
            path="$TMP/repo/${item##*:}"
            desc="${item#*:}"
            desc="${desc%%:*}、$mode"
            want="keep $desc"
            echo "$want" > "$path"
            run_nested "$name"
            expect_rc 1 "$desc"
            expect_out "✗ リンクを消せない" "$desc: 失敗として記録する"
            if has_content "$path" "$want"; then
                ok "$desc: リポジトリの ${item##*:} が変わらない"
            else
                ng "$desc: リポジトリの ${item##*:} が変わった"
            fi
        done
        : > "$TMP/fake/silent"
    done
    teardown
}

unit46() {
    e_header "T-41: 状態を調べられないとき、T-06 は成功を表示しない"
    setup_nested || { teardown; return 0; }
    mkdir "$TMP/repo/.git"
    # T-06 が呼ぶ git status を、from 回目から失敗させる（doctor は GIT_OPTIONAL_LOCKS=0 で呼ぶ）
    cat > "$TMP/fake/git" <<'STUB'
#!/bin/bash
dir="${0%/*}"
case "${GIT_OPTIONAL_LOCKS:-} $*" in
    " "*" status --porcelain") ;;
    *) exit 0 ;;
esac
echo call >> "$dir/calls"
[ "$(grep -c . "$dir/calls")" -lt "$(cat "$dir/from")" ] || exit 1
STUB
    chmod +x "$TMP/fake/git"

    echo 99 > "$TMP/fake/from"
    run_nested unit6
    expect_rc 0 "調べられる"
    expect_count 2 "✓ HOME とリポジトリが変化しない" "調べられる: 2 つの状態を比べて成功する"

    echo 1 > "$TMP/fake/from"
    run_nested unit6
    expect_rc 1 "実行前に失敗"
    expect_count 2 "✗ .*状態を調べられない.*実行前" "実行前に失敗: 2 つの状態で失敗を記録する"
    reject_out "✓ .*変化しない" "実行前に失敗: 成功を表示しない"

    : > "$TMP/fake/calls"
    echo 2 > "$TMP/fake/from"
    run_nested unit6
    expect_rc 1 "実行後に失敗"
    expect_count 1 "✗ .*状態を調べられない（setup_deployed、実行後）" "実行後に失敗: 失敗を記録する"
    reject_out "✓ .*変化しない" "実行後に失敗: 成功を表示しない"
    teardown
}

# run_gh_keyring KEYRING: LNX-04 の関数に鍵のファイルを渡して呼ぶ。本体は固定のパスしか渡さない。
# 途中で止まれば、その理由（bash のエラーなど）が OUT に入り、RC が 0 以外になる
run_gh_keyring() {
    RC=0
    # shellcheck disable=SC2016
    OUT="$(env -i HOME="$T_HOME" PATH="$TMP/stub:$TMP/base" LANG="en_US.UTF-8" DOTPATH="$DOTPATH" \
        "$DOCTOR_BASH" -c 'set -u
            . "$DOTPATH/etc/lib/vital.sh"
            . "$DOTPATH/etc/lib/verify_source.sh"
            . "$DOTPATH/etc/doctor/lib.sh"
            . "$DOTPATH/etc/doctor/checks/90_platform.sh"
            platform_gh_keyring "$1"' bash "$1" 2>&1)" || RC=$?
    OUT="$(printf '%s\n' "$OUT" | tr '\037' '|')"
}

unit48() {
    e_header "T-43: GitHub CLI の apt の署名鍵"
    local keyring before
    setup_deployed
    keyring="$TMP/gh keyring.gpg"
    run_gh_keyring "$keyring"
    expect_rc 0 "鍵が無い"
    if [ -z "$OUT" ]; then ok "鍵が無ければ、何も表示しない"; else ng "鍵が無いのに表示した: $OUT"; fi
    # 自己署名に入る、発行者の指紋（形式の番号 4 と 20 バイト）の部分だけを真似る
    printf 'old\0\x16\x21\x04\x2C\x61\x06\x20\x19\x85\xB6\x0E\x6C\x7A\xC8\x73\x23\xF3\xD4\xEA\x75\x71\x60\x59\n' > "$keyring"
    before="$(cksum < "$keyring")"
    run_gh_keyring "$keyring"
    expect_rc 0 "以前の鍵だけ"
    expect_out "^WARN|GitHub CLI の現在の apt の署名鍵を確認できません|$keyring|" "以前の鍵だけなら WARN"
    expect_out "docs/troubleshooting.md の「GitHub CLI の apt の署名鍵を置き直す」" "対処の手順の場所を示す"
    if [ "$(cksum < "$keyring")" = "$before" ]; then ok "鍵のファイルが変わらない"; else ng "鍵のファイルが変わった"; fi
    if grep -q '^#* *GitHub CLI の apt の署名鍵を置き直す$' "$DOTPATH/docs/troubleshooting.md"; then
        ok "docs/troubleshooting.md に、案内した見出しがある"
    else
        ng "docs/troubleshooting.md に、案内した見出しが無い"
    fi

    # 本体は、環境変数で鍵のファイルを変えられない
    run_doctor DOCTOR_GH_KEYRING="$keyring" -- --only platform --verbose
    reject_out "$keyring" "環境変数の鍵のファイルを読まない"

    printf '\0\x16\x21\x04\x7F\x38\xBB\xB5\x9D\x06\x4D\xBC\xB3\xD8\x4D\x72\x56\x12\xB3\x64\x62\x31\x33\x25\0' >> "$keyring"
    run_gh_keyring "$keyring"
    expect_rc 0 "いまの鍵がある"
    expect_out "^PASS|GitHub CLI の apt の署名鍵" "いまの鍵があれば PASS"
    if [ ! -e "$T_HOME/.gnupg" ]; then ok "~/.gnupg を作らない"; else ng "~/.gnupg を作った"; fi
    teardown
}

# main [UNIT...]: 引数があれば、その検査だけを実行する（T-40、T-41、doctor_time_test.sh が使う）。
# 時間の上限を確かめる unit20（T-20）と unit30（T-30）は、doctor_time_test.sh が単独で実行する
main() {
    local name
    if [ "$#" -gt 0 ]; then
        for name in "$@"; do "$name"; done
        return 0
    fi
    unit1
    unit2
    unit3
    unit4
    unit5
    unit6
    unit7
    unit8
    unit9
    unit10
    unit11
    unit12
    unit13
    unit14
    unit15
    unit16
    unit17
    unit18
    unit19
    unit21
    unit22
    unit23
    unit24
    unit25
    unit26
    unit27
    unit28
    unit29
    unit31
    unit32
    unit33
    unit34
    unit35
    unit36
    unit37
    unit38
    unit39
    unit40
    unit41
    unit42
    unit43
    unit44
    unit45
    unit46
    unit47
    unit48
    unit49

    if [ "$ERR" -eq 0 ]; then
        e_success "すべての doctor テストが成功しました"
    else
        e_failure "一部の doctor テストが失敗しました"
    fi
}

main "$@"
exit "$ERR"
