# Phase 3a-0 設計：デプロイ対象の明示化と `~/.claude` の保護

| 項目 | 内容 |
|---|---|
| 版 | 第 3 版（Codex の設計レビューで承認済み。承認時の申し送り 4 点を反映） |
| 基準 | `master` @ `6e0e520`（PR #65 マージ後） |
| 調査時点のコード | `feat/doctor` @ `ac28ad2`。行番号はこの時点のもの |
| 位置づけ | `00-roadmap.md` の Phase 3a に先行する修正。課題 D-1、T-1、判断事項 2 を同時に解消する |
| 規模 | PR 1 本。Makefile、共通関数 1 つ、doctor の診断 1 件、テスト、文書 |

第 2 版からの変更は、レビューで見つかった安全上の問題への対処に限っている。
設計の骨格（対象の明示、5 つの状態、`uninstall` の順序）は変えていない。

- `uninstall` の中止の条件を単純にした（3.5 節）。
- テストから make を呼ぶ方法と、`uninstall` を実行するテストの安全条件を改めた（4.1 節、4.2 節）。
- `deploy_test.sh` の隔離で、削除対象を固定の変数で持つようにした（3.7 節）。
- 移行手順を、対話シェルの設定に依存しない 1 つのスクリプトにまとめた（5 章）。

---

## 1. 問題

### 1.1 実機で確認した事実

2026-12-24 に、セットアップ済みの Mac で次の状態を確認した。

```text
$ ls -ld ~/.claude
lrwxr-xr-x  ...  /Users/<user>/.claude -> /Users/<user>/.dotfiles/.claude
$ ls -A ~/.dotfiles/.claude | wc -l
31
```

`~/.claude` はリポジトリ内の `.claude/` へのリンクであり、Claude Code の実行時の状態（会話履歴、プロジェクトごとの記録、ローカル設定など 31 項目）がリポジトリの作業ツリーの中にある。
リポジトリは `.claude/` を追跡しておらず、`.gitignore` 13 行目で除外している。
`make doctor` はこのリンクを「正常」と判定した（リンク 28 件のうちの 1 件）。

### 1.2 原因

`Makefile` 2–4 行目は、デプロイ対象を作業ツリーのワイルドカードで決めている。

```make
CANDIDATES := $(wildcard .??*) bin
EXCLUSIONS := .DS_Store .git .gitmodules .travis.yml .cursor .config
DOTFILES   := $(filter-out $(EXCLUSIONS), $(CANDIDATES))
```

このため、追跡されていないものを含め、リポジトリ直下にあるドットで始まる名前がすべて `$HOME` へのリンク対象になる。
`Makefile` 6–9 行目のコメントは「`~/.claude` は実ディレクトリのまま、項目単位でリンクする」という設計を説明しているが、`.claude` が `EXCLUSIONS` に無いため、リポジトリ直下に `.claude/` があるマシンではこの設計が成立しない。

### 1.3 起こりうる被害

| 番号 | 状況 | 結果 | 確認の程度 |
|---|---|---|---|
| 1 | `~/.claude` がリポジトリ内へのリンクである状態で `make uninstall` を実行する | `rm -rf $(DOTPATH)` により Claude Code の状態がすべて消える | コードから確認 |
| 2 | 同じ状態で `make clean` を実行する | `~/.claude` のリンクが削除され、Claude Code が状態を参照できなくなる | コードから確認 |
| 3 | 同じ状態でリポジトリに対して `git clean -fdx` や `git clean -fdX` など、除外対象のディレクトリを削除する操作を実行する | `.claude/` の実行時の状態が失われる | レビュー担当が dry-run（`git clean -ndX`）で確認 |
| 4 | `~/.claude` が実ディレクトリのマシンで、リポジトリ直下に `.claude/` ができたあとに `make deploy` を実行する | `~/.claude` が `~/.claude.bak.<timestamp>` に退避され、リポジトリの `.claude` へのリンクに置き換わる | レビュー担当が Linux の隔離環境で再現 |
| 5 | リポジトリ直下に `.env` `.venv` `.vscode` があるときに `make deploy` を実行する | それらが `$HOME` にリンクされ、`$HOME` の同名の実体は退避される | レビュー担当が Linux の隔離環境で再現 |
| 6 | `~/.claude` がリポジトリの `claude/`（ドットなし）へのリンクである状態で `make deploy` を実行する | 追跡対象の `claude/settings.json` が自分自身へのリンクに置き換わり、元のファイルは `.bak.<timestamp>` に退避される | レビュー担当が Linux の隔離環境で再現 |

- 3 について、`claude/settings.json` は `Bash(git *)` を自動許可している。Claude Code がこの操作を確認なしで実行するかどうかは、Claude Code 側の安全判定にも依存するため断定しない。
- 4 は、Claude Code をこのリポジトリで使うだけで条件が揃う。Claude Code はプロジェクト用の設定をリポジトリ直下の `.claude/` に書くことがあるためである。
- macOS の実機では、4 から 6 を再現していない。

### 1.4 関連する既知の課題

- D-1：`.dockerignore` `.github` `.gitignore` が `$HOME` にリンクされる。`EXCLUSIONS` には存在しない `.travis.yml` `.cursor` が残っている。
- 判断事項 2：上の 3 つを対象から外すかどうか（推奨は「外す」）。
- T-1：`make test` が実 `$HOME` に `make deploy` を実行する。

D-1 と判断事項 2 は原因が同じである。
T-1 は、この PR の検証で実装担当と利用者が `make test` を実行するたびに実 `$HOME` へ deploy が走るため、同時に解消する。

---

## 2. 目的とスコープ

### 2.1 目的

- デプロイ対象を、作業ツリーの状態に左右されない明示的な一覧にする。
- `~/.claude` がリポジトリ内を指している状態で、`deploy` `clean` `uninstall` がデータを壊さないようにし、`make doctor` がその状態を検出できるようにする。
- 既存マシンを安全に移行する手順を用意する。

### 2.2 スコープ

- `Makefile` の `DOTFILES` の定義、`deploy` `clean` `uninstall` の保護
- `deploy` `clean` `uninstall` のパスの引用（3.9 節）
- `etc/lib/link.sh` への関数の追加
- doctor の診断 1 件の追加
- `etc/test/deploy_test.sh` の一時 `HOME` への隔離
- テストの追加
- `README.md` への移行手順の追記

### 2.3 スコープ外

- 移行の自動化（`make migrate-claude` のようなターゲット）。移行は利用者が手順に従って手で行う
- `git clean` に対する保護。Makefile では制御できないため、文書での注意にとどめる
- Claude Code の権限設定の変更（Phase 2a）
- デプロイ専用ディレクトリへの構成変更や、外部のマニフェストファイルの導入

---

## 3. 設計

### 3.1 デプロイ対象の決め方の比較

| 案 | 内容 | 利点 | 欠点 |
|---|---|---|---|
| A | `EXCLUSIONS` に `.claude` などを追加する | 変更が 1 行 | 除外漏れが再発する。新しい名前（`.env` `.venv` `.idea` など）ができるたびに同じ問題が起きる |
| B | `DOTFILES` を明示的な一覧にする。追跡対象との食い違いはテストで検出する | 作業ツリーに何ができても対象が変わらない。対象が Makefile を読めば分かる | ドットファイルを追加するたびに Makefile の編集が必要 |
| C | `git ls-files` から直下の名前を求める | 追跡対象と自動で一致する | `.git` が無い導入方法（tarball）で動かない。対象外のものの除外一覧は結局必要 |
| D | デプロイ専用のディレクトリ（`home/`）を設け、その中だけを対象にする | 構造が分かりやすい | ファイルの移動と参照先の変更が広範囲に及ぶ |
| E | 対象を外部のマニフェストファイルに書く | 複数のツールから参照できる | `make list-links` がすでに同じ役割を果たしている |

**B を採用する。**
デプロイは `$HOME` の実体を退避しうる操作であり、対象は「置いてあるもの全部」ではなく「意図して選んだもの」であるべきだからである。
対象は 9 個で、増減はまれである。

### 3.2 Makefile の対象の定義

```make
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
```

- `CANDIDATES` と `EXCLUSIONS` は削除する。
- `.config` は現在も対象外であり、扱いは変わらない（`nvim` と mise は個別にリンクしている）。
- `NOT_DEPLOYED` は Makefile のレシピでは使わない。新しいドットファイルを追加したときに、分類を忘れていないかを CI で確認するための宣言である。テストから読めるよう、次のターゲットを追加する。

```make
# テスト用。$HOME へリンクしない直下の名前を 1 行 1 件で出力する。
list-not-deployed:
	@$(foreach val, $(NOT_DEPLOYED), printf '%s\n' '$(val)';)

# テスト用。uninstall が削除の対象にする DOTPATH を出力する。
print-dotpath:
	@printf '%s\n' '$(DOTPATH)'
```

### 3.3 `~/.claude` の状態の分類

`etc/lib/link.sh` に、次の関数を追加する。
既存の `link_state` はリンク元と配置先の一致を調べる関数であり、「あるディレクトリの配下かどうか」は別の関数にする。

```text
claude_home_state PATH REPO
```

`PATH`（通常は `$HOME/.claude`）の状態を、標準出力に 1 語で返す。
ファイルシステムを変更しない。
戻り値は常に 0 である。

| 出力 | 条件（上から順に判定） |
|---|---|
| `dir` | リンクではない実ディレクトリ |
| `broken` | リンクではない実ファイル。または、リンクで、たどった先がディレクトリでない（存在しない場合を含む） |
| `absent` | 存在しない |
| `inside` | リンクで、たどった先の物理パスが `REPO` の物理パスと同じか、その配下 |
| `outside` | リンクで、たどった先の物理パスが `REPO` の外 |

物理パスは `cd -P` と `pwd -P` で求める。
`readlink` の文字列を比較しないのは、相対リンク、`..` を含むリンク、多段のリンクを正しく扱うためである。
配下かどうかは、両方の物理パスの末尾に `/` を付けたうえで前方一致を調べる。
`/` を付けるのは、`~/.dotfiles-backup/.claude` を `~/.dotfiles` の配下と誤判定しないためである。

参考実装を示す。
設計担当とレビュー担当がそれぞれ bash 5.2 で、絶対リンク、相対リンク、`..` を含むリンク、多段リンク、循環リンク、類似名のディレクトリ、壊れたリンク、ファイルへのリンク、空白を含む `HOME` を試し、表のとおりに分類されることを確認した。
macOS 標準の bash 3.2 では未確認であり、CI で確かめる。

```bash
claude_home_state() {
    local path="$1" repo="$2" phys repo_phys
    if [ ! -L "$path" ]; then
        if [ -d "$path" ]; then echo dir
        elif [ -e "$path" ]; then echo broken
        else echo absent
        fi
        return 0
    fi
    if [ ! -d "$path" ]; then echo broken; return 0; fi
    phys="$(unset CDPATH; cd -P "$path" 2>/dev/null && pwd -P)" || { echo broken; return 0; }
    repo_phys="$(unset CDPATH; cd -P "$repo" 2>/dev/null && pwd -P)" || { echo broken; return 0; }
    case "$phys/" in
        "$repo_phys"/*) echo inside ;;
        *) echo outside ;;
    esac
}
```

`inside` は、リポジトリの `.claude/` を指す場合と `claude/`（ドットなし）を指す場合を区別しない。
どちらの場合も「Claude 関連のリンクを張らない、消さない」という同じ扱いで安全になるためである（3.4 節）。

この関数が調べるのは `PATH` 自体の状態だけである。
`~/.claude` が実ディレクトリで、その中の `skills` だけがリポジトリ内へのリンクになっている、といった配下の状態は調べない（`skills` は既存の DOT-04 が調べる）。

Makefile からは、`bash` でこのファイルを読み込んで呼び出す。
make の既定のシェルは `/bin/sh` であり、Ubuntu では bash ではないためである。

### 3.4 状態ごとの動作

| 状態 | `make deploy` | `make clean` | `make uninstall` | doctor（DOT-07） |
|---|---|---|---|---|
| `dir` | 通常どおり | 通常どおり | 続行 | PASS |
| `absent` | `~/.claude/skills` を作って通常どおり | 通常どおり | 続行 | SKIP |
| `inside` | 警告を表示し、Claude 関連の処理を飛ばして続行 | メッセージを表示し、Claude 関連の処理を飛ばして続行 | 中止 | WARN |
| `outside` | 通常どおり（リンクの先に項目単位のリンクを張る） | 通常どおり | 続行 | PASS。INFO でリンク先を表示 |
| `broken` | 警告を表示し、Claude 関連の処理を飛ばして続行 | メッセージを表示し、Claude 関連の処理を飛ばして続行 | 中止 | WARN |

「Claude 関連の処理」とは、`~/.claude/skills` の作成と、`CLAUDE_FILES` と `CLAUDE_SKILLS` のリンクの作成または削除を指す。
`DOTFILES` と `nvim` の処理は、どの状態でも通常どおり行う。
`make uninstall` の列は `~/.claude` の状態だけによる判定であり、これに加えて、リポジトリの `.claude/` が空でなければ、どの状態でも中止する（3.5 節）。

`inside` で Claude 関連の処理を飛ばす理由は次のとおりである。

- リポジトリの `claude/` を指している場合、項目単位のリンクを張ると、追跡対象のファイルが自分自身へのリンクに置き換わる（1.3 節の 6）。
- リポジトリの `.claude/` を指している場合、リンクを張っても壊れはしないが、状態を 2 つに分けると動作の説明とテストが増える。既存のリンクは残るため、移行までの間も Claude Code は動く。

`deploy` を中止せずに続行するのは、既存マシンでシェルや Git の設定の更新まで止めないためである。

`deploy` が `inside` のときに表示するメッセージを示す。

```text
warning: ~/.claude がリポジトリ内（<物理パス>）を指しています。
         Claude Code の設定と skill のリンクは更新しません。
         docs/migration-claude-dir.md の「~/.claude の移行」を参照してください。
```

`broken` のときは 1 行目を「~/.claude が壊れたリンク、またはディレクトリではありません。」に変える。

### 3.5 `make uninstall` の保護

現在の定義は `uninstall: clean` であり、make は依存先の `clean` を先に実行する。
保護の確認をレシピに足すだけでは、リンクを削除したあとで中止することになる。
そこで、`clean` を依存先から外し、次の順序にする。

```text
make uninstall
    ↓
保護の確認（何も変更しない）
    ├── 中止の条件に当たる → メッセージを表示して終了コード 1
    └── 当たらない
          ↓
       $(MAKE) clean
          ↓
       rm -rf $(DOTPATH)
```

中止の条件は次の 3 つである。

| 条件 | 理由 |
|---|---|
| `claude_home_state` が `inside` | 削除すると Claude Code の状態が消える |
| `claude_home_state` が `broken` | リンク先を確認できず、安全かどうか判断できない |
| `$(DOTPATH)/.claude` が存在し、空でない（`~/.claude` の状態によらない） | Claude Code の状態がリポジトリ内に残っている可能性がある |

3 つ目の条件を `~/.claude` の状態によらず適用するのは、次の経路を塞ぐためである。
移行が途中で止まって状態がリポジトリ内に残り、そのあと Claude Code が起動して新しい `~/.claude/` を作ると、`~/.claude` は実ディレクトリになる。
`~/.claude` の状態だけを見る判定では、この場合にリポジトリ内の古い状態を見逃す。

「空でない」の判定には、ドットで始まる名前と、壊れたリンクも含める。
`.claude/` を読み取れない場合は、安全かどうかを確認できないため中止する。

この条件により、プロジェクト用の設定がリポジトリ直下の `.claude/` にあるだけのマシンでも、`make uninstall` は中止される。
`uninstall` はまれにしか実行しない破壊的な操作であり、利用者が中身を確かめて移動または削除する手間は許容する。

3 つ目の条件に当たった場合のメッセージを示す。

```text
error: <DOTPATH>/.claude にデータがあります。
       Claude Code の状態である可能性があります。
       必要なら ~/.claude へ移動し、不要なら削除してから、もう一度実行してください。
```

この条件を無視して続行するオプションは設けない。
利用者が `.claude/` を自分で移動または削除すれば続行できるため、および強制のオプションは誤用の経路になるためである。

レシピは、保護の確認、`$(MAKE) clean`、削除を、それぞれ独立した行にする。
`$(MAKE)` を含む行は `make -n` でも実行されるため、その行に他のコマンドを同居させない。
前の行が失敗したら後の行は実行されない、という make の通常の動作に任せる。
削除は、確認と同じ `bash` の中で、確認に使った `"$1"` に対して行う（`rm -rf -- "$1"`。10.6 節）。

削除の行にも同じ確認を置く。
`make -i`（エラーを無視する指定）で起動された場合、1 行目の確認が失敗しても後の行が実行されるためである。
この場合、`clean` は実行されて `$HOME` のリンクは外れるが、リポジトリは削除されない。
リンクは `make deploy` で戻せる。

保護の判定は、`make uninstall` を実行しなくてもテストできるよう、`etc/lib/link.sh` の関数にする。

```text
uninstall_guard HOME_DIR REPO
```

続行してよければ 0 を返し、中止すべきなら理由を標準エラーに出力して 1 を返す。
`make uninstall` 全体の終了コードは、中止の場合は make の規則により 2 になる。
ファイルシステムを変更しない。
`HOME_DIR` と `REPO` は、存在して検索できるディレクトリでなければならない。確かめられなかった場合は、「無い」とはみなさずに中止する（10.8 節）。

### 3.6 doctor の診断

`etc/doctor/checks/20_dotfiles.sh` の DOT-04（`~/.claude/skills` が実ディレクトリである）の前に、次の診断を追加する。

| ID | 診断 | 状態ごとの結果 | 対処方法の表示 |
|---|---|---|---|
| DOT-07 | `claude_home_state "$HOME/.claude" "$DOTPATH"` | `dir`：PASS。`absent`：SKIP（理由「Claude Code が未使用」）。`inside`：WARN（DETAIL に物理パス）。`broken`：WARN。`outside`：PASS とし、INFO でリンク先を表示 | `inside`：「Claude Code の状態がリポジトリの中にあります。docs/migration-claude-dir.md の「~/.claude の移行」を参照してください」。`broken`：「~/.claude のリンク先を確認してください」 |

`inside` はデータを失うおそれがある状態であり、移行を勧める。
FAIL ではなく WARN とするのは、既存マシンで診断を続けられるようにするためである。
この状態では Claude 関連のリンク操作は `deploy` と `clean` が抑止する。

`inside` と `broken` の場合、DOT-03 のうち `~/.claude/` 配下のリンクの判定と DOT-04 は、1 件の SKIP にまとめる（理由「~/.claude の状態を先に解消してください」）。
`deploy` がこれらのリンクを張らないため、欠落を FAIL として報告しても `make deploy` では解消できないからである。

`01-doctor.md` の 12.2 節にこの内容を追加する。

### 3.7 `deploy_test.sh` の隔離

`etc/test/deploy_test.sh` の冒頭で、`HOME` を一時ディレクトリに差し替える。

```bash
# 実 HOME に触れない。このファイルのテストはすべて一時 HOME に対して実行する。
# 削除の対象は、あとから変わらない専用の変数で持つ（$HOME を直接消さない）。
TEST_HOME="$(make_test_home)" || exit 1
readonly TEST_HOME
export HOME="$TEST_HOME"

cleanup_deploy_test() {
    if [ -n "$TEST_HOME" ] && [ -d "$TEST_HOME" ]; then
        rm -rf "$TEST_HOME"
    fi
}
trap cleanup_deploy_test EXIT
```

- 既存の `unit1` から `unit5` は、実リポジトリを対象に、差し替え後の `HOME` に対して `make deploy` とリンクの確認を行う。テストの内容は変えない。
- `make_test_home` は、一時ディレクトリを作り、扱えない文字を含むパスを拒否する（3.9 節）。
- 既存の `unit6` は自前の一時 `HOME` を使っている。一時ディレクトリの作成を `new_tmp_dir` に、make の呼び出しを 4.1 節の `run_make` に置き換える。
- 既存の `ERR` と `INT` の `trap` は別のイベントであり、そのまま残す。
- make の呼び出しは、すべて 4.1 節の `run_make` を通す。`make HOME=/some/path test` のように起動された場合、コマンドラインの変数が子の make に伝わり、シェルで設定した `HOME` より優先されるためである。
- `README.md` の「`make test` は read-only」という説明が、この変更で事実になる。

この変更で課題 T-1 を解消する。

### 3.8 `list-links` と `make list` への影響

`list-links` は `DOTFILES` を参照しているため、定義の変更だけで出力が変わる。
追跡ファイルだけのリポジトリでは 27 行から 24 行になる（`.dockerignore` `.github` `.gitignore` の 3 行が消える）。
doctor とそのテストに、件数を決め打ちしている箇所があれば修正する。

`make list` は、ワイルドカードの結果ではなく `DOTFILES` を表示するようになる。

### 3.9 パスの引用

`HOME` を一時ディレクトリに差し替えても、Makefile がパスを引用符なしで展開していると、隔離は `TMPDIR` の値によって破られる。
たとえば `TMPDIR` が `<base>/tmp dir` のとき、`link <SRC> $(HOME)/.zshrc` の 2 つ目の引数は `<base>/tmp` になる。
`<base>/tmp` が実在すれば `.bak` に退避され、リンクに置き換わる。
`mkdir -p $(HOME)/.config` は、作業ディレクトリ（リポジトリの直下）に `dir/` を作る。
この問題を 2 段階で防ぐ。

**Makefile のパスを引用符で囲む。**
`deploy` `clean` `uninstall` のレシピと、その補助の定義（`LINK` `UNLINK` `CLAUDE_UNSAFE`）で、`$(HOME)` `$(DOTPATH)` `$(abspath ...)` を含むパスを引用符で囲む。

```make
@$(LINK); $(foreach val, $(DOTFILES), link "$(abspath $(val))" "$(HOME)/$(val)";)
@mkdir -p "$(HOME)/.config"
case "$$(readlink "$$1")" in "$(DOTPATH)"/*) rm -v "$$1" ;;
```

`$(abspath)` と `$(realpath)` は、作業ディレクトリのパスに空白が含まれていても 1 つのパスを返す。
`init` `test` `doctor` などのほかのレシピは変更しない（その後、Phase 5a と 10.5 節で、すべてのレシピを引用符で囲んだ）。

**扱えない文字を含むパスを、テストの冒頭で拒否する。**
二重引用符で囲んでも、`"`、`$`、バッククォート、バックスラッシュは make かシェルが解釈する。単一引用符で囲んだ箇所では `'` が同じ問題を起こす。
そこで、`make deploy` `make clean` `make uninstall` を実行するテストファイルは、一時ディレクトリの物理パスが次の文字だけでできていることを、make を実行する前に確かめる。

- 英数字、`/`、`.`、`_`、`-`、空白

それ以外の文字を含む場合は、理由を表示して終了コード 1 で終わる。
隔離を保証できない環境で成功と報告しないよう、SKIP ではなく失敗にする。
判定は `deploy_helpers.sh` の `path_is_supported` に置き、テスト全体の一時ディレクトリ（`make_test_home`）と、個々のテストが作る一時ディレクトリ（`new_tmp_dir`）の両方に適用する。
適用するテストファイルは次の 3 つである。
`etc/test/` のほかのテストは、これらのターゲットを実行しない。
`run_container.sh`（`make test-container`）は、`Containerfile` を通してコンテナの中で `make deploy` を実行する。`HOME` もリポジトリもコンテナ内の固定のパスで、`TMPDIR` の影響を受けないため、対象に含めない。

| ファイル | 実行するターゲット | 判定の位置 |
|---|---|---|
| `deploy_test.sh` | `deploy` `clean` `uninstall` | ファイルの冒頭（`make_test_home`）と、fixture や一時 `HOME` を作るとき（`new_tmp_dir`） |
| `claude_migration_test.sh` | `deploy` | 同上 |
| `doctor_test.sh` | `deploy` | 各テストが最初に呼ぶ `setup`（`make_test_home`）。make を使わない T-30 も、一時ディレクトリを同じ関数で作る |

これらのターゲットを実行するテストファイルを追加するときは、一時ディレクトリを `make_test_home` か `new_tmp_dir` で作り、この表と X-04 に加える。

`make_test_home` は、指定された `TMPDIR` を確実に使うよう、`mktemp` に雛形のパスを明示する。

---

## 4. テスト

### 4.1 方針

テストごとの対象を示す。

| テスト | リポジトリ | `HOME` |
|---|---|---|
| 既存の `deploy_test.sh` `unit1` から `unit6` | 実リポジトリ | 一時 `HOME` |
| D-01 から D-04、D-12、D-17（対象の定義と書き方） | 実リポジトリ（読み取りだけ） | 使わない |
| S-01 から S-16（`claude_home_state`） | 一時ディレクトリ | 一時 `HOME` |
| D-05 から D-11、D-13 から D-16、D-18、D-22 から D-30（`deploy` と `clean` など） | fixture | 一時 `HOME` |
| U-01 から U-11（`uninstall`） | fixture | 一時 `HOME` |
| R-01 から R-05（doctor） | 実リポジトリ（読み取りだけ） | 一時 `HOME` |
| X-01 から X-03（隔離） | `deploy_test.sh` 全体を入れ子で実行する | 一時 `HOME` |
| X-04（扱えない文字の判定） | 使わない（make を実行しない） | 使わない |

- **fixture** は、一時ディレクトリに作る最小構成のリポジトリである。実リポジトリの `Makefile` と `etc/lib/` をコピーし、`DOTFILES` の各名前、`claude/CLAUDE.md`、`claude/settings.json`、`claude/ai.env`、`CLAUDE_SKILLS` の各 skill の `SKILL.md`、`nvim/` を空のファイルまたはディレクトリとして作る。実リポジトリの追跡外のファイル、submodule、`.git` は含めない。
- リポジトリ直下にファイルを作るテストと、`clean` `uninstall` を実行する新規のテストは、fixture だけを対象にする。
- テストから make を呼ぶときは、必ず次の関数を通す。環境変数を引き継がず、`HOME` を make のコマンドラインでも指定する。

```bash
# run_make REPO HOME_DIR ARGS...
run_make() {
    local repo="$1" home="$2"; shift 2
    env -i PATH="$PATH" HOME="$home" make -s --no-print-directory -C "$repo" HOME="$home" "$@"
}
```

- `claude_home_state` と `uninstall_guard` は、make を介さずに関数を直接呼ぶテストを主とする。状態の組み合わせは表形式（状態の作り方と期待値の一覧を 1 つのループで回す）で書く。
- 「変化が無い」ことの確認に `ls -lR` を使わない。ドットで始まる名前を列挙しないためである。確認は、対象のリンクの `readlink` の値、目印のファイルの `cmp`、`find` による一覧（ドットで始まる名前を含む）の比較で行う。

### 4.2 `uninstall` を実行するテストの安全条件

`make uninstall` は `rm -rf "$(DOTPATH)"` を実行する。
`make uninstall` を実行する前に、テストは次のすべてを確認する。
1 つでも満たさなければ、`make uninstall` を実行せずにテストを失敗させる。

1. fixture の物理パスが、テストが `mktemp -d` で作ったディレクトリの配下である。
2. fixture の物理パスが、実リポジトリ（`$DOTPATH`）の物理パスと異なり、互いに配下でもない。
3. `HOME` が、テストが `mktemp -d` で作った別のディレクトリである。
4. `run_make <fixture> <HOME> print-dotpath` の出力が、fixture の物理パスと一致する。これにより、削除の対象になる `DOTPATH` を直接確かめる。
5. `run_make <fixture> <HOME> list-links` の出力の全行で、SRC（2 列目）が fixture の物理パスの配下であり、DST（3 列目）が一時 `HOME` の配下である。これにより、リンク元と配置先を確かめる（`list-links` は `DOTPATH` を参照しないため、4 の代わりにはならない）。
6. `make uninstall` は `run_make` を通して実行する。

`make -n`（実行せずにコマンドを表示する）は、安全性の確認に使わない。
`$(MAKE)` を含むレシピ行は `-n` でも実行されるためである。

これらの条件は、保護の実装に誤りがあっても削除の対象が fixture に限られるようにするためのものである。
ただし、Makefile の `DOTPATH` の求め方そのものが壊れる、といった実装の誤りまでは防げない。
そこで、削除が実際に成功することを確かめるテスト（U-10）は、使い捨ての環境である CI でだけ実行する（環境変数 `CI` が `true` のとき）。
それ以外の環境では、SKIP と表示して成功とする。
CI でも、上の安全条件は省略しない。

### 4.3 対象の定義

| ID | 内容 | 期待 |
|---|---|---|
| D-01 | 実リポジトリの `make -s list-links` の出力 | `.claude` `.gitignore` `.github` `.dockerignore` `.gitmodules` `.config` `.git` を DST の末尾に持つ行が無い。`.zshrc` `bin` `claude/settings.json` `nvim` の行がある |
| D-02 | `git ls-files` から求めた直下のドットで始まる名前の集合と、`DOTFILES`（`bin` を除く）と `make -s list-not-deployed` の和集合 | 一致する。`.git` が無い環境では SKIP と表示して成功 |
| D-03 | `DOTFILES` と `NOT_DEPLOYED` の共通部分 | 空である |
| D-04 | `DOTFILES` の各名前が実リポジトリに存在する | すべて存在する |

### 4.4 `claude_home_state`

| ID | 状態の作り方 | 期待 |
|---|---|---|
| S-01 | 存在しない | `absent` |
| S-02 | 実ディレクトリ | `dir` |
| S-03 | 実ファイル | `broken` |
| S-04 | `REPO/.claude` への絶対リンク | `inside` |
| S-05 | `REPO/claude` への絶対リンク | `inside` |
| S-06 | `REPO` そのものへのリンク | `inside` |
| S-07 | `REPO/.claude` への相対リンク | `inside` |
| S-08 | `..` を含むパスで `REPO/.claude` を指すリンク | `inside` |
| S-09 | `REPO/.claude` を指す別のリンクへのリンク（多段） | `inside` |
| S-10 | `REPO` と名前の前半が同じ別のディレクトリ（`REPO-backup/.claude`）へのリンク | `outside` |
| S-11 | リポジトリ外のディレクトリへのリンク | `outside` |
| S-12 | 存在しないパスへのリンク | `broken` |
| S-13 | ファイルへのリンク | `broken` |
| S-14 | S-04 を、空白を含む `HOME` で行う | `inside` |
| S-15 | 互いを指し合う循環リンク | `broken` |
| S-16 | 各状態で、実行の前後にディレクトリの内容が変わらない | 変化なし |

### 4.5 `deploy` と `clean`

| ID | 内容 | 期待 |
|---|---|---|
| D-05 | fixture の直下に `.claude/` `.env` `.venv/` `.vscode/` を作り、空の一時 `HOME` に `make deploy` を実行する | 一時 `HOME` に `.env` `.venv` `.vscode` が無い。`~/.claude` は実ディレクトリで、その中に `CLAUDE.md` `settings.json` `skills/commit` のリンクがある |
| D-06 | D-05 の fixture で、一時 `HOME` に実体の `.env`、`.venv/`、`.vscode/`、`.claude/`（それぞれ目印のファイル入り）を置いてから `make deploy` を実行する | 4 つとも実体のままで、目印のファイルの内容が変わっていない。一時 `HOME` の直下に、名前に `.bak.` を含むものが無い（`find` で、ドットで始まる名前も含めて調べる） |
| D-07 | 一時 `HOME` の `.claude` を fixture の `.claude`（目印のファイル入り）へのリンクにしてから `make deploy` を実行する | 終了コード 0。警告が出る。`~/.zshrc` などの `DOTFILES` のリンクは張られている。fixture の `.claude/` に新しいリンクが作られていない。目印のファイルが残っている |
| D-08 | 一時 `HOME` の `.claude` を fixture の `claude`（ドットなし）へのリンクにしてから `make deploy` を実行する | 終了コード 0。警告が出る。fixture の `claude/settings.json` `claude/CLAUDE.md` `claude/ai.env` がリンクではなく実ファイルのままである。fixture の中に、名前に `.bak.` を含むものが無い |
| D-09 | D-07 の状態で `make clean` を実行する | `~/.claude` のリンクが残っている。fixture の `.claude/` の内容が変わっていない。`~/.zshrc` などの `DOTFILES` のリンクは削除されている |
| D-10 | 一時 `HOME` の `.claude` を存在しないパスへのリンクにしてから `make deploy` を実行する | 終了コード 0。警告が出る。`~/.claude` のリンクが変わっていない |
| D-11 | `~/.claude` をリポジトリ外のディレクトリへのリンクにしてから `make deploy` を実行する | 終了コード 0。リンク先のディレクトリに `CLAUDE.md` などのリンクがある。`~/.claude` のリンクが変わっていない |

### 4.6 `uninstall`

`uninstall_guard` を直接呼ぶテストを示す。

| ID | 状態 | 期待 |
|---|---|---|
| U-01 | `dir`。fixture に `.claude/` なし | 0 |
| U-02 | `dir`。fixture に空の `.claude/` あり | 0 |
| U-03 | `dir`。fixture に空でない `.claude/` あり | 1。理由のメッセージが出る |
| U-04 | `inside` | 1。理由のメッセージが出る |
| U-05 | `broken` | 1 |
| U-06 | `absent`。fixture に `.claude/` なし | 0 |
| U-07 | `absent`。fixture に空でない `.claude/` あり | 1 |
| U-08 | `outside`。fixture に `.claude/` なし | 0 |
| U-12 | `HOME_DIR` か `REPO` の権限が `0600` か `0000`。`HOME_DIR` が無い、ファイルである、空である。`claude_home_state` の出力が空である、または `outside` を出力して 1 を返す | 1。理由のメッセージが出る。権限を外しても検索できる環境（root など）では、権限の場合だけをスキップする |

`make uninstall` を実行するテストは、4.2 節の安全条件を確認したうえで、次の 3 件だけとする。
`rm -rf` を記録だけのものに替えて実行するテスト（U-13、D-15、D-18 から D-21）は、これに含めない。

| ID | 内容 | 期待 |
|---|---|---|
| U-09 | D-07 の状態（`inside`）で、`make deploy` 済みの一時 `HOME` に対して `make uninstall` を実行する | 終了コードが 0 でない。次のすべてが実行の前後で変わっていない：`~/.zshrc` と `~/.claude` の `readlink` の値、fixture の `.claude/` に置いた目印のファイルの内容、fixture と一時 `HOME` それぞれの `find` による一覧 |
| U-10 | `dir` の状態で `make uninstall` を実行する。`CI` が `true` のときだけ実行する | 終了コード 0。fixture が削除されている。`~/.claude` の実ディレクトリと目印のファイルが残っている。`~/.zshrc` などのリンクは削除されている |
| U-11 | D-07 の状態（`inside`）で、`make deploy` 済みの一時 `HOME` に対して `make -i uninstall` を実行する | fixture が削除されていない。fixture の `.claude/` に置いた目印のファイルの内容が変わっていない。`~/.claude` のリンクが残っている。終了コードは 0 になりうるため確かめない。`~/.zshrc` などのリンクは `clean` によって削除される |

| ID | 内容 | 期待 |
|---|---|---|
| U-13 | `~/.claude` が fixture の `claude/` を指す状態で、`HOME` の権限を `0700`、`0600`、`0000` にして、`make uninstall` と `make -i uninstall` を実行する（`rm -rf` は記録だけ）。権限は、終了時の `trap` でも戻す | `rm -rf` が呼ばれず、fixture が変わらない。`0700` で保護する対象が無ければ、削除に進む。スキップの条件は U-12 と同じ |

### 4.7 doctor

| ID | 内容 | 期待 |
|---|---|---|
| R-01 | `dir` の状態で doctor を実行する | DOT-07 が PASS |
| R-02 | `absent` の状態で doctor を実行する | DOT-07 が SKIP |
| R-03 | `inside` の状態で doctor を実行する | DOT-07 が WARN。`~/.claude/` 配下のリンクは 1 件の SKIP にまとまり、FAIL にならない。他に FAIL が無ければ終了コード 0 |
| R-04 | `broken` の状態で doctor を実行する | DOT-07 が WARN |
| R-05 | `outside` の状態で doctor を実行する | DOT-07 が PASS。`--verbose` でリンク先が表示される |

### 4.8 既存テスト

| ID | 内容 | 期待 |
|---|---|---|
| X-01 | 目印のファイルとリンクを置いた一時ディレクトリを `HOME` にして `deploy_test.sh` を実行する | 終了コード 0。その `HOME` の `find` による一覧、目印のファイルの内容、リンクの `readlink` の値が、実行の前後で変わっていない |
| X-02 | `run_make` を使わずに `make HOME=<別の一時ディレクトリ> test` に相当する条件（`MAKEFLAGS` に `HOME=` を入れた状態）で `deploy_test.sh` を実行する | `MAKEFLAGS` で指定した側のディレクトリに何も作られていない |
| X-03 | 空白を含む `TMPDIR`（`<base>/tmp dir`）で `deploy_test.sh` を実行する。隣に、目印のファイルを入れた `<base>/tmp` `<base>/dir` `<base>/tmp dir.keep` を置く | 終了コード 0。指定した `TMPDIR` が使われている。隣のディレクトリの一覧と目印の内容が変わっていない。`<base>` の直下に `.bak.` を含む名前が無い。実リポジトリが変わっていない（調べ方は `03b-test-runner.md` 4.3 節） |
| X-04 | `path_is_supported` に、受け入れるパスと拒否するパスを表形式で渡す。さらに、`'` を含む `TMPDIR` で `deploy_test.sh` `claude_migration_test.sh` `doctor_test.sh` を実行する | 判定が期待どおりである。どのテストも、理由を表示して終了コード 1 で終わり、make を 1 度も呼ばず、`TMPDIR` に何も残さない |

X-01 から X-04 は、入れ子の実行では行わない。
`doctor_test.sh` の T-19（空白を含む `HOME`）は、`run_make` による `make deploy` でリンクを作る。

---

## 5. 既存マシンの移行手順

「`~/.claude` の移行」という手順を、`docs/migration-claude-dir.md` に置き、次の内容を載せる（はじめは README の節だった。Phase 6 で移した）。
手順は、途中で想定外の状態を見つけたら何も変更せずに止まるように書く。

### 5.1 前提

- この修正を含む `master` に更新済みである。旧い Makefile のまま移行すると、次の `make deploy` が同じリンクを作り直す場合がある。
- Claude Code（ターミナル、エディタの拡張機能、デスクトップアプリ）をすべて終了している。
- リポジトリの場所が `~/.dotfiles` でない場合は、各コマンドの `repo=` の値を読み替える。

### 5.2 状態の確認

```bash
cd ~/.dotfiles && make doctor DOCTOR_ARGS="--only dotfiles"
```

`~/.claude` についての WARN が出なければ、5.3 節と 5.4 節は不要である。

### 5.3 バックアップを作り、`~/.claude` を実ディレクトリに戻す

確認、バックアップ、移行を 1 つのスクリプトで行う。
バックアップに失敗したまま移行へ進むことがないようにするためである。

スクリプトは、設定を読み込まない bash で実行する。
対話シェルの `rm -i` などのエイリアス、`ls` の置き換え、コメントの扱いに左右されないようにするためである。
次のブロック全体をそのまま端末に貼り付ける。

```bash
BASH_ENV= bash --noprofile --norc <<'BASH'
set -euo pipefail
unset CDPATH
umask 077

repo="$HOME/.dotfiles"   # リポジトリの場所が違う場合は、この行だけ直す
src="$repo/.claude"
dst="$HOME/.claude"
changed="なし"
stop() { echo "中止: $1（ここまでに変更したもの: ${changed}）" >&2; exit 1; }

# 1. 修正版の Makefile であること
make -s --no-print-directory -C "$repo" list-not-deployed >/dev/null 2>&1 \
    || stop "Makefile が旧版です。master を更新してください"
links="$(make -s --no-print-directory -C "$repo" list-links)" \
    || stop "make list-links が失敗しました"
[ -n "$links" ] || stop "make list-links の出力が空です"
if printf '%s\n' "$links" | awk -F '\t' -v d="$dst" '$3 == d { found = 1 } END { exit !found }'; then
    stop "Makefile が ~/.claude をリンク対象にしています"
fi

# 2. ~/.claude がリンクで、リポジトリの .claude（空でない実ディレクトリ）を指していること
[ -L "$dst" ] || stop "~/.claude はリンクではありません"
[ -d "$src" ] && [ ! -L "$src" ] || stop "$src が実ディレクトリではありません"
src_phys="$(cd -P "$src" && pwd -P)" || stop "$src の場所を確認できません"
dst_phys="$(cd -P "$dst" && pwd -P)" || stop "~/.claude のリンク先を確認できません"
[ -n "$src_phys" ] && [ "$src_phys" = "$dst_phys" ] || stop "~/.claude が想定外の場所を指しています"
src_count="$(find "$src" | wc -l)" || stop "$src の件数を確認できません"
[ "$src_count" -gt 1 ] || stop "$src が空です。移行するものがありません"

# 3. リポジトリの外にバックアップを作り、件数を確かめる
backup="$(mktemp -d "$HOME/claude-home-backup.XXXXXXXX")" || stop "バックアップ先を作れません"
changed="バックアップ先 $backup の作成"
cp -a "$src" "$backup/claude" || stop "バックアップのコピーに失敗しました"
[ -d "$backup/claude" ] && [ ! -L "$backup/claude" ] || stop "バックアップが実ディレクトリではありません"
dst_count="$(find "$backup/claude" | wc -l)" || stop "バックアップの件数を確認できません"
[ "$src_count" -eq "$dst_count" ] || stop "バックアップの件数が一致しません（$src_count / ${dst_count}）"
changed="バックアップ $backup/claude の作成"
echo "バックアップ作成完了: $backup/claude"

# 4. リンクだけを削除する（末尾にスラッシュを付けない。中身は消えない）
rm "$dst" || stop "~/.claude のリンクを削除できません"
changed="バックアップ $backup/claude の作成、~/.claude のリンクの削除"
[ ! -e "$dst" ] && [ ! -L "$dst" ] || stop "~/.claude が残っているか、作り直されました"

# 5. 実体を本来の場所へ移動し、結果を確かめる
mv "$src" "$dst" || stop "移動に失敗しました"
changed="バックアップ $backup/claude の作成、~/.claude のリンクの削除、実体の移動"
[ -d "$dst" ] && [ ! -L "$dst" ] && [ ! -e "$src" ] || stop "移動後の状態が想定と異なります"
moved_count="$(find "$dst" | wc -l)" || stop "移動後の件数を確認できません"
[ "$moved_count" -eq "$src_count" ] || stop "移動後の件数が一致しません（$src_count / ${moved_count}）"

echo "移行完了: ~/.claude（$moved_count 件）"
BASH
```

スクリプトの検証状況を記す。
レビュー担当が、第 3 版のスクリプトを Linux の bash 5.2 と zsh 5.9（対話シェルへの貼り付けを含む）で実行し、正常系 3 通りと異常系 11 通りを確かめた。
そのあとで加えた変更は、`find` の失敗時に `stop` を呼ぶことと、バックアップの完了時にパスを表示することだけである。
macOS 標準の bash 3.2 と BSD のコマンドでは未確認である。
実装担当は、4 章の fixture を使ってスクリプト全体を実行するテストを追加し、macOS の CI で確かめる。

### 5.4 「中止」と表示された場合

「中止」のメッセージには、そこまでに変更したものが表示される。
「なし」または「バックアップ先の作成」だけであれば、`~/.claude` とリポジトリの `.claude/` は元のままである。原因を解消してから、スクリプトを最初から実行し直す。

リンクの削除より後で止まった場合は、次の表で現在の状態を確かめる。

| `~/.dotfiles/.claude` | `~/.claude` | 対応 |
|---|---|---|
| ある | 無い | 移動の前で止まっている。`mv ~/.dotfiles/.claude ~/.claude` を実行する |
| 無い | 実ディレクトリで、`~/.claude/.claude/` が無い | 移動は済んでいる。会話履歴などが `~/.claude` の直下にあることを確かめてから、5.5 節へ進む |
| 無い | 実ディレクトリで、`~/.claude/.claude/` がある | 移動のときに入れ子になった可能性がある。5.5 節へ進まず、内側と外側の中身を確かめる |
| ある | 実ディレクトリ | 別のプロセスが `~/.claude` を作り直した可能性がある。`mv` を実行しない（入れ子になる）。両方の中身を確かめ、どちらを残すかを決める |
| 無い | 無い | バックアップ（`~/claude-home-backup.*/claude`）から `~/.claude` へコピーして戻す |
| どちらでも | 想定外のリンク、通常のファイル、その他の想定外の状態 | 何も実行せず、バックアップと現在の状態を確かめる |

状態がリポジトリの `.claude/` に残っている間は、`make uninstall` は中止される（3.5 節）。

### 5.5 リンクを張り直して確認する

```bash
cd ~/.dotfiles && make deploy && make doctor DOCTOR_ARGS="--only dotfiles"
```

doctor の Dotfiles セクションに WARN と FAIL が無いことを確認する。
そのあと Claude Code を起動し、以前の会話履歴が見えることを確認する。

### 5.6 不要になったリンクを削除する

変更後の `make clean` は、`~/.gitignore` `~/.github` `~/.dockerignore` のリンクを削除しない。
このリポジトリが作ったリンクだけを、次のコマンドで削除する。
別の場所を指しているリンクは残る。

まず、`~/.gitignore` が Git から参照されていないことを確認する。

```bash
git config --show-origin --get core.excludesFile
```

何も表示されなければ参照されていない。
`~/.gitignore` が表示された場合は、下のコマンドから `.gitignore` を外し、グローバルの ignore を `~/.config/git/ignore` へ移すことを検討する。

```bash
(
repo="$HOME/.dotfiles"
for name in .gitignore .github .dockerignore; do
    file="$HOME/$name"
    if [ -L "$file" ] && [ "$(readlink "$file")" = "$repo/$name" ]; then
        rm "$file" && echo "削除: $file"
    fi
done
)
```

### 5.7 バックアップを片付ける

数日使って問題が無ければ、5.3 節で作ったバックアップ（`~/claude-home-backup.*`）を削除する。

---

## 6. 挙動の変更

| 対象 | 変更前 | 変更後 |
|---|---|---|
| `make deploy` | 直下のドットで始まる名前をすべてリンクする | `DOTFILES` に書いた 9 個だけをリンクする |
| `make deploy` | `~/.claude` の状態を確認しない | リポジトリ内を指すリンク、または壊れたリンクなら、警告を表示して Claude 関連のリンクを張らない |
| `make clean` | `~/.gitignore` `~/.github` `~/.dockerignore` と、あれば `~/.claude` のリンクを削除する | 削除しない |
| `make clean` | `~/.claude` の状態を確認しない | リポジトリ内を指すリンク、または壊れたリンクなら、Claude 関連のリンクを削除しない |
| `make uninstall` | `clean` のあと、無条件で `rm -rf $(DOTPATH)` | 最初に保護の確認を行い、3.5 節の条件に当たれば何も変更せずに中止する。リポジトリ直下の `.claude/` が空でない場合も中止する。`make -i`（エラーを無視する指定）で起動した場合は、`clean` までは実行され、`~/.zshrc` などのリンクは削除される。リポジトリ、Claude Code の状態、`~/.claude` のリンクは残る。リンクは `make deploy` で戻せる |
| `make list` | ワイルドカードの結果を表示する | `DOTFILES` を表示する |
| `make test` | `deploy_test.sh` が実 `$HOME` に `make deploy` を実行する | 一時 `HOME` に対して実行する |
| `make doctor` | `~/.claude` のリンクを「正常」と数える | DOT-07 で状態を診断する |

---

## 7. 受け入れ条件

1. `make test` が ubuntu-latest と macos-latest の CI で成功する。4 章のテストがスキップされずに実行されている。
2. `make test` の実行後、作業ツリーに変更が無い。
3. `deploy_test.sh` が、起動時の `HOME` にも、`MAKEFLAGS` で指定された `HOME` にも触れない（X-01、X-02）。
4. リポジトリ直下に追跡外のドットファイルを置いても、`make -s list-links` の出力が変わらない。
5. `make uninstall` が保護の確認で中止された場合、リポジトリ、`$HOME` のリンク、`~/.claude` 配下のいずれも変更されていない（U-09）。ただし、`make -i`（エラーを無視する指定）で起動した場合は、`clean` までは実行され、`~/.zshrc` などのリンクは削除される。リポジトリ、Claude Code の状態、`~/.claude` のリンクは残る。リンクは `make deploy` で戻せる（U-11）。
6. `make uninstall` を実行するテストが、4.2 節の安全条件をすべて確認してから実行している。U-10 は `CI` が `true` のときだけ実行される。
7. 5.3 節の移行スクリプトが、fixture と一時 `HOME` を使ったテストで、正常系と中止の経路の両方について macOS の CI で成功している。
8. `README.md`、`STRUCTURE.md`、`docs/design/00-roadmap.md`（D-1、T-1、判断事項 2 を解消済みとして更新）、`docs/design/01-doctor.md`（DOT-07 の追加）が更新されている。
9. PR の説明に、6 章の表と 5 章の移行手順が書かれている。
10. 利用者の Mac で 5 章の手順を実施し、`make doctor` の Dotfiles セクションに WARN と FAIL が無く、Claude Code で以前の会話履歴が見える。

---

## 8. 判断が必要な事項

`.gitignore` `.github` `.dockerignore` を `$HOME` へのリンク対象から外す点は、`00-roadmap.md` の判断事項 2 の推奨案を前提にしている。
レビュー担当も同じ方針を推奨している。

リポジトリの `.gitconfig` に `core.excludesFile` の設定は無い。
ただし `~/.gitconfig.local` などで指定されている可能性は残るため、実機では 5.6 節のコマンドで確認する。
グローバルの ignore が必要な場合は、Git の標準の配置先である `~/.config/git/ignore` を使う。

---

## 9. レビュー指摘への対応

| 指摘 | 対応 |
|---|---|
| P1-1 `uninstall` の保護が `clean` より後になる | 採用。`clean` を依存先から外し、保護の確認のあとで `$(MAKE) clean` を呼ぶ（3.5 節） |
| P1-2 リンク先の判定が曖昧 | 採用。物理パスで判定する `claude_home_state` を定義した（3.3 節） |
| P1-3 移行の途中で失敗すると保護をすり抜ける | 採用。リポジトリの `.claude/` が空でない場合も中止する（3.5 節） |
| P2-1 `deploy` の警告だけでは不十分 | 採用。リポジトリ内を指す場合は Claude 関連の処理を飛ばす。`clean` も同じにする（3.4 節） |
| P2-2 `uninstall` を実行するテストが危険になりうる | 採用。安全条件を定め、判定を関数として直接テストする（4.2 節、4.6 節） |
| 移行手順の事前条件、バックアップ、失敗時の中止 | 採用（5 章） |
| 不要リンクの削除を、このリポジトリが作ったものに限定する | 採用（5.6 節） |
| `git clean` の説明 | 採用。`-d` を含む形に直し、Claude Code についての断定をやめた（1.3 節） |
| `DOTFILES` と `NOT_DEPLOYED` の重複検査 | 採用（D-03） |
| 追加のテスト D-11 から D-20 | 採用。fixture と表形式で実装量を抑える（4 章） |
| 一時リポジトリのコピー方法 | 採用。`git ls-files` によるコピーをやめ、最小構成の fixture にした（4.1 節） |
| `deploy_test.sh` の隔離を今回含める | 採用（3.7 節） |
| `~/.claude` が `claude/` を指す場合に `deploy` を中止し、doctor を FAIL にする | 一部採用。`.claude/` を指す場合と区別せず、Claude 関連の処理を飛ばして WARN とする。処理を飛ばせば追跡ファイルは壊れないため、状態を増やさない |
| `NOT_DEPLOYED` と `list-not-deployed` の簡略化 | 見送り。新しいドットファイルの分類漏れを CI で検出する価値を優先して残す |
| D 案、E 案 | 比較表に追加し、不採用とした（3.1 節） |

### 9.1 第 2 版へのレビュー指摘

| 指摘 | 対応 |
|---|---|
| `make -n` でも `$(MAKE)` を含む行は実行される | 採用。安全条件から `make -n` を外し、`list-links` の出力で実際の `DOTPATH` と `HOME` を確かめる。削除の成功を確かめる U-10 は CI だけで実行する（4.2 節） |
| U-09 の `ls -lR` が隠しファイルを列挙しない | 採用。リンク先、目印の内容、`find` の一覧で確認する（4.1 節、4.6 節）。D-06 も同様に直した |
| 移行スクリプトで、物理パスの取得が両方失敗すると一致と判定される | 採用。個別に取得して成否と空文字を確かめる（5.3 節） |
| バックアップ元がリンクだと、実体のバックアップにならない | 採用。移行元が実ディレクトリであることを必須にした（5.3 節） |
| make のコマンドライン変数が `HOME` の差し替えを上書きする | 採用。`run_make` を定義し、既存の `unit1` から `unit6` も含めて使う（3.7 節、4.1 節） |
| `EXIT` の `trap` が可変の `$HOME` を削除する | 採用。固定の変数で持つ（3.7 節） |
| 移行失敗後に Claude Code が `~/.claude` を作り直すと、`uninstall` が古い状態を検出できない | 採用（A 案）。リポジトリの `.claude/` が空でなければ、`~/.claude` の状態によらず中止する（3.5 節） |
| バックアップ先の作り方、`list-links` の失敗の区別、バックアップと移行の一体化、対話 zsh への依存、移動先の確認、状態別の復旧手順 | 採用（5.3 節、5.4 節） |
| 3.7 節と 4.1 節のテスト対象の食い違い | 採用。対象の表を置いた（4.1 節） |
| `CDPATH`、`outside` の表記、`inside` の説明、循環リンクのテスト、終了コードの区別、関数の保証範囲 | 採用（3.3 節から 3.6 節、S-15） |

### 9.2 第 3 版の承認時の申し送り

レビュー担当は第 3 版を承認し、次の 4 点を実装時に反映するよう求めた。
いずれも本書に反映済みである。

| 申し送り | 反映した箇所 |
|---|---|
| `list-links` は `DOTPATH` を参照しないため、実効 `DOTPATH` の確認にならない | `print-dotpath` を追加し、安全条件 4 で直接確かめる（3.2 節、4.2 節） |
| 移行スクリプトの `find` が失敗したときも `stop` を通す。バックアップの完了時にパスを表示する | 5.3 節 |
| 移動のときに入れ子になった場合と、その他の想定外の状態の対応 | 5.4 節 |
| リポジトリの `.claude/` の空判定に隠しファイルと壊れたリンクを含め、読み取れない場合は中止する | 3.5 節 |

### 9.3 実装のレビューでの指摘

実装（PR #66）に対する、設計担当とレビュー担当の指摘である。

| 指摘 | 対応 |
|---|---|
| 設計担当：`make -i uninstall` では、保護の確認が失敗しても `rm -rf` まで進む | 採用。削除の行にも同じ確認を置いた（3.5 節、U-11） |
| P1-1 空白を含む `TMPDIR` で、テストが一時 `HOME` の外のディレクトリを退避し、リンクに置き換える | 採用。`deploy` `clean` `uninstall` のパスを引用符で囲み、扱えない文字を含むパスをテストの冒頭で拒否する（3.9 節、X-03、X-04） |
| P2-1 「何も変更せずに中止する」という説明が、`make -i uninstall` では成り立たない | 採用。例外を書いた（6 章、7 章の条件 5、`README.md`、`STRUCTURE.md`） |
| P3-1 PR の説明にある設計書 5 章へのリンクが働かない | 採用。PR の説明を直した |

---

## 10. D-5 と D-6 の対応

基準は `master` @ `9f00d45`（PR #78 マージ後）である。
`00-roadmap.md` の D-5 と D-6 を解消した（この章のテストの番号 D-12 などとは別の番号である）。
レビューで見つかった D-7 も、同じ PR で解消した（10.5 節）。

### 10.1 D-5：skill の一覧をワイルドカードで決めない

`CLAUDE_SKILLS := $(wildcard claude/skills/*/)` は、追跡していないディレクトリの名前も拾い、レシピに展開していた。
空白で 2 件に分かれるほか、`y$(pwd>FILE)` のような空白の無い名前では、`make list-links` だけで名前の中のコマンドが実行された。
`make doctor` も `list-links` を呼ぶので、同じことが起きる。

- `CLAUDE_HOOKS` と同じく、名前を書き並べた一覧にした。追跡しているディレクトリとの食い違いは D-12 が検出し、追加する名前と消す名前を示す。
- 一覧にあるのにディレクトリが無い skill は、リンクを張らず、名前を標準エラーに出し、残りを済ませてから `make deploy` を失敗として終える。リポジトリの側の誤りなので、警告だけにすると気付きにくいためである。`make clean` は、ディレクトリが無くてもリンクを消せるので、失敗にしない。
- `list-links` の形式と対象は変わらない。順序だけが、一覧に書いた順になる（`commit` が `commit-help` の前に来る）。

`CLAUDE_HOOKS` も同じ扱いにそろえた（DH-11）。以前は、スクリプトが無くても壊れたリンクを張り、成功していた。
`CLAUDE_FILES`、`DOTFILES`、`nvim` は、この PR では変えなかった。その後、10.10 節で同じ扱いにそろえた。
追跡しているものとの一致は、`DOTFILES` を D-02 と D-04、`CLAUDE_HOOKS` を DH-08 が確かめる。

### 10.2 D-6：リンクの失敗を隠さない

`deploy` と `clean` は、`DOTFILES`、Claude 関連、`nvim` を 1 つのシェルで扱い、失敗を `failed` に記録する。
残りをすべて済ませてから、`make` の失敗として終わる。

`DOTFILES` の行だけに `failed` を加えて、その行を失敗にすると、後の行の Claude 関連と `nvim` が実行されなくなる。
以前は `DOTFILES` の途中で失敗しても続いていたので、残りを処理できるよう、行を 1 つにまとめた。
Claude 関連の処理の中の `exit` が `nvim` を止めないよう、その部分はサブシェルで行う。

Makefile の中で、処理を「;」でつないでいる箇所の扱いを示す。

| 箇所 | 隠れていた失敗 | 扱い |
|---|---|---|
| `deploy` の `DOTFILES` | 最後のもの以外の失敗 | 直した |
| `clean` の `DOTFILES` | 同上 | 直した |
| `deploy` と `clean` の `nvim` | 隠れない。ただし、前の行の Claude 関連が失敗すると実行されなかった | 前の失敗によらず実行するようにした |
| `list` | 最後のもの以外の表示の失敗 | 直した |
| `deploy` と `clean` の `CLAUDE_FILES`、`CLAUDE_SKILLS`、`CLAUDE_HOOKS` | 無い（PR #75 で対応済み） | メッセージを、全体で 1 つにまとめた |
| `list-links` と `list-not-deployed` の `printf` | 最後のもの以外の書き込みの失敗 | 直さない。一覧の文字列を出力するだけで、対象ごとに失敗することがないため |

`make -i` では、これまでどおり、失敗があっても残りを処理する。終了コードは 0 になりうる。
`make uninstall` は `clean` が失敗すると止まるので、`DOTFILES` のリンクを消せなかった場合、リポジトリを削除せずに終わるようになった。
例外は `make -i uninstall` である。`clean` の中のリンクの削除の失敗は無視され、リポジトリの削除に進む。
その場合も、`uninstall_guard` が失敗すれば、3 行目の再確認で止まる。

### 10.3 テスト

| ID | 内容 | 期待 |
|---|---|---|
| D-12 | 追跡している `claude/skills/` のディレクトリと `CLAUDE_SKILLS` を比べる。使い捨てのリポジトリに、一覧に無い名前、大文字、日本語、空白、引用符を含む名前、`.sh` で終わる名前を追跡として加えて、検査そのものも確かめる | 一致する。食い違えば、追加する名前と消す名前を示して失敗する。英小文字、数字、ハイフン以外を含む名前は、その名前を示して失敗する |
| D-13 | fixture の `claude/skills/` に、空白、`$( )`、引用符と `;` を含む名前のディレクトリを作る | `list-links` と `doctor` の出力、標準エラー、終了コードが変わらない（doctor の経過秒数を除く）。`deploy` と `clean` が成功し、一覧の skill だけを扱う。名前がコマンドとして実行されない |
| D-14 | 一覧にある skill のディレクトリを消して `make deploy` を実行する | 終了コードが 0 でない。名前が出る。壊れたリンクを張らず、ほかのリンクは張る。`make clean` は成功する |
| D-15 | `DOTFILES` の最初、途中、最後、Claude 関連、`nvim` のそれぞれで、1 件だけ失敗させる | `deploy` も `clean` も終了コードが 0 でなく、失敗した対象が出て、残りはすべて処理される。`make -i` でも残りを処理する。`readlink` の失敗も同じで、`make uninstall` は削除に進まない |
| D-16 | fixture の `.bashrc` を消して `make list` を実行する | 終了コードが 0 でない。残りは表示する |
| D-17 | `Makefile` を読み、`$(DOTPATH)`、`$(HOME)`、`$(abspath ...)` が引用符の外で使われていないか調べる | 使われていない |
| D-18 | 空白を含む場所と、日本語を含む場所の fixture で、`list-links`、`deploy`、`doctor`、`doctor-verbose`、`clean`、`uninstall`（`rm -rf` は記録だけ）を実行する。`test`、`lint-fix`、`test-container`、`test-container-full` は、呼び出すスクリプトを記録用のものに替えて実行する | すべて終了コード 0。スクリプトに正しいパスと引数が渡る |
| D-19 | リポジトリ名と `HOME` のそれぞれに、拒否する文字を入れる（引用符を除いた名前のディレクトリも隣に置く）。`HOME` と `DOTPATH` を空か相対パスにする（`-n`、`~`、`relative/dir`、`./x`、先頭が空白のものなど）。`rm` は記録用のものに替える | どのターゲットも、`make -i` と `make -n` でも拒否する。`rm` が呼ばれず、何も変わらない。`HOME` を環境変数で渡しても同じ。`MAKEFLAGS` で渡す場合は、単一引用符だけを確かめる（10.6 節の保証の範囲） |
| D-20 | 拒否しない記号をまとめて含むパスで、`deploy` と `uninstall`（`rm -rf` は記録だけ）を実行する | これまでどおり動き、このリポジトリだけを削除の対象にする |
| D-21 | 拒否の検査を外した写しで `uninstall` を実行する（`rm -rf` は記録だけ） | 保護の確認を通ったパスと、`rm` に渡されたパスが一致する。`make -n` では `rm` を実行しない |
| D-22 | `DOTFILES` の最初、途中、最後と、`CLAUDE_FILES`、`nvim` で、リンク元を消すか、先の無いリンクに替えて `make deploy` を実行する。リンク先は、無い、実ファイル、実ディレクトリ、正しいリンク、別のリンク、壊れたリンクの場合をそれぞれ確かめる | 終了コードが 0 でない。無いリンク元が出る。リンク先が変わらず、`.bak.` ができない。残りはすべて張る。`doctor` も「リンク元がありません」と表示する。リンク元が、先のあるリンクなら成功する |
| D-23 | `deploy` のあと、`~/.config`、`~/.claude`、`~/.claude/skills`、`~/.claude/hooks`、`HOME` のそれぞれと、`~/.config` のリンクの先への途中のディレクトリの権限を外して、`make clean` を実行する。リンクの先の場合を除き、`make uninstall`、`make -k uninstall` も実行する（`rm -rf` は記録だけ） | 終了コードが 0 でない。確かめられないリンクと、理由のディレクトリが出る。残りはすべて消す。`rm -rf` を呼ばない。権限を戻せば成功する。`~/.config` が、改行で終わる名前を経て検索できない場所を指すリンク、60 段のリンク、自分を指すリンクの場合も、`clean` と `uninstall` が失敗し、`rm -rf` を呼ばない。`~/.config` が無い、先の無いリンク、ファイルの場合は、これまでどおり成功する。スキップの条件は U-12 と同じ |
| D-24 | リンク元を、配置先の実ファイルを指すリンク（絶対、相対、2 段）か、配置先の実ディレクトリそのもの、その中のもの、その中のリンクを経て外に出るものを指すリンクにして、`make deploy` を実行する。リポジトリが配置先の中にある場合と、判定できない場合（`bash` が失敗する、何も出力しない、関数が無い、知らない語を返す）も確かめる | 終了コードが 0 でない。配置先とリポジトリが変わらず、`.bak.` ができない。両方の場所と、次にすることが出る。残りはすべて張る |
| D-25 | 実ファイルと実ディレクトリがある `HOME` に `make deploy` を 2 回実行する。`DOTPATH` か `HOME` がリンクを通る場合と、リンク元の実体が配置先の外にある場合（名前が似ているだけの場所、ハードリンクを含む）も確かめる | 終了コード 0。実体を 1 回だけ退避し、リンクを張る |
| D-26 | リンク元と配置先が互いを指し合う状態で `make deploy` を実行し、`docs/setup.md` の「配置と取り外し」の手順で戻す | 「リンク元がありません」で失敗する。`git checkout -- <名前>` のあとは成功し、リポジトリの内容を読める。`.bak.` は残る |
| D-27 | 配置先が別の場所を指すリンクで、リンク元が、そのリンクを指す（絶対、相対、2 段、ディレクトリを指すリンクの中、大文字と小文字だけが違う書き方）状態で `make deploy` を実行する。配置先が先の無いリンクの場合と、判定できない場合（D-24 の状態と、i ノード番号を調べられない状態）も確かめる | 終了コードが 0 でない。配置先のリンクの向き、その先、リポジトリが変わらず、`.bak.` ができない。両方の場所が出る（先の無いリンクの場合は「リンク元がありません」）。残りはすべて張る |
| D-28 | 配置先が、正しいリンク、先の無いリンク、別の場所を指すリンクで、リンク元が配置先に頼っていない状態で `make deploy` を 2 回実行する。リンク元と配置先が、同じ場所を（直接か、途中のリンクを経て）指す場合と、無関係な場所を指す場合も確かめる | 終了コード 0。リンクを置き換え、配置先から内容を読める。もとのリンクの先が変わらず、`.bak.` ができない |
| D-29 | skill の配置先が別の場所を指すリンクで、リンク元が、そのリンクか、その中を指す状態で `make deploy` を実行する。配置先が先の無いリンクの場合と、判定できない場合（`link_dst_state` を呼ぶ `bash` が失敗する、何も出力しない、知らない語を返す）も確かめる | 終了コードが 0 でない。配置先のリンクの向き、その先、リポジトリが変わらず、`.bak.` ができない。両方の場所が出る（先の無いリンクの場合は「skill のディレクトリがありません」）。ほかの skill と、残りの対象はすべて張る |
| D-30 | skill の配置先が、無い、正しいリンク、別の場所を指すリンク、先の無いリンク、リンク元と同じ場所を指すリンク、実ディレクトリの場合に、`make deploy` を 2 回実行する | 終了コード 0。リンクを張り、配置先から内容を読める。実ディレクトリなら、`skip` と表示して触れない |
| L-10 | `link_test.sh` で、`can_confirm_absence` に、途中のディレクトリが無い、検索できない、リンク（相対、多段、先の無いもの、改行で終わる名前を指すもの、輪になったもの、60 段のもの）であるパスを渡す | 本当に無いと確かめられれば、何も出力せず 0 を返す。確かめられなければ、原因のディレクトリかリンクを出力し、1 を返す |
| L-11 | `link_test.sh` で、`link_src_state` に、D-24 と D-25 の状態のほか、`..`、空白、改行で終わる名前、途中のリンクを通るパス、輪になったリンク、60 段のリンク、検索できないディレクトリ、相対パスを渡す。大文字と小文字を区別しないファイルシステムでは、違う書き方のパスも確かめる | `clear` か `inside` を返す。判定できなければ、何も出力せず 1 を返す。ファイルシステムを変えない |
| L-12 | `link_test.sh` で、`link_dst_state` に、D-27 と D-28 の状態のほか、空白、改行で終わる名前、途中のリンクを通るパス、互いを指し合うリンク、別のディレクトリにある同じ名前のリンクとハードリンク、検索できないディレクトリ、相対パス、`ls` の失敗を渡す。配置先が実体の場合も、L-11 から選んで確かめる | `clear` か `inside` を返す。判定できなければ、何も出力せず 1 を返す。配置先が実体なら、`link_src_state` と同じ結果になる。ファイルシステムを変えない |

### 10.4 挙動の変更

| 対象 | 変更前 | 変更後 |
|---|---|---|
| 追跡していない `claude/skills/<名前>` | `make deploy` がリンクし、`make clean` が消す | どちらも扱わない。以前に張ったリンクは残るので、不要なら手で消す |
| `make deploy`、`make clean` | `DOTFILES` の途中の失敗が、終了コードに出ない | 残りを済ませてから、失敗として終わる |
| `make install` | 同じ失敗があっても `make init` に進む | `make deploy` の失敗で止まり、`make init` に進まない |
| `make uninstall` | `DOTFILES` のリンクを消せなくても、リポジトリを削除する | リポジトリを削除せずに止まる |

### 10.5 D-7：リポジトリの場所に空白を含む場合

D-13 を空白を含む `TMPDIR` で実行すると、`make doctor` が動かなかった。
レシピが `$(DOTPATH)` を引用符なしで展開していたためで、`master` にもあった不具合である。

`test`、`doctor`、`doctor-verbose`、`lint-fix`、`test-container`、`test-container-full` のレシピを、`init` と同じ `DOTPATH="$(DOTPATH)" bash "$(DOTPATH)/..."` の形にした。
`$(DOCTOR_ARGS)` と `$(OS)` は、複数の引数を渡せるよう、引用符で囲まない。
書き方は D-17 が、動作は D-18 が確かめる。

パスを単一引用符で囲んだ箇所が、`'` を含むパスで壊れることは分かっていたが、このときは「範囲が広がるため、直さずに残す」と判断した。
この判断は誤りだった。`'` が 2 つあると、`uninstall` の保護をすり抜ける。10.6 節で改めた。

### 10.6 D-8：引用符などを含むパスで、uninstall の保護が成り立たない

`uninstall` は、保護の確認に `'$(DOTPATH)'` と `'$(HOME)'` を、削除に `"$(DOTPATH)"` を使っていた。
パスに引用符があると、2 つは別のパスとして解釈される。
Codex が、`rm` を記録だけのスタブに替えて確かめた結果は次のとおりである。

| リポジトリ名 | 保護の確認先 | `rm` に渡された削除先 | 結果 |
|---|---|---|---|
| `a'b` | 構文エラー | 呼ばれない | 停止する |
| `a'b'c` | `abc` | `a'b'c` | 保護を通過する |
| `other"co"py` | `other"co"py` | `othercopy` | 別のディレクトリを削除の対象にする |
| `a space` | `a space` | `a space` | 正常 |

リポジトリのパスが正常でも、`HOME` に `'` が 2 つあると、`~/.claude` がリポジトリ内を指しているのに削除に進む。
`make -i` でも同じである。対応は 2 つある。

**対応できないパスを、読み込みの段階で拒否する。**
`Makefile` は `DOTPATH` と `HOME` を調べ、次のどれかに当たれば `$(error)` で止まる。
どのターゲットも、`make -i` や `make -n` でも、実行されない。

| 拒否するもの | 理由 |
|---|---|
| 単一引用符 | 単一引用符で囲んだ箇所が、そこで終わる |
| 二重引用符 | 二重引用符で囲んだ箇所が、そこで終わる |
| バッククォート、ドル記号 | 二重引用符の中で、シェルが展開する。環境変数やコマンドラインで渡した `HOME` の `$` は、make も展開する |
| バックスラッシュ | 二重引用符の中で、後ろの文字によって消える |
| タブ | `list-links` の列の区切りと区別できず、`make doctor` がリンク元を途中までと解釈する |
| 改行 | レシピの行が分かれる |
| 空の値 | `rm -rf ""` や `/.zshrc` のような、意図しないパスになる |
| `/` で始まらない値 | make を実行した場所からの相対パスになり、リポジトリの中にリンクを作る |

空白、日本語、ほかの記号は、どちらの引用符の中でもそのままの文字になるので、拒否しない（D-18、D-20）。
判定は `findstring` で行い、パスをシェルに渡さない。
`HOME` は参照するたびに中の `$` が展開されるので、`$(value HOME)` で展開する前の値を調べる。
`/` で始まることは、値の前に単一引用符を付けて `'/` を探して確かめる。値に単一引用符が無いことを先に確かめるので、一致するのは先頭だけである。
`$(filter /%,...)` は値を空白で区切るので、`x /y` を受け入れてしまう。

保証の範囲は、`Makefile` の読み込みの時点で取得できる `HOME` と `DOTPATH` である。
`MAKEFLAGS` の解析や、コマンドラインの即時展開の代入（`HOME:=...`）によって、それより前に変わった値は、復元できない。
たとえば、`MAKEFLAGS` の中の `HOME=/a$b` は `/a`、`HOME=/a\b` は `/ab` として届くので、別の `HOME` として受け入れる。
コマンドラインの `HOME=...` でも、値の先頭の空白は GNU Make が代入のときに取り除くので、`Makefile` では検出できない。

**確認と削除を、同じ値から行う。**
`uninstall` の 3 行目は、1 つの `bash` の中で、確認に使った `"$1"` をそのまま `rm -rf -- "$1"` に渡す。
拒否の検査を外しても、確認した場所と削除する場所は一致する（D-21）。

テストの `path_is_supported`（3.9 節）は、使える文字を英数字、`/`、`.`、`_`、`-`、空白に限っており、`Makefile` の検査より狭い。
前者はテストの隔離を保証するため、安全と分かっている文字だけを許す。後者は利用者のパスを不必要に断らないため、壊れる文字だけを断る。
`path_is_supported` が許すパスは、`Makefile` もすべて受け入れるので、矛盾しない。

### 10.7 リンク先を読み取れない場合

`unlink_own` は `readlink` の終了コードを見ていなかった。
失敗すると、リンク先が空文字列になり、「別のリポジトリのリンク」として飛ばされる。
`make clean` は成功し、`make uninstall` はリンクを残したままリポジトリの削除に進んだ。
「error: リンク先を読み取れません: …」を出して失敗として数え、残りの処理を続けるようにした。
`link` には、コマンドの失敗を「何もしなくてよい」と解釈する箇所は無い。

リンクの置き場所までのディレクトリを検索できない場合も、同じように見落としていた（`00-roadmap.md` の D-10）。
`~/.config` のようなディレクトリに検索の権限が無いと、その中のリンクは `[ -L ]` で見つからない。
`make clean` はリンクが無いと判断して成功し、`make uninstall` は削除に進み、消えたリポジトリを指すリンクが残った。

`unlink_own` は、リンクもファイルも見えないときに、`link.sh` の `can_confirm_absence` で、親までのディレクトリを順に調べる。
本当に無いと確かめられた場合だけを成功とし、確かめられなければ失敗とする。

| 途中のディレクトリ | 扱い |
|---|---|
| あるのに検索できない | 「error: 途中を検索できないか、たどれないため、リンクの有無を確かめられません: …」を出し、失敗として数える。残りは続けて処理する |
| 本当に無い（上の階層は検索できて、そこに無い）、またはディレクトリでない | これまでどおり、何もしないで成功とする |
| リンクで、たどれない | リンク先への途中を同じ方法で調べ、本当に無ければ成功、検索できないディレクトリがあれば失敗とする |
| リンクで、たどれず、理由も確かめられない（輪になっている、たどる回数が多すぎるなど） | 失敗として数える |

- リンクが見えていれば、途中のディレクトリはすべて検索できているので、調べない。検索できるときの動作は変わらない。
- `/` から調べる。`HOME` より上を検索できない場合も、`HOME` が無いこととは区別する。
- 検索できるかどうかの判定（`is_searchable_dir`）は、`uninstall_guard` と共有する。
- 調べる処理そのものが失敗した場合も、失敗として数える。
- 1 回にたどれるリンクの数には、OS ごとの上限がある。リンクを 1 段ずつ調べると最後までたどれることがあるが、OS は元のパスをたどれなかったので、確かめられたとはみなさない。
- リンク先の名前は改行で終わることがある。コマンド置換は末尾の改行をすべて取り除くので、`readlink -n` の出力に目印を付けて読み取る。`-n` を付けないと、リンク先が改行で終わるときに、`readlink` が改行を加えるかどうかが Linux と macOS で違う。
- `~/.config` が自分自身を指すリンクなどのとき、以前の `make clean` は成功していた。いまは失敗する。先の無いリンクのときは、これまでどおり成功する。
- `make uninstall` は、`clean` の失敗で止まり、削除に進まない。`make -k` でも同じである。`make -i uninstall` の例外（10.2 節）は変わらない。

`~/.claude` がリンクで、その先を検索できない場合は、`claude_home_state` が `broken` を返す。
`make clean` は、これまでどおり、警告を出して Claude 関連のリンクに触れず、失敗にはしない。
`make uninstall` は、最初の保護の確認で中止する。

### 10.8 D-9：HOME を検索できないと、uninstall の保護を通過する

`HOME` に検索の権限が無いと、`~/.claude` がリポジトリ内を指していても、`make uninstall` が削除に進んだ。
`make -i` でも同じである。
原因は、確かめられなかったことを、存在しないことと同じに扱っていたことである。
検索できないディレクトリの中にあるものは、`[ -L ]`、`[ -d ]`、`[ -e ]` のどれも偽になるので、`claude_home_state` は `absent` を返す。

`uninstall_guard` で同じ扱いになっていた箇所は、次の 3 つである。

| 箇所 | 確かめられない場合の動作 | 対応 |
|---|---|---|
| `~/.claude` の状態（`HOME` を検索できない、`HOME` が無い） | `absent` とみなして先に進む | 冒頭で `[ -d ]` と `[ -x ]` を確かめ、満たさなければ中止する |
| `REPO/.claude` の有無（`REPO` を検索できない） | 無いとみなして 0 を返す | `REPO` についても、同じことを冒頭で確かめる |
| `claude_home_state` の出力が空か、知らない語である | どの分岐にも当たらず、先に進む | 先に進む状態を `dir`、`absent`、`outside` に限り、ほかは中止する。`claude_home_state` が 0 以外を返した場合も、出力によらず中止する |

`~/.claude` のリンク先と `REPO/.claude` の中身を確かめられない場合は、以前から中止している。
`claude_home_state` の状態の種類は、`deploy`、`clean`、`doctor` も使うので、変えていない。

### 10.9 Codex のレビューの記録（PR #79）

1 回目。

| 指摘 | 対応 |
|---|---|
| P1-1 引用符を含むパスで、`uninstall` の保護が成り立たない | 採用（10.6 節、D-19、D-20、D-21）。「直さずに残す」という設計担当の判断を改めた |
| P2-1 `readlink` が失敗すると、`clean` が成功する | 採用（10.7 節、D-15） |
| P2-2 D-12 が、Git が引用して出力する名前の skill を見落とす | 採用。`git ls-files -z` で読み、`git` の失敗も確かめる。名前を英小文字、数字、ハイフンに限り、それ以外は名前を示して失敗する。同じ作りだった DH-08 も直した |
| P3-1 `make -i uninstall` では、`clean` が失敗しても止まらない | 採用。例外を書いた（10.2 節、`Makefile` のコメント）。動作は変えていない |

2 回目。

| 指摘 | 対応 |
|---|---|
| P1-1 `HOME` を検索できないと、`uninstall` の保護を通過する | 採用（10.8 節、U-12、U-13） |
| P2-1 `.sh` で終わる skill の名前が、文字の制限を通過する | 採用。skill は名前そのものを、hook は `.sh` を除いた部分を検査する（D-12） |
| P2-2 タブを含むパスで、`list-links` の形式が壊れる | 採用。タブを拒否する。`list-links` の形式は変えない（10.6 節、D-19） |
| P3-1 `MAKEFLAGS` で渡した `HOME` は、保証できない場合がある | 採用。保証の範囲を書いた（10.6 節）。動作は変えていない |
| P3-2 `HOME` より下のディレクトリを検索できないと、リンクが残る | 採用。既知の制約として書いた（10.7 節）。動作は変えていない |
| （設計担当の追加）`HOME` を絶対パスに限る | `/` で始まらない `HOME` と `DOTPATH` を拒否する（10.6 節、D-19） |

3 回目（承認）。次の 2 件は、画像の skill の PR（`02a-claude-settings.md` 11.9 節）で対応した。

| 指摘 | 対応 |
|---|---|
| P3 `uninstall_guard` が `claude_home_state` の終了コードを見ていない | 採用。0 以外なら中止する（10.8 節、U-12）。今は常に 0 を返すので、起きない不具合への備えである |
| P3 コマンドラインの値の先頭の空白 | 採用。保証の範囲に書いた（10.6 節） |

### 10.10 D-11：リンク元が無いと、先の無いリンクを張る

`link` はリンク元の有無を調べず、`DOTFILES`、`CLAUDE_FILES`、`nvim` のリンク元が無いと、先の無いリンクを作って成功していた。
リンク先に実ファイルや実ディレクトリがあれば、`.bak.<timestamp>` に移してから、壊れたリンクに替えていた。

`link` は、最初にリンク元を確かめる。無ければ、次のようにする。

- 「error: リンク元がありません: …」を出し、失敗として数える。残りは続けて処理し、最後に `make deploy` を失敗で終える（10.2 節と同じ）。
- リンク先には触れない。実ファイルや実ディレクトリを移さず、正しいリンクも別のリンクも置き換えない。

リンク元がリンクで、その先が無い場合も、「無い」とみなす。張っても使えないリンクになるためである。
`link_state` の `src_missing` と同じ条件（`[ ! -e ]`）なので、`make doctor` の「リンク元がありません」と食い違わない。
先のあるリンクなら、これまでどおり、リンク元のパスへのリンクを張る。

`make install` は、`make deploy` の失敗で止まり、`make init` に進まない。

### 10.11 D-12：リンク元が、配置先を指すリンクである

リポジトリの中のファイルを、`~/.tmux.conf` などの配置先を指すリンクに置き換えると、`make deploy` が、互いを指し合うリンクを作って成功していた。
リンク元の有無を確かめるときは、配置先の実ファイルが見えるので、「ある」とみなす。
そのあとで実ファイルを `.bak.<timestamp>` に移すので、リンク元の指す先が無くなる。
配置先が、すでに別の場所を指すリンクである場合も、そのリンクを置き換えるので、同じように互いを指し合う。

決まりは、次の 1 つである。

**リンクを張ると、リンク元が見えなくなる場合は、配置先に触れずに、失敗する。配置先が実ファイルでも、実ディレクトリでも、リンクでも、同じである。**

`link` は、配置先があるとき（先の無いリンクを含む）に、退避とリンクの前に、`link.sh` の `link_dst_state` で調べる。

| `link_dst_state` | 意味 | `link` の動作 |
|---|---|---|
| `clear` | リンク元をたどっても、配置先を通らない | これまでどおり、実体なら退避して、リンクなら置き換えて、リンクを張る |
| `inside` | リンク元をたどると、配置先そのものか、その中を通る | 退避もリンクもせず、両方の場所と、次にすることを示して失敗する |
| それ以外（出力が無い、0 以外で終わる、知らない語） | 判定できない | 退避もリンクもせず、両方の場所を示して失敗する |

失敗したあとも、残りの対象は続けて処理し、最後に `make deploy` を失敗で終える（10.2 節と同じ）。

- リンク元がリンクかどうかでは分けない。リポジトリが配置先の中にある場合も、同じ判定で見つかる。
- リンク元のパスを `/` から 1 要素ずつたどり、途中のリンクもリンク先に読み替える。相対のリンク、何段か続くリンク、途中のディレクトリがリンクである場合も、同じように扱える。
- 最後の実体だけを配置先と比べると、「リンク元 → 配置先の中のリンク → 外のファイル」を見落とす。実体は外にあるが、配置先を退避すると、途中のリンクが見えなくなる。
- 同じものかどうかは、物理的なパスの上で `-ef` を使って比べる。`~/.zsh` と `~/.zshrc` のような似た名前を取り違えない。macOS の既定のファイルシステムは大文字と小文字を区別しないので、文字列で比べると、違う書き方のパスを見落とす。
- ファイルは、親のディレクトリも同じときだけ、同じものとみなす。別のディレクトリにあるハードリンクは、配置先を退避しても残るためである。同じディレクトリにあるハードリンクは、大文字と小文字の違いと区別できないので、触れずに失敗する。
- 配置先がリンクのときは、たどる途中に、そのリンク自身があるかどうかを調べる。`-ef` はたどった先を比べるので、使えない。リンク自身の i ノード番号と、親のディレクトリで比べる。番号で比べるので、大文字と小文字だけが違う書き方も見落とさない。
- リンク元と配置先が、どちらも同じ場所を指すだけなら、該当しない。配置先のリンクを置き換えても、リンク元はその場所を指したままで、読める。
- 配置先が先の無いリンクで、リンク元がその配置先を指す場合は、リンク元が見えないので、この判定の前に「リンク元がありません」で失敗する。

配置先が実体のときの判定は `link_src_state` に残し、`link_dst_state` はそれを呼ぶ。
`link_src_state` は、配置先がリンクなら「判定できない」を返すと決めてあり、テスト（L-11）もそれを確かめているためである。
パスをたどる処理は、1 つの関数（`walk_link_src`）を共に使う。

すでに互いを指し合う状態では、リンク元が見えないので、10.10 節の「リンク元がありません」で失敗する。
戻し方は、`docs/setup.md` の「配置と取り外し」に書いた。

skill のリンクも、同じ `link` で張る。
ただし、配置先が実ファイルか実ディレクトリなら、これまでどおり、`link` を呼ばずに共存させる。

次の 2 つは、直さずに残す。

- **リンク元が、別の対象の配置先の中を指す場合**：たとえば、リポジトリの `.tmux.conf` が `~/.zsh/` の中のファイルを指し、`~/.zsh` が実ディレクトリである場合である。`~/.zsh` を退避すると、`.tmux.conf` のリンク元が見えなくなる。このときの `make deploy` は成功するが、次の実行と `make doctor` は「リンク元がありません」を示す。もとの内容は `~/.zsh.bak.<timestamp>` に残る。
- **リンク元をたどる途中のリンクが、ちょうど 40 段の場合**：判定は、リンクを 40 段まで許す。配置すると、`HOME` の側からは 1 段増えるので、配置先だけが読めなくなる。Codex が Linux で、39 段なら読め、40 段なら読めないことを確かめた。互いを指し合うリンクではなく、リンク元そのものは、配置したあとも読める。配置先の親にあるリンクの段数は数えていないので、上限を 39 に変えるだけでは、すべての場合を防げない。
