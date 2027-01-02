## 概要

macOS、Linux、Windows で使う、個人用の dotfiles である。zsh、bash、tmux と、開発ツールの設定を含む。

- **シェルの設定**：zsh と bash。モダンなプラグインとエイリアスを使う
- **版の管理**：mise で、ツール（Node.js、Python、Ruby など）の版をまとめて管理する
- **パッケージマネージャーの統一**：ni で、npm、yarn、pnpm、bun を同じように使う
- **端末の多重化**：tmux と、その独自の設定
- **エディター**：Neovim（Lua と lazy.nvim。[`nvim/`](nvim/) を参照）
- **ワークスペースの管理**：クラウドと同期するディレクトリと、ローカルのディレクトリを、まとめて扱う（[WORKSPACE.md](WORKSPACE.md) を参照）
- **Claude Code の設定**：`claude/`（CLAUDE.md、設定、自作の skill）を、実行時の状態に触れずに `~/.claude` へ配置する
- **自動の配置**：Makefile で、シンボリックリンクを管理する

## 導入

詳しい説明は、[docs/setup.md](docs/setup.md) にある。

### すぐに導入する

```console
curl -sL dot.omata.me | bash
```

リポジトリを `~/.dotfiles` に取得し、`make deploy` を実行する。
`-s init` を付けると（`curl -sL dot.omata.me | bash -s init`）、`make init` も実行する。

bash のスクリプトなので、bash で実行する。`sh`（Debian と Ubuntu では dash）に渡すと、動かない。
実行の前に中身を確かめる方法は、[すぐに導入する](docs/setup.md#すぐに導入する)にある。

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

`make install` は、`make update`、`make deploy`、`make init` を、この順にまとめて行う。

## よく使うコマンド

| コマンド | すること | 詳しい説明 |
|---|---|---|
| `make update` | 現在のブランチを早送りで新しくし、submodule を記録されたコミットに合わせる | [更新](docs/setup.md#更新make-update) |
| `make init` | 足りないものを導入し、設定ファイルを置く | [初期化](docs/setup.md#初期化make-init) |
| `make upgrade` | 導入済みの Homebrew のパッケージと mise のツールを更新する | [アップグレード](docs/setup.md#アップグレードmake-upgrade) |
| `make deploy` | 設定ファイルのシンボリックリンクを、ホームディレクトリに張る | [配置と取り外し](docs/setup.md#配置と取り外し) |
| `make clean` | `make deploy` が張ったリンクのうち、このリポジトリの中を指すものを消す | [配置と取り外し](docs/setup.md#配置と取り外し) |
| `make uninstall` | `make clean` のあとで、このリポジトリを消す | [配置と取り外し](docs/setup.md#配置と取り外し) |
| `make test` | このリポジトリのコードを検査する | [テスト](docs/checks.md#テストmake-test) |
| `make test-integration` | 使い捨てのコンテナ（Podman）で、配置と初期化を 2 回行い、zsh と Neovim の起動を確かめる | [テスト](docs/checks.md#テストmake-test) |
| `make doctor` | この機械が、dotfiles の想定どおりに設定されているかを調べる | [診断](docs/checks.md#診断make-doctor) |
| `make bench-zsh` | zsh の起動時間を計測する | [zsh の起動時間](docs/checks.md#zsh-の起動時間make-bench-zsh) |
| `make login-shell` | ログインシェルを zsh に変える | [初期化](docs/setup.md#初期化make-init) |
| `make macos-defaults` | macOS のシステム設定を書き込み、Finder、Dock、メニューバーを再起動する | [初期化](docs/setup.md#初期化make-init) |
| `make zinit-lock` | zinit とプラグインを固定するコミットを、取得元の先頭に上げる | [初期化](docs/setup.md#初期化make-init) |

## 文書

- [docs/setup.md](docs/setup.md)：導入、更新、初期化、アップグレード、配置と取り外しの詳しい説明
- [docs/checks.md](docs/checks.md)：テスト、診断、zsh の起動時間の計測の詳しい説明
- [docs/claude-settings.md](docs/claude-settings.md)：`claude/` の配置と、Claude Code の権限規則、sandbox、hook の説明
- [docs/troubleshooting.md](docs/troubleshooting.md)：取得元の検証に失敗したとき、`fzf-tmux` が無いとき、zinit の固定に関する警告が出たとき、統合テストが時計のずれで止まったときの手順
- [docs/migration-claude-dir.md](docs/migration-claude-dir.md)：`~/.claude` がリポジトリの中へのリンクになっている古い状態の機械で、1 度だけ行う移行の手順
- [WORKSPACE.md](WORKSPACE.md)：作業ディレクトリをまとめて管理する、ワークスペース（ws）の説明
- [STRUCTURE.md](STRUCTURE.md)：リポジトリの構造と、ファイルとディレクトリの役割
- [docs/design/](docs/design/)：設計と決定の記録
- [AGENTS.md](AGENTS.md)：このリポジトリで作業する AI への指示

## 謝辞

この dotfiles は、次の人たちのリポジトリを参考にして作ったもので、ここに感謝する。

- [@b4b4r07 の dotfiles](https://github.com/b4b4r07/dotfiles)
- [@nicknisi の dotfiles](https://github.com/nicknisi/dotfiles)
