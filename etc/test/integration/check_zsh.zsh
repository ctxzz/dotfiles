# zsh の設定が読み込まれたことを確かめる。run.sh の段階 7 が「zsh -i -c」の中で source する。
# 設計: docs/design/03c-integration-tests.md 3.7 節
#
# 設定を読み込んでいない zsh も、終了コード 0 で、標準エラーが空になる。そのため、設定の結果を調べる。
# 結果は標準出力に出す。標準エラーは、zsh と設定が出すものだけにしておく。
() {
    local name
    integer bad=0

    # .zsh/60_zinit.zsh が読み込まれた
    if (( ! $+functions[zinit] )); then
        print -r -- "関数 zinit がありません"
        bad=1
    fi
    # .zshenv が PATH を整え、mise の導入物が使える。fzf-tmux は、zinit が使えるようにする
    for name in mise nvim fzf zoxide fzf-tmux; do
        if (( ! $+commands[$name] )); then
            print -r -- "コマンド $name が見つかりません"
            bad=1
        fi
    done
    # fzf の本体は、zinit のものではない（zinit から使うのは fzf-tmux だけ）
    if [[ ${commands[fzf]-} == ${XDG_DATA_HOME:-$HOME/.local/share}/zinit/* ]]; then
        print -r -- "fzf が zinit のディレクトリのものです: $commands[fzf]"
        bad=1
    fi
    # .zsh/00_base.zsh が mise activate zsh を評価した。評価しなくても、.zshenv が足す shims に
    # よってコマンドは見つかるので、別に確かめる
    if [[ ${MISE_SHELL-} != zsh ]]; then
        print -r -- "MISE_SHELL が zsh ではありません（mise activate zsh が評価されていません）"
        bad=1
    fi

    # 最後まで実行されたことを示す目印（run.sh の ZSH_MARK と同じもの）
    print -r -- "integration: check_zsh.zsh finished"
    return $bad
}
