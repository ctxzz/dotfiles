#!/bin/bash
# 単独で実行する: 起動の時間を計るため
# zsh に渡す文字列は、bash に展開させない
# 検査の関数は、名前で間接的に呼ぶ
# shellcheck disable=SC2016,SC2317,SC2329

# -- START sh test
#
trap 'echo Error: $0: stopped; exit 1' ERR INT

# DOTPATHが未設定の場合はスクリプトのパスから推測
if [ -z "$DOTPATH" ]; then
    DOTPATH=$(unset CDPATH; cd "$(dirname "$0")"/../.. && pwd)
    export DOTPATH
fi

. "$DOTPATH"/etc/lib/vital.sh
. "$DOTPATH"/etc/test/test_lib.sh

ERR=0
export ERR
#
# -- END

# zsh の起動時間の計測（etc/bench/、make bench-zsh）のテスト。設計は docs/design/04-startup.md
# 使い捨ての HOME に、待つ時間の決まった代わりの設定を置いて計測する。実際の起動時間は、合否にしない。
# 時間の検査は、機械が遅くても失敗しない幅にする。下限は、sleep が必ず待つ時間である。上限は、その 10 倍の
# 2000 ms で、中央値で比べるので、起動のたびに 1.8 秒以上遅れない限り失敗しない。

BENCH="$DOTPATH/etc/bench/zsh_startup.sh"
PTY="$DOTPATH/etc/test/integration/pty_run.py"

# 名前に空白と $data を含め、パスがシェルに再解釈されないことも、すべての検査で確かめる
TMP="$(mktemp -d "${TMPDIR:-/tmp}/zsh_bench_test \$data.XXXXXX")" || exit 1
trap 'rm -rf "${TMP:?}"' EXIT
# zsh は、PATH のうち .. を含むディレクトリのコマンドを $commands に入れないので、実際のパスにする
TMP="$(unset CDPATH; cd -P "$TMP" && pwd -P)"
H="$TMP/home"
TOOLS=""   # 空でなければ、PATH の先頭に足す
ONLY=""    # 空でなければ、PATH をこれだけにする
RC=0

# check DESCRIPTION COMMAND...
check() {
    local desc="$1"; shift
    if "$@"; then
        e_success "$desc"
    else
        e_failure "$desc"
        ERR=1
    fi
}

is_equal() { [ "$1" = "$2" ] || { printf '期待: %s\n実際: %s\n' "$2" "$1" | e_indent; return 1; }; }
show_out() { cat "$TMP/out" "$TMP/err" | e_indent; }
rc_is() { [ "$RC" -eq "$1" ] || { echo "終了コード: $RC" | e_indent; show_out; return 1; }; }
has_out() { grep -qF -e "$1" "$TMP/out" || { echo "標準出力に無い: $1" | e_indent; show_out; return 1; }; }
no_out() { ! grep -qF -e "$1" "$TMP/out" "$TMP/err" || { echo "出力にある: $1" | e_indent; show_out; return 1; }; }
has_err() { grep -qF -e "$1" "$TMP/err" || { echo "標準エラーに無い: $1" | e_indent; show_out; return 1; }; }
missing() { [ ! -e "$1" ] || { echo "ある: $1" | e_indent; return 1; }; }
no_temp_files() { is_equal "$(ls -A "$TMP/tmp")" ""; }

# median LABEL: LABEL の行の中央値を、小数点より下を切り捨てて出力する。行が無ければ空
median() {
    env LC_ALL=C awk -v label="$1" 'index($0, "  " label " ") == 1 { sub(/^ *[^ ]+ +/, ""); print int($1) }' "$TMP/out"
}
median_between() {
    local value
    value="$(median "$1")"
    case "$value" in ""|*[!0-9]*) echo "中央値が無い: $1" | e_indent; show_out; return 1 ;; esac
    { [ "$value" -ge "$2" ] && [ "$value" -lt "$3" ]; } || { echo "中央値: $value ms" | e_indent; return 1; }
}

# new_home: 使い捨ての HOME を作り直す。zinit は、中身の無い代わりのものを導入済みにする。
# 起動のたびに、.zshenv は HOME/env に、.zshrc は HOME/rc に 1 行ずつ書く。rc の行は、TTY の有無である
new_home() {
    rm -rf "${H:?}" "${TMP:?}/tmp" "${TMP:?}/tools"
    mkdir "$H" "$H/.zsh" "$TMP/tmp" "$TMP/tools"
    mkdir -p "$H/.local/share/zinit/zinit.git"
    : > "$H/.local/share/zinit/zinit.git/zinit.zsh"
    # この環境の /etc/zsh/zshrc に、結果を左右させない
    printf '%s\n' 'unsetopt GLOBAL_RCS' 'print -r -- "${TMUX-none} ${VIMRUNTIME-none}" >> ~/env' > "$H/.zshenv"
    printf '%s\n' '[[ -n $TTY ]] && print terminal >> ~/rc || print none >> ~/rc' > "$H/.zshrc"
    TOOLS=""
    ONLY=""
}

# hide_python: python3 のほかの、計測に使うコマンドだけを PATH に置く。1 つ目のコマンドが、PATH の次のものを
# 呼ぶ包みのことがあるので、2 つ目のものも、次のディレクトリに置く
hide_python() {
    local cmd path
    mkdir "$TMP/tools/next"
    for cmd in awk bash cat date dirname env getconf mktemp perl ps rm setsid sed sh sleep sort sw_vers sysctl tail tr uname zsh; do
        while IFS= read -r path; do
            if [ ! -L "$TMP/tools/$cmd" ]; then
                ln -s "$path" "$TMP/tools/$cmd"
            elif [ ! -L "$TMP/tools/next/$cmd" ]; then
                ln -s "$path" "$TMP/tools/next/$cmd"
            fi
        # 使ったことのあるコマンドは、覚えた場所だけが返るので、先に忘れさせる
        done < <(hash -r; type -aP "$cmd")
    done
    ONLY="$TMP/tools:$TMP/tools/next"
}

# run_bench ARGS...: 使い捨ての HOME で計測する。先頭の NAME=VALUE は、環境変数として渡す
run_bench() {
    local vars=(HOME="$H" TMPDIR="$TMP/tmp" TERM=xterm-256color LANG=C)
    vars+=(PATH="${ONLY:-${TOOLS:+$TOOLS:}$PATH}")
    while :; do
        case "${1:-}" in [A-Z]*=*) vars+=("$1"); shift ;; *) break ;; esac
    done
    RC=0
    env -i "${vars[@]}" "$BASH" "$BENCH" "$@" > "$TMP/out" 2> "$TMP/err" < /dev/null || RC=$?
}

# fake_os NAME: uname -s が NAME を返すようにする。目標と比べる条件が、OS で決まるためである
fake_os() {
    TOOLS="$TMP/tools"
    printf '#!/bin/sh\ncase "$1" in -s) echo %s ;; *) exec %s "$@" ;; esac\n' "$1" "$(command -v uname)" > "$TOOLS/uname"
    chmod +x "$TOOLS/uname"
}

argument_checks() {
    e_header "ZB-01: 正しくない引数では、計測せずに、使い方を表示する"
    local args
    new_home
    for args in "--runs 0" "--runs abc" "--runs" "--runs 12345" "--warmup -1" "--warmup 0" "--target 08" "--target 1.5" "--bogus" "10"; do
        # 引数の並びなので、わざと分割する
        # shellcheck disable=SC2086
        run_bench $args
        check "「${args}」: 終了コードが 2" rc_is 2
        check "「${args}」: 使い方を表示する" has_err "使い方:"
    done
    run_bench ZSH_BENCH_TARGET_MS=fast
    check "環境変数の目標が正しくない: 終了コードが 2" rc_is 2
    check "zsh を起動していない" missing "$H/env"
    # 相対パスの先に設定があっても、受け付けない
    mkdir "$H/relative"
    cp "$H/.zshenv" "$H/.zshrc" "$H/relative/"
    for args in "" relative; do
        RC=0
        (cd "$H" && run_bench ZDOTDIR="$args" --runs 1 --warmup 1; exit "$RC") || RC=$?
        check "ZDOTDIR が「${args}」: 終了コードが 2" rc_is 2
        check "ZDOTDIR が「${args}」: 理由を示す" has_err "ZDOTDIR が、空でない絶対パスではありません"
        check "ZDOTDIR が「${args}」: 設定を読まない" missing "$H/env"
    done
    run_bench --help
    check "--help: 終了コードが 0" rc_is 0
    check "--help: 使い方を表示する" has_out "使い方:"
}

condition_checks() {
    e_header "ZB-02: 4 つの条件"
    new_home
    echo 'sleep 0.2' >> "$H/.zshrc"
    printf '%s\n' 'print zprofile >> ~/login' 'sleep 0.2' > "$H/.zprofile"
    printf '%s\n' 'print zlogin >> ~/login' 'sleep 0.2' > "$H/.zlogin"
    echo 'print zlogout >> ~/login' > "$H/.zlogout"
    # 計測する側に端末があっても、端末なしの条件になることを確かめるため、疑似端末の中で実行する。
    # 新しいターミナルに無い環境変数を、計測する zsh に渡さないことも確かめる
    RC=0
    env -i HOME="$H" TMPDIR="$TMP/tmp" TERM=xterm-256color LANG=C PATH="$PATH" TMUX=/x,1,0 VIMRUNTIME=/x \
        python3 -I "$PTY" "$TMP/tty" "$BASH" "$BENCH" --runs 2 --warmup 1 > "$TMP/out" 2> "$TMP/err" < /dev/null || RC=$?
    check "終了コードが 0" rc_is 0
    check "標準エラーに何も出さない" is_equal "$(cat "$TMP/err")" ""
    check "端末なしのあとに、端末ありの 2 つの条件を、準備 1 回と計測 2 回ずつ起動する" is_equal "$(tr '\n' ' ' < "$H/rc")" \
        "none none none terminal terminal terminal terminal terminal terminal "
    check "非対話も含めて、.zshenv を 12 回読む" is_equal "$(grep -c '' "$H/env")" 12
    check "TMUX と VIMRUNTIME を渡さない" is_equal "$(sort -u "$H/env")" "none none"
    check ".zshrc の 0.2 秒が、端末なしの中央値に現れる" median_between "対話、端末なし" 200 2000
    check ".zshrc の 0.2 秒が、端末ありの中央値に現れる" median_between "対話、端末あり" 200 2000
    check "ログインの条件だけが、.zprofile、.zlogin、.zlogout を読む" is_equal "$(tr '\n' ' ' < "$H/login")" \
        "zprofile zlogin zlogout zprofile zlogin zlogout zprofile zlogin zlogout "
    check ".zprofile と .zlogin の 0.4 秒も、ログインの中央値に現れる" median_between "対話、ログイン、端末あり" 600 6000
    check "非対話の中央値には現れない" [ "$(median 非対話)" -lt "$(median "対話、端末なし")" ]
    check "回数を表示する" has_out "準備 1 回のあと、2 回"
    check "OS、zsh の版、マシン、日時を表示する" is_equal "$(grep -cE '^  (OS|zsh|マシン|日時): +[^ ]' "$TMP/out")" 4

    new_home
    echo 'sleep 0.2' >> "$H/.zshenv"
    run_bench --runs 1 --warmup 1
    check ".zshenv の 0.2 秒が、非対話の中央値に現れる" median_between "非対話" 200 2000
}

target_checks() {
    e_header "ZB-03: 目標との比較。どちらでも、終了コードは 0"
    new_home
    echo 'sleep 0.02' >> "$H/.zshrc"
    run_bench --runs 1 --warmup 1 --target 10
    check "超える: 終了コードが 0" rc_is 0
    check "超える: 超えていると表示する" has_out "目標: 10 ms を超えています"
    run_bench --runs 1 --warmup 1 --target 60000
    check "超えない: 終了コードが 0" rc_is 0
    check "超えない: 超えていないと表示する" has_out "目標: 60000 ms を超えていません"
    # 比べる条件は、macOS ではログインシェル、ほかの OS では、ログインでないシェルである
    echo 'sleep 0.02' > "$H/.zprofile"
    fake_os Darwin
    run_bench ZSH_BENCH_TARGET_MS=15 --runs 1 --warmup 1
    check "環境変数で変えられる" has_out "目標: 15 ms を超えています"
    check "macOS では、ログインの条件と比べる" has_out "（対話、ログイン、端末ありの中央値 "
    fake_os Linux
    run_bench --runs 1 --warmup 1 --profile
    check "ほかの OS では、ログインでない条件と比べる" has_out "（対話、端末ありの中央値 "
    check "ほかの OS では、内訳もログインでない条件で出す" has_out "内訳（対話、端末あり。"
    check "ほかの OS では、内訳に .zprofile が無い" is_equal "$(rows ファイルごと | grep -c zprofile)" 0
}

preflight_checks() {
    e_header "ZB-04: 計測できない状態では、始めない"
    new_home
    mv "$H/.local/share/zinit/zinit.git" "$H/.local/share/zinit/moved"
    run_bench
    check "zinit が無い: 終了コードが 1" rc_is 1
    check "zinit が無い: 先にすることを示す" has_err "先に、新しいターミナルを 1 度開いてください"
    check "zinit が無い: zsh を起動していない" missing "$H/env"

    new_home
    echo 'zinit light "owner/plugin"' > "$H/.zsh/60_zinit.zsh"
    run_bench
    check "プラグインだけが無い: 終了コードが 1" rc_is 1
    check "プラグインだけが無い: 名前を示す" has_err "owner/plugin"
    check "プラグインだけが無い: zsh を起動していない" missing "$H/env"

    new_home
    rm "$H/.zshrc"
    run_bench
    check ".zshrc が無い: 終了コードが 1" rc_is 1
    check ".zshrc が無い: zsh を起動していない" missing "$H/env"

    # .zshrc の _mosh_tmux_autoattach は、親のプロセスの名前が mosh-server なら、tmux に置き換わる
    new_home
    TOOLS="$TMP/tools"
    printf '#!/bin/sh\ncase "$*" in "-o comm= "*) echo mosh-server ;; *) exec %s "$@" ;; esac\n' "$(command -v ps)" > "$TOOLS/ps"
    chmod +x "$TOOLS/ps"
    run_bench
    check "親が mosh-server に見える: 終了コードが 1" rc_is 1
    check "親が mosh-server に見える: 理由を示す" has_err "tmux への自動のアタッチが起きるため"
    check "親が mosh-server に見える: 計測する zsh を起動していない" missing "$H/env"

    new_home
    echo 'exec true' >> "$H/.zshrc"
    run_bench --runs 1
    check ".zshrc が別のコマンドに置き換わる: 終了コードが 1" rc_is 1
    check ".zshrc が別のコマンドに置き換わる: 理由を示す" has_err "設定の読み込みの途中で終わりました"

    # 準備と本番で起動の仕方が違うと、本番だけが途中で終わり、短い時間を測ってしまう
    new_home
    printf '%s\n' 'if (( $# == 0 )); then' '    exit 42' 'fi' 'sleep 0.12' >> "$H/.zshrc"
    run_bench --runs 1 --warmup 1
    check "引数が無いと .zshrc が途中で終わる: 終了コードが 1" rc_is 1
    check "引数が無いと .zshrc が途中で終わる: 理由を示す" has_err "設定の読み込みの途中で終わりました"

    # 1 度目（準備）は最後まで進み、2 度目（本番）だけが途中で終わる
    new_home
    printf '%s\n' 'print x >> ~/count' '[[ $(grep -c x ~/count) != 2 ]] || exit 42' >> "$H/.zshrc"
    run_bench --runs 1 --warmup 1
    check "本番だけ .zshrc が途中で終わる: 終了コードが 1" rc_is 1
    check "本番だけ .zshrc が途中で終わる: 理由を示す" has_err "設定の読み込みの途中で終わりました"
    check "一時ファイルが残らない" no_temp_files
}

no_python_checks() {
    e_header "ZB-05: python3 が無い場合は、端末ありの条件だけを計測できないとする"
    new_home
    hide_python
    run_bench --runs 2 --warmup 1 --profile
    check "終了コードが 0" rc_is 0
    check "端末ありは計測できないと表示する" has_out "対話、端末あり              計測できない"
    check "ログインも計測できないと表示する" has_out "対話、ログイン、端末あり    計測できない"
    check "目標と比べない" has_out "比べられません"
    check "内訳も表示できないと示す" has_out "内訳: 端末ありの条件を計測できないため"
    check "非対話は計測する" median_between "非対話" 0 2000
    check "端末なしは計測する" median_between "対話、端末なし" 0 2000
    check "端末なしの条件で、2 回と準備の 1 回だけ起動する" is_equal "$(tr '\n' ' ' < "$H/rc")" "none none none "
    check "一時ファイルが残らない" no_temp_files

    # 名前だけがあって動かない場合（開発者ツールの無い macOS の /usr/bin/python3）
    printf '#!/bin/sh\nexit 1\n' > "$TMP/tools/python3"
    chmod +x "$TMP/tools/python3"
    run_bench --runs 1 --warmup 1
    check "python3 が動かない: 同じに扱う" has_out "対話、端末あり              計測できない"
}

# rows TITLE: 内訳のうち、TITLE で始まる表の行を出力する
rows() {
    awk -v title="$1" 'index($0, title) == 1 { on = 1; next } $0 == "" { on = 0 } on' "$TMP/out"
}

# trace_lines START: 時刻の決まった、1 回分の実行の記録を出力する。START は、始まりの秒
trace_lines() {
    local time depth number name command
    printf '\036B\037%s.0\n' "$1"
    while IFS='|' read -r time depth number name command; do
        printf '\036%s\037%s\037%s\037%s\037%s\n' "$1.$time" "$depth" "$number" "$name" "$command"
    done <<END
05|0|1|$H/.zshenv|x=1
10|0|3|/etc/zprofile|/usr/libexec/path_helper -s
12|0|1|$H/.zprofile|x=1
15|0|1|$H/.zshrc|x=1
20|0|2|$H/.zshrc|source $H/.zsh/20_slow.zsh
25|0|1|$H/.zsh/20_slow.zsh|slow
30|1|0|slow|sleep 1
50|1|3|$H/.zshrc|mise activate zsh
70|0|3|$H/.zshrc|eval 'x=1'
75|0|1|$H/.zlogin|x=1
80|0|0|zsh|exit
85|0|1|$H/.zlogout|x=1
END
    printf '\036E\037%s.90\0370\n' "$1"
}

# in_order TITLE: TITLE の表が、割合の大きい順に並んでいる
in_order() {
    rows "$1" | env LC_ALL=C awk 'NR > 1 && $1 > last { bad = 1 } { last = $1 } END { exit bad || NR < 2 }' || { show_out; return 1; }
}

# slow_share: 20_slow.zsh の 1 行目の時間が、少なくとも sleep の 0.2 秒ある。時間は、割合、倍率、中央値を掛けて求める。
# どれも丸めた値なので、2 割の余裕をもたせる
slow_share() {
    local share factor
    share="$(rows 時間のかかった行 | awk '$3 == ".zsh/20_slow.zsh:1" { print $1 }')"
    factor="$(sed -n 's/^.*通常の \([0-9.]*\) 倍.*$/\1/p' "$TMP/out")"
    env LC_ALL=C awk -v share="$share" -v factor="$factor" -v median="$(median "対話、ログイン、端末あり")" \
        'BEGIN { exit !(share / 100 * factor * median >= 160) }' || { show_out; return 1; }
}

profile_checks() {
    e_header "ZB-06: 内訳"
    new_home
    # 集計の計算は、時刻の決まった記録で確かめる。実際に待つ時間の順は、遅い機械で入れ替わる
    { trace_lines 100; trace_lines 200; } > "$TMP/trace"
    RC=0
    env HOME="$H" RC_DIR="$H" RUNS=2 LC_ALL=C awk -f "$DOTPATH/etc/bench/zsh_startup_profile.awk" "$TMP/trace" \
        > "$TMP/out" 2> "$TMP/err" || RC=$?
    check "決まった記録: 終了コードが 0" rc_is 0
    check "決まった記録: 1 回の平均と、ファイル、行、処理ごとの割合" is_equal "$(env LC_ALL=C sort "$TMP/out" | tr '\t' ' ')" "$(env LC_ALL=C sort <<'END'
mean 900000 1 回の平均（マイクロ秒）
file 556 zsh 本体の起動
file 556 .zshenv
file 222 /etc/zprofile
file 333 .zprofile
file 3333 .zshrc（本体）
file 3333 .zsh/20_slow.zsh
file 556 .zlogin
file 556 zsh 本体の終了
file 556 .zlogout
line 556 .zshenv:1
line 222 /etc/zprofile:3
line 333 .zprofile:1
line 556 .zlogin:1
line 556 .zlogout:1
line 556 .zshrc:1
line 556 .zsh/20_slow.zsh:読み込み
line 2778 .zsh/20_slow.zsh:1
line 2778 .zshrc:3
item 222 path_helper -s
item 2222 mise activate（実行）
item 556 mise activate（eval）
END
)"
    RC=0
    env HOME="$H" RC_DIR="$H" RUNS=3 LC_ALL=C awk -f "$DOTPATH/etc/bench/zsh_startup_profile.awk" "$TMP/trace" \
        > "$TMP/out" 2> "$TMP/err" || RC=$?
    check "決まった記録: 回数が足りないと、終了コードが 1" rc_is 1

    new_home
    cat >> "$H/.zshrc" <<'END'
SECRET=synthetic_secret
for f in ~/.zsh/[0-9]*.(sh|zsh); do source "$f"; done
compinit() { sleep 0.02 }
compinit -C
eval "$(zoxide init zsh)"
[[ -z $TTY ]] || source <(fzf --zsh)
END
    # 関数の定義だけのファイル、0.2 秒待つファイル、外部のコマンドの eval、PS4 を変えるファイル（pure と同じ形）
    echo 'unused() { : }' > "$H/.zsh/10_functions.zsh"
    echo 'slow() { sleep 0.2 }; slow' > "$H/.zsh/20_slow.zsh"
    echo 'eval "$(mise activate zsh)"' > "$H/.zsh/30_mise.zsh"
    cat > "$H/.zsh/40_ps4.zsh" <<'END'
setopt prompt_subst
() {
    typeset -ga depth=('%e' '%N' '%x')
    local main='%F{blue}${${(%)depth[3]}:t}%f%F{242}:%I%f %F{242}@%f%F{blue}%N%f%F{242}:%i%f' second='%F{blue}%N%f%F{242}:%i'
    PROMPT4='%F{yellow}${(l:${(%)depth[1]}::+:)}%f ${${${${(%)depth[2]}:#${(%)depth[3]}}:+"'$main'"}:-"'$second'"}%F{242}>%f '
}
END
    printf '#!/bin/sh\nsleep 0.05\necho "sleep 0.02"\n' > "$TMP/tools/mise"
    printf '#!/bin/sh\necho "sleep 0.02"\n' > "$TMP/tools/zoxide"
    printf '#!/bin/sh\nsleep 0.05\necho "sleep 0.02"\n' > "$TMP/tools/fzf"
    chmod +x "$TMP/tools"/*
    # ログインシェルの設定も現れるように、macOS と同じ条件にする
    printf 'print -n\n' | tee "$H/.zprofile" "$H/.zlogin" > "$H/.zlogout"
    fake_os Darwin
    run_bench --runs 2 --warmup 1 --profile
    check "終了コードが 0" rc_is 0
    check "内訳も、ログインの条件で出す" has_out "内訳（対話、ログイン、端末あり。"
    check "通常の計測も表示する" median_between "対話、ログイン、端末あり" 200 20000
    check "ファイルごと: 待つ時間の長い順になる" in_order ファイルごと
    check "ファイルごと: 読んだファイルが、すべて出る" is_equal \
        "$(rows ファイルごと | awk '{ print $3 }' | grep '^\.' | env LC_ALL=C sort | tr '\n' ' ')" \
        ".zlogin .zlogout .zprofile .zsh/10_functions.zsh .zsh/20_slow.zsh .zsh/30_mise.zsh .zsh/40_ps4.zsh .zshenv .zshrc（本体） "
    check "ファイルごと: 合計が 100 % になる（表示の丸めの分を除く）" is_equal \
        "$(rows ファイルごと | env LC_ALL=C awk '{ sum += $1 } END { print (sum > 99 && sum < 101) }')" 1
    check "処理ごと: 外部のコマンドの実行と eval、compinit、fzf を分けて出す" is_equal \
        "$(rows 処理ごと | sed 's/^.*%  //' | env LC_ALL=C sort | tr '\n' '|')" \
        "compinit|fzf --zsh（実行と、出力の読み込み）|mise activate（eval）|mise activate（実行）|zoxide init（eval）|zoxide init（実行）|"
    check "処理ごと: 待つ時間の長い順になる" in_order 処理ごと
    check "行ごと: 待つ時間の長い順になる" in_order 時間のかかった行
    check "行ごと: 0.2 秒待つ行に、その時間が付く" slow_share
    check "コマンドの内容を表示しない" no_out synthetic_secret
    check "一時ファイルが残らない" no_temp_files

    # 知らない形の PS4 に変わると、そのあとの時間を分けられない。間違った割合を出さない
    echo 'PS4="+ "' > "$H/.zsh/40_ps4.zsh"
    run_bench --runs 1 --warmup 1 --profile
    check "PS4 が知らない形に変わる: 終了コードが 1" rc_is 1
    check "PS4 が知らない形に変わる: 理由を示す" has_err "内訳を集計できません"
    check "PS4 が知らない形に変わる: 割合を出さない" no_out "ファイルごと"
}

secret_checks() {
    e_header "ZB-06: 内訳の計測に失敗しても、コマンドの内容を表示しない"
    # 設定が標準エラーの向きを変えると、実行の記録が、疑似端末の出力に混ざる
    local redirect
    for redirect in '2>&1' '2>/dev/tty'; do
        new_home
        printf '%s\n' 'if [[ -o xtrace ]]; then' "    exec $redirect" '    KEY=fake_marker_93' '    sleep 20' 'fi' >> "$H/.zshrc"
        run_bench ZSH_BENCH_TIMEOUT=2 --runs 1 --warmup 1 --profile
        check "exec $redirect のあとで止まる: 終了コードが 1" rc_is 1
        check "exec $redirect のあとで止まる: 内訳の計測で止まっている" has_err "起動したときの出力は表示しません"
        check "exec $redirect のあとで止まる: コマンドの内容を表示しない" no_out fake_marker_93
    done
    check "一時ファイルが残らない" no_temp_files
}

# list_home: HOME の中身の一覧（名前、権限、大きさ、更新の時刻、チェックサム）
list_home() { (cd "$H" && find . -exec ls -ld {} \; && find . -type f -exec cksum {} \;) | env LC_ALL=C sort; }

home_checks() {
    e_header "ZB-07: HOME と履歴を変えない"
    local before
    new_home
    cp "$DOTPATH/.zsh/50_setopt.zsh" "$H/.zsh/"
    # 代わりの設定は、何も書かない。履歴の設定は、本物と同じにする
    printf '%s\n' 'unsetopt GLOBAL_RCS' 'HISTFILE=~/.zsh_history HISTSIZE=1000000 SAVEHIST=1000000' > "$H/.zshenv"
    echo 'source ~/.zsh/50_setopt.zsh' > "$H/.zshrc"
    printf ': 1700000000:0;echo a\n: 1700000001:0;echo a\n' > "$H/.zsh_history"
    before="$(list_home)"
    run_bench --runs 2 --warmup 1 --profile
    check "終了コードが 0" rc_is 0
    check "HOME の中身が変わらない" is_equal "$(list_home)" "$before"
    check "一時ファイルが残らない" no_temp_files
}

# all_gone: HOME/pids に書かれたプロセスが、1 つも残っていない
all_gone() {
    local pid
    [ "$(grep -c '' "$H/pids")" -ge 2 ] || { echo "起動した zsh とその子の番号が無い" | e_indent; return 1; }
    while read -r pid; do
        # 終わったあと、まだ回収されていないもの（Z）は除く
        case "$(ps -o stat= -p "$pid" 2>/dev/null)" in ""|Z*) ;; *) echo "残っている: $pid" | e_indent; return 1 ;; esac
    done < "$H/pids"
}

# stopper: 計測を、新しいセッションの中で始め、待っているところ（HOME/pids に 2 行）で止める。
# 引数は HOW HOME COMMAND...。HOW が ctrl-c なら端末から Ctrl-C を送り、数字ならそのシグナルを計測だけに送る
STOPPER='
import os, pty, select, signal, subprocess, sys, time
how, home, command = sys.argv[1], sys.argv[2], sys.argv[3:]
pid, master = pty.fork()
if not pid:
    # 端末から実行したときと同じにする。make test を背景で実行すると、INT は無視されていて、bash の trap では戻せない
    signal.signal(signal.SIGINT, signal.SIG_DFL)
    os.execvp(command[0], command)
pids = os.path.join(home, "pids")
end = time.time() + 30

def drain():
    # macOS では、端末に読まれていない出力（^C のエコーなど）があると、端末を閉じるプロセスが終わらない
    try:
        if select.select([master], [], [], 0.05)[0] and os.read(master, 4096):
            return
    except OSError:
        pass
    time.sleep(0.05)

def give_up(reason):
    print(reason, file=sys.stderr)
    subprocess.run(["ps", "-A", "-o", "pid,ppid,pgid,stat,command"], stdout=sys.stderr)
    os.kill(pid, 9)
    sys.exit(99)

while not (os.path.exists(pids) and open(pids).read().count("\n") >= 2):
    if time.time() > end:
        give_up("起動した zsh が、待つところまで進みません")
    drain()
if how == "ctrl-c":
    os.write(master, b"\x03")
else:
    os.kill(pid, int(how))
while time.time() < end:
    drain()
    done, status = os.waitpid(pid, os.WNOHANG)
    if done:
        sys.exit(128 + os.WTERMSIG(status) if os.WIFSIGNALED(status) else os.WEXITSTATUS(status))
give_up("止めたあとも、計測が終わりません")
'

# hang_when CONDITION: 条件が成り立つときに、.zshrc の途中で止まるようにする。
# 止まる前に、起動した zsh と、その子のプロセスの番号を書く
hang_when() {
    new_home
    printf '%s\n' "if [[ $1 ]]; then" '    print $$ >> ~/pids' '    sh -c '\''echo $$ >> "$HOME/pids"; exec sleep 100'\' 'fi' >> "$H/.zshrc"
}

# check_stop NAME HOW CODE: 計測を始めて HOW で止め、CODE で終わることと、何も残らないことを確かめる
check_stop() {
    local python
    python="$(command -v python3)"
    RC=0
    env -i HOME="$H" TMPDIR="$TMP/tmp" TERM=xterm-256color LANG=C PATH="${ONLY:-$PATH}" \
        "$python" -I -c "$STOPPER" "$2" "$H" sh -c 'out="$1"; shift; exec "$@" > "$out/out" 2> "$out/err"' - "$TMP" \
        "$BASH" "$BENCH" --runs 1 < /dev/null || RC=$?
    check "$1: 終了コードが $3" rc_is "$3"
    check "$1: 中断したことを示す" has_err "中断しました"
    check "$1: プロセスが残らない" all_gone
    check "$1: 一時ファイルが残らない" no_temp_files
}

stop_no_tty_checks() {
    e_header "ZB-08: 途中で止めると、子のプロセスと一時ファイルを残さない（端末なし）"
    hang_when '-z $TTY'
    check_stop "端末なしの計測中に Ctrl-C" ctrl-c 130
    hang_when '-z $TTY'
    check_stop "端末なしの計測中に TERM" 15 143
    # pty_run.py が後始末をしない場合。計測のスクリプトだけで、子孫まで止める
    hang_when '-z $TTY'
    hide_python
    check_stop "python3 なしの計測中に TERM" 15 143
}

stop_tty_checks() {
    e_header "ZB-08: 途中で止めると、子のプロセスと一時ファイルを残さない（端末あり）"
    hang_when '-n $TTY'
    check_stop "端末ありの計測中に Ctrl-C" ctrl-c 130
    hang_when '-n $TTY'
    check_stop "端末ありの計測中に TERM" 15 143
    hang_when '-n $TTY'
    check_stop "端末ありの計測中に HUP" 1 129
}

timeout_checks() {
    e_header "ZB-08: 制限時間を過ぎたときも、子のプロセスと一時ファイルを残さない"
    hang_when '-n $TTY'
    run_bench ZSH_BENCH_TIMEOUT=2 --runs 1 --warmup 1
    check "制限時間を過ぎた: 終了コードが 1" rc_is 1
    check "制限時間を過ぎた: 理由を示す" has_err "秒たっても終わらない"
    check "制限時間を過ぎた: プロセスが残らない" all_gone
    check "制限時間を過ぎた: 一時ファイルが残らない" no_temp_files
}

make_checks() {
    e_header "ZB-09: make bench-zsh"
    test_require make "ZB-09" || return 0
    RC=0
    (unset MAKEFLAGS MFLAGS MAKEOVERRIDES MAKELEVEL; make -C "$DOTPATH" bench-zsh BENCH_ARGS="--help") > "$TMP/out" 2> "$TMP/err" || RC=$?
    check "BENCH_ARGS を渡す" has_out "使い方:"
    check "終了コードが 0" rc_is 0
    make -C "$DOTPATH" help > "$TMP/out" 2> "$TMP/err"
    check "make help に出る" has_out "make bench-zsh"
}

# run_groups NAME...: 検査のまとまりを、それぞれの使い捨ての場所で並行して実行し、結果を順に表示する。
# ほとんどが待つ時間なので、並行にすると、全体の時間が短くなる
run_groups() {
    local base="$TMP" name pid pids=()
    for name in "$@"; do
        mkdir "$base/$name"
        (
            trap - EXIT
            TMP="$base/$name"
            H="$TMP/home"
            "$name"
            exit "$ERR"
        ) > "$base/$name.log" 2>&1 &
        pids+=("$!")
    done
    for name in "$@"; do
        pid="${pids[0]}"
        pids=("${pids[@]:1}")
        wait "$pid" || ERR=1
        cat "$base/$name.log"
    done
}

make_checks
if test_require zsh "ZB-01 〜 ZB-08"; then
    groups=(argument_checks preflight_checks no_python_checks)
    if test_require python3 "ZB-02、ZB-03、ZB-06 〜 ZB-08"; then
        groups+=(condition_checks target_checks profile_checks secret_checks home_checks stop_no_tty_checks stop_tty_checks timeout_checks)
    fi
    run_groups "${groups[@]}"
fi

if [ "$ERR" -eq 0 ]; then
    e_success "すべての起動時間の計測のテストが成功しました"
else
    e_failure "一部の起動時間の計測のテストが失敗しました"
fi
exit "$ERR"
