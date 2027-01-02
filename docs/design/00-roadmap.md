# Dotfiles 改善 全体設計

| 項目 | 内容 |
|---|---|
| 対象リポジトリ | https://github.com/ctxzz/dotfiles |
| 調査対象ブランチ | `master` |
| 調査対象コミット | `ac6d49f2e9175af578a42d3d2a1b9cb2024b8d5a`（2026-12-22 20:37 JST） |
| PR #63 の状態 | マージ済み。上記コミットが PR #63 のマージコミットである |
| 文書の位置づけ | ロードマップに対する設計担当の調査結果と全体設計。Phase 1 の詳細は `01-doctor.md` に置く |

本書の事実記述は、上記コミットのコードを読んだ結果と、隔離環境（Ubuntu コンテナ、一時 `HOME`）で `make test` を実行した結果にもとづく。
コードから推定しただけで実行確認していない項目には「未検証」と明記する。

---

## 1. 現状調査結果

### 1.1 リポジトリ構成

追跡ファイルは 143 個である。
役割ごとに整理すると次のようになる。

| 領域 | 場所 | 配置方式 |
|---|---|---|
| シェル | `.zshenv` `.zshrc` `.zsh/*.zsh` `.bashrc` `.bash_profile` | `make deploy` が `$HOME` へシンボリックリンク |
| Git | `.gitconfig`（`~/.gitconfig.local` を include） | 同上 |
| tmux | `.tmux.conf` `.tmux/`（TPM は submodule） | 同上 |
| 個人用スクリプト | `bin/` | 同上（`~/bin`） |
| Neovim | `nvim/`（`lazy-lock.json` あり） | `make deploy` が `~/.config/nvim` へ個別リンク |
| Claude Code | `claude/`（`CLAUDE.md` `settings.json` `ai.env` `skills/*`） | `make deploy` が `~/.claude/` 配下へ項目単位でリンク |
| mise | `.config/mise/config.toml` `etc/init/linux/mise-tools.toml` | `make init` が `~/.config/mise/conf.d/` へリンク（`etc/lib/mise.sh`） |
| macOS デスクトップ | `.config/aerospace` `.config/sketchybar` | `make init` がコピー（リンクではない） |
| Raycast | `.config/raycast` | 配置しない。`.config/raycast/README.md` の手順で、Raycast の設定画面から手で取り込む（アプリは Brewfile で入る） |
| セットアップ | `etc/install` `etc/init/init.sh` `etc/init/{osx,linux,win}/` | `make init` が OS 別に番号順で実行 |
| 共通ライブラリ | `etc/lib/vital.sh` `etc/lib/mise.sh` | 各スクリプトが source |
| テスト | `etc/test/*_test.sh` `etc/test/{osx,linux,win}/` `Containerfile` | `make test` `make test-container` |
| CI | `.github/workflows/test.yml` `.github/dependabot.yml` | ubuntu-latest と macos-latest で `make test` |
| 文書 | `README.md` `STRUCTURE.md` `WORKSPACE.md` `nvim/README.md` `.config/mise/README.md` | なし |

リポジトリ直下の `AGENTS.md` が、このリポジトリで作業する AI への指示である。`CLAUDE.md` は、それを読み込む 1 行（`@AGENTS.md`）だけを持つ。どちらも `$HOME` には配置しない。
`claude/CLAUDE.md` は `~/.claude/CLAUDE.md` に配るグローバル設定であり、このリポジトリ自体への指示ではない。

### 1.2 Makefile の全ターゲット

| ターゲット | 動作 |
|---|---|
| `all` | `install` と同じ |
| `help` | ターゲット一覧を表示 |
| `list` | デプロイ対象（`DOTFILES`）を `ls -dF` で表示 |
| `deploy` | `DOTFILES`、`claude/` の各項目、`nvim/` をリンク。実ファイルがあれば `.bak.<timestamp>` へ退避 |
| `init` | `etc/init/init.sh` を実行 |
| `test` | `etc/test/test.sh` を実行 |
| `lint-fix` | ShellCheck の自動修正を適用 |
| `test-container` `test-container-full` | Podman でコンテナテスト（後者は `make init` も実行） |
| `update` | `git pull --ff-only`（現在のブランチの追跡先だけ）、`git submodule update --init --recursive`（記録どおりのコミット） |
| `install` | `update` → `deploy` → `init` → `exec $SHELL` |
| `clean` | リポジトリを指すリンクだけを削除 |
| `uninstall` | `clean` のあと `rm -rf $(DOTPATH)` |

`DOTFILES` は `$(wildcard .??*) bin` から `EXCLUSIONS` を引いた集合である。

### 1.3 セットアップ処理の流れ

```mermaid
flowchart TD
    A["curl dot.omata.me | bash<br>(etc/install)"] --> B[git clone --recursive]
    B --> C[make deploy]
    C --> D{"引数 init あり?"}
    D -- yes --> E[make init]
    E --> F[etc/init/init.sh]
    F --> G{OS}
    G -- osx --> H["10_brew → 20_bundle → 30_workspace<br>→ 40_mise → 50_aerospace → 60_sketchybar"]
    G -- linux --> I["10_install → 20_mise → 30_zsh → 40_settings"]
    G -- win --> J["10_install.ps1 → 20_mise.ps1 → 30_settings.ps1"]
```

`etc/init/osx/` の `zsh.sh` と `macos_defaults.sh` も `*.sh` のグロブに一致するため、番号付きスクリプトのあとに実行される。
`macos_defaults.sh` は `killall Finder` `killall Dock` を含む。

### 1.4 テストと CI

`make test` は `etc/test/*_test.sh` と `etc/test/<os>/*_test.sh` を順に `bash` で実行し、終了コードで成否を判定する。
CI は `SKIP_NETWORK_TESTS=1 make test` を 2 つの OS で実行し、実行後に作業ツリーが汚れていないことを確認する。
Actions は SHA 固定、権限は `contents: read`、Dependabot が Actions と submodule を月次で更新する。
コンテナテスト（Ubuntu、Fedora、Arch、macOS 擬似、Windows 擬似）は手元専用で、CI では実行されない。

### 1.5 PR #63 までに実施済みの改善

ロードマップの項目のうち、次のものはすでにコードに入っている。

- CI の最小権限化、Actions の SHA 固定、Dependabot（Phase 3.8、Phase 5.2 の一部）
- `make deploy` の退避付きリンクと、`make clean` の自リポジトリ限定削除（設計方針 3.4）
- mise 設定の `conf.d` 方式への移行と、旧設定からの安全な移行。`etc/lib/mise.sh` は操作の失敗を戻り値で区別し、15 個の unit テストがある（設計方針 3.3、3.5）
- Git 設定の見直し。`fetch.pruneTags` を外し、`zdiff3` や `histogram` を採用済み（Phase 2.2 の大半）
- Claude Code の `sandbox.filesystem.denyRead` と `permissions.deny` の二重化、`git push` の ask 化（Phase 2.1 の一部）
- zsh の `compinit` を `.zshrc` で 1 回だけ実行する構成（Phase 4 の一部）
- Neovim プラグインの lockfile（Phase 5.2 の一部）
- `make test` から自動修正を分離（`make lint-fix`）

---

## 2. 現在の課題一覧

根拠はファイル名と行番号、または実行結果で示す。
重要度は、実環境を壊す可能性と発生頻度から設計担当が付けた。

### 2.1 テスト基盤

| ID | 重要度 | 課題 | 根拠 |
|---|---|---|---|
| T-1 | 高 | 【解消済み：`03a-deploy-targets.md`】`make test` が実 `$HOME` に `make deploy` を実行する。README は「read-only」と説明している | `etc/test/deploy_test.sh` の `unit1`（19 行目）。一時 `HOME` での実行でリンクが作られることを確認 |
| T-2 | 高 | 【解消済み：`03b-test-runner.md`】実行権限のないテストが無言でスキップされ、全体は成功になる。`ob_test.sh`（244 行）と `etc/test/win/*_test.sh` は mode 100644 のため一度も実行されていない | `etc/test/test.sh` 47–51 行目、`git ls-files -s`、実行ログの「スキップ (実行権限がありません)」 |
| T-3 | 中 | 【解消済み：`03b-test-runner.md`】ShellCheck や zsh が無い環境では静的解析が丸ごと省略され、成功として報告される | `etc/test/shellcheck_test.sh` の `unit1` `unit2`。実行ログで確認 |
| T-4 | 中 | 【解消済み：`03b-test-runner.md`】ShellCheck の出力に `warning` という文字列があると、error が同時に出ていても失敗にならない | `etc/test/shellcheck_test.sh` 53–60 行目 |
| T-5 | 中 | 【解消済み：`03b-test-runner.md`】OS 別テストの多くは実行環境の診断であり、リポジトリのテストではない。`brew doctor` や `brew list` を実行するものもある | `etc/test/osx/init_brew_test.sh`、`etc/test/linux/linux_install_test.sh` の `unit4` 以降、`etc/test/win/win_mise_test.sh` |
| T-6 | 低 | 【解消済み：`03b-test-runner.md`】テストがリポジトリのファイルを変更しうる | `etc/test/osx/init_bundle_test.sh` の `chmod +x` |
| T-7 | 低 | 【解消済み：`03c-integration-tests.md` 3.2 節】`.dockerignore` が、`make deploy` のリンク元である `.gitconfig` と `claude/ai.env` を除いていた。`make deploy` はリンク元が無くても成功するため、コンテナの中に壊れたリンクが 2 件でき、`make doctor` が失敗する状態だった。あわせて、`.dockerignore` に書いていない、追跡していないファイルがイメージに入ることも解消した | `.dockerignore`、`etc/test/run_container.sh`。`.dockerignore` は変えず、写すものをコミット済みの内容に限った |
| T-8 | 低 | 【解消済み：`03b-test-runner.md`】集計の「テストケース数」は `grep` による関数定義の数であり、実行数ではない | `etc/test/test.sh` 98 行目 |
| T-9 | 低 | doctor の CLD-02 は、検証コマンド自体の失敗（実行できない python3、読み取り権限なし、settings.json がディレクトリ）を JSON の構文エラーとして報告する | `etc/doctor/checks/80_claude.sh`。Codex の再レビューで確認 |
| T-10 | 中 | 【解消済み：`03b-test-runner.md`】`make HOME=<パス> test` のように起動すると、`doctor_test.sh` の中の make が、一時 `HOME` ではなく指定されたパスにリンクを作る | `etc/test/doctor_test.sh` の `make deploy` と `make list-links` が `MAKEFLAGS` を引き継ぐ。PR #66 のレビュー対応中に確認 |
| T-11 | 中 | 【解消済み：`03b-test-runner.md`】`/tmp/ws_test_$$` のような決まった名前の一時ディレクトリを使い、終了時に `rm -rf` する。同じ名前のディレクトリが実行前からあると、それを使って削除してしまう | `etc/test/osx/init_workspace_test.sh` の `unit3` から `unit5` |
| T-12 | 低 | 【解消済み：`03c-integration-tests.md` 2.1 節】`make test-container-full` を `OS=` なしで実行すると、`--init` が OS の名前として扱われ、「不明な OS 指定」で止まっていた（PR #81 の作業中に判明） | `Makefile` が `$(OS) --init` を渡し、`etc/test/run_container.sh` が 1 つ目の引数を OS とみなしていた。オプションでない最初の引数を OS とし、知らないオプションと余分な引数はエラーにした |
| T-13 | 低 | 【解消済み：`03b-test-runner.md` 4.3 節】`deploy_test.sh` の「リポジトリが変わらない」という検査（X-05 など）が、変化を見逃しうる状態だった（PR #82 の作業とレビューで判明）。`.git` が無いと直下の一覧しか比べず、スキップにも数えていなかった。`git status` が前後とも失敗すると、どちらも `git status failed` になって一致していた | `etc/test/deploy_test.sh` の `repo_status`。Git で調べられなければ失敗とし、`.git` か `git` が無ければ、すべてのファイルの種類、モード、リンク先、内容を比べるようにした |
| T-14 | 中 | 【解消済み：`03b-test-runner.md` 3.8 節】テストが、呼び出し元の環境変数の値を使うことがあった。`INIT_ARGS` に `--separate-git-dir=<パス>` があると、`container_context_test.sh` がテストの外にファイルを作る。`GIT_DIR` があると、`deploy_test.sh` などが別のリポジトリを調べる。`CDPATH` があると、相対パスで起動したテストが別の場所を `DOTPATH` にする | PR #85 で `run_integration_test.sh` の `STORE` が見つかったあと、`etc/test/` の全体を調べた。使う前に消すか初期化し、外から値を与える回帰テストを足した |
| T-15 | 低 | 【解消済み：Phase 5b-1 のあとの修正】`TMPDIR` に `..` を含むと、`zsh_fzf_test.sh` の FZ-02 が失敗していた。PR #89 より前からある問題で、PR #89 の Codex のレビューで判明し、`master` でも再現した。zsh は、`PATH` のうち `..` や `.` を含むディレクトリのコマンドを `$commands` に入れないため、`.zshrc` が fzf のスタブを見つけなかった。テストが、一時ディレクトリを実際のパスに直して使うようにした | `etc/test/zsh_fzf_test.sh` の `TMP`（`..` を含むパスのまま使っていた） |

### 2.2 セットアップの冪等性と更新

| ID | 重要度 | 課題 | 根拠 |
|---|---|---|---|
| I-1 | 高 | 【解消済み：`05a-init-upgrade.md`】`make init` を実行するたびに `brew update` と `brew upgrade` が走る。初期化と全パッケージ更新が分離されていない | `etc/init/osx/10_brew.sh` 24–40 行目 |
| I-2 | 高 | 【解消済み：`05a-init-upgrade.md`】`make update`（`make install` に含まれる）が `git submodule foreach git pull origin master` を実行し、固定された TPM のコミットを動かす。Dependabot による submodule 固定と矛盾し、作業ツリーが汚れる | `Makefile` 92 行目、`.github/dependabot.yml` |
| I-3 | 中 | 【解消済み：`05a-init-upgrade.md`】`make init` のたびに `Brewfile.backup.<timestamp>` がリポジトリ内に増える | `etc/init/osx/20_bundle.sh` 33–41 行目 |
| I-4 | 中 | 【解消済み：`05a-init-upgrade.md`】`make update` が `git pull origin master` 固定で、別ブランチでの作業中に master を取り込む | `Makefile` 89 行目 |
| I-5 | 中 | 【一部解消】設定の配置方式が 3 種類ある（リンク、`conf.d` リンク、コピー）。コピー方式の AeroSpace と SketchyBar は、リポジトリとの違いを `make doctor` が警告するようになった。Windows の mise 設定は unix 側が廃止した「`config.toml` へのコピー」のままで、違いに気付けない | `etc/doctor/checks/90_platform.sh` の `platform_aerospace` と `platform_sketchybar`、`etc/init/win/20_mise.ps1` 51–62 行目 |
| I-6 | 低 | 【解消済み：`05a-init-upgrade.md`】`npm install -g @antfu/ni` を毎回実行する | `etc/init/osx/40_mise.sh` 60 行目、`etc/init/linux/20_mise.sh` 72 行目 |
| I-7 | 低 | 【解消済み：`05a-init-upgrade.md`】`ws_setup.sh` は、`HOME` に空白が含まれると Google Drive を検出できず、関連するリンクを作らない。影響は `HOME` に空白がある環境だけである。既存のテストは警告にとどめるため、失敗にならない。Phase 5a で修正し、テストを警告から失敗に変える | `etc/init/ws_setup.sh` 104 行目。パターンを引用符なしの変数から展開するため、空白で分割される。PR #68 で、空白を含む `TMPDIR` での `init_workspace_test.sh` の成功項目が 21 件から 18 件に減ったことで発見 |
| I-8 | 高 | 【解消済み：`05a-init-upgrade.md`】`macos_defaults.sh` が `make init` のたびに実行され、手で変えた設定を戻し、Finder、Dock、メニューバーを再起動する | `etc/init/osx/macos_defaults.sh` |
| I-9 | 中 | 【解消済み：`05a-init-upgrade.md`】`linux/10_install.sh` が毎回 `sudo` を使い、Arch では部分更新になる | `etc/init/linux/10_install.sh` |
| I-10 | 中 | 【解消済み：`05a-init-upgrade.md`】`zsh.sh` と `linux/30_zsh.sh` が、環境変数 `SHELL` が zsh でないと毎回 `sudo` と `chsh` を実行する | `etc/init/osx/zsh.sh`（現在は `70_zsh.sh`）、`etc/init/linux/30_zsh.sh` |
| I-11 | 中 | 【解消済み：`03c-integration-tests.md` 11.4 節、PR #84】新しい機械で初めて Neovim を起動すると、追跡している `nvim/lazy-lock.json` が書き換わり、未コミットの変更ができる。lazy.nvim だけが、固定した版にならない。PR #83 の統合テストの 1 回目の実行で段階 11 が検出し、2 回目の実行の差分で原因が確定した。修正は PR #84。3 回目の実行（PR #84 のレビュー対応の前のコード）で段階 11 が成功し、`lazy-lock.json` が変わらないことを確かめた。レビュー対応のあとのコードでは、もう一度実行して確かめる | `nvim/lua/core/lazy.lua` は、lazy.nvim が無いと `--branch=stable` の先頭を取得する。固定は `85c7ff3`、実行で入ったのは `bd97f99`（11.17.6）。lazy.nvim は、足りないプラグインを導入したあと、入っている版で lockfile を書き直す（`lua/lazy/manage/init.lua` の `install` と、`lock.lua` の `update`） |
| I-12 | 低 | 【解消済み：`05b-sources.md` 3.1 節】検証に使った一時ディレクトリを消せないと、検証と導入に成功していても、`make init` が失敗の扱いで終わる（PR #91 の作業で判明し、その PR では残した） | `etc/init/linux/20_mise.sh` と `10_install.sh` の終了時の `rm` の失敗が、終了コードになる |

### 2.3 デプロイ対象

| ID | 重要度 | 課題 | 根拠 |
|---|---|---|---|
| D-1 | 中 | 【解消済み：`03a-deploy-targets.md`】`.dockerignore` `.github` `.gitignore` が `$HOME` にリンクされる。`EXCLUSIONS` には存在しない `.travis.yml` `.cursor` が残っている | `Makefile` 2–4 行目。一時 `HOME` での `make deploy` で確認 |
| D-2 | 低 | `make uninstall` が確認なしで `rm -rf $(DOTPATH)` を実行する | `Makefile` 104–105 行目 |
| D-3 | 低 | 【解消済み】リンク一覧の定義が Makefile とテストに重複していた。いまのテストは `make list-links` の出力を使う | `Makefile` の `list-links`、`etc/test/deploy_helpers.sh` |
| D-4 | 中 | 【一部解消：`deploy` `clean` `uninstall` については PR #66 で解消（`03a-deploy-targets.md` 3.9 節）。リポジトリの場所に空白を含む場合の、ほかのレシピは D-7 で解消。引用符など、対応できない文字を含むパスは、`Makefile` の読み込みの段階で拒否する（D-8）。`make init` などが呼ぶスクリプトの中は、すべての経路を確かめてはいない】`$HOME` に空白を含むと `make deploy` が失敗し、リンクが作業ディレクトリ側に作られる | `Makefile` の `LINK` と `deploy` のレシピで `$(HOME)` が引用符なしで展開される。一時ディレクトリで確認 |
| D-5 | 中 | 【解消済み：`03a-deploy-targets.md` 10 章】`CLAUDE_SKILLS` をワイルドカードで決めているため、追跡していない `claude/skills/` のディレクトリの名前がレシピに展開される。空白で分割されたり、シェルの構文として実行されたりする（PR #75 のレビューで、同じ作りだった `CLAUDE_HOOKS` について判明） | `Makefile` の `CLAUDE_SKILLS` |
| D-6 | 中 | 【解消済み：`03a-deploy-targets.md` 10 章】`make deploy` と `make clean` で、`DOTFILES` の途中のリンクの作成や削除に失敗しても、最後のものが成功すれば `make` が続く。Claude 関連のリンクは PR #75 で解消した | `Makefile` の `deploy`、`clean` |
| D-7 | 中 | 【解消済み：`03a-deploy-targets.md` 10.5 節】リポジトリの場所に空白を含むと、`make doctor` `make doctor-verbose` `make test` `make lint-fix` `make test-container` `make test-container-full` が動かない（D-4 の残り。PR #79 のテストで判明） | `Makefile` のレシピが `$(DOTPATH)` を引用符なしで展開する |
| D-8 | 高 | 【解消済み：`03a-deploy-targets.md` 10.6 節】リポジトリの場所や `HOME` に引用符などを含むと、`make uninstall` の保護の確認と削除が別のパスを指す。保護をすり抜けたり、別のディレクトリを削除の対象にしたりする（PR #79 の Codex のレビューで判明） | `Makefile` の `uninstall` が、確認では単一引用符、削除では二重引用符でパスを囲む |
| D-9 | 高 | 【解消済み：`03a-deploy-targets.md` 10.8 節】`HOME` に検索の権限が無いと、`~/.claude` がリポジトリ内を指していても、`make uninstall` がリポジトリの削除に進む（PR #79 の Codex の再レビューで判明） | `etc/lib/link.sh` の `uninstall_guard` が、確かめられないことを、存在しないことと同じに扱う |
| D-10 | 低 | 【解消済み：`03a-deploy-targets.md` 10.7 節】`~/.config` など、`HOME` より下のディレクトリに検索の権限が無いと、`make clean` がその中のリンクを無いとみなして成功する。`make uninstall` のあとに壊れたリンクが残るが、Claude Code の状態の保護はすり抜けない | `Makefile` の `unlink_own` が `[ -L ]` で有無を調べる |
| D-11 | 低 | 【解消済み：`03a-deploy-targets.md` 10.10 節】`make deploy` は、`DOTFILES`、`CLAUDE_FILES`、`nvim` のリンク元が無くても、リンク先の無いリンクを作って成功する（T-7 の調査で判明）。コンテナに写すファイルについては、`etc/test/container_context.sh` がリンク元の有無を確かめる | `Makefile` の `link` が、リンク元の有無を調べない（skill と hook のスクリプトは調べる） |
| D-12 | 低 | 【解消済み：`03a-deploy-targets.md` 10.11 節】リポジトリのリンク元が、配置先（`~/.tmux.conf` など）を指すリンクで、そこに実ファイルがあると、`make deploy` は実ファイルを `.bak.<timestamp>` に移したあと、互いを指し合うリンクを作って成功する。実ファイルの内容は `.bak.<timestamp>` に残る（PR #86 のレビューで判明。以前からの動作）。配置先がすでに別の場所を指すリンクである場合も、`make deploy` が同じように互いを指し合うリンクを作っていたので、合わせて直した。`link` を通していなかった skill のリンクも、同じ判定を通すようにした | `Makefile` の `link` が、リンク元の有無を確かめるだけで、退避や置き換えのあとも見えるかどうかを調べない |

### 2.4 セキュリティ

| ID | 重要度 | 課題 | 根拠 |
|---|---|---|---|
| S-1 | 高 | 【解消済み：`02a-claude-settings.md`、PR #75】Claude Code の hook がファイルパスを `sh -c` の文字列に埋め込む。空白を含むパスで誤動作し、細工されたファイル名でコマンドが実行されうる | `claude/settings.json` 105、109、113 行目の `xargs -I {} sh -c '... {}'` |
| S-2 | 高 | 【解消済み：`02a-claude-settings.md`、PR-6】`Bash(make *)` の自動許可により、Claude Code が確認なしで `make uninstall`（リポジトリ削除）や `make install` を実行できる。`Bash(git *)` は `git push` 以外の破壊的操作（`reset --hard`、`clean -fdx`、`push` を伴わない履歴改変）を含む | `claude/settings.json` 33–55 行目 |
| S-3 | 中 | 【一部解消：`05b-sources.md`、PR-10A】外部スクリプトをバージョン固定も検証もなしで実行する箇所がある。Linux の mise のインストーラは署名を検証し、GitHub CLI の apt の署名鍵は指紋を照合する。Homebrew と Windows は変えない（理由と残るリスクは `05b-sources.md` 6 章） | Homebrew `install/HEAD`（`10_brew.sh` 50 行目）、`curl https://mise.run \| sh`（`linux/20_mise.sh` 29 行目）、Chocolatey（`win/10_install.ps1`）、mise の `latest` zip（`win/20_mise.ps1`） |
| S-4 | 中 | 【解消済み：lazy.nvim は I-11（PR #84）、zinit は `05b-sources.md` 9 章、PR-10B】対話シェルの初回起動時に zinit が、Neovim の初回起動時に lazy.nvim が、それぞれ `git clone` を実行する。zinit のプラグインはコミット固定なし | `.zsh/60_zinit.zsh` 4–10 行目、`nvim/lua/core/lazy.lua` 5–20 行目 |
| S-5 | 低 | 【解消済み：`02a-claude-settings.md`、PR-6】`Bash(source *)` `Bash(find *)` `Bash(mv *)` `Bash(ln *)` `Bash(brew *)` は用途に対して範囲が広い。sandbox が有効なため実害は限定されるが、役割分担が文書化されていない | `claude/settings.json` |
| S-6 | 中 | 【解消済み：`05a-init-upgrade.md`】`macos_defaults.sh` が `LSQuarantine` を変更し、ダウンロードしたファイルを初めて開くときの確認を無効にする | `etc/init/osx/macos_defaults.sh` 22 行目 |
| S-7 | 中 | 【解消済み：`02a-claude-settings.md`、PR #75】Claude Code の hook が常に終了コード 0 で終わり、見つけた問題が Claude に伝わらない | `claude/settings.json` の `hooks.PostToolUse` |
| S-8 | 中 | 【解消済み：`02a-claude-settings.md`、PR-6】括弧のない `Write` と `Edit` の許可により、作業ディレクトリの外のファイルも確認なしで編集できる | `claude/settings.json` の `permissions.allow` |
| S-9 | 中 | 【解消済み：`02a-claude-settings.md` 11.9 節】画像の skill のスクリプトが、画像ではないファイルも読み込んで外部の API に送る。`gen_image.py` は既にある出力先を上書きし、リンクならリンク先に書き込む。利用者が sandbox の外で実行する。手順の側の対策は PR #77 で `SKILL.md` に書いた | `gen_image.py` の `_read_b64` と `_save`、`describe_image.py` の画像の読み込み。PR #77 のレビューでの指摘 |

`02a-claude-settings.md` の S-6（hook のスクリプトの実体が、リポジトリの作業ディレクトリの中にある）は、この表の S-6 とは別の課題である。
PR-6 で、Edit と Write のツールによる編集に確認を求めるようにした。

### 2.5 重複管理とデッドコード

| ID | 重要度 | 課題 | 根拠 |
|---|---|---|---|
| R-1 | 中 | 【解消済み：fzf は Z-3、zsh-completions は Phase 6】fzf が 3 経路で入る（Brewfile、zinit の `gh-r` が 2 回、Linux の mise）。zsh-completions も Brewfile と zinit の両方にあった。読み込んでいて、コミットで固定もしている zinit の側だけを残し、Brewfile から外した | `Brewfile`、`.zsh/60_zinit.zsh` 28–32 行目、`mise-tools.toml` |
| R-2 | 低 | 【対処しない：併用を続けると決めて閉じた。`05c-mise-evaluation.md` 7 章】mise の shims を `.zshenv` で PATH に入れたうえで、`.zsh/00_base.zsh` で `mise activate` も実行する。利用者の Mac では、`mise activate` が起動の内訳の 16.7 %（およそ 19 ms）だった。実装担当の環境では、片方だけを外しても速くならなかった（`04-startup.md` 4 章）。試した形のうち併用だけが、`zsh -c` でのツールと、対話シェルでの `[env]` の両方を満たす（`05c-mise-evaluation.md` 3.5 節） | `.zshenv` 4 行目、`.zsh/00_base.zsh` 15–17 行目 |
| R-3 | 低 | 【解消済み：Phase 6】`bin/path` が存在しない `etc/lib/standard.sh` を source しており、動作しなかった。`bin/path` を消した | `bin/path` 4 行目（消す前） |
| R-4 | 低 | 【対応済み：Phase 6】`etc/install` が `vital.sh` 相当の関数を別実装で持つ。`.zsh/Makefile` は使われていない。`.zsh/Makefile` は消した。`etc/install` が共通の関数を別に持っている点は、そのままにする。`etc/install` は、リポジトリを取得する前に単独で動くので、ほかのファイルを読み込めないためである | `etc/install`、`.zsh/Makefile`（消す前） |

### 2.6 文書

| ID | 重要度 | 課題 | 根拠 |
|---|---|---|---|
| X-1 | 中 | 【解消済み：Phase 6】`STRUCTURE.md` が実在しないファイルを列挙していた（`mise_setup.sh`、`linux_install.sh`、`.tmp.gitconfig`、`windows_install.ps1` など）。最後に残っていた `.tmp.gitconfig` の行を消した。ほかは、それより前に消えていた | `STRUCTURE.md` と `git ls-files` の比較 |
| X-2 | 中 | 【解消済み：`AGENTS.md`】このリポジトリを編集する AI エージェント向けの規約（`AGENTS.md`、リポジトリ直下の `CLAUDE.md`）がない | `git ls-files` |
| X-3 | 低 | 【解消済み：Phase 6】複数のスクリプトのコメントが、存在しない `etc/README.md` を参照していた。5 つのファイルから、その行を消した | `etc/init/init.sh` 9 行目ほか（消す前） |

### 2.7 調査中に判明した mise の挙動

Phase 1 の設計に影響するため、mise 2026.12.15 で確認した結果を記録する。

- リポジトリのディレクトリで mise を実行すると、`$DOTPATH/.config/mise/config.toml` がプロジェクト設定として読まれる。グローバル設定を診断するときは `$HOME` に移動してから実行する必要がある。
- `MISE_OFFLINE=1 mise ls --current --missing` は、キャッシュのない `latest` 指定のツールを「バージョンを解決できない」という警告とともに結果から落とす。未導入ツールの判定には使えない。
- `mise ls` のような読み取りコマンドでも、mise 自身が `~/.local/state/mise/tracked-configs/` に記録を書く。

### 2.8 zsh の起動

| ID | 重要度 | 課題 | 根拠 |
|---|---|---|---|
| Z-1 | 低 | 【解消済み：`05a-init-upgrade.md` 10.12 節】Claude Code の sandbox の中では、コマンドのたびに「`.zshenv:38: colors: function definition file not found`」が出る。原因は sandbox ではなく、zsh の更新（`make upgrade`）で消えた場所を指す `FPATH` を、更新の前から開いているシェルから引き継いだことである。`brew shellenv` が `FPATH` を export していた。export を外し、見つからないときにエラーを出さない書き方にし、`make upgrade` と `make doctor` で気付けるようにした | `.zshenv` 38 行目の `autoload -Uz colors && colors`。利用者の Mac での確認（2026-12-27、Claude Code v2.1.358） |
| Z-2 | 低 | 【解消済み：`03c-integration-tests.md` 11.9 節】端末の無い環境で `zsh -i -c` を実行すると、fzf の統合スクリプトが「`can't change option: zle`」を 2 行、標準エラーに出す。`.zshrc` が、端末があるとき（`TTY` が空でないとき）だけ読み込むようにした | `.zshrc` の `source <(fzf --zsh)`。原因は `03c-integration-tests.md` 11.2 節 |
| Z-3 | 低 | 【解消済み：`03c-integration-tests.md` 11.9 節】Linux では、fzf が zinit と mise の両方から入り、zinit のものが優先される。`make doctor` が「fzf が mise の管理外です」と警告する（PR #83 の統合テストの段階 8 で見つかった）。また、新しい機械では、fzf のリリースのバイナリだけが取得され、`fzf-tmux` が無かった。zinit からは `fzf-tmux` だけを使うようにした。以前の設定でバイナリだけを取得した機械では、手作業が要る（`docs/troubleshooting.md` の「fzf-tmux が無いとき」）。`make doctor` が気付けるようにした | `.zsh/60_zinit.zsh` の `from"gh-r"` の fzf と、mise の設定の fzf |

---

## 3. ロードマップの妥当性レビュー

### 3.1 評価の要約

ロードマップの 6 Phase は方向として妥当である。
ただし、個人用 dotfiles の保守コストを基準にすると、範囲を絞るべき項目と、順序を入れ替えるべき項目がある。

| Phase | 評価 | 提案 |
|---|---|---|
| 1 環境診断 | 妥当。T-5 の診断まがいのテストを引き受ける場所にもなる | JSON 出力は見送る。`--deep` で遅い診断を分離する |
| 2 セキュリティ | 2.1（Claude Code）は高優先。2.2（Git）は PR #63 でほぼ完了 | 2.2 は設定変更をせず、判断理由の文書化だけにする。2.3 は Phase 5 のバージョン固定と同じ作業なので統合する。2.4 はツール追加なしで済ませる |
| 3 テストと CI | T-1 と T-2 は実害があり、Phase 2 より先に直す価値がある | 「テスト基盤の安全化」を 3a として前倒しする。tmux のキーバインドや補完の統合テストは上流ツールのテストに近く、費用対効果が低いので見送る |
| 4 パフォーマンス | 計測前に優先度を決められない | 計測だけを先に行い、対話シェル起動が目標値を超える場合に限って最適化する |
| 5 再現性 | I-1 と I-2 は冪等性の不具合であり、優先度は Medium より高い | 「初期化と更新の分離」を 5a として前倒しする。CLI ツールの `latest` は維持し、一律固定はしない |
| 6 文書 | X-2 は設計担当、実装担当、レビュー担当の全員が今すぐ必要とする | `AGENTS.md` の最小版だけ前倒しする。残りは各 Phase で更新し、最後に全体を整える |

### 3.2 重複している項目

- Phase 2.3「インストールスクリプトの安全性」と Phase 5.2「バージョン固定方針」は、どちらも取得元の固定と検証を扱う。5b に統合する。
- Phase 1 の mise 診断、Phase 3.6 の mise 統合テスト、既存の `mise_config_test.sh` は対象が重なる。Phase 3.6 は既存テストで足りており、追加しない。
- Phase 3.2 の「壊れたシンボリックリンク」「既存設定が存在する環境」は、`deploy_test.sh` `unit6` と `mise_config_test.sh` がすでに一部を検証している。未検証の組み合わせだけを足す。

### 3.3 不足している項目

ロードマップにない課題のうち、対応を提案するものは次のとおりである。

- テストが実環境を変更する問題（T-1）
- テストの無言スキップ（T-2、T-3）
- 初期化が全パッケージを更新する問題（I-1）
- `$HOME` への意図しないリンク（D-1）
- 設定の配置方式の不統一（I-5）
- Windows ネイティブのサポート水準が未定義であること（5 章の判断事項 1。確定済み）

---

## 4. 改善後の全体像

改善後は、日常の操作が次の 4 系統に整理された状態を目指す。

| 系統 | コマンド | 性質 |
|---|---|---|
| 配置 | `make deploy` `make clean` | リンクだけを扱う。冪等 |
| 初期化 | `make init` | 不足しているものだけを入れる。冪等。既存パッケージを更新しない |
| 更新 | `make update`（リポジトリ）と、新設する明示的な更新ターゲット | 利用者が意図したときだけ実行する |
| 検証 | `make doctor`（実環境の診断、読み取り専用）と `make test`（リポジトリの検証、実環境に触れない） | 責務を分ける |

`make doctor` と `make test` の責務は次のように分ける。

- `make doctor`：「このマシンは期待どおりに構成されているか」を調べる。対象は実 `$HOME` と実際に入っているツール。何も変更しない。
- `make test`：「このリポジトリのコードは正しいか」を調べる。対象はリポジトリのファイルと、一時ディレクトリ上の擬似環境。実 `$HOME` に触れない。

---

## 5. ユーザーの判断が必要な事項

設計担当だけでは決められない事項を、推奨案とともに示す。
Phase 1 の実装は、どの選択肢になっても手戻りが出ないように設計してある。

### 判断事項 1：Windows ネイティブのサポート水準

**ベストエフォートで確定（2026-12-25）。**
WSL は Linux として扱い、Windows ネイティブ向けの診断は作らない。
PowerShell スクリプトの構文検査と静的検査は `make test` に残す（`03b-test-runner.md` 9.1 節）。
以下は、確定までの検討の記録である。

現状、Windows 向けには `etc/init/win/*.ps1` があるが、`make deploy` 相当の処理はない。検証は `make test` の静的検査だけで行っている。

| 選択肢 | 利点 | 欠点 |
|---|---|---|
| A. ベストエフォート（推奨） | 保守コストが増えない。WSL は Linux として正式に扱える | Windows ネイティブでの不具合は検出されない |
| B. 正式サポート | Windows でも同じ体験になる | PowerShell 版の deploy、doctor、`windows-latest` の CI が必要になり、作業量が大きい |
| C. 廃止 | コードが減る | Windows で使いたくなったときに作り直しになる |

推奨は A である。
Phase 1 の doctor は、WSL を Linux として診断し、Git Bash では共通項目だけを診断する。

### 判断事項 2：`.gitignore` `.github` `.dockerignore` の `$HOME` へのリンク

`core.excludesFile` は設定されておらず、Git の既定のグローバル ignore は `~/.config/git/ignore` であるため、`~/.gitignore` は参照されていない。
推奨は、リンクの対象から外すことである。
既存マシンに残るリンクは `make clean` の対象から外れるため、移行手順として削除コマンドを文書に書く。

**解消済み**：推奨案のとおり対象から外した。
デプロイ対象をワイルドカードではなく明示的な一覧で決めるようにし、`EXCLUSIONS` は廃止した（`03a-deploy-targets.md`）。
残ったリンクの削除コマンドは `docs/migration-claude-dir.md` の「`~/.claude` の移行」にある。

### 判断事項 3：Phase 3a と 5a の前倒し

推奨は 6 章の順序である。
ロードマップ記載の順序（1 → 2 → 3）のままでも Phase 1 は成立する。

### 判断事項 4：コピー配置の設定に差分があるときの扱い

AeroSpace と SketchyBar の設定は `~/.config` へコピーされる。
doctor がリポジトリとの差分を見つけたときの扱いを決める必要がある。

| 選択肢 | 利点 | 欠点 |
|---|---|---|
| A. WARN にする（推奨） | リポジトリ更新の反映漏れに気付ける | 手元で意図的に変更している場合、警告が出続ける |
| B. `--verbose` のときだけ表示 | 通常の出力が静かになる | 反映漏れに気付きにくい |

長期的には、これらもリンク方式に統一すれば差分は発生しなくなる（5a で検討）。

---

## 6. 優先順位、依存関係、PR 分割案

### 6.1 推奨する実施順序

```mermaid
flowchart TD
    P0["PR-0 設計書と AGENTS.md 最小版"] --> P1["Phase 1 make doctor"]
    P1 --> P3a["Phase 3a テスト基盤の安全化"]
    P3a --> P2a["Phase 2a Claude Code の権限と hook"]
    P3a --> P5a["Phase 5a 初期化と更新の分離"]
    P5a --> P3b["Phase 3b 冪等性と起動の統合テスト"]
    P2a --> P5b["Phase 5b 取得元の固定と検証"]
    P3b --> P5b
    P3b --> P4["Phase 4 起動時間の計測と最適化"]
    P5b --> P6["Phase 6 文書の仕上げ"]
    P4 --> P6
```

依存の理由は次のとおりである。

- Phase 1 を最初に置くのは、以降の変更の前後で実環境を比較する手段になるからである。
- Phase 3a を Phase 2a より前に置くのは、実装担当が `make test` を実行するたびに実 `$HOME` へ deploy が走る状態（T-1）を先に解消するためである。
- Phase 5a を Phase 3b より前に置くのは、`make init` が全パッケージを更新する状態（I-1）のままでは、冪等性テストの「2 回目は変更なし」が成立しないためである。

### 6.2 PR 分割案

| PR | 内容 | 規模 | 解消する課題 |
|---|---|---|---|
| PR-0 | `docs/design/` に設計書を追加。リポジトリ直下に `AGENTS.md` の最小版（テストコマンド、禁止操作、bash 3.2 互換、PR 規約） | 小 | X-2 |
| PR-1 | Phase 1。`make doctor`（`01-doctor.md`） | 中 | なし（基盤） |
| PR-1b | Phase 3a-0。デプロイ対象の明示化、`~/.claude` の保護、`deploy_test.sh` の一時 `HOME` への隔離（`03a-deploy-targets.md`） | 中 | T-1、D-1、判断事項 2 |
| PR-2 | Phase 3a-1。テストがリポジトリのファイルを変更しないようにする（`deploy_test.sh` の隔離は PR-1b で実施済み） | 小 | T-6 |
| PR-3 | Phase 3a-2。スキップの可視化（スキップ数の集計、CI では必須ツール不足を失敗にする）、実行権限を見ない実行、ShellCheck 判定の修正（`03b-test-runner.md` の PR-A） | 小 | T-2、T-3、T-4、T-8、T-10 |
| PR-4 | Phase 3a-3。OS 別テストから環境診断を削除し、静的検査を全 OS で実行（`03b-test-runner.md` の PR-B）。`.dockerignore` の修正（T-7）は Phase 3b で扱う | 小 | T-5、T-6、T-11 |
| PR-5 | Phase 2a-1。hook の引数渡しを修正（パスを `sh -c` の位置引数で渡す）。空白と特殊文字のテストを追加 | 小 | S-1 |
| PR-6 | Phase 2a-2。`permissions` の整理（`make` と `git` の許可を列挙型にし、破壊的な操作を ask へ）。sandbox との役割分担を文書化 | 中 | S-2、S-5 |
| PR-7 | Phase 5a-1。`make init` から `brew update` `brew upgrade` を外し、明示的な更新ターゲットを新設。Brewfile のバックアップを廃止。macOS の初期化は PR #70（`05a-init-upgrade.md` の PR-A1）、更新ターゲットは PR #71（同 PR-A2。I-7 も解消）、Linux は PR #72（同 PR-B）、実機での確認で見つかった問題の修正は PR #73 | 中 | I-1、I-3、I-6、I-7、I-9、I-10 |
| PR-8 | Phase 5a-2。`make update` の修正（現在のブランチを対象にし、submodule は記録済みコミットに合わせる）。PR #69（`05a-init-upgrade.md` の PR-C） | 小 | I-2、I-4 |
| PR-9 | Phase 3b。コンテナでの冪等性テスト（init を 2 回実行して差分なし）、Neovim のヘッドレス起動、zsh の起動スモークテスト。CI で Ubuntu コンテナだけを定期実行。PR-9A（イメージに写すファイルをコミット済みの内容に限る）と PR-9B（統合テスト）に分ける（`03c-integration-tests.md`） | 中 | T-7（PR-9A）、Phase 3.2、3.3、3.5（PR-9B） |
| PR-10 | Phase 5b。外部スクリプトの取得元をバージョン固定し、可能なものはチェックサムを検証。ツールごとの管理主体の表を作成。fzf などの重複を解消。PR-10A（Linux の取得元の検証と、取得元の一覧。`05b-sources.md`）と PR-10B（zinit の本体とプラグインの固定。同 9 章）に分ける | 中 | S-3、S-4、R-1 |
| PR-11 | Phase 4。計測スクリプト（`04-startup.md`。実装済み）と計測結果。目標を下回ったので、最適化はしない。R-2 は Phase 5b-2 で、併用を続けると決めて閉じた | 小〜中 | — |
| PR-12 | Phase 6。README、`STRUCTURE.md` の全面更新、トラブルシューティング、デッドコードの削除 | 中 | X-1、X-3、R-3、R-4 |

各 PR は、その変更に対応する文書の更新とテストの追加を含める。

### 6.3 改善項目ごとの優先順位

| 優先度 | 項目 |
|---|---|
| 高 | PR-1（doctor）、PR-2 と PR-3（テストの安全化）、PR-5（hook）、PR-6（権限）、PR-7（init と更新の分離） |
| 中 | PR-0、PR-4、PR-8、PR-9、PR-10 |
| 低 | PR-11、PR-12（ただし各 PR 内での文書更新は必須） |

---

## 7. 共通の設計方針

ロードマップ 3 章の方針に、調査結果から次の規約を追加する。

1. **bash 3.2 互換**：macOS 標準の `/bin/bash` で動くように書く。連想配列、`mapfile`、`${var,,}`、`local -n` を使わない。
2. **`set -e` に依存しない**：失敗を検出したい操作は終了コードを明示的に調べる。`etc/lib/mise.sh` の書き方を手本にする。
3. **リンク対象の唯一の定義は Makefile**：テストや doctor が対象一覧を必要とするときは、Makefile から機械可読な形で取得する。一覧を別の場所に書き写さない。
4. **テストは実環境に触れない**：`$HOME` を使うテストは必ず一時ディレクトリに差し替える。外部コマンドはスタブで置き換える。
5. **スキップは集計に出す**：前提不足で実行しなかったテストや診断は、成功とは別に数える。
6. **新しい依存を増やさない**：doctor とテストは bash、make、git、POSIX の基本コマンドだけで動く。jq などがあれば使い、なければその項目をスキップする。
7. **配置方式はリンクを基本とする**：コピー方式は、対象ツールがリンクを読めない場合に限る。
8. **メッセージは日本語、コマンド名と識別子は原文**：`etc/lib/mise.sh` 以降の新しいコードに合わせる。
9. **1 PR 1 目的**：挙動変更を含む PR は、PR の説明に「変更前」「変更後」「移行手順」を書く。

---

## 8. リスクと移行方針

| リスク | 対応 |
|---|---|
| doctor が誤検知を出し、信頼されなくなる | FAIL は「リポジトリ管理下の中核が壊れている」場合に限定する。任意ツールの不足は WARN にとどめる（`01-doctor.md` 6 章） |
| doctor が副作用を持つ | 実行してよいコマンドを許可リストで定義し、スタブによるテストで呼び出しを検証する |
| `EXCLUSIONS` の変更で既存マシンにリンクが残る | 変更後は `make clean` の対象から外れる。PR の説明と README に削除コマンドを記載する |
| `make init` から更新を外すことで、更新されない状態が続く | 更新ターゲットを同じ PR で追加し、README の日常操作に記載する |
| 権限を絞りすぎて Claude Code の作業が頻繁に止まる | 読み取り系と `make test` `make doctor` `make deploy` は自動許可のまま残す。ask にするのは破壊的な操作に限る。1 週間使って ask の発生頻度を確認してから確定する |
| 設計書とコードが乖離する | 各 Phase の開始時に、その時点の最新コミットで詳細設計を作り直す。本書の課題一覧には根拠の行番号を残してあるため、再調査の起点にできる |

---

## 9. テスト戦略

| 層 | 対象 | 実行場所 | 現状 | 追加するもの |
|---|---|---|---|---|
| 静的解析 | ShellCheck、`zsh -n`、`bash -n`、PowerShell の構文 | PR ごと | あり（T-3、T-4 は解消済み） | なし |
| Unit | `etc/lib/*.sh` の関数、zsh 関数 | PR ごと | `mise_config_test.sh` `mosh_test.sh` `ob_test.sh` | `link_state`、doctor の結果集計 |
| 擬似環境 | 一時 `HOME` とスタブでの deploy、doctor | PR ごと | `deploy_test.sh` `unit6` のみ | doctor の正常系、異常系、未対応 OS |
| コンテナ | 初回セットアップ、2 回目の実行、起動確認 | 週次と手動 | 手元専用 | Ubuntu のみ CI で定期実行 |
| 実環境 | 実マシンの状態 | 手元 | `make doctor` に一本化した | なし |

ネットワークに依存するテスト（`redirect_test.sh`）は PR ごとの実行から外したままにする。

---

## 10. 今回は実施しない項目とその理由

| 項目 | 理由 |
|---|---|
| `make doctor-json` | 利用者が現時点でいない。結果を一箇所で整形する構造にしてあるため、必要になったときに出力形式を足せる |
| doctor の自動修復（`--fix`） | 診断と修復の分離という方針に反する。修復は `make deploy` と `make init` が担う |
| PowerShell 版の doctor | 判断事項 1 の推奨が A であるため |
| Git 設定の変更（Phase 2.2） | PR #63 で見直し済みで、残る設定に変更すべきものが見当たらない。各設定の判断理由を `.gitconfig` のコメントと文書に残すだけにする |
| シークレット検出ツールの導入（Phase 2.4） | 公開リポジトリでは GitHub の secret scanning と push protection が使える。ローカルの hook を増やすより、その有効化を確認するほうが保守コストが低い |
| tmux のキーバインド、zsh の補完、mise の優先順位の統合テスト（Phase 3.3、3.4、3.6 の一部） | 検証対象の大半が上流ツールの挙動であり、設定の誤りは起動スモークテストと doctor で検出できる |
| `windows-latest` での CI（Phase 3.7） | 判断事項 1 の推奨が A であるため。構文チェックはコンテナの `pwsh` で足りる |
| 全ツールのバージョン固定、mise の lockfile（Phase 5.2） | グローバルな CLI ツールは最新を使う運用のほうが実態に合う。固定は外部スクリプトの取得元、Actions、submodule、Neovim プラグインに限る。mise の lockfile は、グローバル設定での挙動を Phase 5b-1 で確認し、いまの配置では採用しないと決めた（`05b-sources.md` 6.2 節）。設定を分ける形も Phase 5b-2 で評価し、採用しないと決めた（`05c-mise-evaluation.md` 7 章） |
| 完全なロールバック機構（Phase 5.4） | Homebrew は旧バージョンへの復帰を公式には支援しない。ツールごとの復旧手順を文書に書くにとどめる |
| zsh の非同期初期化や遅延読み込み（Phase 4.3） | 利用者の Mac での起動時間が、目標の半分以下だった（`04-startup.md` 4 章） |

---

## 11. Phase 2 以降の概要設計

各 Phase の詳細設計は、開始時点の最新コードを基準に作成する。
ここでは方針だけを示す。

### Phase 2a Claude Code の権限と hook

状態：PR-5 は完了（PR #75）、PR-6 は完了（PR #76）。どちらも利用者の Mac で動作を確かめた。実機確認で見つかった問題（画像の skill が sandbox の中で動かない、doctor が `nvim.log` を作る）は、`02a-claude-settings.md` の PR-7 で対応する（6.2 節の表の PR-7 とは別）。設計と経緯は `02a-claude-settings.md` にある。以下は開始前の方針で、`make *` と `git *` を残す方式は採らなかった。

- hook は、パスを標準入力から `jq` で取り出したあと、`sh -c '...' _ "$path"` の形で位置引数として渡す。hook の本体が長くなる場合は `claude/hooks/` にスクリプトとして置き、テストを書く。
- `permissions` の評価順は deny、ask、allow の順で、先に一致した規則が結果を決める。この仕様に合わせて、`Bash(make *)` を残したまま `Bash(make uninstall*)` と `Bash(make install*)` を ask に、`Bash(git reset --hard*)` `Bash(git clean*)` などを ask に追加する方式を第一候補とする。
- sandbox の `denyRead` は Bash とその子プロセスに効き、組み込みの Read ツールには効かない。現在の二重定義は正しいので維持し、その理由を文書に書く。
- 設定値は、Phase 開始時に公式ドキュメントの最新仕様で検証する。

### Phase 3a テスト基盤の安全化

- `deploy_test.sh` の `unit1` から `unit5` を一時 `HOME` で実行する（`03a-deploy-targets.md` で実施済み）。
- テストランナーに「スキップ」を成功と別に数える仕組みを入れる。`CI=true` のときは、ShellCheck と zsh の不足を失敗にする（`03b-test-runner.md` で実施済み）。
- 実行権限の有無でテストを飛ばす仕様をやめ、`*_test.sh` はすべて `bash` で実行する（`03b-test-runner.md` で実施済み）。

### Phase 5a 初期化と更新の分離

状態：完了（PR #69、#70、#71、#72、#73）。設計と経緯は `05a-init-upgrade.md` にある。

- `make init` は「不足しているものを入れる」だけにする。
- 更新は新しいターゲットに分ける。名前は既存の `make update`（リポジトリの更新）と衝突しないよう、`make upgrade`（ツールの更新）を候補とする。
- 更新の前後に `make doctor` を実行する手順を README に書く。

### Phase 3b 冪等性と起動の統合テスト

状態：完了（PR-9A は PR #81、PR-9B は PR #83、関連する I-11 は PR #84）。利用者の Mac でも GitHub のランナーでも、12 段階すべてが成功した。設計と経緯は `03c-integration-tests.md` にあり、次の概要と違う点は、設計書を優先する。

- コンテナで `make deploy && make init` を 2 回実行し、2 回目の前後で `$HOME` とリポジトリに差分がないことを確認する。
- Neovim は `nvim --headless` で起動し、エラーメッセージの有無を `v:errmsg` と終了コードで判定する。
- zsh は `zsh -i -c exit` の標準エラーが空であることを確認する。

完了のあと、枝 `test/integration-clock-check` で、統合テストの前に、コンテナの時計のずれを確かめるようにした（`03c-integration-tests.md` 11.10 節）。Mac のスリープのあと、Podman の仮想マシンの時計が遅れたままになり、証明書の検証などが分かりにくい形で失敗したためである。ずれが 60 秒を超えていたら、理由と直し方を出して、統合テストを実行せずに止まる。直し方は `docs/troubleshooting.md` にある。

### Phase 5b 取得元の固定と検証

次の 2 つに分ける。

**5b-1 取得元の固定と検証**

状態：PR-10A（Linux の mise のインストーラの署名の検証、GitHub CLI の apt の署名鍵の照合、取得元の一覧）は実装した。PR-10B（zinit の本体とプラグインを、コミットで固定する。9 章）も実装した。設計は `05b-sources.md` にあり、次の概要と違う点は、設計書を優先する。

そのあとの小さな修正（枝 `chore/5b1-followups`）で、次を行った。

- 検証に使った一時ディレクトリを消せなくても、検証の結果を変えず、残った場所を警告する
- 鍵を替える手順を、一時ディレクトリを作れなければ先に進まない形にし、直すファイルの一覧を書いた。一覧が実際と同じであることを、テストで確かめる
- 変数の直後の全角の文字の検査を、`zinit_test.sh` から `bash32_test.sh` に移し、リポジトリの全体に広げた。zsh でも、仮名と漢字で同じ問題が起きるため、zsh のファイルも対象にした
- T-15 を解消した
- テストのファイルごとの所要時間を表示した。macOS の CI の時間を短くする変更は、まだ行っていない

- 外部インストーラはコミットまたはバージョンを固定する。固定が難しいもの（Homebrew のインストーラ）は、その理由と残るリスクを文書に書く。
- ツールごとに「どこから入るか、誰が管理するか、どう更新するか」の表を作り、重複を 1 経路に寄せる。

**5b-2 mise bootstrap と mise dot の評価**

状態：評価して、どれも置き換えないと決めた（2027-01-02）。評価の結果と決定は `05c-mise-evaluation.md` にある（決定は 7 章）。機械ごとに入れるものを分ける仕組み（`MISE_ENV` や `env`）はいまは入れず、ロードマップが一通り終わってから議論する。以下は評価の前に決めた対象である。

- mise bootstrap と mise dot（どちらも 2026 年 7 月に experimental を外れた）で、make deploy と make clean のリンク処理、Linux の apt、macOS の Brewfile と defaults、ログインシェルの変更を置き換えられるかを評価する。置き換えるかどうかは、評価のあとに決める。評価では、~/.claude の状態の保護、グローバルの skill との共存、設定から行を消したときの動作、mise が無い時点での初回の手順を確かめる。track と自動同期は、公開のリポジトリなので使わない
- 設定とロックファイルを `MISE_ENV` で分ける案も、あわせて評価する。いまの配置（`conf.d` へのリンク）では、普段の操作でロックファイルが書き換わることを、5b-1 の実験で確かめた。結果は `05b-sources.md` 6.2 節にある
- R-2（mise の shims と `mise activate` の両方を使うこと）も、ここで扱う。計測の結果は `04-startup.md` 4 章にある。実装担当の環境では、shims と `activate` の片方だけを外しても速くならなかったので、両方の使い方を合わせて見直す

### Phase 4 起動時間

状態：計測して、閉じた。最適化はしない。利用者の Mac で、目標と比べる条件（対話、ログイン、端末あり）の中央値が 115 ms と 120 ms で、目標の 300 ms の半分以下だったためである。計測の道具（`make bench-zsh`）の設計と、計測の結果は `04-startup.md` にある。以下は開始前の方針である。

- `zsh -i -c exit` を計測するスクリプトを `etc/bench/` に置く。
- `hyperfine` は使わない。疑似端末の中で繰り返しだけを実行する形にすると、`hyperfine` の利点が小さく、macOS と Linux の両方に導入するものが増えるためである。時間は、zsh の `zsh/datetime` で測る。
- 対話シェルの起動が 300 ms を超える場合に限り、上位の要因を特定して対処する。300 ms は暫定値で、計測後に見直す。

### 個別の不具合：macOS の bash 5.3 とロケールの指定

- **経緯。** 利用者の Mac（Apple silicon、Homebrew の bash 5.3.20）で、`init_linux_test.sh` が、実行のたびに違う検査で失敗した。macOS に付いている bash 3.2 では、3 回とも成功した。PR #95 の前の版（`68e67cd`）でも失敗したので、テストの並行の実行とは関係が無い。
- **原因。** macOS の bash 5.3 の、既知の不具合と見ている（bug-bash の [2026 年 10 月](https://lists.gnu.org/archive/html/bug-bash/2026-10/msg00049.html)と [11 月](https://lists.gnu.org/archive/html/bug-bash/2026-11/msg00004.html)の報告）。コマンド置換などの、fork した子のプロセスの中で、`LC_ALL=C dpkg-query` のように指定を前に付けてコマンドを実行すると、そのあとで bash がロケールを戻すときに、SIGSEGV で落ちることがある。出力は正しく届くが、終了コードが 139 になる。
- **対応。** 指定を前に付ける書き方を、`env LC_ALL=C コマンド` に替えた。bash が自分のロケールを変えないので、戻す処理も起きない。`env` で実行できない組み込みのコマンドと関数は、サブシェルの中で `export` してから呼ぶ。
- **検査。** `etc/test/env_locale_test.sh`（EL-01、EL-02）が、bash のファイルと、`Makefile` のレシピと `$(shell ...)` に直接書いた行に、もとの書き方が無いことを確かめる。Linux では再現しないので、動かすのではなく、書き方を調べる。
- **CI。** macOS の CI は `/bin/bash`（3.2）だけでテストしていて、この組み合わせを試していなかった。Homebrew の bash で実行するジョブを足した。macOS の言語と地域を利用者の Mac と同じ `en_JP` にすると、この不具合を見つけられる。ランナーの標準の `en_US` では、起きなかった。起きる場面は実行のたびに変わる（`03b-test-runner.md` 3.10 節）。

### Phase 6 文書

- テストの時間を減らした（PR #95、`03b-test-runner.md` 3.9 節）。CI のジョブ全体の時間は、macOS が 18 分 25 秒から約 10 分に、Ubuntu が 8 分 37 秒から約 5 分になった。応急の対応として 30 分に延ばした制限（PR #93）は、時間が安定して縮んだことを確かめて、20 分に戻した。
- README は導入と日常操作の要点、`STRUCTURE.md` は構成、`docs/` は詳しい説明と設計と手順に役割を分ける。
- 困ったときにだけ読む手順と、1 度きりの移行の手順を、README から移した。手順の中身は変えていない。
  - 「取得元の検証に失敗したとき」「fzf-tmux が無いとき」「zinit の固定」は `docs/troubleshooting.md` に、「`~/.claude` の移行」は `docs/migration-claude-dir.md` にある
  - スクリプトと Makefile の案内の文は、「文書の名前 の「見出し」」の形で、移した先を指す。指した文書と見出しが実際にあることを、`etc/test/doc_guide_test.sh` が検査する（対象は `etc/`、`Makefile`、`.zsh/`）
- README を要点だけの日本語の文書（100 行以内。Credits は英語のまま）にした。各コマンドの細かい約束、終了コード、例外は本文を変えずに `docs/` に移した。
  - 導入と更新、初期化とアップグレード、配置と取り外しは `docs/setup.md` にある
  - テスト、診断、zsh の起動時間は `docs/checks.md` にある
  - `claude/` の配置と hook は `docs/claude-settings.md` にある
  - 移した説明のうち英語の部分は次の PR で日本語に訳した。`.zsh/README.md` も訳した
  - 訳した PR で、説明と実際の動きの違いを 4 件直した（`make upgrade` の片付け、skill の配置、CI で必須の道具、インストーラの取得の方法）
  - `STRUCTURE.md` はディレクトリごとの役割と「何かを足すときにどこを触るか」の文書にした。ファイルを 1 つずつ並べた一覧と、ほかの文書と重なる節は消した
  - 前からある文書（`docs/troubleshooting.md`、`docs/migration-claude-dir.md`、`docs/claude-settings.md`、`AGENTS.md`）の読点を `AGENTS.md` の決まりに合わせた
  - 同じ PR で、説明と実際の動きの違いをさらに 4 件直した（`.zshenv` の場所、`^R` の動き、`make -i uninstall`、`zsh -n` の対象）
- PR #100 と PR #101 の Codex のレビューで P3 とし、後回しにした 4 件を片付けた。
  - 案内の文の検査が、閉じかぎ括弧の無い案内を失敗にするようにした
  - 案内の文の検査が、案内ではない文を失敗にする場合があることと直し方を `etc/test/doc_guide_test.sh` の先頭に書いた。動きは変えていない
  - 時計のずれを小さく見積もる場合があることを `03c-integration-tests.md` 11.10 節の限界に書いた。計算は変えていない
  - ホストの `date` が時刻を出力してから失敗した場合も、時計を読めなかったものとして扱うようにした
- PR #104 で見つかった文書の不足を 3 件直した（`make doctor` の検査を足す手順、リポジトリの直下の木、`make uninstall` が開始を拒否する条件）。
- `AGENTS.md` を正とし、リポジトリ直下の `CLAUDE.md` からはそれを参照する。この形で追加した（X-2）。
- 次の小さな課題は、扱うかどうかを決めた。
  - 【解消済み】`.zcompdump` の更新から約 24 時間（実際には、25 時間を過ぎてから）たつと、補完の関数の数が変わるまで、起動のたびに `compinit` の全体が走っていた。全体の確認のあとで、更新の時刻を新しくするようにした（`04-startup.md` 2.5 節）
  - 【対処しない】`brew shellenv` が、`~/.zprofile` と `.zsh/00_base.zsh` の 2 か所で実行される。合計で起動の内訳の 11.0 % で、片方を省いても 5 ms から 7 ms しか縮まない
  - 【対処しない】`DOCTOR_ARGS` と `BENCH_ARGS` が、シェルのコマンドとして解釈される（`Makefile` のレシピに、引用符なしで展開される）。利用者が自分で打つ引数であり、自分のシェルでコマンドを実行できることと変わらない。make の中で安全に直そうとすると、空白を含む普通の使い方（`--only mise,nvim` など）が壊れやすい
- 使われていないファイルと古い記述を消した（R-1、R-3、R-4、X-1、X-3）。

---

## 12. 追加の改善提案

- `make help` を、ターゲット横のコメントから自動生成する形にする。現在は手書きで、ターゲットの追加時に更新漏れが起きる。
- `etc/install` の関数群を、インストーラに必要な最小限だけに削る。`etc/lib/vital.sh` との共通化はしない（R-4）。
- `make uninstall` に確認を入れる。
- 【済み】macOS の `zsh.sh` と `macos_defaults.sh` が番号なしで自動実行される点を見直す。`zsh.sh` は `70_zsh.sh` になり、`macos_defaults.sh` は `make macos-defaults` を実行したときだけ動く。
