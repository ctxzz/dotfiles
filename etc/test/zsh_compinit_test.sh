#!/bin/bash
# zsh に渡す文字列は、bash に展開させない
# shellcheck disable=SC2016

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

# .zshrc の補完の初期化（.zcompdump が古いときだけ、compinit の全体の確認を行う）のテスト。
# 番号は docs/design/04-startup.md の 2.5 節に対応する。
# リポジトリの .zshrc と .zsh の写しを、一時 HOME で、本物の zsh と compinit に読み込ませる。
# 「対照」は、更新の時刻を新しくする処理を外した写しで、問題が再現することを確かめる。

# 名前に空白と $data を含め、パスがシェルに再解釈されないことも、すべての検査で確かめる
TMP="$(mktemp -d "${TMPDIR:-/tmp}/zsh_compinit_test \$data.XXXXXX")"
trap 'unlock_dir; rm -rf "${TMP:?}"' EXIT
# zsh は、PATH のうち .. を含むディレクトリのコマンドを使わないことがあるので、実際のパスにする
TMP="$(unset CDPATH; cd -P "$TMP" && pwd -P)"
RC=0
RC_DIR=""   # .zshrc と .zcompdump の場所
TOUCH='compinit && [[ -w ${ZDOTDIR:-$HOME} ]] && command touch -c -- "${ZDOTDIR:-$HOME}/.zcompdump" 2>/dev/null'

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

# check で間接的に呼ぶ
# shellcheck disable=SC2317,SC2329
is_equal() { [ "$1" = "$2" ] || { printf '期待: %s\n実際: %s\n' "$2" "$1" | e_indent; return 1; }; }
# shellcheck disable=SC2317,SC2329
is_quiet() { [ ! -s "$TMP/err" ] || { e_indent < "$TMP/err"; return 1; }; }

# new_home [ZDOTDIR の名前]: 一時 HOME を作り直す。引数があれば、設定を HOME の下のそのディレクトリに置く
new_home() {
    local file
    rm -rf "${TMP:?}/home" "${TMP:?}/bin" "${TMP:?}/functions"
    mkdir "$TMP/home" "$TMP/home/.zsh" "$TMP/bin" "$TMP/functions"
    RC_DIR="$TMP/home${1:+/$1}"
    [ -d "$RC_DIR" ] || mkdir "$RC_DIR"
    # 外部の道具を動かす 00_base.zsh と、取得を行う 60_zinit.zsh のほかを使う
    for file in "$DOTPATH"/.zsh/[0-9]*.zsh; do
        case "${file##*/}" in 00_base.zsh|60_zinit.zsh) ;; *) cp "$file" "$TMP/home/.zsh/" ;; esac
    done
    # この環境の /etc/zshrc などに、結果を左右させない
    printf '%s\n' 'unsetopt GLOBAL_RCS' "fpath=(\"\$STUB_FPATH\" \$fpath)" > "$RC_DIR/.zshenv"
    # 最後まで進んだことと、補完が使えることを出力して終わる
    { cat "$DOTPATH/.zshrc"; echo 'print -r -- "${_comps[dotfiles-example]-missing}" >| "$EXAMPLE"
print -r -- "done ${_comps[cd]-}"; exit 0'; } > "$RC_DIR/.zshrc"
    # compinit は、全体の確認のときだけ compaudit を呼ぶ。呼ばれたことを記録して本物に渡す代わりを置く。
    # この環境のディレクトリの権限に結果を左右させないため、権限の確認だけを省かせる（compinit -u と同じ指定）
    cat > "$TMP/functions/compaudit" <<'END'
print full >> "$CALLS"
if [[ -n ${AUDIT_FAIL-} ]]; then _i_q=directories; return 1; fi
local _i_fail=use _stub_real
_stub_real=( ${^fpath[2,-1]}/compaudit(N) )
builtin . "$_stub_real[1]"
END
    # compdump の保存先を記録して、本物に渡す。/dev/null なら、置き換えてしまわないよう、本物を呼ばない
    cat > "$TMP/functions/compdump" <<'END'
print -r -- "$_comp_dumpfile" >> "$DUMPS"
[[ $_comp_dumpfile != /dev/null ]] || return 1
local _stub_real
_stub_real=( ${^fpath[2,-1]}/compdump(N) )
builtin . "$_stub_real[1]"
END
    printf '#!/bin/sh\necho touch >> "$CALLS"\n[ -z "$TOUCH_FAIL" ] || { echo "touch: denied" >&2; exit 1; }\nexec /usr/bin/touch "$@"\n' \
        > "$TMP/bin/touch"
    chmod +x "$TMP/bin/touch"
}

# start_zsh [VAR=VALUE...]: 対話の zsh を起動する。呼ばれたもの（full は全体の確認）は $TMP/calls に、
# compdump の保存先は $TMP/dumps に、dotfiles-example の補完（無ければ missing）は $TMP/example に入る
start_zsh() {
    : > "$TMP/calls"
    : > "$TMP/dumps"
    : > "$TMP/example"
    RC=0
    [ "$RC_DIR" = "$TMP/home" ] || set -- "$@" ZDOTDIR="$RC_DIR"
    env -i HOME="$TMP/home" PATH="$TMP/bin:/usr/bin:/bin" TERM=xterm-256color LANG=C \
        STUB_FPATH="$TMP/functions" CALLS="$TMP/calls" DUMPS="$TMP/dumps" EXAMPLE="$TMP/example" "$@" \
        "$ZSH_BIN" -i < /dev/null > "$TMP/out" 2> "$TMP/err" || RC=$?
}
calls() { tr '\n' ' ' < "$TMP/calls"; }

# make_old: 更新の時刻を 3 日前にする（touch -d と date -d は、macOS と Linux で書き方が違う）
make_old() {
    perl -e '$t = time - 3 * 86400; utime($t, $t, $ARGV[0]) or die "utime: $!\n"' "$RC_DIR/.zcompdump"
}
# age: 古い（.zshrc と同じ条件）なら old、そうでなければ new、無ければ none
age() {
    "$ZSH_BIN" -f -c 'setopt extended_glob
        if [[ ! -e $1 ]]; then print none
        elif [[ -n $1(#qN.mh+24) ]]; then print old
        else print new; fi' - "$RC_DIR/.zcompdump"
}
# mark: 書き直されたかどうかを見分けるため、.zcompdump の末尾に印を付ける
mark() { echo '# mark' >> "$RC_DIR/.zcompdump"; }
marked() { if grep -q '^# mark$' "$RC_DIR/.zcompdump"; then echo yes; else echo no; fi; }

# starts_well LABEL: 直前の起動が最後まで進み、何も表示せず、補完が使える
starts_well() {
    check "$1: 終了コードが 0" is_equal "$RC" 0
    check "$1: 標準エラーに何も出さない" is_quiet
    check "$1: 最後まで進み、補完が使える" is_equal "$(cat "$TMP/out")" "done _cd"
}

# old_dump_checks LABEL: 古い .zcompdump で 2 回起動する
old_dump_checks() {
    start_zsh
    starts_well "$1: .zcompdump が無い"
    check "$1: .zcompdump が無ければ作る" is_equal "$(age)" new
    start_zsh
    starts_well "$1: 新しい"
    check "$1: 新しければ、全体の確認も touch も実行しない" is_equal "$(calls)" ""
    mark
    make_old
    check "$1: 更新の時刻を 3 日前にした" is_equal "$(age)" old
    start_zsh
    starts_well "$1: 古い（1 回目）"
    check "$1: 古ければ、1 回目は全体の確認をし、touch を 1 回だけ実行する" is_equal "$(calls)" "full touch "
    check "$1: 確認のあとは、新しいと判定される" is_equal "$(age)" new
    check "$1: 補完の関数が同じなら、内容は書き直さない" is_equal "$(marked)" yes
    start_zsh
    starts_well "$1: 古い（2 回目）"
    check "$1: 2 回目は、全体の確認も touch も実行しない" is_equal "$(calls)" ""
}

repeat_checks() {
    e_header "CD-01: 古い .zcompdump の全体の確認は、1 度だけ行う"
    new_home
    old_dump_checks "HOME"
    e_header "CD-02: ZDOTDIR が設定されている場合"
    new_home "z dir"
    old_dump_checks "ZDOTDIR"
    check "ZDOTDIR: HOME には .zcompdump を作らない" [ ! -e "$TMP/home/.zcompdump" ]

    e_header "CD-03: 対照"
    new_home
    check "touch の行が .zshrc に 1 つある" is_equal "$(grep -cF "$TOUCH" "$RC_DIR/.zshrc")" 1
    awk -v want="$TOUCH" 'index($0, want) { print "compinit"; next } 1' "$DOTPATH/.zshrc" > "$RC_DIR/.zshrc"
    echo 'exit 0' >> "$RC_DIR/.zshrc"
    start_zsh
    make_old
    start_zsh
    start_zsh
    check "対照: touch を外すと、2 回目も全体の確認が走り、古いままである" \
        is_equal "$(calls)$(age)" "full old"
}

rebuild_checks() {
    e_header "CD-04: 補完の関数が増減したら、全体の確認で作り直す"
    new_home
    start_zsh
    mark
    make_old
    echo '#compdef dotfiles-example' > "$TMP/functions/_dotfiles_example"
    start_zsh
    starts_well "増えた"
    check "増えた: 作り直され、新しい補完が入る" \
        is_equal "$(marked) $(grep -c "^'dotfiles-example' '_dotfiles_example'" "$RC_DIR/.zcompdump")" "no 1"
    mark
    make_old
    rm "$TMP/functions/_dotfiles_example"
    start_zsh
    starts_well "減った"
    check "減った: 作り直され、消えた補完が無くなる" \
        is_equal "$(marked) $(grep -c 'dotfiles-example' "$RC_DIR/.zcompdump" || :)" "no 0"
}

# saves_only_dump LABEL: /dev/null を置き換えようとしていない。/dev に書けない環境では、置き換えの失敗が
# 表に出ないので、権限に頼らず、compdump に渡った保存先を確かめる
saves_only_dump() {
    check "$1: compdump の保存先は .zcompdump だけ" is_equal "$(cat "$TMP/dumps")" "$RC_DIR/.zcompdump"
    check "$1: /dev/null は文字デバイスのまま" [ -c /dev/null ]
}

failure_checks() {
    local message count
    e_header "CD-05: 更新の時刻を変えられない場合と、確認を途中でやめた場合"
    new_home
    start_zsh
    make_old
    start_zsh TOUCH_FAIL=1
    starts_well "touch が失敗する"
    check "touch が失敗する: 次の起動でもう一度確認する" is_equal "$(age)" old
    start_zsh AUDIT_FAIL=1
    message="$(grep -c 'initialization aborted' "$TMP/err" || :)"
    check "確認を途中でやめた: compinit がやめている" is_equal "$message" 1
    check "確認を途中でやめた: touch を実行せず、古いままにする" is_equal "$(calls)$(age)" "full old"

    e_header "CD-06: .zcompdump を読めない、書けない"
    if [ "$(id -u)" -eq 0 ]; then
        test_skip "CD-06" "root は、権限に関係なく読み書きできます"
        return 0
    fi
    new_home
    start_zsh
    chmod 000 "$RC_DIR/.zcompdump"
    start_zsh
    starts_well "読めない"
    check "読めない: 読めるものに作り直す" [ -r "$RC_DIR/.zcompdump" ]
    saves_only_dump "読めない"
    start_zsh
    starts_well "読めない（次の起動）"
    check "読めない（次の起動）: 全体の確認をしない" is_equal "$(calls)" ""
    chmod 000 "$RC_DIR/.zcompdump"
    lock_dir 0500 "$RC_DIR"
    start_zsh
    unlock_dir
    starts_well "読めず、ディレクトリにも書けない"
    saves_only_dump "読めず、ディレクトリにも書けない"
    chmod 400 "$RC_DIR/.zcompdump"
    make_old
    lock_dir 0500 "$RC_DIR"
    start_zsh
    unlock_dir
    starts_well "古く、ファイルにもディレクトリにも書けない"
    check "古く、ファイルにもディレクトリにも書けない: 時刻を変えない" is_equal "$(calls)$(age)" "full old"
    rm -f "$RC_DIR/.zcompdump"
    lock_dir 0500 "$RC_DIR"
    start_zsh
    unlock_dir
    starts_well "無く、ディレクトリに書けない"

    # 作り直しに失敗した古い中身を、新しいものとして扱わない
    new_home
    start_zsh
    make_old
    echo '#compdef dotfiles-example' > "$TMP/functions/_dotfiles_example"
    chmod 400 "$RC_DIR/.zcompdump"
    lock_dir 0500 "$RC_DIR"
    for count in 1 2; do
        start_zsh
        starts_well "書けないときに補完が増えた（$count 回目）"
        check "書けないときに補完が増えた（$count 回目）: 全体の確認をし、新しい補完を使える" \
            is_equal "$(calls)$(cat "$TMP/example")" "full _dotfiles_example"
    done
    unlock_dir
    start_zsh
    start_zsh
    check "権限を戻したあと: 作り直したものから、新しい補完を読む" \
        is_equal "$(calls)$(cat "$TMP/example") $(age)" "_dotfiles_example new"
}

ZSH_BIN="$(command -v zsh)" || ZSH_BIN=""
test_require zsh "CD-01 〜 CD-06" || exit "$ERR"
test_require perl "CD-01 〜 CD-06" || exit "$ERR"
repeat_checks
rebuild_checks
failure_checks

if [ "$ERR" -eq 0 ]; then
    e_success "すべての補完の初期化のテストが成功しました"
else
    e_failure "一部の補完の初期化のテストが失敗しました"
fi
exit "$ERR"
