# zsh を繰り返し起動して、時間を計る。zsh_startup.sh が、新しいセッションの中で zsh -f で実行する。
# 設計: docs/design/04-startup.md
#
#   zsh -f zsh_startup_loop.zsh MODE ZSH WARMUP RUNS DIR
#
# 1 回ごとの時間（マイクロ秒の整数）を DIR/MODE.us に、MODE が profile なら、実行の記録を DIR/trace に書く。
# 最後まで進めば DIR/done を作る。計測できなければ、理由を DIR/error に書いて、1 で終わる。

mode=$1 zsh=$2 dir=$5
integer warmup=$3 runs=$4 i us rc
typeset -F t0 t1

fail() { print -r -- "$1" > $dir/error; exit 1 }

zmodload zsh/datetime zsh/system || fail "zsh/datetime か zsh/system を読み込めません"
# mise などは、いまのディレクトリの設定も読む。新しいターミナルと同じ場所にする
builtin cd -q -- ~ || fail "HOME に移動できません"

# .zshrc の _mosh_tmux_autoattach は、親のプロセスの名前を見て、tmux に置き換わる。計測では、親はこのプロセスである
if [[ "$(ps -o comm= -p $$ 2>/dev/null)" == *mosh-server* ]]; then
    fail "tmux への自動のアタッチが起きるため、計測しません（親のプロセスが mosh-server と表示されます）"
fi

# 起動した zsh が、-c のコマンドまで進んだことを、このファイルに書かせて確かめる。設定が exec や exit で終わると、
# 進まない。設定が引数の数を見て動きを変えることがあるので、新しいターミナルと同じく、引数は渡さない
reached=$dir/reached
command="builtin print -r -- ok >| ${(qq)reached}; exit"

# 内訳の記録の行の始まり（036）と、項目の区切り（037）は、ふつうの出力に現れない文字にする
ps4=$'\036%D{%s.%6.}\037%e\037%i\037%N\037'

# start: 条件に合わせて 1 回起動する。端末ありの条件では、標準入出力のすべてを疑似端末にする
start() {
    case $mode in
        noninteractive) $zsh -c "$command" < /dev/null ;;
        interactive) $zsh -i -c "$command" < /dev/null ;;
        terminal) $zsh -i -c "$command" <&0 >&0 2>&0 ;;
        login) $zsh -l -i -c "$command" <&0 >&0 2>&0 ;;
        profile) PS4=$ps4 $zsh -ixc "$command" 2>&1 >&0 ;;
        profile-login) PS4=$ps4 $zsh -l -ixc "$command" 2>&1 >&0 ;;
        *) fail "分からない条件です: $mode" ;;
    esac
}

# record: 標準入力の記録を、読んだ時刻（035 で挟む）を付けて、DIR/trace に足す。
# 設定が PS4 を変えると（pure が変える）、それより後の行には時刻が無いので、この時刻を使う。
# 起動した zsh が残したプロセスが、出力先を開いたままのことがあるので、終わりの印（E）でやめる
record() {
    setopt local_options no_multibyte
    local buf tail
    while sysread -s 65536 buf; do
        print -rn -- $'\035'$EPOCHREALTIME$'\035'$buf
        tail=${tail[-2,-1]}$buf
        [[ $tail != *$'\036E\037'* ]] || return 0
    done >> $dir/trace
    return 1
}

# 準備と本番で、同じように起動して、同じことを確かめる。違いは、値を残すかどうかだけである
: > $dir/$mode.us
for (( i = 0; i < warmup + runs; i++ )); do
    : >| $reached
    if [[ $mode == profile* ]]; then
        # E は、起動した zsh の出力が改行で終わっていなくても読めるように、区切りの文字から始める
        {
            print -r -- $'\036B\037'$EPOCHREALTIME
            start
            rc=$?
            print -r -- $'\036E\037'$EPOCHREALTIME$'\037'$rc
        } | record || fail "内訳の記録が、途中で終わりました"
        rc=0 us=1
    else
        t0=$EPOCHREALTIME
        start
        rc=$?
        t1=$EPOCHREALTIME
        (( us = (t1 - t0) * 1000000 ))
    fi
    # 内訳の計測では、シグナルで終わったことを、集計が記録（E の行）から見つける
    (( rc <= 128 )) || fail "起動した zsh が、シグナル $(( rc - 128 )) で終わりました"
    [[ -s $reached ]] || fail "起動した zsh が、設定の読み込みの途中で終わりました"
    (( us > 0 )) || fail "計測の途中で、時計が戻りました"
    (( i < warmup )) || print -r -- $us >> $dir/$mode.us
done
: > $dir/done
