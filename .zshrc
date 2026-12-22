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

# 補完システムの初期化（プラグイン読み込み後に一度だけ）
autoload -Uz compinit
if [[ -n ${ZDOTDIR:-$HOME}/.zcompdump(#qN.mh+24) ]]; then
    compinit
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
if (( $+commands[fzf] )); then
    source <(fzf --zsh 2>/dev/null)
fi
if (( ! $+functions[fzf-history-widget] )) && [[ -f ~/.fzf.zsh ]]; then
    source ~/.fzf.zsh
fi
