# 基本コマンドのエイリアス
# eza があれば ls の代わりに使う。無ければ OS に合った色付き ls にフォールバック
# （`ls -G` は BSD では色付け、GNU では「グループ非表示」と意味が異なる）
if (( $+commands[eza] )); then
    alias ls='eza --group-directories-first'
    alias ll='ls -l --git'
    alias la='ls -a'
    alias lla='ls -la --git'
    alias l='ls -F'
    alias lt='ls --tree --level=2'
else
    if ls --color=auto -d . &>/dev/null; then
        alias ls='ls --color=auto'
    else
        alias ls='ls -G'
    fi
    alias ll='ls -l'
    alias la='ls -A'
    alias lla='ls -lA'
    alias l='ls -CF'
fi
alias rm='rm -i'
alias cp='cp -i'
alias mv='mv -i'
alias df='df -h'
alias du='du -h'
alias free='free -m'
alias grep='grep --color=auto'
alias fgrep='fgrep --color=auto'
alias egrep='egrep --color=auto'
alias diff='diff -u'

# Git関連のエイリアス
alias ga='git add'
alias gd='git diff'
alias gs='git status'
alias gp='git push'
alias gb='git branch'
alias gco='git checkout'
alias gf='git fetch'
alias gc='git commit'
alias gcm='git commit -m'
alias gpl='git pull'
alias gcl='git clone'
alias gl='git log'
alias glo='git log --oneline'
alias glg='git log --graph'
alias gst='git stash'
alias gstp='git stash pop'

# ディレクトリ移動のエイリアス
alias ..='cd ..'
alias ...='cd ../..'
alias ....='cd ../../..'
alias .....='cd ../../../..'
alias ~='cd ~'
alias -- -='cd -'

# プロセスのエイリアス
# ps 自体は上書きしない（`ps -p PID` などの引数付き呼び出しが壊れるため）
alias psa='ps aux'
alias psg='ps aux | grep'

# システム関連のエイリアス
alias sudo='sudo '
alias su='su -'
alias reboot='sudo reboot'
alias shutdown='sudo shutdown -h now'
alias poweroff='sudo poweroff'

# ネットワーク関連のエイリアス
alias ip='ip -color'
alias ipconfig='ifconfig'
alias netstat='netstat -tulanp'
alias ports='netstat -tulanp'
alias listen='lsof -i'

# 開発関連のエイリアス
alias py='python'
alias py3='python3'
alias pip='pip3'
alias venv='python3 -m venv'
alias activate='source venv/bin/activate'

# Docker関連のエイリアス
alias d='docker'
# Compose v2（`docker compose`）。docker が無く podman だけの環境では podman compose
if (( ! $+commands[docker] && $+commands[podman] )); then
    alias dc='podman compose'
else
    alias dc='docker compose'
fi
alias dps='docker ps'
alias di='docker images'
alias dex='docker exec -it'

# Kubernetes関連のエイリアス
alias k='kubectl'
alias kg='kubectl get'
alias kd='kubectl describe'
alias kl='kubectl logs'
alias ka='kubectl apply -f'
alias kx='kubectl exec -it'

# mise関連のエイリアス
alias mi='mise'
alias mii='mise install'
alias miu='mise use'
alias mig='mise use --path "$(_mise_user_config)"'
alias mil='mise list'
alias mila='mise ls --all'
alias mic='mise current'
alias mir='mise run'
alias miw='mise watch'
alias mid='mise doctor'
alias mip='mise prune'
alias mix='mise exec'
alias miup='mise self-update'
alias miconf='mise config'
alias mils='mise ls'
alias milsr='mise ls-remote'

# その他の便利なエイリアス
alias c='clear'
alias h='history'
alias j='jobs -l'
alias path='echo -e ${PATH//:/\\n}'
alias now='date +"%T"'
alias nowtime=now
alias nowdate='date +"%d-%m-%Y"'
# vim/vi/v は nvim があれば nvim、無ければ vim にフォールバック
if (( $+commands[nvim] )); then
    alias vim='nvim'
    alias vi='nvim'
    alias v='nvim'
else
    alias vi='vim'
    alias v='vim'
fi
alias s='source'
alias zshrc='vim ~/.zshrc'
alias reload='source ~/.zshrc'
alias q='exit'
alias :q='exit'
alias bye='exit'
alias quit='exit'
alias x='exit'
