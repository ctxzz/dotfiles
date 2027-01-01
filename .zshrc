# 基本設定
umask 022
limit coredumpsize 0

# プロンプト設定
PROMPT='%n$ '

# Vimから呼び出された場合は設定をスキップ
if [[ -n $VIMRUNTIME ]]; then
    return 0
fi

# tmuxの自動アタッチは mosh 接続時のみ発動する（_mosh_tmux_autoattach）。
# 関数は .zsh/10_functions.zsh で定義され、下の .zsh 読み込み後に呼び出す。

# ローカル設定の読み込み
if [[ -f ~/.zshrc.local ]]; then
    source ~/.zshrc.local
fi

# zsh設定ファイルの読み込み
# （brew / mise / direnv などの初期化は .zsh/00_base.zsh に集約）
if [[ -d ~/.zsh ]]; then
    for f in ~/.zsh/[0-9]*.(sh|zsh)
    do
        [[ -x $f ]] || source "$f"
    done
    unset f
fi

# mosh 接続時のみ tmux に自動アタッチ（関数は .zsh/10_functions.zsh で定義）。
# 発動時は exec で tmux に置き換わるため、以降の初期化は新しいシェル側で実行される。
if (( $+functions[_mosh_tmux_autoattach] )); then
    _mosh_tmux_autoattach
fi

# 補完システムの初期化（プラグイン読み込み後に一度だけ）。
# 全体の確認は、.zcompdump の更新から約 24 時間（実際には、25 時間を過ぎてから）たったときだけ行う。
# compinit は、補完の関数の数が同じならファイルを書き直さないので、確認のあとで更新の時刻を新しくする。
# しないと、起動のたびに確認が走る。
# compinit が途中でやめたとき（安全でない場所の質問に n と答えたとき）は、次の起動でもう一度確認する。
# ディレクトリに書けないときも同じ。作り直しに失敗した古い中身を、新しいものとして扱わないためである。
autoload -Uz compinit
if [[ -f ${ZDOTDIR:-$HOME}/.zcompdump && ! -r ${ZDOTDIR:-$HOME}/.zcompdump ]]; then
    # 読めないと compinit がエラーを出すので、使わずに初期化し、置き換えられるなら作り直す。
    # -d は保存を有効に戻すので、-D を後に書く。逆にすると、/dev/null を置き換えようとする
    compinit -d /dev/null -D && _comp_dumpfile=${ZDOTDIR:-$HOME}/.zcompdump && compdump 2>/dev/null
elif [[ -n ${ZDOTDIR:-$HOME}/.zcompdump(#qN.mh+24) ]]; then
    compinit && [[ -w ${ZDOTDIR:-$HOME} ]] && command touch -c -- "${ZDOTDIR:-$HOME}/.zcompdump" 2>/dev/null
else
    compinit -C
fi

# zinit プラグインが compinit 前に呼んだ compdef を反映する
(( $+functions[zinit] )) && zinit cdreplay -q

# zoxide（ディレクトリジャンプ: z / zi）。compinit の後に初期化する必要がある
if (( $+commands[zoxide] )); then
    eval "$(zoxide init zsh)"
fi

# fzf のキーバインド（Ctrl-R / Ctrl-T / Alt-C）と補完。
# fzf 0.48+ は `fzf --zsh` で統合スクリプトを出力する。古い fzf では
# インストーラが生成した ~/.fzf.zsh にフォールバックする。
# どちらも行の編集（zle）が無いと使えず、端末の無いシェルでは、統合スクリプトが最後に zle を on に
# 戻せずにメッセージを出すため、端末があるときだけ読み込む。TTY は、zsh が zle に使う端末の名前で、
# 端末を開けなかったときに空になる。[[ -t 0 ]] は標準入力しか見ず、[[ -o zle ]] は端末が無くても
# 真になるので、使わない。
if [[ -n $TTY ]]; then
    if (( $+commands[fzf] )); then
        source <(fzf --zsh 2>/dev/null)
    fi
    if (( ! $+functions[fzf-history-widget] )) && [[ -f ~/.fzf.zsh ]]; then
        source ~/.fzf.zsh
    fi
fi
