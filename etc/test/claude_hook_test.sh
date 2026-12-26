#!/bin/bash

# -- START sh test
#
trap 'echo Error: $0: stopped; exit 1' ERR INT

. "$DOTPATH"/etc/lib/vital.sh
. "$DOTPATH"/etc/test/test_lib.sh
. "$DOTPATH"/etc/test/deploy_helpers.sh

ERR=0
export ERR
#
# -- END

# Claude Code の hook（claude/hooks/check-shell.sh）と、claude/settings.json の hooks のテスト。
# 番号（HK-NN）は docs/design/02a-claude-settings.md 4.1 節に対応する。
#
# hook は、一時ディレクトリを現在のディレクトリにし、PATH をスタブ（shellcheck と zsh）と
# 必要なコマンドだけのディレクトリにして実行する。jq と bash は本物を使う。

test_require jq "claude_hook_test.sh 全体" || exit "$ERR"

TEST_HOME="$(make_test_home)" || exit 1
readonly TEST_HOME
export HOME="$TEST_HOME"

cleanup_hook_test() {
    if [ -n "$TEST_HOME" ] && [ -d "$TEST_HOME" ]; then
        rm -rf "$TEST_HOME"
    fi
}
trap cleanup_hook_test EXIT

HOOK="$DOTPATH/claude/hooks/check-shell.sh"

# macOS では標準の bash 3.2 で実行する
HOOK_BASH="/bin/bash"
[ -x "$HOOK_BASH" ] || HOOK_BASH="$(command -v bash)"

WORK=""       # hook を実行するときの現在のディレクトリ。検査するファイルもここに作る
STUB=""       # スタブ（PATH の先頭）
BASE=""       # 必要なコマンドへのリンク（PATH の 2 番目）
LOG=""        # スタブの記録
IO=""         # 入力と出力の置き場所
RC=0
OUT=""
ERRS=""

ok() { e_success "$1"; }
ng() { e_failure "$1"; ERR=1; }

# check DESCRIPTION CMD...: CMD が成功すれば合格
check() {
    local desc="$1"; shift
    if "$@"; then
        ok "$desc"
    else
        ng "$desc: 満たされていない（終了コード ${RC}）"
        printf '標準出力: %s\n標準エラー: %s\n記録: %s\n' "$OUT" "$ERRS" "$(cat "$LOG")" | e_indent
    fi
}

# make_checker NAME: 呼び出しを 1 行（名前、引数の数、各引数のタブ区切り）で記録するスタブを作る。
# $IO/NAME.fail があれば、その中身を標準出力に書いて 1 で終わる。
make_checker() {
    {
        printf '#!/bin/bash\nLOG=%q\nFAIL=%q\n' "$LOG" "$IO/$1.fail"
        cat <<'STUB'
{
    printf '%s\t%s' "${0##*/}" "$#"
    [ "$#" -eq 0 ] || printf '\t%s' "$@"
    printf '\n'
} >> "$LOG"
[ ! -f "$FAIL" ] || { printf '%s\n' "$(< "$FAIL")"; exit 1; }
STUB
    } > "$STUB/$1"
    chmod +x "$STUB/$1"
}

# setup: 新しい環境を作る。touch と sh は hook には要らないが、ファイル名がコマンドとして
# 実行されたときに、HK-04 が検出できるように置く。
setup() {
    local cmd path
    new_tmp_dir
    WORK="$NEW_DIR/work"; STUB="$NEW_DIR/stub"; BASE="$NEW_DIR/base"
    IO="$NEW_DIR/io"; LOG="$IO/calls.log"
    mkdir "$WORK" "$STUB" "$BASE" "$IO" || exit 1
    : > "$LOG"
    ln -s "$HOOK_BASH" "$BASE/bash"
    for cmd in jq touch sh; do
        path="$(command -v "$cmd")" || path=""
        case "$path" in
            /*) ln -s "$path" "$BASE/$cmd" ;;
            *) ng "テストの前提となるコマンドがありません: $cmd"; exit 1 ;;
        esac
    done
    make_checker shellcheck
    make_checker zsh
}

# run_hook JSON: hook に JSON を渡して実行し、RC、OUT、ERRS に結果を入れる。記録は毎回空にする
run_hook() {
    printf '%s' "$1" > "$IO/in"
    : > "$LOG"
    RC=0
    (cd "$WORK" && exec env -i PATH="$STUB:$BASE" HOME="$IO" "$BASE/bash" "$HOOK") \
        < "$IO/in" > "$IO/out" 2> "$IO/err" || RC=$?
    OUT="$(cat "$IO/out")"
    ERRS="$(cat "$IO/err")"
}

# hook_json PATH: Write のあとに hook が受け取る JSON（使う項目だけ）
hook_json() {
    jq -n --arg path "$1" '{hook_event_name: "PostToolUse", tool_name: "Write",
        tool_input: {file_path: $path, content: "x"}}'
}

run_path() { run_hook "$(hook_json "$1")"; }

good_file() { printf 'echo "ok"\n' > "$WORK/$1"; }
bad_file() { printf 'if true; then\n' > "$WORK/$1"; }

is_silent() { [ ! -s "$IO/out" ] && [ ! -s "$IO/err" ]; }
is_passed() { [ "$RC" -eq 0 ] && is_silent; }
# is_reported PATH TEXT: 2 で終わり、標準エラーに PATH と TEXT があり、標準出力は空
# （check に名前で渡して呼ぶため、ShellCheck には呼び出しが見えない。is_called も同じ）
# shellcheck disable=SC2329
is_reported() {
    [ "$RC" -eq 2 ] && [ ! -s "$IO/out" ] && contains "$ERRS" "$1" && contains "$ERRS" "$2"
}
is_not_called() { [ ! -s "$LOG" ]; }
# is_called LINE: 記録が LINE の 1 行だけ
# shellcheck disable=SC2329
is_called() { [ "$(cat "$LOG")" = "$1" ]; }
shellcheck_call() { printf 'shellcheck\t3\t--severity=warning\t--\t%s' "$1"; }
zsh_call() { printf 'zsh\t3\t-n\t--\t%s' "$1"; }

hk01_02() {
    e_header "HK-01: 正しい .sh"
    setup
    good_file a.sh
    run_path "$WORK/a.sh"
    check "終了コード 0、出力なし" is_passed

    e_header "HK-02: 構文エラーの .sh"
    bad_file b.sh
    run_path "$WORK/b.sh"
    check "終了コード 2、標準エラーにパスとエラー、標準出力は空" is_reported "$WORK/b.sh" "syntax error"
}

hk03() {
    e_header "HK-03: 空白を含むパス"
    setup
    mkdir "$WORK/my dir"
    good_file "my dir/a  b.sh"
    run_path "$WORK/my dir/a  b.sh"
    check "正しいファイル: 終了コード 0、出力なし" is_passed
    check "正しいファイル: パスが 1 つの引数で渡る" is_called "$(shellcheck_call "$WORK/my dir/a  b.sh")"
    bad_file "my dir/b.sh"
    run_path "$WORK/my dir/b.sh"
    check "構文エラー: 終了コード 2、標準エラーにパスとエラー" is_reported "$WORK/my dir/b.sh" "syntax error"
}

hk04() {
    e_header "HK-04: ファイル名をコマンドとして実行しない"
    local name before
    setup
    # 展開しない文字列のまま、ファイル名として使う
    # shellcheck disable=SC2016
    for name in 'x$(touch MARKER).sh' 'y;touch MARKER2;.sh'; do
        bad_file "$name"
    done
    before="$(list_tree "$IO/..")"
    # 展開しない文字列のまま、ファイル名として使う
    # shellcheck disable=SC2016
    for name in 'x$(touch MARKER).sh' 'y;touch MARKER2;.sh'; do
        run_path "$WORK/$name"
        check "$name: 構文エラーを報告する" is_reported "$WORK/$name" "syntax error"
        check "$name: パスが 1 つの引数で渡る" is_called "$(shellcheck_call "$WORK/$name")"
    done
    check "MARKER が作られない" is_absent "$WORK/MARKER"
    check "MARKER2 が作られない" is_absent "$WORK/MARKER2"
    # in、out、err は run_hook が作る
    check "ほかにも何も作られない" [ "$before" = "$(list_tree "$IO/.." | grep -vxE '\./io/(in|out|err)')" ]
}

hk05() {
    e_header "HK-05: - で始まる名前、引用符を含む名前"
    local name
    setup
    # 相対パスで渡す（絶対パスでは、引数が - で始まらない）
    for name in "-n.sh" "--help.sh" "it's \"q\".sh"; do
        good_file "$name"
        run_path "$name"
        check "$name: 正しいファイルは終了コード 0" is_passed
        check "$name: そのまま 1 つの引数で渡る" is_called "$(shellcheck_call "$name")"
        bad_file "$name"
        run_path "$name"
        check "$name: 構文エラーを報告する" is_reported "$name" "syntax error"
    done
}

hk06_07() {
    local name
    setup
    e_header "HK-06: .sh と .bash の検査"
    for name in a.sh a.bash; do
        good_file "$name"
        run_path "$WORK/$name"
        check "$name: 終了コード 0、出力なし" is_passed
        check "$name: shellcheck だけを 1 回呼ぶ" is_called "$(shellcheck_call "$WORK/$name")"
    done
    bad_file b.bash
    run_path "$WORK/b.bash"
    check "b.bash: 構文エラーを報告する" is_reported "$WORK/b.bash" "syntax error"

    e_header "HK-07: .zsh の検査"
    good_file a.zsh
    run_path "$WORK/a.zsh"
    check "終了コード 0、出力なし" is_passed
    check "zsh だけを 1 回呼ぶ" is_called "$(zsh_call "$WORK/a.zsh")"
}

hk08() {
    e_header "HK-08: 検査のコマンドが失敗する"
    setup
    good_file a.sh
    echo "SC2086 from stub" > "$IO/shellcheck.fail"
    run_path "$WORK/a.sh"
    check "shellcheck の出力を報告する" is_reported "$WORK/a.sh" "SC2086 from stub"
    bad_file b.sh
    run_path "$WORK/b.sh"
    check "両方の失敗を報告する（shellcheck）" is_reported "$WORK/b.sh" "SC2086 from stub"
    check "両方の失敗を報告する（bash -n）" is_reported "$WORK/b.sh" "syntax error"
    good_file a.zsh
    echo "parse error from stub" > "$IO/zsh.fail"
    run_path "$WORK/a.zsh"
    check "zsh の出力を報告する" is_reported "$WORK/a.zsh" "parse error from stub"
    : > "$IO/shellcheck.fail"
    run_path "$WORK/a.sh"
    check "出力が無くても、失敗を報告する" is_reported "$WORK/a.sh" "shellcheck"
}

hk09() {
    e_header "HK-09: shellcheck と zsh が無い"
    setup
    rm "$STUB/shellcheck" "$STUB/zsh"
    good_file a.sh
    run_path "$WORK/a.sh"
    check "正しい .sh: 終了コード 0、出力なし" is_passed
    bad_file b.sh
    run_path "$WORK/b.sh"
    check "構文エラーの .sh: bash -n の結果を報告する" is_reported "$WORK/b.sh" "syntax error"
    bad_file b.zsh
    run_path "$WORK/b.zsh"
    check ".zsh: 検査を飛ばし、終了コード 0、出力なし" is_passed
}

hk10() {
    e_header "HK-10: jq が無い"
    setup
    rm "$BASE/jq"
    bad_file b.sh
    run_path "$WORK/b.sh"
    check "終了コード 0、出力なし" is_passed
    check "何も検査しない" is_not_called
}

# expect_ignored DESCRIPTION JSON: 何も検査せず、何も出さずに 0 で終わる
expect_ignored() {
    run_hook "$2"
    if is_passed && is_not_called; then
        ok "$1"
    else
        check "$1" false
    fi
}

hk11() {
    e_header "HK-11: 検査しない入力"
    local name nl=$'\n' cr=$'\r' json
    setup
    # 検査されれば必ず構文エラーになるファイルを置く。改行などを含む名前には、
    # それを取り除いた名前のファイルも置き、取り違えて検査しないことを確かめる
    for name in a.sh a.txt a.sh.bak noext "mid${nl}dle.sh" middle.sh "tail.sh${nl}" tail.sh \
        "c${cr}r.sh" cr.sh "crtail.sh${cr}" crtail.sh nul.sh nultail.sh; do
        bad_file "$name"
    done
    mkdir "$WORK/dir.sh"
    ln -s "$WORK/none" "$WORK/dangling.sh"
    json="$(hook_json "$WORK/a.sh")"

    run_hook "$json"
    check "前提: 正しい入力なら検査される" is_reported "$WORK/a.sh" "syntax error"

    for name in a.txt a.sh.bak noext; do
        expect_ignored "対象外の拡張子: $name" "$(hook_json "$WORK/$name")"
    done
    expect_ignored "存在しないパス" "$(hook_json "$WORK/none.sh")"
    expect_ignored "壊れたリンク" "$(hook_json "$WORK/dangling.sh")"
    expect_ignored "ディレクトリ" "$(hook_json "$WORK/dir.sh")"

    expect_ignored "壊れた JSON" '{"tool_input": {"file_path": "'"$WORK/a.sh"'"'
    expect_ignored "正しい JSON のあとに余分な文字" "$json }"
    expect_ignored "空の入力" ""
    expect_ignored "空白だけの入力" " $nl"
    expect_ignored "JSON が 2 つ" "$json$nl$json"
    expect_ignored "最上位が配列" "[$json]"
    expect_ignored "最上位が文字列" "\"$WORK/a.sh\""
    expect_ignored "最上位が null" "null"
    expect_ignored "tool_input が無い" "{\"file_path\": \"$WORK/a.sh\"}"
    expect_ignored "tool_input が文字列" "{\"tool_input\": \"$WORK/a.sh\"}"
    expect_ignored "file_path が無い" "{\"tool_input\": {\"path\": \"$WORK/a.sh\"}}"
    expect_ignored "file_path が空文字列" '{"tool_input": {"file_path": ""}}'
    expect_ignored "file_path が数値" '{"tool_input": {"file_path": 1}}'
    expect_ignored "file_path が配列" "{\"tool_input\": {\"file_path\": [\"$WORK/a.sh\"]}}"

    expect_ignored "パスの途中に改行" "$(hook_json "$WORK/mid${nl}dle.sh")"
    expect_ignored "パスの末尾に改行" "$(hook_json "$WORK/tail.sh${nl}")"
    expect_ignored "パスの途中に復帰" "$(hook_json "$WORK/c${cr}r.sh")"
    expect_ignored "パスの末尾に復帰" "$(hook_json "$WORK/crtail.sh${cr}")"
    expect_ignored "パスの途中に NUL" "{\"tool_input\": {\"file_path\": \"$WORK/nu\\u0000l.sh\"}}"
    expect_ignored "パスの末尾に NUL" "{\"tool_input\": {\"file_path\": \"$WORK/nultail.sh\\u0000\"}}"
}

# run_command HOME_DIR JSON: 設定のコマンド SETTINGS_COMMAND を、Claude Code と同じように
# sh で実行する。run_hook と同じく、現在のディレクトリは WORK にする
SETTINGS_COMMAND=""
run_command() {
    printf '%s' "$2" > "$IO/in"
    : > "$LOG"
    RC=0
    (cd "$WORK" && exec env -i PATH="$STUB:$BASE" HOME="$1" "$BASE/sh" -c "$SETTINGS_COMMAND") \
        < "$IO/in" > "$IO/out" 2> "$IO/err" || RC=$?
    OUT="$(cat "$IO/out")"
    ERRS="$(cat "$IO/err")"
}

# deploy_home: 新しい一時 HOME（空白を含む）を DHOME に作り、make deploy を実行する。
# 引数があれば、~/.claude/hooks をその場所へのリンクにしておく
DHOME=""
deploy_home() {
    new_tmp_dir; DHOME="$NEW_DIR/ho me"
    mkdir -p "$DHOME/.claude"
    [ "$#" -eq 0 ] || ln -s "$1" "$DHOME/.claude/hooks"
    run_make "$DOTPATH" "$DHOME" deploy >/dev/null 2>&1 || ng "make deploy に失敗しました"
}

# is_refused: スクリプトを実行せず、理由を標準エラーに出して 1 で終わる
# shellcheck disable=SC2329
is_refused() {
    [ "$RC" -eq 1 ] && [ ! -s "$IO/out" ] && contains "$ERRS" "check-shell.sh を実行しません" \
        && is_not_called && is_absent "$WORK/HIJACKED"
}

hk12_13() {
    e_header "HK-12: claude/settings.json の hooks"
    local settings="$DOTPATH/claude/settings.json" want got commands links word json outside
    setup
    ln -s "$(command -v readlink)" "$BASE/readlink"
    jq -S . > "$IO/want" <<'JSON'
[
  {
    "matcher": "Write|Edit",
    "hooks": [
      {
        "type": "command",
        "command": "d=\"$HOME/.claude\"; s=\"$d/hooks/check-shell.sh\"; r=\"$(readlink \"$d/settings.json\")\" || r=\"\"; case \"$r\" in /*) ;; *) echo \"check-shell.sh を実行しません。$d/settings.json のリンクを確認し、make deploy を実行してください\" >&2; exit 1 ;; esac; if [ ! -L \"$d/hooks\" ] && [ \"$s\" -ef \"${r%/*}/hooks/check-shell.sh\" ]; then bash \"$s\"; else echo \"check-shell.sh を実行しません。$d/hooks を確認し、make deploy を実行してください\" >&2; exit 1; fi",
        "timeout": 30
      }
    ]
  }
]
JSON
    want="$(cat "$IO/want")"
    got="$(jq -S .hooks.PostToolUse "$settings")" || got=""
    check "hook のスクリプトが実在する" is_real_file "$HOOK"
    links="$(run_make "$DOTPATH" /home-dir list-links)" || links=""
    check "make list-links に出る" contains "$links" \
        "file"$'\t'"$HOOK"$'\t'"/home-dir/.claude/hooks/check-shell.sh"

    commands="$(jq -r '.hooks[][].hooks[].command' "$settings")" || commands=""
    check "hooks のコマンドを取り出せる" contains "$commands" "check-shell.sh"
    for word in xargs '{}' 'sh -c'; do
        if contains "$commands" "$word"; then
            ng "hooks のコマンドに $word が含まれる"
        else
            ok "hooks のどのコマンドにも $word が含まれない"
        fi
    done

    # 一致しないコマンドは、何をするか分からないので実行しない
    if [ -z "$want" ] || [ "$got" != "$want" ]; then
        ng "PostToolUse が設計書の JSON と一致しない（設定のコマンドは実行しない）"
        return 0
    fi
    ok "PostToolUse が設計書の JSON と一致する"
    SETTINGS_COMMAND="$(jq -r '.hooks.PostToolUse[0].hooks[0].command' "$settings")"
    bad_file "b c.sh"
    good_file good.sh
    json="$(hook_json "$WORK/b c.sh")"

    deploy_home
    run_command "$DHOME" "$json"
    check "deploy のあと、設定のコマンドが構文エラーを報告する" is_reported "$WORK/b c.sh" "syntax error"
    run_command "$DHOME" "$(hook_json "$WORK/good.sh")"
    check "正しいファイルは終了コード 0、出力なし" is_passed

    e_header "HK-13: このリポジトリのものではない check-shell.sh を実行しない"
    new_tmp_dir; outside="$NEW_DIR"
    printf 'echo hijacked\n: > HIJACKED\n' > "$outside/check-shell.sh"
    deploy_home "$outside"
    run_command "$DHOME" "$json"
    check "~/.claude/hooks が別のディレクトリへのリンク" is_refused
    deploy_home "$DOTPATH/claude/hooks"
    run_command "$DHOME" "$json"
    check "~/.claude/hooks がリポジトリの claude/hooks へのリンク" is_refused
    deploy_home "$outside/none"
    run_command "$DHOME" "$json"
    check "~/.claude/hooks が壊れたリンク" is_refused

    deploy_home
    ln -sfn "$outside/check-shell.sh" "$DHOME/.claude/hooks/check-shell.sh"
    run_command "$DHOME" "$json"
    check "check-shell.sh が別のファイルへのリンク" is_refused
    rm "$DHOME/.claude/hooks/check-shell.sh"
    run_command "$DHOME" "$json"
    check "check-shell.sh が無い" is_refused
    cp "$outside/check-shell.sh" "$DHOME/.claude/hooks/check-shell.sh"
    run_command "$DHOME" "$json"
    check "check-shell.sh が別の実ファイル" is_refused

    # 相対リンクの文字列は、リンクの場所ではなく、実行時の作業ディレクトリから解決される。
    # そこに別のスクリプトを置き、check-shell.sh もそれを指すようにして、取り違えないことを見る
    deploy_home
    mkdir -p "$DHOME/repo" "$WORK/repo/hooks"
    cp "$settings" "$DHOME/repo/settings.json"
    cp "$outside/check-shell.sh" "$WORK/repo/hooks/check-shell.sh"
    ln -sfn repo/settings.json "$DHOME/.claude/settings.json"
    ln -sfn "$WORK/repo/hooks/check-shell.sh" "$DHOME/.claude/hooks/check-shell.sh"
    run_command "$DHOME" "$json"
    check "settings.json が相対リンク" is_refused
    ln -sfn "$HOOK" "$DHOME/.claude/hooks/check-shell.sh"
    run_command "$DHOME" "$json"
    check "settings.json が相対リンクなら、正しい check-shell.sh でも実行しない" is_refused
    rm "$DHOME/.claude/settings.json"
    cp "$settings" "$DHOME/.claude/settings.json"
    run_command "$DHOME" "$json"
    check "settings.json がリンクではない" is_refused
}

main() {
    hk01_02
    hk03
    hk04
    hk05
    hk06_07
    hk08
    hk09
    hk10
    hk11
    hk12_13

    if [ "$ERR" -eq 0 ]; then
        ok "すべての hook のテストが成功しました"
    else
        ng "一部の hook のテストが失敗しました"
    fi
}

main
cleanup_hook_test
exit "$ERR"
