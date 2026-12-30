# vim:ft=zsh

# 固定するコミットの一覧（zinit.lock）を読む。読めないものや形式の違う行は、何も表示せずに
# 読み飛ばし、固定なしで続ける。問題は make doctor とテストが見つける（docs/design/05b-sources.md）
typeset -gA _zinit_lock=()
() {
    emulate -L zsh
    local repo commit rest
    [[ -f $1 && -r $1 ]] || return 0
    while read -r repo commit rest || [[ -n $repo ]]; do
        [[ $repo != \#* && -z $rest && ${#commit} -eq 40 && $commit != *[^0-9a-f]* ]] || continue
        # 同じ名前の行が 2 つあれば、はじめの行を使う（etc/lib/zinit.sh と同じ）
        [[ -n ${_zinit_lock[$repo]-} ]] || _zinit_lock[$repo]=$commit
    done < "$1"
} "${${(%):-%x}:h}/zinit.lock"

# git と zinit（git -C を使う）は、リポジトリの場所を指す環境変数があると、別のリポジトリを変えてしまう。
# 本体とプラグインを取得し終わるまで、export だけを外す（値はそのまま残る）。always で必ず元に戻す。
# どの変数を対象にするかは、docs/design/05b-sources.md 9.4 節にある
typeset -ga _zinit_git_env=()
() {
    emulate -L zsh
    local name
    for name in GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_COMMON_DIR GIT_OBJECT_DIRECTORY \
        GIT_ALTERNATE_OBJECT_DIRECTORIES GIT_NAMESPACE GIT_QUARANTINE_PATH; do
        [[ ${(Pt)name} == *export* ]] || continue
        _zinit_git_env+=($name)
        typeset -g +x $name
    done
}

{   # 行の形を変えないため、字下げしない。終わりは、下の always

# zinitのインストール
# 一時ディレクトリで固定したコミットを取り出し、できあがってから名前を変える。
# 失敗しても、中途半端な本体や、固定と違う本体を、次の起動に残さない
if [[ ! -f $ZINIT_HOME/zinit.zsh ]]; then
    print -P "%F{33}▓▒░ %F{220}Installing %F{33}DHARMA%F{220} Initiative Plugin Manager (%F{33}zdharma-continuum/zinit%F{220})…%f"
    () {
        emulate -L zsh
        local tmp
        # 空のディレクトリだけは取り除く。中身があれば、消さずに失敗する
        command rmdir -- "$ZINIT_HOME" 2>/dev/null
        if [[ -e $ZINIT_HOME ]]; then
            print -r -- "既にあるため、取得しません: $ZINIT_HOME" >&2
            return 1
        fi
        command mkdir -p -- "${ZINIT_HOME:h}" || return 1
        tmp="$(command mktemp -d "${ZINIT_HOME:h}/.zinit-XXXXXX")" || return 1
        {
            command git clone https://github.com/zdharma-continuum/zinit "$tmp/zinit.git" || return 1
            [[ -z $1 ]] || command git -C "$tmp/zinit.git" checkout --quiet --detach "$1" || return 1
            # 取得の間に、別のシェルが先に入れていれば、それを使う
            [[ -e $ZINIT_HOME ]] || command mv -- "$tmp/zinit.git" "$ZINIT_HOME"
        } always {
            command rm -rf -- "$tmp"
        }
    } "${_zinit_lock[zdharma-continuum/zinit]-}" && \
        print -P "%F{33}▓▒░ %F{34}Installation successful.%f%b" || \
        print -P "%F{160}▓▒░ The clone has failed.%f%b"
fi

# 本体を取得できなかったときは、プラグインなしで続ける。次の起動で、もう一度取得する
[[ -f $ZINIT_HOME/zinit.zsh ]] || return 0

source "$ZINIT_HOME/zinit.zsh"
autoload -Uz _zinit
(( ${+_comps} )) && _comps[zinit]=_zinit

# 各プラグインの ver は、zinit.lock のコミットである。記録が無ければ空になり、固定なしで読み込む。
# zinit ice は 1 行にまとめる。2 行に分けると、前の行の指定（ver を含む）は捨てられる。
# zinit light "<owner>/<repo>" の行は、make doctor とテストも読むので、形を変えない

# 自動補完
zinit ice ver"${_zinit_lock[zsh-users/zsh-completions]-}"
zinit light "zsh-users/zsh-completions"

# シンタックスハイライト
zinit ice ver"${_zinit_lock[zsh-users/zsh-syntax-highlighting]-}"
zinit light "zsh-users/zsh-syntax-highlighting"

# 履歴検索
zinit ice ver"${_zinit_lock[zsh-users/zsh-history-substring-search]-}"
zinit light "zsh-users/zsh-history-substring-search"

# 自動提案
zinit ice ver"${_zinit_lock[zsh-users/zsh-autosuggestions]-}"
zinit light "zsh-users/zsh-autosuggestions"

# fzf-tmux（10_functions.zsh の関数が使う）。リポジトリを取得し、bin/ を PATH に足す。
# fzf の本体は、ここでは入れない（Linux は mise、macOS は Homebrew が入れる）。リリースのバイナリには
# fzf-tmux が無く、同じプラグインをバイナリとして先に取得すると、リポジトリは取得されない
zinit ice as"program" pick"bin/fzf-tmux" ver"${_zinit_lock[junegunn/fzf]-}"
zinit light "junegunn/fzf"

# プロンプトテーマ
zinit ice pick"async.zsh" src"pure.zsh" ver"${_zinit_lock[sindresorhus/pure]-}"
zinit light "sindresorhus/pure"

} always {
    () {
        emulate -L zsh
        local name
        for name in $_zinit_git_env; do typeset -gx $name; done
    }
    unset _zinit_lock _zinit_git_env
}

# 各設定ファイルは .zshrc が読み込む（ここで再読込すると全設定が二重になる）
# compinit も .zshrc 側で一度だけ実行する
