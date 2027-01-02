## 概要

macOS、Linux、Windows で使う個人用の dotfiles である。zsh、bash、tmux と開発ツールの設定を含む。

- **シェルの設定**：zsh と bash。モダンなプラグインとエイリアスを使う
- **版の管理**：mise でツール（Node.js、Python、Ruby など）の版をまとめて管理する
- **パッケージマネージャーの統一**：ni で npm/yarn/pnpm/bun を同じように使う
- **端末の多重化**：tmux とその独自の設定
- **エディター**：Neovim（Lua と lazy.nvim。[`nvim/`](nvim/) を参照）
- **ワークスペースの管理**：クラウドと同期するディレクトリとローカルのディレクトリをまとめて扱う（[WORKSPACE.md](WORKSPACE.md) を参照）
- **Claude Code の設定**：`claude/`（CLAUDE.md、設定、自作の skill）を実行時の状態に触れずに `~/.claude` へ配置する
- **自動の配置**：Makefile でシンボリックリンクを管理する

## 導入

詳しい説明は [docs/setup.md](docs/setup.md) にある。

### すぐに導入する

```console
curl -sL dot.omata.me | bash
```

リポジトリを `~/.dotfiles` に取得して `make deploy` を実行する。
`-s init` を付けると `make init` も実行する（`curl -sL dot.omata.me | bash -s init`）。

bash のスクリプトなので bash で実行する。`sh`（Debian と Ubuntu では dash）に渡すと動かない。
実行の前に中身を確かめる方法は[すぐに導入する](docs/setup.md#すぐに導入する)にある。

### 手動で導入する

```bash
# リポジトリを取得する
git clone https://github.com/ctxzz/dotfiles.git ~/.dotfiles
cd ~/.dotfiles

# 設定ファイルを配置する（シンボリックリンクを張る）
make deploy

# 初期化のスクリプトを実行する
make init
```

`make install` は `make update`、`make deploy`、`make init` をこの順にまとめて行う。

## よく使うコマンド

| コマンド | すること | 詳しい説明 |
|---|---|---|
| `make update` | 現在のブランチを早送りで新しくし、submodule を記録されたコミットに合わせる | [更新](docs/setup.md#更新make-update) |
| `make init` | 足りないものを導入して設定ファイルを置く | [初期化](docs/setup.md#初期化make-init) |
| `make upgrade` | 導入済みの Homebrew のパッケージと mise のツールを更新する | [アップグレード](docs/setup.md#アップグレードmake-upgrade) |
| `make deploy` | 設定ファイルのシンボリックリンクをホームディレクトリに張る | [配置と取り外し](docs/setup.md#配置と取り外し) |
| `make clean` | `make deploy` が張ったリンクのうち、このリポジトリの中を指すものを消す | [配置と取り外し](docs/setup.md#配置と取り外し) |
| `make uninstall` | `make clean` のあとでこのリポジトリを消す | [配置と取り外し](docs/setup.md#配置と取り外し) |
| `make test` | このリポジトリのコードを検査する | [テスト](docs/checks.md#テストmake-test) |
| `make test-integration` | 使い捨てのコンテナ（Podman）で配置と初期化を 2 回行い、zsh と Neovim の起動を確かめる | [テスト](docs/checks.md#テストmake-test) |
| `make doctor` | この機械が dotfiles の想定どおりに設定されているかを調べる | [診断](docs/checks.md#診断make-doctor) |
| `make bench-zsh` | zsh の起動時間を計測する | [zsh の起動時間](docs/checks.md#zsh-の起動時間make-bench-zsh) |
| `make login-shell` | ログインシェルを zsh に変える | [初期化](docs/setup.md#初期化make-init) |
| `make macos-defaults` | macOS のシステム設定を書き込んで Finder、Dock、メニューバーを再起動する | [初期化](docs/setup.md#初期化make-init) |
| `make zinit-lock` | zinit とプラグインを固定するコミットを取得元の先頭に上げる | [初期化](docs/setup.md#初期化make-init) |

## 文書

- [docs/setup.md](docs/setup.md)：導入と更新、初期化とアップグレード、配置と取り外しの詳しい説明
- [docs/checks.md](docs/checks.md)：テスト、診断、zsh の起動時間の計測の詳しい説明
- [docs/claude-settings.md](docs/claude-settings.md)：`claude/` の配置と Claude Code の権限規則、sandbox、hook の説明
- [docs/troubleshooting.md](docs/troubleshooting.md)：次のときの手順
  - 取得元の検証に失敗したとき
  - `fzf-tmux` が無いとき
  - zinit の固定に関する警告が出たとき
  - 統合テストが時計のずれで止まったとき
- [docs/migration-claude-dir.md](docs/migration-claude-dir.md)：`~/.claude` がリポジトリの中へのリンクになっている古い状態の機械で 1 度だけ行う移行の手順
- [WORKSPACE.md](WORKSPACE.md)：作業ディレクトリをまとめて管理するワークスペース（ws）の説明
- [STRUCTURE.md](STRUCTURE.md)：リポジトリの構造、ディレクトリの役割、何かを足すときに触る場所
- [docs/design/](docs/design/)：設計と決定の記録
- [AGENTS.md](AGENTS.md)：このリポジトリで作業する AI への指示

## Credits

Acknowledgments; I established this dotfiles referring to the following user's repositories. Thanks.
* [@b4b4r07's dotfiles](https://github.com/b4b4r07/dotfiles)
* [@nicknisi's dotfile](https://github.com/nicknisi/dotfiles)
