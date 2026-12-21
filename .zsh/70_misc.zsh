# 補完の zstyle は 20_completion.zsh にまとめている

# Menu select
zmodload -i zsh/complist

autoload -Uz cdr
autoload -Uz history-search-end

# fzfの設定
export FZF_DEFAULT_OPTS='
--extended
--ansi
--multi
--bind=ctrl-u:page-up
--bind=ctrl-d:page-down
--bind=ctrl-z:toggle-all
'
