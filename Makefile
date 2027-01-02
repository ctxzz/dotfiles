DOTPATH    := $(realpath $(dir $(lastword $(MAKEFILE_LIST))))

# レシピは DOTPATH と HOME を引用符で囲んで /bin/sh に渡す。引用符の中でも特別な意味を持つ
# 文字があると、別のパスとして解釈され、uninstall が確認した場所と違う場所を削除しうる。
# タブは、list-links の列の区切りと区別できない。
# そこで、読み込みの段階で拒否する。$(error) は make -i でも make -n でも無視されない。
# 空白、日本語、ほかの記号は、引用符の中でそのままの文字になるので拒否しない。
#
# 文字を変数に書くときの注意：
# - $ は $$ と書く。
# - 行末の \ は行の継続になるので、空の変数を後ろに置く。
# - 値の前後の空白は捨てられるので、タブは空の変数で挟む。
# - 改行は、空行 2 つの define で作る（最後の改行は値に含まれない）。
# - 環境変数とコマンドラインの HOME は、参照するたびに中の $ が展開される。$(value) で、
#   展開する前の値を調べる（$(HOME) では $ が消え、$(shell ...) なら実行される）。
#   MAKEFLAGS の中の値と「HOME:=...」は、読み込む前に make が解釈するので、元の値は分からない。
EMPTY     :=
SQUOTE    := '
DQUOTE    := "
BACKQUOTE := `
DOLLAR    := $$
BACKSLASH := \$(EMPTY)
TAB       := $(EMPTY)	$(EMPTY)
define NEWLINE


endef

# unsafe_chars NAME: 変数 NAME の値に含まれる、対応していない文字の名前を並べる
unsafe_chars = $(strip \
	$(if $(findstring $(SQUOTE),$(value $(1))),単一引用符) \
	$(if $(findstring $(DQUOTE),$(value $(1))),二重引用符) \
	$(if $(findstring $(BACKQUOTE),$(value $(1))),バッククォート) \
	$(if $(findstring $(DOLLAR),$(value $(1))),ドル記号) \
	$(if $(findstring $(BACKSLASH),$(value $(1))),バックスラッシュ) \
	$(if $(findstring $(TAB),$(value $(1))),タブ) \
	$(if $(findstring $(NEWLINE),$(value $(1))),改行))

# is_absolute NAME: 変数 NAME の値が / で始まれば、空でない文字列になる。空白で区切られないよう、
# filter ではなく findstring を使う。先頭に置く単一引用符は、値に含まれないことを先に確かめる
# ので、一致するのは先頭だけである。
is_absolute = $(findstring $(SQUOTE)/,$(SQUOTE)$(value $(1)))

# require_safe_path NAME: 変数 NAME の値が空か、対応していない文字を含むか、絶対パスでなければ、
# make を止める。相対パスの HOME では、make を実行した場所（リポジトリの中）にリンクを作ってしまう
require_safe_path = $(if $(strip $(value $(1))),,$(error 対応していないパスです: $(1) が空です))$(if $(call unsafe_chars,$(1)),$(error 対応していないパスです: $(1)=[$(value $(1))] に、使えない文字（$(call unsafe_chars,$(1))）があります。単一引用符、二重引用符、バッククォート、ドル記号、バックスラッシュ、タブ、改行は使えません))$(if $(call is_absolute,$(1)),,$(error 対応していないパスです: $(1)=[$(value $(1))] は、絶対パス（/ で始まるパス）ではありません))

$(call require_safe_path,DOTPATH)
$(call require_safe_path,HOME)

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
# SRC が無ければ、DST に触れずに失敗する。SRC がリンクで、その先が無い場合も同じに扱う
# （make doctor が使う link_state の src_missing と同じ条件）。
# リンクを張ると SRC が見えなくなる場合（SRC が、DST かその中を指すリンクなど）も、DST に触れずに
# 失敗する。SRC と DST が互いを指し合うためである。DST が実ファイル、実ディレクトリ、リンクのどれでも
# 同じで、判定できない場合も失敗する。レシピのシェルは /bin/sh なので、link.sh の関数は bash で読み込んで呼ぶ。
LINK = link() { \
	[ -e "$$1" ] || { echo "error: リンク元がありません: $$1" >&2; return 1; }; \
	if [ -e "$$2" ] || [ -L "$$2" ]; then \
		src_state="$$(bash -c '. "$$1/etc/lib/link.sh" && link_dst_state "$$2" "$$3"' _ '$(DOTPATH)' "$$1" "$$2")" || src_state=""; \
		case "$$src_state" in \
			clear) ;; \
			inside) \
				echo "error: リンク元が、配置先かその中を指しています: $$1 -> $$2" >&2; \
				echo "       リンクを張るとリンク元が見えなくなるため、どちらも変更していません。" >&2; \
				echo "       リンク元をリポジトリの内容に戻してから（git checkout -- <ファイル> など）、make deploy をやり直してください。" >&2; \
				return 1 ;; \
			*) \
				echo "error: 配置先を退避してよいか確認できないため、変更していません: $$1 -> $$2" >&2; \
				echo "       bash を実行できることと、リンク元までの途中を検索できることを確認してください。" >&2; \
				return 1 ;; \
		esac; \
	fi; \
	if [ -e "$$2" ] && [ ! -L "$$2" ]; then \
		mv -v "$$2" "$$2.bak.$$(date +%Y%m%d%H%M%S)" || return 1; \
	fi; \
	ln -sfnv "$$1" "$$2"; \
}

# unlink DST: remove DST only if it is a symlink pointing into this repo, so
# clean never touches real files or links owned by something else. If the link
# cannot be read, fail instead of taking it for someone else's.
# DST までの途中に検索できないディレクトリや、たどれないリンクがあると、DST にリンクが
# あっても [ -L ] は偽になる。
# DST が見えないときは、本当に無いことを link.sh の関数で確かめ、確かめられなければ失敗する。
UNLINK = unlink_own() { \
	if [ -L "$$1" ]; then \
		target="$$(readlink "$$1")" \
			|| { echo "error: リンク先を読み取れません: $$1" >&2; return 1; }; \
		case "$$target" in \
			"$(DOTPATH)"/*) rm -v "$$1" ;; \
			*) echo "skip (not linked to $(DOTPATH)): $$1" ;; \
		esac; \
	elif [ ! -e "$$1" ]; then \
		reason="$$(bash -c '. "$$1/etc/lib/link.sh" && can_confirm_absence "$$2"' _ '$(DOTPATH)' "$$1")" || { \
			echo "error: 途中を検索できないか、たどれないため、リンクの有無を確かめられません: $$1（$${reason:-原因は不明}）" >&2; \
			return 1; }; \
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
	@echo "make zinit-lock			#=> Move the zinit pins to upstream HEAD (PLUGIN=owner/repo for one; does not commit)"
	@echo "make test			#=> Test dotfils and init scripts"
	@echo "make doctor			#=> Diagnose this machine (read-only; DOCTOR_ARGS=\"--only mise --deep\")"
	@echo "make doctor-verbose		#=> Same as doctor, with details"
	@echo "make bench-zsh			#=> Measure zsh startup time (BENCH_ARGS=\"--profile\" also shows where the time goes)"
	@echo "make test-container              #=> Test in Podman container (default: OS=ubuntu)"
	@echo "make test-container OS=ubuntu   #=> ubuntu / fedora / arch / macos / windows"
	@echo "make test-container-full OS=... #=> Same + make init (package install)"
	@echo "make test-integration           #=> deploy + init twice, then start zsh and nvim, in a Podman container"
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
		echo '         docs/migration-claude-dir.md の「~/.claude の移行」を参照してください。' >&2; \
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
				link "$(abspath claude/skills/$(s))" "$(HOME)/.claude/skills/$(s)" || failed=1; \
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

# zinit の固定（.zsh/zinit.lock）を、取得元の先頭に上げる。PLUGIN=<owner>/<repo> で 1 件だけを上げる。
# 値はレシピに展開せず、make が渡す環境変数で受け取る
.PHONY: zinit-lock
zinit-lock:
	@DOTPATH="$(DOTPATH)" bash "$(DOTPATH)/etc/init/zinit_lock.sh" $${PLUGIN:+"$$PLUGIN"}

login-shell:
	@DOTPATH="$(DOTPATH)" bash "$(DOTPATH)/etc/init/login_shell.sh"

test:
	@exec env DOTPATH="$(DOTPATH)" bash "$(DOTPATH)/etc/test/test.sh"

doctor:
	@DOTPATH="$(DOTPATH)" bash "$(DOTPATH)/etc/doctor/doctor.sh" $(DOCTOR_ARGS)

doctor-verbose:
	@DOTPATH="$(DOTPATH)" bash "$(DOTPATH)/etc/doctor/doctor.sh" --verbose $(DOCTOR_ARGS)

# zsh の起動時間の計測。合否ではないので、目標を超えていても成功する（docs/design/04-startup.md）
.PHONY: bench-zsh
bench-zsh:
	@bash "$(DOTPATH)/etc/bench/zsh_startup.sh" $(BENCH_ARGS)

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

# 使い捨てのコンテナの中で deploy と init を 2 回実行し、冪等性と、zsh と Neovim の起動を確かめる。
.PHONY: test-integration
test-integration:
	@bash "$(DOTPATH)/etc/test/run_integration.sh"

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
# make -i では、clean の中のリンクの削除の失敗も無視されるので、保護の確認を通れば、
# リンクが残っていてもリポジトリの削除に進む（-i の無いときは、clean の失敗で止まる）。
# 確認した場所と削除する場所がずれないよう、3 行目は、確認に使った "$1" をそのまま rm に渡す。
uninstall:
	@bash -c '. "$$1/etc/lib/link.sh" && uninstall_guard "$$2" "$$1"' _ '$(DOTPATH)' '$(HOME)'
	@$(MAKE) clean
	@bash -c '. "$$1/etc/lib/link.sh" && uninstall_guard "$$2" "$$1" && rm -rf -- "$$1"' _ '$(DOTPATH)' '$(HOME)'
