#!/bin/bash
# 冪等性と起動の統合テストの本体。使い捨てのコンテナの中だけで実行する。
# 設計: docs/design/03c-integration-tests.md 3.4 節
#
# コンテナの外で実行しないこと。sudo でパッケージを入れ、HOME を書き換える。
# イメージの中の目印（MARKER）が無ければ、何もせずに止まる。手元では make test-integration を使う。
#
# 使い方:
#   run.sh             段階 0 〜 11 を順に実行し、集計する（段階 12）
#   run.sh --stage N   段階 N だけを実行する（上の処理が、制限時間を付けて自分自身を呼ぶ）
#
# 段階 N の標準出力と標準エラーは WORK/stage-N.out と stage-N.err、結果は result-N に保存する。
# 結果は ok（成功）、fail（失敗）、skip（未実行）のどれかである。
#
# 段階の関数は、名前を組み立てて呼ぶ。ShellCheck には呼び出しが見えない
# shellcheck disable=SC2329

set -u

INT_USER="tester"
INT_HOME="/home/tester"
INT_REPO="$INT_HOME/.dotfiles"
WORK="/tmp/integration"
MARKER="/etc/dotfiles-integration"
OS_RELEASE="/etc/os-release"
# make init が HOME の外に直接書くファイル（etc/init/linux/10_install.sh）
SYSTEM_FILES=(
    /etc/apt/sources.list.d/github-cli.list
    /usr/share/keyrings/githubcli-archive-keyring.gpg
)
# コンテナに渡っていてはいけない環境変数
FORBIDDEN_ENV="GITHUB_TOKEN GH_TOKEN GITHUB_API_TOKEN MISE_GITHUB_TOKEN
    HTTP_PROXY HTTPS_PROXY ALL_PROXY FTP_PROXY NO_PROXY
    http_proxy https_proxy all_proxy ftp_proxy no_proxy"
# check_zsh.zsh が最後に出す目印
ZSH_MARK="integration: check_zsh.zsh finished"

HERE="$(unset CDPATH; cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)" || exit 1
SELF="$HERE/run.sh"
STAGES="0 1 2 3 4 5 6 7 8 9 10 11"
POLL=1              # 段階の出力を画面に流す間隔（秒）
SUMMARY_LINES=25    # 要約に出す、失敗した段階の出力の行数（標準出力と標準エラーのそれぞれ）
SUMMARY_DIFFS=60    # 要約に出す、状態の差の行数

stage_title() {
    case "$1" in
        0) echo "前提の確認" ;;
        1) echo "make deploy && make init（1 回目）" ;;
        2) echo "状態の一覧 A を作る" ;;
        3) echo "make deploy && make init（2 回目）" ;;
        4) echo "状態の一覧 B を作り、A と比べる" ;;
        5) echo "mise のツールの確認" ;;
        6) echo "zsh の初回の起動" ;;
        7) echo "zsh の起動の確認" ;;
        8) echo "zsh の中の make doctor" ;;
        9) echo "Neovim の初回の起動" ;;
        10) echo "Neovim の起動の確認" ;;
        11) echo "起動のあとのリポジトリを、B と比べる" ;;
    esac
}

# stage_limit N: 制限時間（秒）。変えたら、合計とイメージのビルドの時間が、ワークフロー（integration.yml）の
# timeout-minutes に収まるかを確かめる。計算は、設計書の 11 章にある
stage_limit() {
    case "$1" in
        1) echo 1500 ;;
        3|9) echo 300 ;;
        6) echo 600 ;;
        2|4|8|11) echo 120 ;;
        *) echo 60 ;;
    esac
}

result() { cat "$WORK/result-$1" 2>/dev/null; }

# --- 段階 -----------------------------------------------------------------------

stage_0() {
    local bad=0 name owned
    problem() { echo "前提を満たしていません: $1"; bad=1; }
    [ "$(id -u)" -ne 0 ] || problem "root で実行しています"
    [ "$(id -un)" = "$INT_USER" ] || problem "利用者が $INT_USER ではありません"
    [ "${HOME:-}" = "$INT_HOME" ] || problem "HOME が $INT_HOME ではありません"
    [ -O "$INT_HOME" ] || problem "$INT_HOME が無いか、所有者が違います"
    if [ ! -d "$INT_REPO" ]; then
        problem "$INT_REPO がありません"
    elif ! owned="$(find "$INT_REPO" ! -uid "$EUID")" || [ -n "$owned" ]; then
        problem "$INT_REPO の中に、所有者の違うものがあります"
    fi
    sudo -n true || problem "パスワードなしの sudo を使えません"
    [ "$(. "$OS_RELEASE" && echo "${ID:-} ${VERSION_ID:-}")" = "ubuntu 24.04" ] || problem "Ubuntu 24.04 ではありません"
    # 渡っていないことを確かめるので、先に消さない。値は出さない
    for name in $FORBIDDEN_ENV; do
        [ -z "${!name+set}" ] || problem "環境変数 $name が設定されています"
    done
    # zsh は疑似端末の中で起動する
    python3 -I "$HERE/pty_run.py" "$WORK/tty-0" sh -c ': < /dev/tty' || problem "疑似端末を使えません"
    [ "$bad" -eq 0 ] || return 1
    # lazy-lock.json が変わったときに、違いを出すための写し。HOME とリポジトリの外に置く
    if ! mkdir "$WORK/original" || ! cp -a "$INT_REPO/." "$WORK/original/"; then
        echo "リポジトリの写しを作れません"
        return 1
    fi
    echo "前提はすべて満たされています"
}

# setup: 環境変数は、コンテナの開始時のまま変えない。PATH に ~/.local/bin も足さない
setup() { cd "$INT_REPO" && make deploy && make init; }

snapshot() {
    local file args=()
    for file in "${SYSTEM_FILES[@]}"; do args+=(--file "$file"); done
    python3 -I "$HERE/snapshot.py" create --home "$INT_HOME" --repo "$INT_REPO" "${args[@]}" \
        --output "$WORK/$1.json"
}

# compare N ARGS... A B: 比べた結果を、段階 N の差として保存し、表示する。
# lazy-lock.json の内容が変わっていれば、変わったプラグインの名前と commit も出す
compare() {
    local file="$WORK/diff-$1" changes="$WORK/lock-diff-$1" rc=0; shift
    python3 -I "$HERE/snapshot.py" compare "$@" > "$file" || rc=$?
    cat "$file"
    [ "$rc" -eq 1 ] || return "$rc"
    python3 -I "$HERE/snapshot.py" lock-diff --original "$WORK/original" --current "$INT_REPO" \
        "${@:$#-1}" > "$changes" || echo "lazy-lock.json の違いを調べられません"
    if [ -s "$changes" ]; then
        printf '\nlazy-lock.json の、実行の前との違い:\n'
        cat "$changes"
    else
        rm -f "$changes"
    fi
    return 1
}

stage_1() { setup; }
stage_2() { snapshot A; }
stage_3() { setup; }

stage_4() {
    # A が無いときも、段階 11 と診断のために B は作る
    snapshot B || return 1
    if [ ! -f "$WORK/A.json" ]; then
        echo "一覧 A が無いため、比べられません"
        return 1
    fi
    compare 4 --exclude "$HERE/exclude.txt" "$WORK/A.json" "$WORK/B.json" || return 1
    if [ "$(result 3)" != ok ]; then
        echo "段階 3 が成功していないため、この比較は成功にしません"
        return 1
    fi
}

# make init は、mise のツールの導入に失敗しても続ける。導入の失敗を、ここで見つける
stage_5() {
    local file tools tool missing="" count=0
    PATH="$HOME/.local/bin:$PATH"
    . "$INT_REPO/etc/lib/mise.sh"
    cd "$HOME" || return 1
    for file in "$INT_REPO/.config/mise/config.toml" "$INT_REPO/etc/init/linux/mise-tools.toml"; do
        tools="$(mise_config_tools "$file")"
        if [ -z "$tools" ]; then
            echo "ツールの一覧を読めません: $file"
            return 1
        fi
        for tool in $tools; do
            count=$((count + 1))
            mise where "$tool" || missing="$missing $tool"
        done
    done
    if [ -n "$missing" ]; then
        echo "導入されていないツールがあります:$missing"
        echo "導入の出力は、段階 1 と 3 にあります。そのうち、回数の制限のメッセージ:"
        cat "$WORK"/stage-[13].out "$WORK"/stage-[13].err 2>/dev/null | grep -i 'rate limit' | tail -n 5
        return 1
    fi
    echo "設定にある $count 件のツールは、すべて導入されています"
}

# run_zsh N ARGS...: 段階 N の zsh を、疑似端末の中で、最小限の環境変数で起動する。
# 利用者がふだん使うのは、端末のある zsh だからである（設計 3.7 節）。
# 標準出力と標準エラーは端末につながないので、これまでどおりに受け取れる。
# mise のディレクトリを PATH に足さない。zsh の設定が PATH を整えることが、確認の対象だからである
run_zsh() {
    local log="$WORK/tty-$1"; shift
    zsh_session "$log" "$@"
}

# run_zsh_without_terminal ARGS...: 同じ環境変数の zsh を、制御端末の無いセッションで起動する
run_zsh_without_terminal() { zsh_session --no-terminal "$@"; }

# zsh_session LOG|--no-terminal ARGS...
zsh_session() {
    local mode="$1" rc=0; shift
    python3 -I "$HERE/pty_run.py" "$mode" \
        env -i HOME="$HOME" USER="$INT_USER" TERM=xterm-256color LANG=C.UTF-8 PATH="$PATH" \
        zsh "$@" || rc=$?
    return "$rc"
}

# show_terminal N: 段階 N の zsh が、端末に直接書いたものを示す。判定には使わない
show_terminal() {
    [ -s "$WORK/tty-$1" ] || return 0
    echo "zsh の端末に、次の出力があります（末尾だけ。判定には使いません）:"
    excerpt "$SUMMARY_LINES" "$WORK/tty-$1" | env LC_ALL=C tr -d '\000-\010\013-\037\177'
}

stage_6() {
    local rc=0 plugins bad=0
    cd "$HOME" || return 1
    run_zsh 6 -i -c exit || rc=$?
    show_terminal 6
    if [ "$rc" -ne 0 ]; then
        echo "zsh の終了コードが $rc です"
        return 1
    fi
    # プラグインの一覧と配置の決まりは、make doctor の確認を使う。警告もスキップも失敗にする
    # あわせて、すべてが、固定の記録（.zsh/zinit.lock）のコミットで取り出されたことを確かめる
    . "$INT_REPO/etc/lib/zinit.sh"
    . "$INT_REPO/etc/doctor/checks/40_zsh.sh"
    DOC_NL=$'\n'
    doc_data_home() { echo "$HOME/.local/share"; }
    doc_pass() { echo "確認しました: $*"; }
    doc_warn() { echo "足りません: $*"; bad=1; }
    doc_fail() { echo "正しくありません: $*"; bad=1; }
    doc_skip() { echo "確認できません: $*"; bad=1; }
    plugins="$(zinit_plugins "$INT_REPO/.zsh/60_zinit.zsh")"
    if [ -z "$plugins" ]; then
        echo "zinit のプラグインの一覧を読めません"
        return 1
    fi
    DOTPATH="$INT_REPO"
    zsh_plugins
    zsh_zinit_lock
    return "$bad"
}

stage_7() {
    local bad=0
    cd "$HOME" || return 1
    echo "端末のある起動:"
    check_zsh_start zsh run_zsh 7 || bad=1
    show_terminal 7
    echo "端末の無い起動:"
    check_zsh_start zsh-without-terminal run_zsh_without_terminal || bad=1
    return "$bad"
}

# check_zsh_start NAME COMMAND...: COMMAND で zsh を起動して check_zsh.zsh を実行し、結果を判定する。
# 出力は WORK/NAME.out と NAME.err に保存する
check_zsh_start() {
    local out="$WORK/$1.out" err="$WORK/$1.err" rc=0 bad=0; shift
    "$@" -i -c "source '$HERE/check_zsh.zsh'" > "$out" 2> "$err" || rc=$?
    cat "$out"
    if [ "$rc" -ne 0 ]; then
        echo "zsh の終了コードが $rc です"
        bad=1
    fi
    if [ -s "$err" ]; then
        echo "zsh の標準エラーに、次の出力があります（$(wc -c < "$err" | tr -d ' ') バイト）:"
        cat -v "$err"
        echo ""
        bad=1
    fi
    if ! grep -qxF "$ZSH_MARK" "$out"; then
        echo "check_zsh.zsh が、最後まで実行されていません"
        bad=1
    fi
    return "$bad"
}

stage_8() {
    local rc=0
    cd "$HOME" || return 1
    # zsh が途中で終わっても成功にならないよう、前後に目印を出す
    run_zsh 8 -i -c "print -r -- 'doctor-begin'; command make -C '$INT_REPO' doctor; rc=\$?; print -r -- \"doctor-end \$rc\"; exit \$rc" \
        > "$WORK/doctor.out" || rc=$?
    cat "$WORK/doctor.out"
    show_terminal 8
    if [ "$rc" -ne 0 ]; then
        echo "zsh の中の make doctor の終了コードが $rc です"
        return 1
    fi
    if ! grep -qxF "doctor-begin" "$WORK/doctor.out" || ! grep -qxF "doctor-end 0" "$WORK/doctor.out"; then
        echo "make doctor が、最後まで実行されていません"
        return 1
    fi
}

run_nvim() {
    cd "$HOME" || return 1
    PATH="$HOME/.local/bin:$PATH" mise exec -- nvim "$@" < /dev/null
}

# lock_commits FILE: lazy-lock.json のプラグイン名と commit を、1 行に 1 件ずつ出力する
lock_commits() {
    sed -n 's/^[[:space:]]*"\([^"]*\)":[[:space:]]*{.*"commit":[[:space:]]*"\([0-9a-f]\{40\}\)".*/\1 \2/p' "$1"
}

# plugin_problem DIR COMMIT: DIR のプラグインが、COMMIT を取り出した状態でなければ、理由を出す
plugin_problem() {
    local head missing
    if [ ! -d "$1" ]; then
        echo "プラグインがありません"
        return 0
    fi
    # DIR が Git のリポジトリでないときに、親のディレクトリのリポジトリを使わせない
    head="$(git --git-dir="$1/.git" rev-parse HEAD 2>/dev/null)" || head=""
    if [ "$head" != "$2" ]; then
        echo "プラグインの版が、lazy-lock.json と違います（${head:-読めません}）"
    elif ! missing="$(git --git-dir="$1/.git" --work-tree="$1" diff-index --diff-filter=D --name-only HEAD)" \
        || [ -n "$missing" ]; then
        echo "取り出されていないファイルがあります"
    fi
}

stage_9() {
    local names commits name commit problem rc=0 bad=0
    local lazy="$HOME/.local/share/nvim/lazy" file="$WORK/nvim-restored"
    if [ -e "$file" ]; then
        echo "取得の結果のファイルが、起動の前からあります"
        return 1
    fi
    . "$INT_REPO/etc/lib/vital.sh"
    . "$INT_REPO/etc/doctor/checks/70_nvim.sh"
    # lazy.nvim は、導入の結果に応じて lazy-lock.json を書き直すことがあるので、起動の前に読む
    names="$(nvim_lock_plugins "$INT_REPO/nvim/lazy-lock.json")"
    if [ -z "$names" ]; then
        echo "lazy-lock.json のプラグインの一覧を読めません"
        return 1
    fi
    commits="$(lock_commits "$INT_REPO/nvim/lazy-lock.json")"
    if [ "$(cut -d ' ' -f 1 <<< "$commits" | env LC_ALL=C sort)" != "$(env LC_ALL=C sort <<< "$names")" ]; then
        echo "lazy-lock.json の commit を読めないプラグインがあります"
        return 1
    fi
    # 最後の cquit は、スクリプトを読み込めなかったときに、終わらずに残ることを防ぐ
    run_nvim --headless --cmd "let g:integration_result = \"$file\"" \
        -c "lua dofile(\"$HERE/restore_nvim.lua\")" -c "cquit 1" || rc=$?
    echo ""
    if [ "$rc" -ne 0 ]; then
        echo "Neovim の終了コードが $rc です"
        bad=1
    fi
    if [ ! -f "$file" ]; then
        echo "Lazy! restore が、最後まで実行されていません"
        bad=1
    fi
    if [ ! -f "$lazy/lazy.nvim/lua/lazy/init.lua" ]; then
        echo "lazy.nvim の本体がありません"
        bad=1
    fi
    while read -r name commit; do
        problem="$(plugin_problem "$lazy/$name" "$commit")"
        if [ -n "$problem" ]; then
            echo "$name: $problem"
            bad=1
        fi
        if [ -e "$lazy/$name.cloning" ]; then
            echo "プラグインの取得が終わっていません: $name"
            bad=1
        fi
    done <<< "$commits"
    [ "$bad" -eq 0 ] || return 1
    echo "lazy-lock.json にある $(grep -c . <<< "$names") 件のプラグインは、すべて、固定された版で取得されています"
}

stage_10() {
    local rc=0 file="$WORK/nvim-result"
    if [ -e "$file" ]; then
        echo "確認の結果のファイルが、起動の前からあります"
        return 1
    fi
    # 設定を読み込む前に実行して、エラーの通知を初めから記録する
    run_nvim --headless --cmd "let g:integration_result = \"$file\"" \
        --cmd "let g:integration_script = \"$HERE/check_nvim.lua\"" \
        --cmd "lua dofile(vim.g.integration_script)" || rc=$?
    echo ""
    if [ "$rc" -ne 0 ]; then
        echo "Neovim の終了コードが $rc です"
        return 1
    fi
    if [ ! -f "$file" ]; then
        echo "check_nvim.lua が、最後まで実行されていません"
        return 1
    fi
    echo "Neovim は、設定を読み込み、エラーを出さずに起動しました"
}

stage_11() {
    snapshot C || return 1
    compare 11 --only repo "$WORK/B.json" "$WORK/C.json"
}

# --- 実行と集計 -------------------------------------------------------------------

# skip_reason N: 段階 N を実行できない理由。実行できるなら、何も出さない
skip_reason() {
    local base
    for base in 0 1; do
        if [ "$1" -gt "$base" ] && [ "$(result "$base")" != ok ]; then
            echo "段階 $base が成功していないため、中止しました"
            return 0
        fi
    done
    if [ "$1" -eq 8 ] && [ "$(result 7)" != ok ]; then
        echo "段階 7 が成功していないため"
    elif [ "$1" -eq 11 ] && [ ! -f "$WORK/B.json" ]; then
        echo "一覧 B が無いため"
    fi
}

# stage_process N: 段階 N を、制限時間を付けた別のプロセスで実行する
stage_process() {
    timeout --kill-after=10 "$(stage_limit "$1")" bash "$SELF" --stage "$1"
}

# flush FILE POS: FILE の POS バイト目より後を出力し、新しい位置を FLUSHED に入れる
FLUSHED=0
flush() {
    local size
    size="$(wc -c < "$1")"
    FLUSHED=$((size))
    [ "$FLUSHED" -gt "$2" ] || return 0
    tail -c "+$(($2 + 1))" "$1" | head -c "$((FLUSHED - $2))"
}

# run_stage N: 段階 N を実行し、出力を画面に流しながら保存し、結果を記録する。
# パイプを使わないのは、段階が残したプロセスがパイプを閉じるまで待つのを避けるためである
run_stage() {
    local n="$1" out="$WORK/stage-$1.out" err="$WORK/stage-$1.err" pid rc=0 pos_out=0 pos_err=0
    local begin="$SECONDS" running=1
    printf '\n==> 段階 %s: %s\n' "$n" "$(stage_title "$n")"
    # 表示の処理が先に動いても読めるよう、段階を始める前に作る
    : > "$out"
    : > "$err"
    stage_process "$n" > "$out" 2> "$err" < /dev/null &
    pid=$!
    while [ "$running" -eq 1 ]; do
        kill -0 "$pid" 2>/dev/null || running=0
        flush "$out" "$pos_out"; pos_out="$FLUSHED"
        flush "$err" "$pos_err"; pos_err="$FLUSHED"
        [ "$running" -eq 0 ] || sleep "$POLL"
    done
    wait "$pid" || rc=$?
    echo $((SECONDS - begin)) > "$WORK/seconds-$n"
    if [ "$rc" -eq 0 ]; then
        echo ok > "$WORK/result-$n"
        return 0
    fi
    echo fail > "$WORK/result-$n"
    case "$rc" in
        124|137)
            echo "制限時間（$(stage_limit "$n") 秒）を超えました" > "$WORK/reason-$n"
            # 途中で止められた段階は、端末への出力を示せていない。答えを待っていたかどうかが分かる
            show_terminal "$n" | tee -a "$err"
            ;;
        *) echo "終了コード $rc" > "$WORK/reason-$n" ;;
    esac
    echo "段階 $n は失敗しました: $(cat "$WORK/reason-$n")"
}

run_all() {
    local n reason
    for n in $STAGES; do
        reason="$(skip_reason "$n")"
        if [ -n "$reason" ]; then
            echo skip > "$WORK/result-$n"
            echo "$reason" > "$WORK/reason-$n"
        else
            run_stage "$n"
        fi
    done
}

# excerpt LINES FILE: FILE の末尾を、貼り付けられる形にして出す。色の指定を除き、長い行を切る
excerpt() {
    local esc=$'\033' cr=$'\r' nl=$'\n'
    tr "$cr" "$nl" < "$2" | env LC_ALL=C sed "s/${esc}\[[0-9;?]*[A-Za-z]//g" | grep -v '^[[:space:]]*$' \
        | tail -n "$1" | env LC_ALL=C cut -c 1-300
}

# doctor_problems FILE: make doctor の出力から、FAIL と WARN の行と、その対処の行だけを出す。
# 記号は etc/doctor/lib.sh の doc_render のもの
doctor_problems() {
    awk '
        /^  (✗|!|\[FAIL\]|\[WARN\]) / { print; shown = 1; next }
        shown && /^      / { print; next }
        { shown = 0 }
    ' "$1"
}

# summarize: 段階 12。すべての段階が成功したときだけ 0 を返す
summarize() {
    local n label time passed=0 failed=0 skipped=0 total
    printf '\n========== 要約（失敗したときは、ここから最後までを貼り付けてください） ==========\n'
    for n in $STAGES; do
        time=""
        case "$(result "$n")" in
            ok) label="成功  "; passed=$((passed + 1)) ;;
            skip) label="未実行"; skipped=$((skipped + 1)) ;;
            *) label="失敗  "; failed=$((failed + 1)) ;;
        esac
        [ ! -f "$WORK/seconds-$n" ] || time="$(cat "$WORK/seconds-$n") 秒"
        [ ! -f "$WORK/reason-$n" ] || time="${time:+${time}、}$(cat "$WORK/reason-$n")"
        printf '%s 段階 %s: %s%s\n' "$label" "$n" "$(stage_title "$n")" "${time:+（${time}）}"
    done
    echo "成功 ${passed}、失敗 ${failed}、未実行 $skipped"
    for n in $STAGES; do
        [ "$(result "$n")" = fail ] || continue
        # HTTP 403 だけでは、回数の制限と判定しない
        if grep -qi 'rate limit' "$WORK/stage-$n.out" "$WORK/stage-$n.err"; then
            echo "回数の制限（rate limit）を示すメッセージが、段階 $n の出力にあります"
        fi
    done
    if [ "$(result 8)" = fail ] && [ -s "$WORK/doctor.out" ]; then
        printf '\n---------- make doctor の FAIL と WARN ----------\n'
        doctor_problems "$WORK/doctor.out" | head -n "$SUMMARY_DIFFS" | env LC_ALL=C cut -c 1-300
    fi
    for n in $STAGES; do
        [ "$(result "$n")" = fail ] || continue
        if [ -s "$WORK/diff-$n" ]; then
            printf '\n---------- 段階 %s の状態の差 ----------\n' "$n"
            head -n "$SUMMARY_DIFFS" "$WORK/diff-$n" | env LC_ALL=C cut -c 1-300
            total="$(grep -c '' "$WORK/diff-$n")"
            [ "$total" -le "$SUMMARY_DIFFS" ] || echo "（残りの $((total - SUMMARY_DIFFS)) 行は省略。全体は、段階 $n の出力にあります）"
        fi
        if [ -s "$WORK/lock-diff-$n" ]; then
            printf '\n---------- 段階 %s の lazy-lock.json の違い（実行の前から） ----------\n' "$n"
            head -n "$SUMMARY_DIFFS" "$WORK/lock-diff-$n" | env LC_ALL=C cut -c 1-300
            total="$(grep -c '' "$WORK/lock-diff-$n")"
            [ "$total" -le "$SUMMARY_DIFFS" ] || echo "（残りの $((total - SUMMARY_DIFFS)) 行は省略。続きは、段階 $n の出力にあります）"
        fi
        if [ -s "$WORK/stage-$n.err" ]; then
            printf '\n---------- 段階 %s の標準エラーの末尾 ----------\n' "$n"
            excerpt "$SUMMARY_LINES" "$WORK/stage-$n.err"
        fi
        # 状態の差は、上に先頭を出したので、同じものの末尾は出さない
        if [ -s "$WORK/stage-$n.out" ] && [ ! -s "$WORK/diff-$n" ]; then
            printf '\n---------- 段階 %s の標準出力の末尾 ----------\n' "$n"
            excerpt "$SUMMARY_LINES" "$WORK/stage-$n.out"
        fi
    done
    echo ""
    if [ "$failed" -eq 0 ] && [ "$skipped" -eq 0 ]; then
        echo "統合テストの結果: 成功"
        return 0
    fi
    echo "統合テストの結果: 失敗"
    return 1
}

main() {
    if [ ! -f "$MARKER" ]; then
        echo "error: コンテナの外では実行できません。make test-integration を使ってください" >&2
        exit 1
    fi
    if [ "$#" -eq 2 ] && [ "$1" = --stage ]; then
        case " $STAGES " in
            *" $2 "*) "stage_$2"; exit ;;
        esac
    fi
    if [ "$#" -ne 0 ]; then
        echo "error: 引数が正しくありません: $*" >&2
        exit 1
    fi
    # コンテナの最初のプロセスは、既定ではシグナルを無視する。中断できるようにする
    trap 'exit 130' INT
    trap 'exit 143' TERM
    # 前の結果を使わないよう、既にあれば止まる
    mkdir -m 0700 "$WORK" || exit 1
    run_all
    summarize
}

if [ "${BASH_SOURCE[0]}" = "$0" ]; then
    main "$@"
fi
