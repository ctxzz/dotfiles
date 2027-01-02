# リポジトリの構造

ディレクトリごとの役割と、何かを足すときにどこを触るかをまとめる。

## リポジトリの直下

```
.
├── .bash_profile       # bash の起動時に読み込まれる設定
├── .bashrc            # 互換性用の bash の設定（エイリアス、関数など）
├── claude/            # Claude Code の設定の配置元（~/.claude へ個別にリンクする）
│   ├── CLAUDE.md     # 全体の設定（~/.claude に配り、すべてのプロジェクトで効く。直下の CLAUDE.md とは別）
│   ├── settings.json # 権限や hook などの設定
│   ├── ai.env        # 画像の skill 用の 1Password の参照（op run で解決する）
│   ├── hooks/        # hook のスクリプト
│   └── skills/       # 自作の skill（commit、gen-image など）
├── .config/           # アプリケーションの設定（ディレクトリごとはリンクしない）
│   ├── aerospace/    # AeroSpace の設定（macOS）
│   ├── mise/         # mise の設定と説明
│   ├── raycast/      # Raycast の設定（macOS）
│   └── sketchybar/   # SketchyBar の設定（macOS）
├── .dockerignore      # 直下で直接ビルドするときにイメージから除くもの（make test-container と make test-integration では効かない）
├── .gitconfig         # Git の設定
├── .github/           # GitHub Actions のワークフローと Dependabot の設定
├── .gitignore         # Git の除外の設定
├── .gitmodules        # Git の submodule の設定
├── .tmux/             # tmux のプラグイン
├── .tmux.conf         # tmux の設定
├── nvim/              # Neovim の設定（Lua と lazy.nvim。~/.config/nvim へリンクする）
├── .zsh/              # zsh の設定ファイル（zinit.lock は zinit とプラグインを固定するコミット）
├── .zshenv            # zsh の環境変数（常に読み込まれる）
├── .zshrc             # zsh の設定（対話シェル用）
├── bin/               # 個人用のスクリプト
├── docs/              # 文書
│   ├── setup.md      # 導入と更新、初期化とアップグレード、配置と取り外しの詳しい説明
│   ├── checks.md     # テスト、診断、zsh の起動時間の計測の詳しい説明
│   ├── claude-settings.md # claude/ の配置と Claude Code の権限規則、sandbox、hook の説明
│   ├── troubleshooting.md # 困ったときの手順（取得元の検証、fzf-tmux、zinit の固定、統合テストの時計のずれ）
│   ├── migration-claude-dir.md # ~/.claude がリポジトリの中へのリンクになっている機械の 1 度きりの移行の手順
│   └── design/       # 設計書
├── etc/               # 初期化、テスト、診断などのスクリプト
├── AGENTS.md          # このリポジトリで作業する AI への指示（$HOME には配置しない）
├── CLAUDE.md          # AGENTS.md を読み込む 1 行だけ（Claude Code 用。$HOME には配置しない）
├── Containerfile      # make test-container が使うイメージの定義
├── Makefile           # 配置とタスクの管理
├── README.md          # 要点の説明
├── STRUCTURE.md       # この文書
└── WORKSPACE.md       # ワークスペース（ws）の説明
```

## etc/ の中

### etc/init/（初期化）

`make init` が実行するスクリプトと、更新やログインシェルの変更など個別のコマンドが呼ぶスクリプトを置く。

- OS ごとのスクリプトは `linux/`、`osx/`、`win/` に分けて置く。
- 番号付きのスクリプト（`10_install.sh` など）は `init.sh` が名前順に実行する。
- 番号の無い `osx/macos_defaults.sh` は `make init` では実行しない。`make macos-defaults` で実行する。
- `zinit_sync.sh` は `osx/` と `linux/` で共通であり、zsh の段階から呼ばれる。
- 導入するものの一覧は `osx/Brewfile` と `linux/mise-tools.toml`（Linux で追加する mise のツール）に書く。
- `linux/keys/` は取得したものの検証に使う公開鍵の置き場である。
  出どころと更新の手順は [keys/README.md](etc/init/linux/keys/README.md) にある。

### etc/test/（テスト）

`make test` が実行するテスト、その補助の関数、コンテナを使うテストの入口を置く。

- `*_test.sh` という名前のファイルは `test.sh` が自動で実行する。
- macOS 固有のテストは `osx/` に置く。その OS でだけ実行する。
- 「単独で実行する」と書いたテストはほかのテストと並行に実行しない。
- `*_lib.sh` や `*_helpers.sh` などはテストが読み込む関数である。テスト用の固定のデータは `fixtures/` に置く。
- `integration/` は統合テスト（`make test-integration`）の本体である。中のスクリプトはコンテナの中だけで実行する。
  状態の比較から除くものは `integration/exclude.txt` に書く。1 件ごとに直前の行に `#` で理由を書く。

### etc/doctor/（診断）

`make doctor` の入口と、区分ごとの検査を置く。

- 検査は `checks/` に置く。`NN_<name>.sh` が `check_<name>` を定義する。
- `doctor.sh` の `DOC_SECTIONS` に書いた区分だけを、書いた順に実行する。番号の順ではない。
- 実行してよい外部コマンドは [docs/design/01-doctor.md](docs/design/01-doctor.md) の 11 章で定める。

### etc/bench/（計測）

`make bench-zsh` が使う zsh の起動時間の計測のスクリプトを置く。
設計は [docs/design/04-startup.md](docs/design/04-startup.md) にある。

### etc/lib/（共通の関数）

初期化、診断、Makefile、テストなどで共有する関数を置く。
`link.sh`（リンクと `~/.claude` の状態の判定）と `zinit.sh`（zinit の固定の記録の読み取り）は読み取り専用である。

## 配置の仕組み

`make deploy` は Makefile に名前を書いたものだけをリンクする。
配置と取り外しの細かい約束は [docs/setup.md](docs/setup.md#配置と取り外し) にある。
設計は [docs/design/03a-deploy-targets.md](docs/design/03a-deploy-targets.md) にある。

### DOTFILES と NOT_DEPLOYED

- `DOTFILES` には `$HOME` へリンクするものを書く。
  今は `.bash_profile`、`.bashrc`、`.gitconfig`、`.tmux`、`.tmux.conf`、`.zsh`、`.zshenv`、`.zshrc`、`bin` である。
- `NOT_DEPLOYED` には直下にあってリンクしないものを書く。
  今は `.config`、`.dockerignore`、`.github`、`.gitignore`、`.gitmodules` である。

リンクするものを作業ツリーのワイルドカードでは決めない。
追跡していない `.claude/` や `.env` が `$HOME` にリンクされるのを防ぐためである。
どちらにも書いていないドットファイルは `deploy_test.sh` が検出する。

### .config と nvim/

`.config` は手動で管理するため、ディレクトリごとはリンクしない。
`nvim/` はドットで始まらず `DOTFILES` にも入れていない。
そのため `make deploy` が Makefile の中で個別に `~/.config/nvim` へリンクする。

### claude/

リポジトリの側はドットを付けない `claude/` に置く。
ドットを付けると Claude Code がこのリポジトリのプロジェクトの設定として読み込む。
その結果、dotfiles 自体を編集するセッションに開発中の CLAUDE.md や skill が効いてしまう。

`~/.claude` はディレクトリごとリンクしない。
Claude Code の実行時の状態（`projects/`、`todos/`、`history/`、`shell-snapshots/`、`settings.local.json` など）が同じ場所にあるためである。
`make deploy` は次の 3 つを Makefile の中で個別にリンクする。

- `CLAUDE_FILES`：`CLAUDE.md`、`settings.json`、`ai.env` を `~/.claude/` の直下にリンクする。
- `CLAUDE_SKILLS`：`~/.claude/skills/` は実ディレクトリのまま、skill を 1 つずつ `~/.claude/skills/<name>` にリンクする。
  `session-start-hook` など実行時の skill やグローバルの skill と共存させるためである。
- `CLAUDE_HOOKS`：`~/.claude/hooks/` は実ディレクトリのまま、スクリプトを 1 つずつ `~/.claude/hooks/<name>` にリンクする。

hook の動きと画像の skill の使い方は [docs/claude-settings.md](docs/claude-settings.md) にある。

## zsh と mise の設定

- `.zshenv` には環境変数と PATH の設定を書く。すべての zsh が読み込む。
- `.zshrc` にはエイリアス、プロンプト、プラグインの設定を書く。対話シェルだけが読み込む。
- `.zsh/` の中のファイルの役割は [.zsh/README.md](.zsh/README.md) にある。
- `.config/mise/` には mise（版の管理のツール）の設定を置く。
  `config.toml` はすべての機械で使うツールの設定（Node.js、Bun、Python、Go、uv）である。
  `~/.config/mise/conf.d/dotfiles.toml` にリンクされる。
  mise と ni の使い方は [.config/mise/README.md](.config/mise/README.md) にある。

## 何かを足すとき

### ファイル

1. リポジトリの直下に置く。
2. `Makefile` の `DOTFILES`（`$HOME` へリンクする）か `NOT_DEPLOYED`（リンクしない）に足す。
3. `make deploy` でリンクを作る。

### テスト

1. `etc/test/` に `*_test.sh` を作る。
2. `unit1()`、`unit2()` などの関数でテストを書く。
3. `make test` で自動的に実行される。
4. 前提が無くて検査を飛ばすときは `etc/test/test_lib.sh` の `test_skip` か `test_require` を使う。
   `test_require` は CI では前提の不足を失敗にする。

### 初期化スクリプト

1. `etc/init/<os>/` に新しいスクリプトを置く。番号を付けると `init.sh` が名前順に実行する。
2. 番号を付けないものは `etc/init/init.sh` か OS 固有の初期化スクリプトから呼び出す。

### skill か hook のスクリプト

1. skill は `claude/skills/` に、hook のスクリプトは `claude/hooks/` に置く。
2. `Makefile` の `CLAUDE_SKILLS` か `CLAUDE_HOOKS` にも書く。書いたものだけがリンクされる。
   食い違いは `deploy_test.sh` が検出する。

### make doctor の検査

1. `etc/doctor/checks/` に `NN_<name>.sh` を置き、その中で `check_<name>` を定義する。`NN` は 2 桁の番号である。
2. `etc/doctor/doctor.sh` の `DOC_SECTIONS` に `"<name>:<見出し>"` を足す。足さなければ実行されない。
3. `etc/test/doctor_test.sh` には、区分の一覧と数を前提にした検査がある。
   区分を足したあとに実行し、失敗した検査を新しい一覧と数に合わせる。
   テストが作る仮の診断ファイルの番号も 2 桁に収める。3 桁のファイルは読み込まれない。
4. 外部コマンドを使うときは [docs/design/01-doctor.md](docs/design/01-doctor.md) の 11 章に合わせる。

## 関連する文書

- [README.md](README.md)：概要、導入、よく使うコマンド
- [docs/setup.md](docs/setup.md)：導入と更新、初期化とアップグレード、配置と取り外し
- [docs/checks.md](docs/checks.md)：テスト、診断、zsh の起動時間の計測
- [docs/claude-settings.md](docs/claude-settings.md)：`claude/` の配置と Claude Code の設定
- [WORKSPACE.md](WORKSPACE.md)：作業ディレクトリをまとめるワークスペース（ws）
- [docs/design/](docs/design/)：設計と決定の記録
