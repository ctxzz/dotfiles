# 導入と更新

導入と更新、初期化とアップグレード、配置と取り外しのコマンドについて細かい約束と例外をまとめる。要点は [README.md](../README.md) にある。

## すぐに導入する

すぐに導入するには次を実行する。
```console
curl -sL dot.omata.me | bash
```

インストーラは bash のスクリプトである（[`etc/install`](../etc/install)）。
`sh`（Debian と Ubuntu では dash）にパイプで渡しても動かない。
実行の前に中身を確かめるには次のようにする。

```console
curl -sL dot.omata.me -o /tmp/dotfiles-install
less /tmp/dotfiles-install
bash /tmp/dotfiles-install
```

インストーラは git があればこのリポジトリを `~/.dotfiles` にクローンする。
git が無ければ curl か wget で tarball を取得して `~/.dotfiles` に置く。
そのあと `make deploy` を実行する。
`-s init` を付けると `make init` も実行する（`curl -sL dot.omata.me | bash -s init`）。

## 手動で導入する

```bash
# リポジトリをクローンする
git clone https://github.com/ctxzz/dotfiles.git ~/.dotfiles
cd ~/.dotfiles

# dotfiles を配置する（シンボリックリンクを作る）
make deploy

# 初期化のスクリプトを実行する
make init

# または、すべてを一度に行う
make install
```

`make install` は `update` → `deploy` → `init` をこの順に 1 つずつ実行する。
`init` は足りないものだけを導入する。[初期化](#初期化make-init)を参照。

## 更新（make update）

`make update` はこのリポジトリを最新にする。

- 取り込むのは現在のブランチの追跡先だけである。早送りでだけ取り込む（`git pull --ff-only`）。
  `master` を別のブランチに取り込むことはない。
- submodule はこのリポジトリが記録しているコミットに合わせる。
  submodule を最新の版には進めない。その更新は Dependabot が提案する。
- 現在のブランチに追跡先が無いか、ブランチと追跡先が分かれている場合は失敗する。
  `HEAD` と作業ツリーは変わらない。
  手元のブランチだけが進んでいる場合は何も取り込まずに成功する。
- submodule の段階で失敗しても、すでに成功した取り込みは元に戻さない。
  原因を取り除いてから `make update` をもう一度実行する。

`make update` が失敗すると `make install` は止まる。

## 初期化（make init）

| コマンド | すること |
|---|---|
| `make init` | 足りないものを導入し、設定ファイルを置く。いつ再実行しても安全である。 |
| `make upgrade` | 導入済みの Homebrew のパッケージと mise のツールを更新する。[アップグレード](#アップグレードmake-upgrade)を参照。 |
| `make macos-defaults` | macOS のシステム設定を書き込んでから Finder、Dock、メニューバーを再起動する（macOS だけ）。 |
| `make login-shell` | `chsh` でログインシェルを zsh に変える（macOS と Linux）。`sudo` を使うのは `/etc/shells` に zsh を足すためだけである。 |
| `make zinit-lock` | zinit とプラグインを固定するコミット（`.zsh/zinit.lock`）を取得元の先頭に上げる。コミットはしない。[zinit の固定](troubleshooting.md#zinit-の固定)を参照。 |

Node.js や Bun などのツールは OS ごとのスクリプト（`osx/40_mise.sh`、`linux/20_mise.sh`、`win/20_mise.ps1`）が mise で導入する。ni は npm で導入する。

この設定で使う主な開発ツールは次のとおりである。

- git：版の管理
- gh：GitHub の CLI
- ghq：リポジトリの管理
- fzf：あいまい検索
- ripgrep：高速な grep

macOS と Linux で `make init` が実行するスクリプトは、機械がどのような状態でも次のことを守る。

- 入力を求めない。導入済みのパッケージとツールを更新しない。
- アプリを終了しない。ログインシェルと macOS のシステム設定を変えない。
- このリポジトリの中にファイルを作らず、中のファイルを変えない。
- 既存の設定ファイルを上書きしない。内容が違っていても同じである。

足りないものが無ければ `make init` は管理者権限も求めず何もダウンロードしない。その場合は AeroSpace と SketchyBar の再読み込みもしない。
`10_brew.sh`（macOS）と `10_install.sh`（Linux）以外のスクリプトが失敗しても残りは実行する。
失敗したスクリプトは最後に一覧で示し、終了コードは 0 以外になる。

`make init FORCE=1` はリポジトリと違う AeroSpace と SketchyBar のファイルを上書きする。
上書きの前にそれぞれを `<file>.bak.<timestamp>` にコピーする。
シンボリックリンクは `FORCE=1` でも、たどることも置き換えることもない。

自分で `mise use -g` を実行するとこのリポジトリの設定が書き換わることがある。[機械ごとに mise のツールの版を変える](#機械ごとに-mise-のツールの版を変える)を参照。

次のことはこの保証に含まれない。

- 導入済みの zinit とプラグインは `.zsh/zinit.lock` のコミットに切り替える。
  このときにネットワークを使うのは固定したコミットが手元に無い場合だけである。
- Homebrew、Cask のインストーラ、Mac App Store は足りないものを導入する間にパスワードやサインインを求めることがある。
  その依存先を更新することもある。
- mise の設定の `node = "lts"` は新しい LTS が出ると新しいメジャーバージョンを導入する。
  mise が選ぶのは公開から 7 日たった版である。[mise が選ぶ版](#mise-が選ぶ版)を参照。
- Homebrew、mise、npm は導入済みのものを調べるためにネットワークを使うことがある。
  それぞれのキャッシュの手入れをすることもある。
- Linux では `gsettings` があれば `make init` は今も毎回 GNOME の設定を書き込む。

Linux では次のとおりである。

- `sudo` を使うのはパッケージが足りないときだけである。足りないパッケージだけを導入する。
- mosh、git-lfs、shellcheck は必須ではない。
  ディストリビューションが提供していないものは警告を出して `sudo` を使わずに飛ばす。
- パッケージのデータベースを読めなければ、`make init` は `sudo` を使う前に止まる。
- mise のインストーラは GPG の署名を検証したあとにだけ実行する。
  GitHub CLI の apt の鍵は指紋を確かめたあとにだけ導入する。
  このための `gnupg`（Fedora では `gnupg2`）が無ければ導入する。
  検証に失敗したときは[取得元の検証に失敗したとき](troubleshooting.md#取得元の検証に失敗したとき)を参照。
- Arch ではパッケージの一覧を更新しない（`pacman -Sy` は部分的な更新につながるため）。
  導入に失敗したら、自分で `sudo pacman -Syu` を実行してからやり直す。
- Fedora では "Development Tools" のグループ全体の代わりに `gcc`、`gcc-c++`、`make` を導入する。
- ログインシェルは変えない。zsh を使うには `make login-shell` を 1 度実行する。

`zsh-completions` はもう Brewfile に無い。zinit が自分の固定した写しを読み込むためである。
導入済みのものは取り除かない。要らなければ自分で `brew uninstall zsh-completions` を実行してよい。

古い版の `make init` は 2 つのものを残した。どちらも自動では片付けない。

- リポジトリの中の Brewfile のバックアップ。一覧を見て削除するには次を実行する。

  ```bash
  ls ~/.dotfiles/etc/init/osx/Brewfile.backup.*
  rm ~/.dotfiles/etc/init/osx/Brewfile.backup.*
  ```

- `false` に設定された `LSQuarantine`。ダウンロードしたファイルを初めて開くときの確認を出さないようにするための設定だった。
  既定に戻すには次を実行する（任意）。

  ```bash
  defaults delete com.apple.LaunchServices LSQuarantine
  ```

  この設定が今の macOS でどこまで効くかは確かめていない。
  Gatekeeper の全体を有効や無効にするスイッチではない。

### mise が選ぶ版

mise が `latest` や `lts` から選ぶのは、公開から 7 日たった版である（`.config/mise/config.toml` の `minimum_release_age`）。
悪意のある版が公開されても、気づかれて取り下げられるまでの時間を置くためである（供給網への攻撃への備え）。

- すでに入っている版は 7 日より新しくても使い続ける。古い版には戻さない。
- `bun@1.4.0` のように版を厳密に指定したときは待たない。
- 公開の時刻が分からない版は待たずに入る。そのとき mise は `has no release date` と警告する。
- この設定は自分のプロジェクトで mise を使うときにも効く。`mise self-update` にも効く。Homebrew には効かない。

急ぎの修正などで 1 つだけ早く上げるには次を実行する。

```bash
mise upgrade --minimum-release-age 0s delta
```

### 機械ごとに mise のツールの版を変える

共通のツール（`.config/mise/config.toml` と、Linux では `etc/init/linux/mise-tools.toml` にあるもの）に `mise use -g` を実行しない。
`~/.config/mise/conf.d/` のリンクをたどって、このリポジトリのファイルの版が書き換わる。
共通の設定に無いツールなら `~/.config/mise/config.toml` に書かれるので問題ない。

書き換わったかどうかは `git status` で分かる。
`.config/mise/config.toml` か `etc/init/linux/mise-tools.toml` が変更ありと出る。

その機械だけ版を変えるには、`--path` で自分の設定ファイルを指定する。

```bash
mise use --path ~/.config/mise/config.toml bun@1.4.0
```

`~/.config/mise/config.toml` の `[tools]` に `bun = "1.4.0"` と手で書いて `mise install` を実行しても同じである。
どちらの場合も共通の設定より優先される。
このリポジトリの `mig` と `mise-quick-install` は、いつも自分の設定に書く。`mig bun@1.4.0` は上のコマンドと同じ動きになる。
共通の版に戻すには次を実行する。`latest` は入っている版でも満たされるので `mise upgrade` も要る。

```bash
mise unuse --path ~/.config/mise/config.toml bun
mise upgrade bun
```

自分の設定に書いたあとで同じツールに `mise use -g` を実行すると、`declared in multiple global config files` というエラーで止まり、どちらのファイルも変わらない。

## アップグレード（make upgrade）

`make upgrade` は導入済みのものを更新する。`make init` と `make install` がこれを行うことはない。
更新で何が変わったかが分かるように前後に `make doctor` を実行する。

```bash
make doctor
make upgrade
make doctor
```

- macOS では `brew update`、`brew cleanup`、`brew upgrade` を実行する。もう一度 `brew cleanup` を実行し、そのあと `mise upgrade` を実行する。
  片付けは古い版と古いキャッシュを消す。
  1 回目は更新に使う空き容量を作る。2 回目は `brew upgrade` が失敗しても実行する。
- ディスクがいっぱいで `brew upgrade` が失敗したら、自分で `brew cleanup --prune=all` を実行して Homebrew のキャッシュをすべて消す。
  そのあと `make upgrade` をもう一度実行する。
- `mise upgrade` は公開から 7 日たった版までしか上げない。[mise が選ぶ版](#mise-が選ぶ版)を参照。
- Linux では `mise upgrade` だけを実行する。
  OS のパッケージは更新せず、実行するコマンドを表示する（`sudo apt-get update && sudo apt-get upgrade` など）。
- 更新の前の `brew cleanup` を除き、最初に失敗した段階で止まる。
  更新の前の `brew cleanup` が失敗したときは警告を出して続ける。
  `brew upgrade` が失敗したときは `brew cleanup` をもう一度試し、その成否によらず失敗で終わる。
  `brew upgrade` が成功したあとの `brew cleanup` が失敗したときは、そこで止まって失敗で終わる。
  mise が導入されていなければ、その段階は飛ばす。
- Homebrew の zsh が更新された場合は最後にターミナルを開き直すよう求める（tmux のサーバーの再起動も求める）。
  そうしないと更新の前に開いたシェルが `function definition file not found` を出すことがある。
  自分の `~/.zprofile` で `brew shellenv` を呼んでいる場合は [Homebrew と `~/.zprofile`](#homebrew-と-zprofile) を参照。
- スクリプト自体は `sudo` を使わず、入力も求めない。
  ただし Homebrew は一部の Cask を更新する間にパスワードを求めることがある。

### Homebrew と ~/.zprofile

`brew shellenv` は `FPATH` を export する。
そのため、そのシェルから起動したプログラムは当時の版の中で zsh の関数を探し続ける。更新でその版が消えたあとも同じである。
Homebrew が `/opt/homebrew` にあるとき、`.zsh/00_base.zsh` は対話シェルでこの export を取り消す。
対話でないログインシェル（`zsh -lc`）は `~/.zprofile` を読むが `~/.zshrc` を読まないので対象にならない。
このリポジトリは `~/.zprofile` を管理しない。
その中で `brew shellenv` を呼んでいる場合は呼び出しを 1 つだけにして 2 行目を自分で足す。

```zsh
eval "$(/opt/homebrew/bin/brew shellenv)"
typeset +x FPATH
```

Homebrew が `/usr/local` にある Intel Mac では `.zsh/00_base.zsh` は `brew shellenv` を実行しない。
そのため、対話シェルでも `~/.zprofile` の 2 行目が要る。

確かめるには新しいターミナルを開いて次を実行する。何も表示されないはずである。

```bash
zsh -lc 'env | grep "^FPATH="'
```

## 配置と取り外し

- `make deploy` は `DOTFILES`（`Makefile` を参照）に挙げたファイルと、Claude Code と Neovim の設定のシンボリックリンクを `$HOME` に作る。
  リポジトリの直下にあるほかのもの（追跡していない `.env` など）をリンクすることはない。
  配置先に実体（シンボリックリンクでないもの）のファイルかディレクトリがすでにあれば、リンクする前に `<path>.bak.<timestamp>` に退避する。何も上書きしない。
  Claude Code の skill だけは例外である。`~/.claude/skills/` に同じ名前の実体があれば `skip (coexists with global skill)` と表示し、退避もリンクもしない。
  リンクするファイルがリポジトリに無ければ、その配置先には触れない。残りはリンクし、`make deploy` は最後に失敗する。
- `make deploy` が `リンク元が、配置先かその中を指しています` と表示して失敗した場合は、リポジトリの中のファイルが自分の配置先（またはその中）へのリンクになっている。
  たとえば `.tmux.conf` -> `~/.tmux.conf` である。
  リンクすると壊れるため、どちらも変えていない。配置先が実体のファイルでもディレクトリでもリンクでも同じである。
  リポジトリのファイルを元に戻してから、もう一度配置する。

  ```bash
  git checkout -- .tmux.conf
  make deploy
  ```

  すると自分のファイルは `~/.tmux.conf.bak.<timestamp>` に退避される（リンクなら置き換わり、リンクの先のファイルには触れない）。
  その内容をリポジトリに残したい場合は 2 つのコマンドの間に `cp ~/.tmux.conf .tmux.conf` を実行する。
  リポジトリ自体が配置先の中（`~/.zsh/` など）にある場合は `git checkout` では直らない。リポジトリをその外に移す。
- 古い版はこれを確かめず、互いを指し合う 2 つのリンクを残した。
  `~/.tmux.conf` を読むと `Too many levels of symbolic links` になり、今の `make deploy` は `リンク元がありません` と表示して失敗する。
  これも上の 2 つのコマンドで直る。
  元の内容は `~/.tmux.conf.bak.<timestamp>` にある。使うにはリポジトリの `.tmux.conf` に上書きでコピーする。
  配置先がリンクだった場合は `.bak` が無いが、リンクが指していたファイルは変わっていない。
  リンクをステージかコミットしていた場合は `git checkout --` ではリンクが戻る。変更より前のコミットを指定して `git checkout <commit> -- .tmux.conf` を使う。
- `make clean` はこのリポジトリの中を指すリンクだけを消す。
  実体のファイル、バックアップ、ほかのものが所有するリンクには触れない。
  リンクまでの途中に検索できないディレクトリ（`x` の権限が無い）か、たどれないリンク（循環など）がある場合は、そのリンクを知らせる。残りのリンクを消して失敗する。
  そのため `make uninstall` はリポジトリを削除する前に止まる。
  ただし `make -i`（エラーを無視する）で起動した場合は止まらない。リンクの削除の失敗も無視される。
  次の項目の拒否の条件に当たらなければ、リンクが残っていてもリポジトリの削除に進む。
- `make uninstall` は `make clean` を実行してから、リポジトリ自体を削除する。
  次のどれかに当たれば、何も変えずに開始を拒否する。
  - `$HOME` を検索できない場合（ディレクトリが無いか `x` の権限が無い）
  - リポジトリ自体を検索できない場合（同上）
  - `~/.claude` がリポジトリの中を指しているか壊れている場合（ディレクトリでない場合と状態を確かめられない場合を含む）
  - リポジトリの `.claude/` が空でないか中身を確かめられない場合

  例外として、拒否の条件に当たっても `make -i` では `make clean` の段階は実行されるので `~/.zshrc` などのリンクは消える。
  リポジトリ、Claude Code の状態、`~/.claude` のリンクは残る。消えたリンクは `make deploy` で元に戻る。
- リポジトリのパスと `$HOME` がどちらも絶対パスであり、使えない文字を含まない場合に限りターゲットを実行する。そうでなければ、どのターゲットも何も変えずに実行を拒否する。
  引用符（単一と二重）とバッククォートは使えない。`$` とバックスラッシュ、タブ、改行も使えない。
  空白と ASCII 以外の文字は使ってよい。
  この検査が見るのは `make` が `Makefile` に渡す値である。`MAKEFLAGS` やコマンドラインの `:=` の代入を解釈する間に `make` がすでに行った変更は元に戻せない。
- 作れないリンクか消せないリンクがあっても `deploy` と `clean` は残りを処理する。そのあとで失敗する（終了コードは 0 以外）。
- `~/.claude` がリポジトリの中を指しているか壊れている場合、`deploy` と `clean` は警告を出し、Claude Code のリンクには触れない。
  [`~/.claude` の移行](migration-claude-dir.md)を参照。
- Claude Code の hook のスクリプト（`Makefile` の `CLAUDE_HOOKS`）は `~/.claude/hooks/` に 1 つずつリンクするので、そこにある自分のファイルは残る。
  `~/.claude/hooks` 自体がリンクである（またはディレクトリでない）場合、`deploy` と `clean` は警告を出し、hook のスクリプトだけを飛ばす。ほかはすべて処理する。
