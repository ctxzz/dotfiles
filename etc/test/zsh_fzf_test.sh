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

# fzf の入れ方（.zsh/60_zinit.zsh）と、統合スクリプトの読み込み（.zshrc）のテスト。
# 課題は docs/design/00-roadmap.md の Z-2 と Z-3。
# リポジトリの .zshrc の写しを、一時 HOME で、本物の zsh に読み込ませる。fzf はスタブに置き換える。
# 「対照」は、条件を外した写しで問題が再現することを確かめる。再現しなければ、検査に意味が無い。

ZSHRC="$DOTPATH/.zshrc"
ZINIT_FILE="$DOTPATH/.zsh/60_zinit.zsh"
PTY="$DOTPATH/etc/test/integration/pty_run.py"
CONDITION='[[ -n $TTY ]]'
MESSAGE="can't change option: zle"

# 名前に空白と $data を含め、パスがシェルに再解釈されないことも、すべての検査で確かめる
TMP="$(mktemp -d "${TMPDIR:-/tmp}/zsh_fzf_test \$data.XXXXXX")"
trap 'rm -rf "${TMP:?}"' EXIT
# zsh は、PATH のうち .. や . を含むディレクトリのコマンドを、$commands に入れない（実行はできる）。
# TMPDIR に .. があると、.zshrc が fzf のスタブを見つけないので、実際のパスにする
TMP="$(unset CDPATH; cd -P "$TMP" && pwd -P)"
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

# check で間接的に呼ぶ
# shellcheck disable=SC2317,SC2329
is_equal() { [ "$1" = "$2" ] || { printf '期待: %s\n実際: %s\n' "$2" "$1" | e_indent; return 1; }; }
# shellcheck disable=SC2317,SC2329
is_quiet() { [ ! -s "$TMP/err" ] || { e_indent < "$TMP/err"; return 1; }; }
# shellcheck disable=SC2317,SC2329
reports_message() { grep -qF "$MESSAGE" "$TMP/err"; }

# fzf_ices FILE: FILE の zinit light "junegunn/fzf" ごとに、直前の zinit ice の行を出力する
fzf_ices() {
    awk '
        /^[[:space:]]*#/ { next }
        /zinit ice / { ice = $0; next }
        /zinit light "junegunn\/fzf"/ { print ice }
        /zinit light / { ice = "" }
    ' "$1"
}

zinit_checks() {
    e_header "FZ-01: zinit からは fzf-tmux だけを使う（Z-3）"
    check "junegunn/fzf は 1 回だけ、fzf-tmux のために読み込む" \
        is_equal "$(fzf_ices "$ZINIT_FILE")" 'zinit ice as"program" pick"bin/fzf-tmux" ver"${_zinit_lock[junegunn/fzf]-}"'
    check "リリースのバイナリを取得する指定（gh-r）が無い" \
        is_equal "$(grep -v '^[[:space:]]*#' "$ZINIT_FILE" | grep -c 'gh-r' || :)" 0
}

# new_home new|old|none: 一時 HOME を作り直す。new は fzf --zsh がある fzf、old は無い古い fzf、none は fzf なし
new_home() {
    rm -rf "${TMP:?}/home" "${TMP:?}/bin"
    mkdir "$TMP/home" "$TMP/home/functions" "$TMP/bin"
    cp "$ZSHRC" "$TMP/home/.zshrc"
    # この環境の /etc/zsh/zshrc と、compinit の権限の確認に、結果を左右させない
    printf '%s\n' 'unsetopt GLOBAL_RCS' 'fpath=(~/functions $fpath)' > "$TMP/home/.zshenv"
    echo ':' > "$TMP/home/functions/compinit"
    # 本物の統合スクリプトのうち、オプションの保存と復元、ウィジェットと補完の定義だけを抜き出したもの
    cat > "$TMP/integration.zsh" <<'END'
zmodload zsh/parameter
__fzf_options="options=(${(j: :)${(kv)options[@]}})"
{
    if [[ -o interactive ]]; then
        fzf-file-widget() { : }; zle -N fzf-file-widget; bindkey -M emacs '^T' fzf-file-widget
        fzf-cd-widget() { : }; zle -N fzf-cd-widget; bindkey -M emacs '\ec' fzf-cd-widget
        fzf-history-widget() { : }; zle -N fzf-history-widget; bindkey -M emacs '^R' fzf-history-widget
        fzf-completion() { : }; zle -N fzf-completion; bindkey '^I' fzf-completion
    fi
} always {
    eval $__fzf_options
}
END
    case "$1" in
        # 一時ディレクトリのパスは書き込まず、スクリプト自身の場所から求める
        new) printf '#!/bin/sh\n[ "$1" = --zsh ] && exec /bin/cat "${0%%/*}/../integration.zsh"\nexit 1\n' > "$TMP/bin/fzf" ;;
        old) printf '#!/bin/sh\necho "unknown option: $1" >&2\nexit 2\n' > "$TMP/bin/fzf" ;;
        none) return 0 ;;
    esac
    chmod +x "$TMP/bin/fzf"
}

# run_zsh terminal|none|stdin: 一時 HOME の設定で zsh -i -c を実行し、定義されたものを $TMP/out に出させる。
# terminal は疑似端末の中、none は端末の無い新しいセッション、stdin は疑似端末の中で標準入力だけが端末でない場合
run_zsh() {
    local cmd=(env -i HOME="$TMP/home" PATH="$TMP/bin" TERM=xterm-256color LANG=C "$ZSH_BIN" -i -c "$REPORT")
    RC=0
    case "$1" in
        terminal) python3 -I "$PTY" "$TMP/tty" "${cmd[@]}" ;;
        none) python3 -I "$PTY" --no-terminal "${cmd[@]}" ;;
        stdin) python3 -I "$PTY" "$TMP/tty" /bin/sh -c 'exec "$@" < /dev/null' - "${cmd[@]}" ;;
    esac > "$TMP/out" 2> "$TMP/err" < /dev/null || RC=$?
}
# 定義されたウィジェット、キー、フォールバックの印を出す。最後の行は、設定の最後まで進んだことの確認
# shellcheck disable=SC2016
REPORT='for name in fzf-file-widget fzf-cd-widget fzf-history-widget fzf-completion; do
    (( ! $+functions[$name] )) || print -r -- "$name ${widgets[$name]-}"
done
print -r -- "keys $(bindkey "^T") $(bindkey "\ec") $(bindkey "^R") $(bindkey "^I")"
print -r -- "fallback ${FALLBACK-no}"'
LOADED='fzf-file-widget user:fzf-file-widget
fzf-cd-widget user:fzf-cd-widget
fzf-history-widget user:fzf-history-widget
fzf-completion user:fzf-completion
keys "^T" fzf-file-widget "^[c" fzf-cd-widget "^R" fzf-history-widget "^I" fzf-completion
fallback no'

# starts_well: 直前の run_zsh が、終了コード 0 で、標準エラーに何も出さなかった
starts_well() {
    check "$1: 終了コードが 0" is_equal "$RC" 0
    check "$1: 標準エラーに何も出さない" is_quiet
}
# loaded: 定義されたウィジェットの数と、フォールバックを読み込んだか
loaded() { echo "$(grep -c ' user:' "$TMP/out") $(grep '^fallback' "$TMP/out")"; }

zshrc_checks() {
    e_header "FZ-02: 端末があるときだけ、統合スクリプトを読み込む（Z-2）"
    test_require zsh "FZ-02、FZ-03" || return 0
    test_require python3 "FZ-02、FZ-03" || return 0
    new_home new
    run_zsh terminal
    starts_well "端末がある"
    check "端末がある: ウィジェット、キー、補完が定義される" is_equal "$(cat "$TMP/out")" "$LOADED"
    run_zsh stdin
    starts_well "標準入力だけが端末でない"
    check "標準入力だけが端末でない: 端末があるときと同じ" is_equal "$(cat "$TMP/out")" "$LOADED"
    run_zsh none
    starts_well "端末が無い"
    check "端末が無い: 何も定義しない" is_equal "$(loaded)" "0 fallback no"

    # 条件を、常に成り立つものに置き換えた写し
    awk -v want="$CONDITION" '{ i = index($0, want); if (i) $0 = substr($0, 1, i - 1) "true" substr($0, i + length(want)) } 1' \
        "$ZSHRC" > "$TMP/home/.zshrc"
    run_zsh none
    check "対照: 条件を外すと、端末が無いときにメッセージが出る" reports_message

    e_header "FZ-03: fzf --zsh が無い古い fzf のための ~/.fzf.zsh も、同じ条件にする"
    new_home old
    echo 'FALLBACK=yes' > "$TMP/home/.fzf.zsh"
    run_zsh terminal
    starts_well "端末がある"
    check "端末がある: ~/.fzf.zsh を読み込む" is_equal "$(loaded)" "0 fallback yes"
    run_zsh none
    starts_well "端末が無い"
    check "端末が無い: ~/.fzf.zsh を読み込まない" is_equal "$(loaded)" "0 fallback no"
    new_home none
    run_zsh terminal
    starts_well "fzf が無い"
}

ZSH_BIN="$(command -v zsh)" || ZSH_BIN=""
zinit_checks
zshrc_checks

if [ "$ERR" -eq 0 ]; then
    e_success "すべての fzf の設定のテストが成功しました"
else
    e_failure "一部の fzf の設定のテストが失敗しました"
fi
exit "$ERR"
