# 環境変数（LANG / EDITOR / PAGER / 履歴など）は .zshenv で定義している。
# ここでは対話シェル向けのツール初期化だけを行う。

# Homebrewの設定（mise / direnv より先にPATHを通す）
if [[ -x /opt/homebrew/bin/brew ]]; then
    eval "$(/opt/homebrew/bin/brew shellenv)"
fi

# direnv設定
if command -v direnv &> /dev/null; then
    eval "$(direnv hook zsh)"
fi

# mise設定
if command -v mise &> /dev/null; then
    eval "$(mise activate zsh)"
fi
