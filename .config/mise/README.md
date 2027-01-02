# mise - 開発ツールバージョン管理

[mise](https://mise.jdx.dev/)は、Node.js、Python、Rubyなどの複数のプログラミング言語やツールのバージョンを統一管理できるツールです。

## 特徴

- **高速**: Rustで書かれており、asdfやnvmより高速
- **互換性**: asdfプラグインと.tool-versionsファイルに対応
- **統合管理**: nvm、nodebrew、pyenv、rbenvなどを置き換え可能
- **環境変数管理**: .envファイルのサポート（direnv代替）
- **タスクランナー**: プロジェクト固有のタスクを定義・実行可能

## インストール

```bash
# Homebrewでインストール
brew install mise

# シェルを再起動するか、設定を再読み込み
exec $SHELL
```

## 基本的な使い方

### グローバルツールのインストール

```bash
# Node.js LTSをインストール
mise use -g node@lts

# Bunをインストール
mise use -g bun@latest

# Pythonをインストール
mise use --path ~/.config/mise/config.toml python@3.11

# インストール済みツールを確認
mise list
```

### プロジェクトごとの設定

```bash
# プロジェクトディレクトリで
cd my-project

# プロジェクト用のNode.jsバージョンを設定
mise use node@18.0.0

# .mise.tomlまたは.tool-versionsファイルが作成される
cat .tool-versions
# node 18.0.0
```

### 環境変数の管理

```bash
# プロジェクトの.mise.tomlで環境変数を設定
cat > .mise.toml <<EOF
[tools]
node = "18.0.0"

[env]
DATABASE_URL = "postgres://localhost/mydb"
API_KEY = "your-api-key"
EOF

# ディレクトリに入ると自動的に環境変数が設定される
cd my-project
echo $DATABASE_URL
```

## nvmやbunからの移行

### 現在のNode.jsバージョンを確認

```bash
# nvmの場合
nvm current

# 同じバージョンをmiseでインストール
mise use --path ~/.config/mise/config.toml node@$(nvm current)
```

### Bunの移行

```bash
# 現在のBunバージョンを確認
bun --version

# miseでインストール
mise use -g bun@latest
```

### 移行後

nvmとbunの設定（.zshrc/.bashrc内）をコメントアウトまたは削除できます。

## 便利なコマンド

```bash
# 利用可能なツール一覧
mise plugins

# 特定ツールの利用可能バージョン
mise ls-remote node

# ツールの更新
mise upgrade node

# 古いバージョンの削除
mise prune

# 現在のディレクトリで有効なツールと環境変数を表示
mise current
```

## 推奨ツール: ni

[ni](https://github.com/antfu-collective/ni)は、npm/yarn/pnpm/bunを自動判別して統一コマンドで操作できるツールです。

### niのインストール

```bash
# miseでNode.jsをインストール後
mise use -g node@lts

# niをグローバルインストール
npm install -g @antfu/ni
```

### niの使い方

プロジェクトのロックファイルから自動でパッケージマネージャーを判別します：

```bash
# 依存関係のインストール（自動判別）
ni                    # npm install / yarn / pnpm install / bun install

# パッケージの追加
ni axios              # npm install axios / yarn add axios / etc.
ni -D vite            # devDependenciesに追加

# スクリプトの実行
nr dev                # npm run dev / yarn dev / pnpm dev / bun dev
nr build
nr test

# 実行
nx jest               # npx jest / yarn dlx jest / pnpm dlx jest / bunx jest

# パッケージマネージャーのアップグレード
nu                    # npm upgrade / yarn upgrade / pnpm update

# パッケージの削除
nun axios             # npm uninstall axios / yarn remove axios / etc.

# 対話的なアップグレード
nci                   # npm ci（クリーンインストール）
```

### 対応パッケージマネージャー

- **npm** - package-lock.json
- **yarn** - yarn.lock
- **pnpm** - pnpm-lock.yaml
- **bun** - bun.lockb

プロジェクトに合ったPMを自動検出するので、コマンドを覚え直す必要がありません。

## トラブルシューティング

### miseが認識されない

```bash
# シェルの設定を確認
cat ~/.zshrc | grep mise

# 手動で有効化
eval "$(mise activate zsh)"
```

### ツールのインストールに失敗する

```bash
# デバッグモードで実行
mise install -v node@20

# キャッシュをクリア
mise cache clear
```

## 参考リンク

- [公式ドキュメント](https://mise.jdx.dev/)
- [設定リファレンス](https://mise.jdx.dev/configuration.html)
- [利用可能なプラグイン](https://mise.jdx.dev/plugins.html)

## このリポジトリでの管理方法

- `make init`（`etc/init/osx/40_mise.sh` / `etc/init/linux/20_mise.sh`）が、この
  `config.toml` を `~/.config/mise/conf.d/dotfiles.toml` へ**シンボリックリンク**する。
  リポジトリを更新して `mise install` を実行すれば反映される。
- `~/.config/mise/config.toml` はユーザーのものとして**触らない**。mise は `conf.d` も
  読み込み、同じキーは `config.toml` 側が優先される。マシン固有のバージョン指定は
  `mise use --path ~/.config/mise/config.toml <tool>@<version>` で `config.toml` に書く。
  リポジトリの設定にあるツールに `mise use -g` を実行すると、リンクをたどって
  リポジトリのファイルが書き換わる。
- グローバルで使う言語ランタイム（node / bun / python / go / uv）は Homebrew ではなく
  mise で管理する。
- 非対話シェル（スクリプト、エディタ、Claude Code など）でも同じツールが見えるよう、
  `.zshenv` で mise の shims ディレクトリを PATH の先頭に追加している。
- Linux では `etc/init/linux/mise-tools.toml` も `~/.config/mise/conf.d/linux-tools.toml` に
  リンクされ、neovim / tree-sitter / ripgrep / fd / bat / eza / delta / fzf / zoxide も
  mise で入る（macOS では Brewfile で管理）。
- リンク処理は冪等（`etc/lib/mise.sh`）。リンク先に別のリンクや実ファイルがある場合は
  警告して維持する。

### 既存環境からの移行

以前の `make init` は `config.toml` を `~/.config/mise/config.toml` へ**コピー**していた。
`make init` を再実行すると次のように移行される。

| `~/.config/mise/config.toml` の状態 | 動作 |
| --- | --- |
| 以前コピーされたまま（未変更） | `conf.d` のリンクが有効になった場合に限り `config.toml.bak.<日時>` へ退避する |
| 編集・`mise use -g` 済み（カスタマイズあり） | そのまま維持。足りないツール（python / go / uv など）は `conf.d` から補われる |
| 存在しない | 何もしない |

- `conf.d/dotfiles.toml` に既存の実ファイルや別のリンクがある、または作成に失敗した場合は、
  警告を出して `config.toml` には触れない（どちらの設定も読まれない状態にしない）。
- 実行の最後に、設定ファイルのツールが導入されたかを確認し、不足があれば警告する。
- カスタマイズ済みのファイルに `legacy_version_file = true` が残っていると mise が
  非推奨の警告を出す。その行を削除すればよい（後継の設定は `conf.d` 側にある）。
- Homebrew で入れていた `node` / `python` / `go` は Brewfile から外しただけで、
  アンインストールはされない。mise 側の導入を `mise ls` で確認してから、不要なら
  `brew uninstall node python go` を実行する（他の formula が依存している場合は
  Homebrew が拒否するので、そのときは残してよい）。
- Windows（`etc/init/win/20_mise.ps1`）は従来どおり、`config.toml` が無いときだけ
  コピーする。既存環境で新しいツールを入れるには `mise use -g python go uv` を実行する。
