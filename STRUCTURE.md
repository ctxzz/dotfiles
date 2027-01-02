# Repository Structure

このドキュメントは、dotfilesリポジトリの構造と各ファイル・ディレクトリの役割を説明します。

## ルートディレクトリ

```
.
├── .bash_profile       # Bash起動時に読み込まれる設定
├── .bashrc            # Bash設定（エイリアス、関数など）
├── claude/            # Claude Code設定のデプロイ元（~/.claude へ個別シンボリンク）
│   ├── CLAUDE.md     # 全体の設定（~/.claude に配り、すべてのプロジェクトで効く。直下の CLAUDE.md とは別）
│   ├── settings.json # 権限・フック等の設定
│   ├── ai.env        # 画像スキル用の1Password秘密参照（op run で解決）
│   └── skills/       # カスタムスキル群（commit, gen-image 等）
├── .config/           # アプリケーション設定ディレクトリ（シンボリンク対象外）
│   └── mise/         # mise設定とドキュメント
├── .gitignore         # Git除外設定
├── .gitmodules        # Gitサブモジュール設定
├── .tmux/             # tmuxプラグインディレクトリ
├── .tmux.conf         # tmux設定
├── nvim/              # Neovim設定（Lua + lazy.nvim、~/.config/nvim）
├── .zsh/              # zsh設定ファイル群（zinit.lock は、zinit とプラグインを固定するコミット）
├── .zshenv            # zsh環境変数（常に読み込まれる）
├── .zshrc             # zsh設定（インタラクティブシェル用）
├── bin/               # 個人用スクリプト
├── docs/              # 文書
│   ├── setup.md      # 導入、更新、初期化、アップグレード、配置と取り外しの詳しい説明
│   ├── checks.md     # テスト、診断、zsh の起動時間の計測の詳しい説明
│   ├── claude-settings.md # Claude Code の権限規則、sandbox、hook の説明
│   ├── troubleshooting.md # 困ったときの手順（取得元の検証、fzf-tmux、zinit の固定、統合テストの時計のずれ）
│   ├── migration-claude-dir.md # ~/.claude がリポジトリの中へのリンクになっている機械の、1 度きりの移行の手順
│   └── design/       # 設計書
├── etc/               # 初期化・テストスクリプト
├── AGENTS.md          # このリポジトリで作業する AI への指示（$HOME には配置しない）
├── CLAUDE.md          # AGENTS.md を読み込む 1 行だけ（Claude Code 用。$HOME には配置しない）
├── Makefile           # デプロイとタスク管理
└── README.md          # プロジェクトドキュメント
```

## etc/ ディレクトリ構造

### etc/init/ - 初期化スクリプト

```
etc/init/
├── init.sh                 # メイン初期化スクリプト（OS判別して、番号付きのスクリプトを名前順に実行）
├── login_shell.sh          # ログインシェルを zsh に変更（make login-shell）
├── upgrade.sh              # Homebrew のパッケージと mise のツールを更新（make upgrade）
├── ws_setup.sh             # ワークスペース（ws）セットアップ
├── zinit_lock.sh           # zinit の固定（.zsh/zinit.lock）を取得元の先頭に上げる（make zinit-lock）
├── zinit_sync.sh           # 取得済みの zinit を固定したコミットに切り替える（osx / linux 共通。zsh の段階が呼ぶ）
├── linux/                  # Linux固有の初期化
│   ├── 10_install.sh      # OSのパッケージの不足分を導入（apt / dnf / pacman）
│   ├── 20_mise.sh         # miseセットアップ
│   ├── 30_zsh.sh          # zshがあることの確認（導入は10_install.sh、ログインシェルの変更はmake login-shell）
│   ├── 40_settings.sh     # GNOMEの設定とワークスペースのディレクトリの作成
│   ├── keys/              # 取得したものの検証に使う公開鍵
│   │   ├── README.md      # 鍵の出どころ、指紋、期限、更新の手順
│   │   └── mise-release.asc # miseのインストーラの署名の公開鍵
│   └── mise-tools.toml    # Linuxで追加するmiseのツール
├── osx/                    # macOS固有の初期化
│   ├── 10_brew.sh         # Homebrewが無ければ導入
│   ├── 20_bundle.sh       # Brewfileの不足分を導入
│   ├── 30_workspace.sh    # ワークスペースセットアップ
│   ├── 40_mise.sh         # miseセットアップ
│   ├── 50_aerospace.sh    # AeroSpaceの設定ファイルを配置
│   ├── 60_sketchybar.sh   # SketchyBarの設定ファイルを配置
│   ├── 70_zsh.sh          # zshが無ければ導入
│   ├── Brewfile           # インストールするパッケージリスト
│   └── macos_defaults.sh  # macOSシステム設定（make macos-defaults。番号が無いため make init では実行しない）
└── win/                    # Windows固有の初期化
    ├── 10_install.ps1     # パッケージインストール（winget、無ければChocolatey）
    ├── 20_mise.ps1        # miseセットアップ
    └── 30_settings.ps1    # システム設定
```

### etc/test/ - テストスクリプト

```
etc/test/
├── test.sh                 # メインテストランナー
├── test_lib.sh             # スキップの記録（test_skip、test_require）
├── parallel_lib.sh         # テストを並行に実行する共通関数（test.sh と deploy_test.sh が使う）
├── bash32_test.sh          # 変数の直後に全角の文字を置いていないことの検査（bash、sh、zsh のファイルと、文書のコードブロック）
├── doc_guide_test.sh       # 案内の文（「文書の名前 の「見出し」」）が指す文書と見出しが、実際にあることの検査（etc/、Makefile、.zsh/）
├── env_locale_test.sh      # ロケールの指定を、env を使わずにコマンドの前に付けていないことの検査（bash のファイルと Makefile）
├── env_locale.awk          # 上記が使う、bash のコードの読み取り
├── claude_hook_test.sh     # Claude Code の hook（claude/hooks/、settings.json の hooks）のテスト
├── claude_settings_test.sh # claude/settings.json の権限規則と sandbox の静的な検査
├── claude_migration_test.sh # docs/migration-claude-dir.md の移行スクリプトのテスト（一時 HOME と fixture を使用）
├── container_context.sh    # コンテナのイメージに写すファイルを、コミット済みの内容から用意して照合する（source して使う）
├── container_context_test.sh # 上記と run_container.sh のテスト（使い捨てのリポジトリと podman のスタブを使用）
├── run_container.sh        # Podman のコンテナで make test を実行（make test-container）
├── run_integration.sh      # 冪等性と起動の統合テストの入口（make test-integration。Podman とネットワークを使用）
├── run_integration_test.sh # 上記と integration/ の中のスクリプトのテスト（スタブを使用。コンテナは使わない）
├── run_integration_time_test.sh # 上記のうち、中断、残ったプロセス、時間切れの検査（単独で実行する）
├── integration_snapshot_test.sh # integration/snapshot.py のテスト（一時ディレクトリと dpkg-query のスタブを使用）
├── integration/            # 統合テストの本体（コンテナの中だけで実行する）
│   ├── Containerfile       # Ubuntu 24.04、一般ユーザー、最小限のコマンド
│   ├── run.sh              # 段階 0 〜 12（deploy と init を 2 回、状態の比較、zsh と Neovim の起動、集計）
│   ├── snapshot.py         # 状態の一覧の作成と比較、lazy-lock.json で変わったプラグインの表示
│   ├── pty_run.py          # 疑似端末の中でのコマンドの実行（zsh の起動に使用）
│   ├── exclude.txt         # 比較から除くもの（1 件ごとに、直前の行に # で理由を書く）
│   ├── check_zsh.zsh       # zsh の設定が読み込まれたことの確認
│   ├── restore_nvim.lua    # 固定された版のプラグインの取得が、最後まで行われたことの確認
│   └── check_nvim.lua      # Neovim の設定が読み込まれ、エラーが無いことの確認
├── deploy_helpers.sh       # deploy / clean / uninstall のテストの補助関数（run_make、fixture、安全確認）
├── deploy_test.sh          # deploy / clean / uninstall のテスト（一時 HOME と fixture を使用）
├── doctor_test.sh          # make doctor / make list-links のテスト（一時 HOME とスタブを使用）
├── doctor_time_test.sh     # 上記のうち、打ち切りの時間の上限の検査（単独で実行する）
├── doctor_makeflags_test.sh # doctor_test.sh が MAKEFLAGS で指定された HOME に触れないことのテスト（doctor_test.sh をもう 1 度実行）
├── init_helpers.sh         # 初期化スクリプトを隔離して実行する補助関数（スタブ、リポジトリの写し、一覧の比較）
├── init_linux_test.sh      # make init（Linux）のテスト（一時 HOME とスタブを使用。どの OS でも実行）
├── init_static_test.sh     # 全 OS 分の初期化スクリプトの静的検査（存在、構文、入力待ち、Brewfile の書式）
├── init_test.sh            # make init（macOS）、upgrade、macos-defaults、login-shell のテスト（一時 HOME とスタブを使用）
├── link_test.sh            # リンクと ~/.claude、~/.claude/hooks の状態の判定（etc/lib/link.sh）のテスト
├── mise_config_test.sh     # mise 設定のリンク・旧設定からの移行テスト（etc/lib/mise.sh）
├── fixtures/               # テスト用の固定データ（mise の旧設定など）
├── skills_image_test.sh    # 画像スキルのスモークテスト（skills_image_check.py を実行）
├── skills_image_check.py   # gen-image / review-image のネットワーク不要テスト（応答の読み方、読み書きするファイルの検査）
├── redirect_test.sh        # dot.omata.meリダイレクトテスト
├── runner_test.sh          # テストランナー（test.sh）とスキップの記録のテスト
├── shellcheck_judge_test.sh # ShellCheck の判定（shellcheck_lib.sh）のテスト
├── shellcheck_lib.sh       # ShellCheck の除外ルールと判定
├── shellcheck_test.sh      # シェルスクリプト静的解析（ShellCheck + zsh -n、読み取り専用）
├── shellcheck_targets.sh   # 上記のチェック対象定義と、リポジトリのファイルの一覧
├── shellcheck_fix.sh       # ShellCheck 自動修正（make lint-fix）
├── update_test.sh          # make update のテスト（使い捨てのリポジトリを使用）
├── verify_source_test.sh   # 取得したものの検証（etc/lib/verify_source.sh）のテスト（使い捨ての鍵を使用。gpg が必要）
├── zinit_test.sh           # zinit の固定のテスト（記録、make init、make zinit-lock、対話シェル。手元の git のリポジトリを使用）
├── zsh_bench_test.sh       # 起動時間の計測（etc/bench/）のテスト（使い捨ての HOME と、待つ時間の決まった代わりの設定を使用）
├── zsh_compinit_test.sh    # 古い .zcompdump の全体の確認が、起動のたびに走らないことのテスト（一時 HOME を使用）
├── zsh_fpath_test.sh       # zsh の更新で消えた FPATH を引き継がないことのテスト（一時 HOME と brew のスタブを使用）
├── zsh_fzf_test.sh         # fzf の入れ方と、端末があるときだけ統合スクリプトを読み込むことのテスト（一時 HOME と fzf のスタブを使用）
└── osx/                    # macOS固有のテスト
    └── init_workspace_test.sh  # ワークスペースセットアップテスト（一時 HOME を使用）
```

### etc/doctor/ - 環境診断（make doctor）

```
etc/doctor/
├── doctor.sh               # エントリポイント（オプション解析、セクションの実行、終了コード）
├── lib.sh                  # 結果の発行、整形、集計、時間制限付き実行
└── checks/                 # セクションごとの診断（NN_<name>.sh が check_<name> を定義）
    ├── 10_system.sh       # OS、シェル、必須・推奨コマンド
    ├── 20_dotfiles.sh     # make deploy のリンク、submodule
    ├── 30_git.sh
    ├── 40_zsh.sh
    ├── 50_tmux.sh
    ├── 60_mise.sh
    ├── 70_nvim.sh
    ├── 80_claude.sh
    └── 90_platform.sh     # macOS / Linux / Windows 固有
```

実行してよい外部コマンドは [docs/design/01-doctor.md](docs/design/01-doctor.md) 11 章で定める。

### etc/bench/ - 計測（make bench-zsh）

```
etc/bench/
├── zsh_startup.sh          # zsh の起動時間の計測の入口（引数の解析、計測の前の確認、表示、後始末）
├── zsh_startup_loop.zsh    # 計測の繰り返し（上のスクリプトが、新しいセッションの中で実行する）
└── zsh_startup_profile.awk # 内訳（--profile）の集計
```

設計は [docs/design/04-startup.md](docs/design/04-startup.md) を参照。

### etc/lib/ - 共通ライブラリ

```
etc/lib/
├── vital.sh                # 共通関数（ログ出力、OS判別など）
├── link.sh                 # リンクと ~/.claude の状態の判定、uninstall の保護（読み取り専用）
├── mise.sh                 # mise 設定のリンクと旧設定からの移行（osx / linux 共通）
├── verify_source.sh        # 取得したもの（署名付きのファイル、公開鍵）の検証
└── zinit.sh                # zinit の固定の記録と、取得済みのものの読み取り（読み取り専用）
```

## 主要ファイルの説明

### Makefile

シンボリンクの作成とタスク管理を行います。

**主要なコマンド:**
- `make deploy` - dotfilesをホームディレクトリにシンボリンク
- `make init` - 初期化スクリプトを実行（不足分だけを導入。macOS では何度実行しても安全。`FORCE=1` で AeroSpace と SketchyBar の設定を上書き）
- `make upgrade` - Homebrew のパッケージと mise のツールを更新（Linux の OS のパッケージは更新せず、コマンドの案内だけを行う。`make install` には含まれない）
- `make macos-defaults` - macOS のシステム設定を書き込み、Finder、Dock、メニューバーを再起動
- `make login-shell` - ログインシェルを zsh に変更（macOS と Linux）
- `make zinit-lock` - zinit の本体とプラグインの固定（`.zsh/zinit.lock`）を、取得元の先頭に上げる（`PLUGIN=<owner>/<repo>` で 1 件だけ。コミットはしない）
- `make test` - テストを実行
- `make doctor` - 実マシンの構成を診断（読み取り専用。`make doctor-verbose` で詳細を表示）
- `make bench-zsh` - zsh の起動時間を計測（`BENCH_ARGS="--profile"` で内訳も表示。目標を超えていても失敗しない）
- `make update` - 現在のブランチの追跡先を早送りで取り込み、submodule を記録どおりのコミットに合わせる
  （追跡先が無い場合と、手元と追跡先が分かれている場合は失敗する）
- `make install` - update, deploy, initをこの順に実行
- `make lint-fix` - ShellCheck の自動修正を適用（ファイルを書き換える。`make test` は読み取り専用）
- `make clean` - リポジトリを指すシンボリンクだけを削除（実ファイルや他のリンクは残す）
- `make uninstall` - `make clean` の後にリポジトリ自体を削除（Claude Code の状態がリポジトリ内にあれば、何も変更せずに中止）。
  例外として、`make -i`（エラーを無視する指定）で起動した場合は、`clean` までは実行され、`~/.zshrc` などのリンクは削除される。
  リポジトリ、Claude Code の状態、`~/.claude` のリンクは残る。リンクは `make deploy` で戻せる

`make deploy` はリンク先に実ファイル/実ディレクトリがある場合、上書きせず
`<path>.bak.<timestamp>` に退避してからリンクする。

**リンクの対象（`DOTFILES`）:**
`.bash_profile`, `.bashrc`, `.gitconfig`, `.tmux`, `.tmux.conf`, `.zsh`, `.zshenv`, `.zshrc`, `bin`

作業ツリーのワイルドカードでは決めないため、追跡されていない `.claude/` や `.env` が
`$HOME` にリンクされることはない。直下にあってリンクしないもの（`.config`, `.dockerignore`,
`.github`, `.gitignore`, `.gitmodules`）は `NOT_DEPLOYED` に書く。
どちらにも書かれていないドットファイルは `deploy_test.sh` が検出する。

`.config` はシンボリンクせず手動管理。Claude Code 設定はドットなしの `claude/` に
置いてあるため自動リンク対象外だが、`make deploy` が Makefile 内で**個別に**
`~/.claude` へシンボリンクする（下記参照）。

`nvim/` はドット始まりでも `bin` でもないため `DOTFILES` の自動シンボリンク対象外。
そこで `claude/` と同様、`make deploy` が Makefile 内で**個別に** `~/.config/nvim`
→ リポジトリの `nvim/` をシンボリンクする（`make clean` で除去）。手動で張る場合は:

```bash
ln -sfn $(pwd)/nvim ~/.config/nvim
```

### claude/ のデプロイ

リポジトリ側はドットなしの `claude/` に置く。ドット付きだと Claude Code が
「このリポジトリのプロジェクト設定」として読み込んでしまい、dotfiles 自体を
編集するセッションに開発中の CLAUDE.md やスキルが効いてしまうため。

`~/.claude` には Claude Code のランタイム状態（`projects/`, `todos/`, `history/`,
`shell-snapshots/`, `settings.local.json` 等）が同居するため、ディレクトリごと
シンボリンクはしない。`make deploy` が本体と同じ `ln -sfnv` で（`Makefile` の
`CLAUDE_FILES` / `CLAUDE_SKILLS` / `CLAUDE_HOOKS` を用いて）次のように貼る：

- `CLAUDE.md` / `settings.json` / `ai.env` … `~/.claude/` 直下に個別リンク
- `skills/` … 実ディレクトリのまま、リポジトリの各スキルを `~/.claude/skills/<name>`
  に個別リンク（`session-start-hook` 等のランタイム/グローバルスキルと共存）
- `hooks/` … 実ディレクトリのまま、リポジトリの各スクリプトを `~/.claude/hooks/<name>`
  に個別リンク（`~/.claude/hooks` 自体がリンクなら、警告を表示して hook だけを飛ばす）

スキルと hook のスクリプトは、`Makefile` に名前を書いたものだけが対象になる。追加したら
`CLAUDE_SKILLS` か `CLAUDE_HOOKS` にも書く（食い違いは `deploy_test.sh` が検出する）。

`make clean` でこれらのリンク（と他の dotfile のリンク）が除去される。リポジトリ本体の削除は `make uninstall`。

`~/.claude` がリポジトリ内を指すリンクか、壊れたリンクの場合、`make deploy` と `make clean` は
警告を表示してこれらのリンクに触れない。実ディレクトリに戻す手順は `docs/migration-claude-dir.md` の「`~/.claude` の移行」、
設計は [docs/design/03a-deploy-targets.md](docs/design/03a-deploy-targets.md) を参照。

権限規則、sandbox、hook の分担と、確認が出る操作は
[docs/claude-settings.md](docs/claude-settings.md) を参照。

#### 画像スキルの秘密管理（ai.env / 1Password）

`gen-image` / `review-image` は API キーを `claude/ai.env` の **1Password 参照**
（`op://...`）で持ち、実行時に `op run --env-file="$HOME/.claude/ai.env" -- ...` で
解決する。鍵そのものはリポジトリに含めない。利用前に `op signin` が必要。
Claude Code の sandbox の中では `op` が設定を読めずに失敗したため、コマンドは利用者が「!」を付けて
（またはターミナルで）実行する。

### .zshenv vs .zshrc

- **.zshenv**: 環境変数とPATH設定（全てのzshで読み込まれる）
- **.zshrc**: エイリアス、プロンプト、プラグイン（インタラクティブシェルのみ）

### .config/mise/

mise（バージョン管理ツール）の設定ディレクトリ。

- `config.toml` - グローバルツール設定（Node.js, Bun, Python, Go, uv）。`~/.config/mise/conf.d/dotfiles.toml` にシンボリックリンクされる
- `README.md` - miseとniの使い方ガイド（日本語）

## デプロイフロー

1. **Clone**: リポジトリをクローン
2. **Deploy**: `make deploy` でシンボリンクを作成
3. **Init**: `make init` で初期化スクリプトを実行（OS固有の設定）
4. **mise Setup**: `make init` の中で、OS別のスクリプト（`osx/40_mise.sh`、`linux/20_mise.sh`、`win/20_mise.ps1`）がNode.js、Bunなどのツールをmiseで、niをnpmでインストール

## テストフロー

`make test` を実行すると：

1. 共通テスト（`etc/test/*_test.sh`）を実行
2. OS固有のテストがあれば実行（現在は osx/ だけ）
3. 実行したファイルと失敗したファイルの数、スキップした検査の一覧、時間のかかった上位 5 件を表示

実行権限の有無によらず、すべての `*_test.sh` を `bash` で実行する。
1 つでも失敗するか、テストファイルが 1 つも無ければ、終了コードは 1 になる。
検査の対象はリポジトリのファイルと、テストが作った一時環境だけである。
実行中のマシンの診断は `make doctor` で行う。

## 管理されているツール

### バージョン管理
- **mise**: Node.js, Bun, Python, Ruby等の統一管理
- **ni**: npm/yarn/pnpm/bunの統一インターフェース

### シェル
- **zsh**: メインシェル（プラグイン: zinit）
- **bash**: 互換性用

### エディタ・ターミナル
- **neovim**: メインエディタ（Lua + lazy.nvim、`nvim/` = `~/.config/nvim`）
- **tmux**: ターミナルマルチプレクサ

### 開発ツール
- **git**: バージョン管理
- **gh**: GitHub CLI
- **ghq**: リポジトリ管理
- **fzf**: ファジーファインダー
- **ripgrep**: 高速grep

## ワークスペース（ws）システム

作業ディレクトリの一元管理システムです。詳細は [WORKSPACE.md](WORKSPACE.md) を参照してください。

### 概要

* `~/ws/` - 唯一の作業入口
* `~/ws/slide`, `~/ws/paper`, `~/ws/note` - Google Drive 同期ディレクトリ
* `~/ws/obsidian` - Obsidian（iCloud 同期）
* `~/ws/local/` - ローカル専用（非同期）

### セットアップ

```bash
# 自動セットアップ（dotfiles インストール時）
make install

# 手動セットアップ
bash ~/.dotfiles/etc/init/ws_setup.sh
```

詳細な運用ルールやトラブルシューティングについては [WORKSPACE.md](WORKSPACE.md) を参照してください。

## メンテナンス

### ファイルの追加
新しいdotfileを追加する場合：
1. ルートディレクトリに配置
2. `Makefile` の `DOTFILES`（`$HOME` へリンクする）か `NOT_DEPLOYED`（しない）に追加
3. `make deploy` でシンボリンクを作成

### テストの追加
新しいテストを追加する場合：
1. `etc/test/` に `*_test.sh` を作成
2. `unit1()`, `unit2()` などの関数でテストを記述
3. `make test` で自動的に実行される
4. 前提が無くて検査を飛ばすときは、`etc/test/test_lib.sh` の `test_skip` か `test_require` を使う
   （`test_require` は、CI では前提の不足を失敗にする）

### 初期化スクリプトの追加
1. `etc/init/[os]/` に新しいスクリプトを追加
2. `etc/init/init.sh` または OS固有の初期化スクリプトから呼び出す
