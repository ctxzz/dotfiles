DOTPATH    := $(realpath $(dir $(lastword $(MAKEFILE_LIST))))

# make -j でも、ターゲットを 1 つずつ順に実行する。install: update deploy init は、
# 依存を並べただけでは、並列実行のときに順序が保証されないためである。
# このリポジトリに、並列に実行して意味のあるターゲットは無い。
.NOTPARALLEL:

# $HOME へリンクするもの。作業ツリーのワイルドカードでは決めない。
# 追跡されていないもの（.claude/ や .env など）が $HOME にリンクされるのを防ぐためである。
# 直下にドットで始まるファイルを追加したら、ここか NOT_DEPLOYED のどちらかに書く
# （etc/test/deploy_test.sh が食い違いを検出する）。
DOTFILES := .bash_profile .bashrc .gitconfig \
            .tmux .tmux.conf \
            .zsh .zshenv .zshrc \
            bin

# 直下にあるが $HOME へはリンクしないもの。
NOT_DEPLOYED := .config .dockerignore .github .gitignore .gitmodules

# claude/ (dot-less so Claude Code ignores it while editing this repo) is
# linked item-by-item into ~/.claude so Claude Code's runtime state there
# (projects/, history/, settings.local.json, global skills, ...) is preserved.
# Skills are linked per-directory for the same reason, and hook scripts per-file.
CLAUDE_FILES  := CLAUDE.md settings.json ai.env
# 追跡されていないものの名前がレシピに展開されるのを防ぐため、skill（claude/skills/ の下の
# ディレクトリの名前）も hook のスクリプトも、ワイルドカードでは決めない。
# 追加したら、ここに書く（deploy_test.sh が食い違いを検出する）。
CLAUDE_SKILLS := clean-branches commit commit-help diagnose gen-image \
                 linear-cycle-review linear-dispatch linear-sweep linear-task-creator \
                 review-image write-a-skill
CLAUDE_HOOKS  := claude/hooks/check-shell.sh

# link SRC DST: replace DST with a symlink to SRC. A real file/dir already at DST
# is moved aside to DST.bak.<timestamp> instead of being overwritten or, for a
# directory, having the link created inside it. If it cannot be moved aside, link
# fails and leaves it alone.
LINK = link() { \
	if [ -e "$$2" ] && [ ! -L "$$2" ]; then \
		mv -v "$$2" "$$2.bak.$$(date +%Y%m%d%H%M%S)" || return 1; \
	fi; \
	ln -sfnv "$$1" "$$2"; \
}

# unlink DST: remove DST only if it is a symlink pointing into this repo, so
# clean never touches real files or links owned by something else.
UNLINK = unlink_own() { \
	if [ -L "$$1" ]; then \
		case "$$(readlink "$$1")" in \
			"$(DOTPATH)"/*) rm -v "$$1" ;; \
			*) echo "skip (not linked to $(DOTPATH)): $$1" ;; \
		esac; \
	fi; \
}

# claude_unsafe: ~/.claude がリポジトリ内を指すリンクか、壊れたリンクなら、理由を
# 標準エラーに出して 0 を返す。このとき Claude 関連のリンクを張ると、追跡対象の
# ファイルが自分自身へのリンクに置き換わることがあるため、deploy と clean は触れない。
# レシピのシェルは /bin/sh なので、link.sh の関数は bash で読み込んで呼ぶ。
CLAUDE_UNSAFE = claude_unsafe() { \
	state="$$(bash -c '. "$$1/etc/lib/link.sh" && claude_home_state "$$2/.claude" "$$1"' _ '$(DOTPATH)' '$(HOME)')"; \
	case "$$state" in \
		dir|absent|outside) return 1 ;; \
		inside) echo "warning: ~/.claude がリポジトリ内（$$(cd -P '$(HOME)/.claude' && pwd -P)）を指しています。" >&2 ;; \
		broken) echo "warning: ~/.claude が壊れたリンク、またはディレクトリではありません。" >&2 ;; \
		*) echo "error: ~/.claude の状態を確認できません。" >&2; exit 1 ;; \
	esac; \
}

# claude_hooks_unsafe: ~/.claude/hooks がリンクか、ディレクトリでなければ、理由を標準エラーに
# 出して 0 を返す。リポジトリの claude/hooks を指していると、配置先が追跡しているファイル
# そのものになり、自分自身へのリンクに置き換わる。ほかの場所を指していても、利用者が
# 別の仕組みで管理しているディレクトリなので、deploy と clean は触れない。
CLAUDE_HOOKS_UNSAFE = claude_hooks_unsafe() { \
	state="$$(bash -c '. "$$1/etc/lib/link.sh" && claude_hooks_state "$$2/.claude/hooks"' _ '$(DOTPATH)' '$(HOME)')"; \
	case "$$state" in \
		dir|absent) return 1 ;; \
		link) echo "warning: ~/.claude/hooks がリンクです。" >&2 ;; \
		other) echo "warning: ~/.claude/hooks がディレクトリではありません。" >&2 ;; \
		*) echo "error: ~/.claude/hooks の状態を確認できません。" >&2; exit 1 ;; \
	esac; \
}

all: install

help:
	@echo "make list			#=> Show dot files linked into your home directory"
	@echo "make deploy			#=> Create symlink to home directory"
	@echo "make init			#=> Install what is missing and place config files (safe to re-run; FORCE=1 overwrites)"
	@echo "make upgrade			#=> Upgrade Homebrew packages and mise tools (does not upgrade Linux OS packages)"
	@echo "make macos-defaults		#=> Write macOS system settings, then restart Finder, Dock and the menu bar"
	@echo "make login-shell		#=> Change the login shell to zsh"
	@echo "make test			#=> Test dotfils and init scripts"
	@echo "make doctor			#=> Diagnose this machine (read-only; DOCTOR_ARGS=\"--only mise --deep\")"
	@echo "make doctor-verbose		#=> Same as doctor, with details"
	@echo "make test-container              #=> Test in Podman container (default: OS=ubuntu)"
	@echo "make test-container OS=ubuntu   #=> ubuntu / fedora / arch / macos / windows"
	@echo "make test-container-full OS=... #=> Same + make init (package install)"
	@echo "make update			#=> Fast-forward the current branch and sync submodules to the recorded commits"
	@echo "make install			#=> Run make update, deploy, init"
	@echo "make lint-fix			#=> Apply shellcheck auto-fixes to scripts (modifies files)"
	@echo "make clean			#=> Remove symlinks created by deploy (only those pointing into this repo)"
	@echo "make uninstall			#=> make clean, then delete this repo (refuses if Claude Code state is inside it)"

list:
	@failed=0; $(foreach val, $(DOTFILES), /bin/ls -dF $(val) || failed=1;) exit "$$failed"

# deploy と clean は、すべてのリンクを 1 つのシェルで扱う。途中の失敗が後続の成功で隠れず、
# 失敗のあとも残りを処理するよう、failed に記録し、最後に失敗として終わる。
# Claude Code 関連の処理は、途中の exit が nvim を止めないよう、( ) の中で行う。
# ~/.config は DOTFILES に含めない（手動で管理する）ので、nvim だけを個別にリンクする。
deploy:
	@echo '==> Start to deploy dotfiles to home directory.'
	@echo ''
	@$(LINK); $(CLAUDE_UNSAFE); $(CLAUDE_HOOKS_UNSAFE); \
	failed=0; \
	$(foreach val, $(DOTFILES), link "$(abspath $(val))" "$(HOME)/$(val)" || failed=1;) \
	echo ''; \
	( if claude_unsafe; then \
		echo '         Claude Code の設定と skill のリンクは更新しません。' >&2; \
		echo '         README の「~/.claude の移行」を参照してください。' >&2; \
	else \
		mkdir -p "$(HOME)/.claude/skills" || exit 1; \
		failed=0; \
		$(foreach f, $(CLAUDE_FILES), link "$(abspath claude/$(f))" "$(HOME)/.claude/$(f)" || failed=1;) \
		$(foreach s, $(CLAUDE_SKILLS), \
			if [ ! -d "$(abspath claude/skills/$(s))" ]; then \
				echo "error: skill のディレクトリがありません: claude/skills/$(s)" >&2; failed=1; \
			elif [ -e "$(HOME)/.claude/skills/$(s)" ] && [ ! -L "$(HOME)/.claude/skills/$(s)" ]; then \
				echo "skip (coexists with global skill): $(s)"; \
			else \
				ln -sfnv "$(abspath claude/skills/$(s))" "$(HOME)/.claude/skills/$(s)" || failed=1; \
			fi;) \
		if claude_hooks_unsafe; then \
			echo '         hook のスクリプトのリンクは更新しません。' >&2; \
			echo '         実ディレクトリに変えてから、make deploy をやり直してください。' >&2; \
		else \
			mkdir -p "$(HOME)/.claude/hooks" || exit 1; \
			$(foreach h, $(CLAUDE_HOOKS), \
				if [ ! -f "$(abspath $(h))" ]; then \
					echo "error: hook のスクリプトがありません: $(h)" >&2; failed=1; \
				else \
					link "$(abspath $(h))" "$(HOME)/.claude/hooks/$(notdir $(h))" || failed=1; \
				fi;) \
		fi; \
		exit "$$failed"; \
	fi ) || failed=1; \
	echo ''; \
	{ mkdir -p "$(HOME)/.config" && link "$(abspath nvim)" "$(HOME)/.config/nvim"; } || failed=1; \
	[ "$$failed" -eq 0 ] || { echo 'error: リンクの一部を張れませんでした。' >&2; exit 1; }

init:
	@DOTPATH="$(DOTPATH)" bash "$(DOTPATH)/etc/init/init.sh"

# 導入済みのものの更新。make init と make install には含めない。
upgrade:
	@DOTPATH="$(DOTPATH)" bash "$(DOTPATH)/etc/init/upgrade.sh"

# make init から分けたもの。OS の設定を変えるため、明示的に頼まれたときだけ実行する。
macos-defaults:
	@DOTPATH="$(DOTPATH)" bash "$(DOTPATH)/etc/init/osx/macos_defaults.sh"

login-shell:
	@DOTPATH="$(DOTPATH)" bash "$(DOTPATH)/etc/init/login_shell.sh"

test:
	@DOTPATH="$(DOTPATH)" bash "$(DOTPATH)/etc/test/test.sh"

doctor:
	@DOTPATH="$(DOTPATH)" bash "$(DOTPATH)/etc/doctor/doctor.sh" $(DOCTOR_ARGS)

doctor-verbose:
	@DOTPATH="$(DOTPATH)" bash "$(DOTPATH)/etc/doctor/doctor.sh" --verbose $(DOCTOR_ARGS)

# deploy が張るリンクの機械可読な一覧（doctor / テスト用）。
# 1 行 1 件: KIND<TAB>SRC<TAB>DST。KIND は file または skill。
list-links:
	@$(foreach val, $(DOTFILES), printf 'file\t%s\t%s\n' '$(abspath $(val))' '$(HOME)/$(val)';)
	@$(foreach f, $(CLAUDE_FILES), printf 'file\t%s\t%s\n' '$(abspath claude/$(f))' '$(HOME)/.claude/$(f)';)
	@$(foreach s, $(CLAUDE_SKILLS), printf 'skill\t%s\t%s\n' '$(abspath claude/skills/$(s))' '$(HOME)/.claude/skills/$(s)';)
	@$(foreach h, $(CLAUDE_HOOKS), printf 'file\t%s\t%s\n' '$(abspath $(h))' '$(HOME)/.claude/hooks/$(notdir $(h))';)
	@printf 'file\t%s\t%s\n' '$(abspath nvim)' '$(HOME)/.config/nvim'

# テスト用。$HOME へリンクしない直下の名前を 1 行 1 件で出力する。
list-not-deployed:
	@$(foreach val, $(NOT_DEPLOYED), printf '%s\n' '$(val)';)

# テスト用。uninstall が削除の対象にする DOTPATH を出力する。
print-dotpath:
	@printf '%s\n' '$(DOTPATH)'

lint-fix:
	@DOTPATH="$(DOTPATH)" bash "$(DOTPATH)/etc/test/shellcheck_fix.sh"

test-container:
	@bash "$(DOTPATH)/etc/test/run_container.sh" $(OS)

test-container-full:
	@bash "$(DOTPATH)/etc/test/run_container.sh" $(OS) --init

update:
	git pull --ff-only
	git submodule update --init --recursive

install: update deploy init
	@exec $$SHELL

clean:
	@echo 'Remove symlinks created by deploy from your home directory...'
	@$(UNLINK); $(CLAUDE_UNSAFE); $(CLAUDE_HOOKS_UNSAFE); \
	failed=0; \
	$(foreach val, $(DOTFILES), unlink_own "$(HOME)/$(val)" || failed=1;) \
	( if claude_unsafe; then \
		echo '         Claude Code の設定と skill のリンクは削除しません。' >&2; \
	else \
		failed=0; \
		$(foreach f, $(CLAUDE_FILES), unlink_own "$(HOME)/.claude/$(f)" || failed=1;) \
		$(foreach s, $(CLAUDE_SKILLS), unlink_own "$(HOME)/.claude/skills/$(s)" || failed=1;) \
		if claude_hooks_unsafe; then \
			echo '         hook のスクリプトのリンクは削除しません。' >&2; \
		else \
			$(foreach h, $(CLAUDE_HOOKS), unlink_own "$(HOME)/.claude/hooks/$(notdir $(h))" || failed=1;) \
		fi; \
		exit "$$failed"; \
	fi ) || failed=1; \
	unlink_own "$(HOME)/.config/nvim" || failed=1; \
	[ "$$failed" -eq 0 ] || { echo 'error: リンクの一部を削除できませんでした。' >&2; exit 1; }

# 保護の確認が失敗したら、make の規則により clean も削除も実行されない。
# $(MAKE) を含む行は make -n でも実行されるため、他のコマンドを同居させない。
# 3 行目にも確認を置くのは、エラーを無視する make -i で起動されても削除しないため。
# その場合も clean までは実行される（リンクは make deploy で戻せる）。
uninstall:
	@bash -c '. "$$1/etc/lib/link.sh" && uninstall_guard "$$2" "$$1"' _ '$(DOTPATH)' '$(HOME)'
	@$(MAKE) clean
	@bash -c '. "$$1/etc/lib/link.sh" && uninstall_guard "$$2" "$$1"' _ '$(DOTPATH)' '$(HOME)' && rm -rf "$(DOTPATH)"
