# 環境変数（LANG / EDITOR / PAGER / 履歴など）は .zshenv で定義している。
# ここでは対話シェル向けのツール初期化だけを行う。

# Homebrewの設定（mise / direnv より先にPATHを通す）
if [[ -x /opt/homebrew/bin/brew ]]; then
    eval "$(/opt/homebrew/bin/brew shellenv)"
    # brew shellenv は FPATH を export する。子のプロセスがそれを引き継ぐと、zsh の更新で
    # 消えた古い版の関数の場所を探し続ける。fpath の中身は残し、export だけを外す
    # （~/.zprofile の brew shellenv が export した分も、ここで外れる）
    typeset +x FPATH
fi

# direnv設定
if command -v direnv &> /dev/null; then
    eval "$(direnv hook zsh)"
fi

# mise設定
if command -v mise &> /dev/null; then
    eval "$(mise activate zsh)"
fi
