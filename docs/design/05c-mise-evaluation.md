# Phase 5b-2 評価：mise bootstrap と mise dot

| 項目 | 内容 |
|---|---|
| 版 | 第 2 版（2027-01-02）。7 章（決定）を足した |
| 基準 | `master` @ `207f9a2`（PR #105 マージ後） |
| 位置づけ | `00-roadmap.md` の Phase 5b-2。置き換えるかどうかを利用者が決めるための材料であり、リポジトリの設定とスクリプトは変えていない |

この文書で「文書による」と書いたものは、公式の文書で読んだだけで実験していない。
それ以外の mise の動きは、2 章の環境で実行して確かめた。

## 1. 結論の要約

- **A（配置と取り外し）：条件付きで置き換えられる。** 条件は、衝突を先に手で片付けること、同名の skill を設定で除くこと、行を消す前に `unapply` すること、リポジトリの場所を `~/.dotfiles` にするか設定で渡すこと。
- **B（最初の導入）：条件付きで置き換えられる。** 条件は、配置より先に mise を導入すること。`--from` は公開のリポジトリで使える設計で、署名の検証とも両立する。
- **C（`make init` の一部）：項目で分かれる。** apt とログインシェルは条件付きで置き換えられる（任意のパッケージの扱いと、`/bin/zsh` の扱いが変わる）。macOS の defaults は文書によれば条件付きで置き換えられる。Brewfile は全体としては置き換えられない（VS Code の拡張を扱う組み込みの機能が無く、mise が入れたものは Homebrew の管理の外になる）。
- **D（`MISE_ENV` とロックファイル）：条件付きで置き換えられる。** `mise install` と自分用のツールの追加では差が出なくなる。`mise upgrade` と、共通のツールへの `mise use -g` では今も書き換わる。
- **E（shims と activate）：置き換えられない。** `~/.zshrc` がリンクだと `[bootstrap.mise_shell_activate]` は止まる。いまの併用が、試した 4 つの形のうち、ツールが見つかる場面がいちばん多く、片方だけにしても速くならなかった。

設計としては、どれもいまは置き換えないことを勧める（5 章）。

## 2. 評価した版、読んだ文書、実験の環境

### 2.1 版

mise 2027.1.0（2027-01-01 公開、linux-x64）。評価の時点の最新である。
`install.sh.sig` を `etc/lib/verify_source.sh` の `verify_signed_file` で検証し、取り出したインストーラで導入した。
インストーラは本体の SHA-256 を照合する。

### 2.2 読んだ文書

2027-01-02 に読んだ。場所はすべて `https://mise.jdx.dev/` の下で、末尾に `.md` を付けると本文を取得できる。

| 対象 | ページ |
|---|---|
| mise dot | `dotfiles`、`dotfiles/managed`、`dotfiles/lifecycle`、`dotfiles/reference`、`dotfiles/targets`、`dotfiles/groups`（一部）、`cli/dotfiles/apply`、`cli/dotfiles/unapply`、`cli/dotfiles/status` |
| mise bootstrap | `bootstrap`、`bootstrap/from-repository`、`bootstrap/shell`、`bootstrap/macos-defaults` |
| パッケージ | `bootstrap/packages/` の `apt`、`brew`、`brew-cask`、`mas`、`index`（一部）、`plugins`（一部） |
| 設定とロックファイル | `configuration/environments`、`dev-tools/mise-lock` |
| shims と activate | `dev-tools/shims`、`shell-setup`、`ide-integration` |
| 安全と版 | `security`、`releases` |
| 変更の記録 | `https://raw.githubusercontent.com/jdx/mise/v2027.1.0/CHANGELOG.md` |

### 2.3 実験の環境

- 使い捨てのクラウドのコンテナ（Ubuntu 24.04.5、x86_64、CPU 4 個、root）。zsh は 5.9
- 配置とロックファイルの実験は、毎回新しい一時の `HOME` で、`env -i` で環境変数を空にして実行した。リポジトリは一時ディレクトリに写した
- apt とログインシェルの実験は、コンテナの OS を実際に変えた（`tree` の導入、試験用の利用者の追加、`/etc/shells` への追記、試験用の利用者だけの `sudo` の許可）。どれも終わったあとで戻した。計測のために導入した zsh は残した
- 接続できる先が限られている。`tuf-repo-cdn.sigstore.dev` に届かないので、出自の証明（attestation）を検証するツール（`jq`、`ripgrep`、`fd`）は導入できなかった。検証は外さず、`shfmt`、`zoxide`、`fzf` で試した
- macOS は無い。macOS の項目はすべて「文書による」

以下の出力では、一時の `HOME` を `~`、リポジトリの写しを `REPO` と書き換えた。

## 3. 項目ごとの結果

### 3.1 A：配置と取り外し

`make list-links` の 25 行を `[dotfiles]` に書き写して比べた。

```toml
[dotfiles]
"~/.zshrc" = { source = "REPO/.zshrc" }
"~/.claude/settings.json" = { source = "REPO/claude/settings.json" }
"~/.claude/skills/commit" = { source = "REPO/claude/skills/commit" }
```

| 場面 | いまの `make deploy` と `make clean` | `mise dot` |
|---|---|---|
| 1. 何も無い `HOME` | 絶対パスのリンクを作る | 同じ。25 個すべて絶対パス。`relative = true` で相対パスになる |
| 2. 実体のファイル、ディレクトリ | `<path>.bak.<timestamp>` に退避してリンクする | 止まり、パスを一覧で示す（終了コード 1）。`--yes` でも止まる。`--force` なら退避してリンクする |
| 2. ほかを指すリンク、壊れたリンク | 置き換える | `--force` なしで置き換える。元のリンク先は表示しない（先に `status` を見れば分かる） |
| 2. 止まったときのほかのファイル | 止まらない | **1 つも配置されない**。`mise dot apply '~/.bashrc'` のように指定すれば、それだけ配置できる |
| 3. `~/.claude` に実行時の状態がある | 1 つずつリンクし、状態に触れない | 同じ。`projects/` は変わらなかった |
| 3. `~/.claude` がリポジトリの中を指すリンク | 警告して Claude Code のリンクに触れない | 止まる。ただし `--force` で**リポジトリのファイルが失われる**（下の説明） |
| 4. 同じ名前の skill の実体 | `skip (coexists with global skill)` と表示し、残りをリンクする | 止まる。その行を消すか、`symlink-each` の `exclude` に書けば共存できる |
| 4. 別の名前の skill | 触れない | 触れない |
| 5. 一覧から 1 行を消して再実行 | リンクは残る。`make clean` も消さない | リンクは残る。`apply --prune` も消さず、`unapply` は対象として受け付けない |
| 5. 取り外し | リポジトリの中を指すリンクだけを消す。ほかは飛ばして続ける | `mise dot unapply` は設定どおりのリンクだけを消す。1 つでも違うと**全体が止まる**。`--force` は利用者の実ファイルも消す |
| 6. リンク元が無い | その配置先だけ触れずに、残りをリンクして失敗する | 1 つも配置せずに失敗する。`--force` でも同じ。配置先の実体は残る |
| 7. パスに空白がある | 動く | 動く（`HOME` とリポジトリの両方） |
| 8. 2 回目 | 同じリンクを張り直し、全部を表示する。終了コード 0 | `all files are applied`。終了コード 0 |
| 8. 状態の確認 | `make doctor` | `status` は `✓ 25 entries up to date`。`status --missing` は、そろっていれば 0、違えば 1 |
| 9. 配置の記録 | 持たない | 通常のリンクは持たない。`symlink-each` は `~/.local/state/mise/dotfiles/` に持つ |
| 10. 設定の場所 | `Makefile` | グローバルの設定（`conf.d` のリンクを含む）なら `trust` は要らない |

#### 衝突したとき（場面 2）

```text
$ mise dot apply
mise ERROR files: refusing to overwrite existing files (use --force):
  ~/.zshrc
  ~/.zsh
rc=1

$ mise dot apply --force --yes
mise files: moved ~/.zshrc to ~/.local/state/mise/dotfiles-backups/20270102-084208~/.zshrc
mise files: created symlink ~/.zshrc -> REPO/.zshrc
rc=0
```

退避の場所は `~/.local/state/mise/dotfiles-backups/<日時>/` の下に元の絶対パスをつなげた所である。
この退避は 2026.12.16 で入った（変更の記録の #17322）。

#### リポジトリのファイルが失われる場合（場面 3）

`~/.claude` がリポジトリの `claude/` を指す状態で、`~/.claude/CLAUDE.md` を配置した。
`--force` なしなら止まる。
`--force` を付けると、配置先とリンク元が同じファイルなので、リンク元が退避され、自分自身を指すリンクが残った。
続けて `unapply` すると、リポジトリからファイルが消えた（内容は退避の場所に残る）。

```text
$ mise dot apply --force --yes
mise files: moved ~/.claude/CLAUDE.md to ~/.local/state/mise/dotfiles-backups/…
mise files: created symlink ~/.claude/CLAUDE.md -> REPO/claude/CLAUDE.md
$ mise dot unapply --yes
$ git -C REPO status --short
 D claude/CLAUDE.md
```

リポジトリの「リンクを張るとリンク元が見えなくなる場合は配置先に触れずに失敗させる」という決まりは、`--force` では守られない。
リンク元が配置先を指すリンクである場合も、`--force` で互いを指し合うリンクができた。

#### skill（場面 4）

`symlink-each` は、ディレクトリを作って中のファイルを 1 つずつリンクする。
skill のディレクトリそのものをリンクする、いまの形とは違う。

```toml
[dotfiles]
"~/.claude/skills" = { source = "REPO/claude/skills", mode = "symlink-each", exclude = ["commit"] }
```

この設定では、同名の `commit` と別名の `other` の実体を残したまま、ほかの 12 ファイルがリンクされた。
いまの形のディレクトリへのリンクが残っていても、ファイルごとのリンクに置き換わった。
リポジトリから skill を 1 つ消すと `status` は `differs (1 stale link(s))` になり、次の `apply` がリンクと空のディレクトリを消した。この点はいまの仕組みより良い。

除く名前は共通の設定に書くことになる。
どの skill の実体があるかは機械ごとに違うので、機械ごとの設定で同じ配置先の項目を書き直す必要がある（文書によれば、より近い設定が同じ配置先の項目を置き換える）。

#### 行を消したときと取り外し（場面 5）

```text
$ mise dot unapply --yes '~/.bashrc'        # 設定から行を消したあと
mise ERROR no dotfiles matched target filter: ~/.bashrc

$ mise dot unapply --yes                     # 実ファイルとほかを指すリンクが混ざっているとき
mise ERROR files: cannot unapply these entries:
  [dotfiles]."~/.zshrc": target is not the managed symlink, use --force to remove it
  [dotfiles]."~/.bashrc": target symlink points to /etc/hosts, use --force to remove it
```

消すには、行を消す前に `unapply` するか、その行を `mode = "absent"` に変えて `apply` する。
`unapply` は、設定に無い配置先（手で張ったリポジトリへのリンク）には `--force` を付けても触れなかった。
`symlink-each` の行を消した場合も、`--prune` を付けても 13 個のリンクが残った。

#### 記録が消えたとき（場面 9）

`~/.local/state/mise` を消しても、次の `apply` は `all files are applied` で、通常のリンクも `symlink-each` のリンクも `unapply` で消えた。
設定とリンク先から判断するためである。
違いは空のディレクトリだけで、記録を消してから `apply` と `unapply` をすると、`symlink-each` が作った `~/.claude` が残る場合があった。

`mise dot` は、track を使わなくても `~/.local/state/mise/history/` に履歴用の空の Git リポジトリを作る。

#### 設定の場所（場面 10）

| 書く場所 | 結果 |
|---|---|
| リポジトリの `mise.toml` | `trust` が要る。`HOME` で実行すると読まれず、`no dotfiles configured` で終了コード 0 になる。`mise -C REPO dot apply` なら動く |
| `~/.config/mise/conf.d/` からリポジトリのファイルへのリンク | `trust` なしで、どこからでも動く。いまの 2 つのリンクと両立する |

リンクした設定に書いた相対パスの `source` は、リンク先ではなく**リンクのある `~/.config/mise/conf.d/` から**数えるので、リポジトリのファイルを指せない。

```text
[dotfiles]."~/.zshrc": ~/.config/mise/conf.d/../../.zshrc     （source = "../../.zshrc" と書いた場合）
```

`"~/.zshrc" = {}` のように `source` を省くと `dotfiles.root`（既定は `~/.dotfiles`）の下を見る。
`etc/install` の既定の場所も `~/.dotfiles` なので、そのままなら短く書ける。
別の場所に置く場合は `MISE_DOTFILES_ROOT` か設定の `dotfiles.root` が要る（どちらも動いた）。

`make deploy` で配置済みの `HOME` に同じ内容の `[dotfiles]` を足すと、`apply` は何も変えなかった。移行でリンクを張り直す必要は無い。

### 3.2 B：最初の導入

| | いま | `mise dot` を使う場合 |
|---|---|---|
| 1 | `etc/install` が `git clone`（無ければ tarball） | mise を導入する（Linux では署名を検証する） |
| 2 | `make deploy` でリンクを張る | `mise bootstrap --from <URL> --from-dir ~/.dotfiles` がリポジトリを取得する |
| 3 | `make init` が mise を導入し、ツールを入れる | 同じコマンドの続きで、リンクを張る |
| mise が無いとき | リンクまではできる | 何もできない |
| git が無いとき | tarball で続ける | git が要る（文書による） |

`--from` は、取得したリポジトリの設定をその実行の間だけ信頼して bootstrap を実行する。

```text
$ mise bootstrap --from REPO --from-dir ~/.dotfiles --only dotfiles --yes
Cloning into '~/.dotfiles'...
mise files: created symlink ~/.config/mise/conf.d/dot.toml -> ~/.dotfiles/etc/dot.toml
mise files: applied ~/.config/mise/conf.d/dot.toml
mise bootstrap: dotfiles
mise files: created symlink ~/.zshrc -> ~/.dotfiles/.zshrc
```

- この例は、リポジトリの `mise.toml` に `conf.d` へのリンクだけを書き、残りの配置をその先のファイルに書いた形である。mise が自分の設定を先に配置して読み直すので、1 回の実行で終わり、以後は `trust` なしで `HOME` から `status` と `apply` が動いた
- `conf.d` へのリンクを作らない場合は、信頼がその実行だけで終わる。次に実行すると `not trusted` で止まる
- `--from-dir` を省くと `~/.local/share/mise/bootstrap-repo` に取得し、リンクもそこを指す
- `--config-dir .config/mise` を足すと、`~/.config/mise` 全体がリポジトリのディレクトリへのリンクになる。文書によれば `mise use -g` がリポジトリに書き込む。いまの「`~/.config` は丸ごとは配らない」という決まりに反する
- `--adopt` は、リポジトリそのものを `~/.config/mise` に取得する。`~/.config/mise` が先にあると `exists but is not a git checkout with an origin remote` で止まる。このリポジトリには合わない
- 公開のリポジトリは `OWNER/REPO` で指定できる。`mise bootstrap --from ctxzz/dotfiles --dry-run` は `git clone https://github.com/ctxzz/dotfiles.git …` と表示した。実際の取得は手元のリポジトリでだけ試した
- 実行の前に中身を見る `--review` は端末が要る。`--review` を付けなければ確認なしで進む

署名の検証とは両立する。
検証は mise を導入する段階の仕組みで、`--from` は導入のあとに使うためである。
ただし、いまは `make init` の中にある検証を、リポジトリを取得する前に行う必要がある。
鍵と検証のスクリプトはリポジトリの中にあるので、`etc/install` に写すか、先にリポジトリを取得する形を残すことになる。

### 3.3 C：`make init` の一部

#### apt

| | いまの `10_install.sh` | `mise bootstrap packages apply` |
|---|---|---|
| 確かめ方 | `dpkg-query` | `dpkg-query`（文書による） |
| 導入済みのもの | 更新しない | 更新しない。`tree` の導入の前後で `git` と `zsh` の版は同じだった |
| 不足が無いとき | `sudo` を使わない | 同じ。`sudo` の権限が無い利用者でも終了コード 0 |
| 不足があるとき | `sudo apt-get update` のあと `install` | `sudo` を使う。`apt-get update` は、一覧が空か、導入の試算に失敗したときだけ（文書による） |
| パスワードを聞けないとき | 失敗を伝える | 実行するコマンドを表示して失敗する |
| 必須と任意の区別 | 任意のもの（`mosh` など）の失敗では止まらない | 区別が無い。不足をまとめて 1 つの `apt-get install` に渡すので、存在しない名前が 1 つあると失敗する |
| gh の鍵 | 指紋を照合する | `[bootstrap.apt.sources]` に指紋を書ける（文書による） |
| 対応する OS | apt、dnf、pacman で名前を分けている | 管理ツールごとに行を書く（文書による） |

```text
$ mise bootstrap packages apply --dry-run
mise apt: 2 package(s) already installed
apt-get install -y -- tree mosh

$ mise bootstrap packages apply --yes        # sudo の権限が無い利用者
mise ERROR sudo requires a password but no TTY is available. Run manually:
  sudo env DEBIAN_FRONTEND=noninteractive apt-get install -y -- tree
```

#### macOS の Brewfile（すべて文書による）

Brewfile には tap 3、brew 44、cask 24、mas 6、VS Code の拡張 18 がある。

| 種類 | 書けるか | 違い |
|---|---|---|
| brew | 書ける | `brew` コマンドは呼ばない。mise が bottle を取得して `/opt/homebrew` に置く。Intel の Mac では飛ばす。`brew services` は無い（SketchyBar の起動に使っている） |
| tap | 書ける | tap の定義を Ruby 3 以上で読み、bottle が無ければソースから作る |
| cask | 書ける | mise が自分で取得する。既定では Homebrew から見えない（`homebrew_metadata = true` で見える）。同じ名前のアプリがあると既定では置き換え、プライバシーの許可が外れることがある（`adopt = true` で残せる）。対応しない種類の artifact がある |
| mas | 書ける | `mas` コマンドを呼ぶ。アプリの削除はしない |
| VS Code の拡張 | 組み込みでは書けない | 別に plugin のリポジトリが要る。文書の例の URL は見本で、実在するものではない |

24 個の cask のそれぞれが動くかは確かめていない。

#### macOS の defaults（すべて文書による）

`[bootstrap.settings.macos]` に任意の domain と key を書ける。
値と型を比べて、違うときだけ書き込む。
文字列では `{{ env.HOME }}` が使えるので、`$HOME/Desktop` を含む値も書ける。

- Finder などは再起動しない。書き込んだあとに知らせるだけである。hook の `post-defaults` に `killall` を書けるが、hook は変更が無くても毎回実行される
- Safari のようにコンテナを持つアプリでは、ターミナルにフルディスクアクセスの許可が要る場合がある
- いまは利用者が `make macos-defaults` を実行したときだけ動く。`mise bootstrap` に任せると、`--skip` しない限り毎回動き、手で変えた設定を戻す（I-8 で直した問題と同じ）

#### ログインシェル

| | いまの `login_shell.sh` | `[bootstrap.user] login_shell = "zsh"` |
|---|---|---|
| zsh とみなすもの | `*/zsh` のどれでも | `PATH` で見つかる 1 つのパスだけ。`/bin/zsh` の利用者は `differs` になり、`/usr/bin/zsh` に変えようとする |
| `/etc/shells` に無いとき | `sudo` で足す | 同じ |
| `chsh` | `sudo` なし | `sudo -n chsh` を先に試し、だめなら `sudo` なしで実行する（前半は実験、後半は文書による） |
| 行を消したとき | — | 何もしない。シェルは元に戻らない |
| 実行するとき | `make login-shell` を実行したときだけ | `mise bootstrap` に含まれる |

macOS の標準は `/bin/zsh` である。
パスを書かずに使うと、Homebrew の zsh があるときに変更しようとする可能性がある（macOS では確かめていない）。

#### 行を消したときと `packages prune`

- apt の行を消して `apply` しても、`tree` は残った
- `mise bootstrap packages prune` の既定の対象は brew である
- `--manager apt` を付けると、**宣言していないパッケージを、自分で入れたものも含めてほぼ全部消す**。コンテナで `--dry-run` を付けて試すと、`autoconf`、`build-essential`、`clang`、`cmake` などが並んだ。依存と、`sudo` などの決まったものだけが残る（文書による）
- brew の prune は Homebrew が入れた formula も対象にする。cask は mise が入れたものだけである（文書による）

このリポジトリでは `packages prune` を使わない。

### 3.4 D：`MISE_ENV` とロックファイル

いまの配置と、環境ごとに分けた配置で、同じ操作をした。
共通の設定に `shfmt`、Linux の設定に `zoxide` を書いた。

| | いまの配置 | 分けた配置 |
|---|---|---|
| 設定 | `conf.d/dotfiles.toml`、`conf.d/linux-tools.toml` | `config.dotfiles.toml`、`config.dotlinux.toml` |
| ロックファイル | `mise.lock`（1 つを共有） | `mise.dotfiles.lock`、`mise.dotlinux.lock` |
| 選び方 | いつも読まれる | `MISE_ENV=dotfiles,dotlinux` |

リポジトリのファイルに出た差は次のとおり。

| 操作 | いまの配置 | 分けた配置 |
|---|---|---|
| `mise install`（すべて記録済み） | なし | なし |
| `mise install`（自分の `config.toml` に記録の無いツール） | 追記される | なし |
| `mise use -g`（自分用の新しいツール） | 追記される | なし |
| `mise use -g shfmt@3.12.0`（共通の設定にあるツール） | **設定とロックファイルが変わる** | **設定とロックファイルが変わる** |
| `mise upgrade` | 変わる | 変わる |
| Linux の設定が無い機械で、共通のツールを入れ直す | Linux のツールの記録が消える | Linux の記録は残る |

`05b-sources.md` 6.2 節の「`mise use -g` でリポジトリに差は出なかった」は、共通の設定に無いツールの場合に限る。

ロックファイルは、新しい機械でも効く。
`latest` のまま 3.10.0 を記録したロックファイルを置くと、3.15.0 が最新でも 3.10.0 が入り、ロックファイルは変わらなかった。
ただし、記録には設定の書き方（`specifiers`）も残る。
`mise lock shfmt@3.10.0` で作った記録は `specifiers = ["3.10.0"]` になり、`latest` の設定では使われずに 3.15.0 が入った。
文書にはこの方法で `latest` の設定に版を記録できるとあり、実際の動きと違った。

採用する場合の形は次のとおり。

- `config.dotfiles.toml` と `config.dotlinux.toml`、それぞれのロックファイルを、リポジトリから `~/.config/mise/` にリンクする
- `~/.config/mise/miserc.toml` に `env = ["dotfiles", "dotlinux"]` を書く。シェルの環境変数が無くても 2 つの設定が読まれることを確かめた
- 環境の名前に `linux` や `macos` を使わない。同じ形の名前を OS から自動で選ぶ機能（`auto_env`）が 2027.6.0 から既定で有効になる（文書による）

残る問題は次のとおり。

- `mise upgrade` のたびに差が出る。差を確かめてコミットするか戻すかを、人が決めることになる
- `MISE_ENV` も `miserc.toml` も無いと、共通のツールが**エラーなしで**使えなくなる（`is not currently active`）
- `locked = true` にすると、自分用のツールまで `not in the lockfile` で導入できなくなった
- `make init`、doctor の mise の検査、テスト、Windows のコピーの変更が要る

### 3.5 E：shims と `mise activate`

#### 公式の勧め（文書による）

- 対話シェル：`~/.zshrc` で `mise activate`。プロンプトごとに版と `[env]` を更新する
- エディタやログインのプロファイル：`~/.zprofile` で `mise activate zsh --shims`
- 2 つを併用してよい

#### `[bootstrap.mise_shell_activate]` が書き込む内容

何も無い `HOME` で `zsh = true` を適用すると、2 つのファイルに書いた。

```text
~/.zprofile
  # >>> mise:activate >>> managed by mise — do not edit between markers
  eval "$(mise activate zsh --shims)"
  # <<< mise:activate <<<
~/.zshrc
  # >>> mise:activate >>> managed by mise — do not edit between markers
  eval "$(mise activate zsh)"
  # <<< mise:activate <<<
```

| `~/.zshrc` の状態 | 結果 |
|---|---|
| リポジトリへのリンク（いまの形） | `target is a symlink; edit the real file instead` で失敗する。リポジトリにも `~/.zprofile` にも書かない |
| `[dotfiles]` がリポジトリへのリンクとして配る | `~/.zshrc` を何も言わずに飛ばし、`~/.zprofile` にだけ書く |
| `zprofile = true` だけを書く | `~/.zprofile` にだけ書く |

`~/.zprofile` はこのリポジトリが管理しないと決めているので、どの形もその決まりと合わない。

#### 起動時間

`etc/bench/zsh_startup.sh --runs 10` を、4 つの設定で交互に 4 回ずつ実行した。
環境は 2.3 節のコンテナで、Homebrew は無く、mise のツールは `fzf`、`zoxide`、`shfmt` の 3 つである。
値は 4 回の中央値の範囲（ミリ秒）である。

| 設定 | 対話、端末あり | 対話、ログイン、端末あり | 非対話 |
|---|---|---|---|
| いまの併用 | 94.9–100.6 | 95.3–100.6 | 3.5–4.5 |
| shims だけ | 94.1–97.1 | 91.9–97.5 | 3.9–4.2 |
| activate だけ | 93.7–100.9 | 94.3–100.9 | 4.0–4.2 |
| 公式の形（`.zprofile` で shims、`.zshrc` で activate） | 93.2–97.7 | 99.3–109.6 | 3.7–4.1 |

どれも揺れの範囲で重なり、片方だけにしても速くなったとは言えない。`04-startup.md` 4 章の結果と同じである。
shims 経由の実行は 1 回 9 から 10 ms、直接の実行は約 2 ms だった。shims だけにすると、起動で減る分をツールを呼ぶたびに払う。

#### ツールが見つかるか

`PATH=/usr/bin:/bin` だけを渡して `shfmt` を探した。

| 起動の方法 | 併用 | shims だけ | activate だけ | 公式の形 |
|---|---|---|---|---|
| `zsh -c`、`#!/bin/zsh` のスクリプト | shims | shims | **無い** | **無い** |
| `zsh -lc` | shims | shims | **無い** | shims |
| `zsh -ic` | 直接 | shims | 直接 | 直接 |
| `zsh -ic` から呼んだ `#!/bin/sh` | 直接 | shims | 直接 | 直接 |
| `#!/bin/sh` を直接起動 | 無い | 無い | 無い | 無い |
| 版の違うプロジェクトで `zsh -c` | 正しい版 | 正しい版 | **無い** | **無い** |
| 同じく `zsh -ic` での `[env]` の値 | **入る** | 入らない | **入る** | **入る** |

併用だけが、`zsh -c` でのツールと、対話シェルでの `[env]` の両方を満たす。

### 3.6 F：安定性

- `mise bootstrap` は 2026.6.6（2026-06-13）で入り、2026.7.4（2026-07-09）の「stabilize bootstrap commands」（[#10869](https://github.com/jdx/mise/pull/10869)）で安定版になった。根拠は 2.2 節の変更の記録である
- `mise dot` も 2026.6.6 に入った。安定版にしたという独立の記録は見つからなかった。いまの文書には experimental の表示が無い
- 一部は experimental のままである（設定の plugin、パッケージの plugin の `version` など）
- mise の版は日付で、互換性を表さない。文書によれば、廃止は通常 12 か月の警告のあとに行う

半年の間に、名前や書き方が次のように変わった。

| 版 | 変更 |
|---|---|
| 2026.8.11 | `mise generate bootstrap` が `mise generate install-script` になった |
| 2026.9.4 | bootstrap の `config_roots` が非推奨になった（`conf.d` を使う） |
| 2026.10.0 | `--from-git` が無くなった（`--from`） |
| 2026.11.8 | `[bootstrap.macos]` が `[bootstrap.settings.macos]` に移った。古い名前は 2027.5.0 から警告し、2028.5.0 で読まなくなる |
| 2026.12.16 | `mise dot apply --force` が退避するようになった。それより前の版は退避しない |
| 2027.6.0 の予定 | `auto_env` が既定で有効になる |
| 2027.8.10 の予定 | `conf.d` のファイル名の点より後ろを、環境の名前として読む |
| 2027.10.4 の予定 | `--only` と `--skip` の古い名前（`shell`、`defaults` など）が無くなる |

変更の記録にある bootstrap と dotfiles の項目は、2026 年 12 月だけで 140 件ある。
いまの `conf.d` の 2 つのファイル名（`dotfiles.toml`、`linux-tools.toml`）には余分な点が無いので、2027.8.10 の変更の影響は受けない。

## 4. 置き換える場合に失うもの、得るもの、作業の量

| 対象 | 失うもの | 得るもの | 作業の量 |
|---|---|---|---|
| A：配置 | 衝突しても残りを配置する動き。同名の skill の自動の判定。`~/.claude` がリポジトリを指すときの保護（`--force` のとき）。mise が無い機械での配置 | `status` と差分の表示。消えた skill の片付け（`symlink-each`）。Windows でも同じ設定を使える可能性（確かめていない） | 大。`Makefile`、`etc/lib/link.sh`、`deploy_test.sh`（2383 行）、`link_test.sh`（723 行）、`deploy_helpers.sh`、doctor の `20_dotfiles.sh`、統合テスト、文書 |
| B：導入 | git が無い機械での tarball。mise の前にシェルの設定が使えること | コマンド 1 つで取得から配置まで終わる | 中。`etc/install`、署名の検証の場所、統合テスト、文書 |
| C：apt | 任意のパッケージの扱い | スクリプトが短くなる | 中。`10_install.sh` と `init_linux_test.sh`（836 行） |
| C：Brewfile | Homebrew での管理、`brew services`、VS Code の拡張 | ほとんど無い | 大。利用者の Mac での移行の確認が要る |
| C：defaults | 実行したときだけ変わること（`--skip` で補える） | 違いだけを書き込む。`status` で違いが分かる | 小から中。Mac での確認が要る |
| C：ログインシェル | `/bin/zsh` をそのまま認めること | ほとんど無い | 小 |
| D：ロックファイル | いつも最新が入ること。環境変数なしで動くこと | 機械の間で同じ版が入る。チェックサムが残る | 中。設定の配置、`make init`、doctor、テスト |
| E：activate の記述 | `~/.zprofile` を管理しない決まり | 無い | — |

どれも、置き換えると mise の更新の影響を受ける範囲が広がる。

## 5. 利用者が決めること

決定は 7 章にある。

### 5.1 配置（A と B）

- **A. いまの `make deploy` を続ける（勧める）。** いまの仕組みには衝突、skill、`~/.claude` の保護とテストがある。`mise dot` にすると、そのうちいくつかを失い、mise が無いと配置できなくなる。得るものは状態の表示が中心で、`make doctor` と重なる
- B. `make deploy` を残し、新しく足す設定だけを `[dotfiles]` に書く。リンクの仕組みが 2 つになる
- C. すべて `mise dot` に移す。やる場合は `--force` を使わない決まりと、衝突を事前に確かめる手順を先に作る

### 5.2 `make init`（C）

- **A. どれも置き換えない（勧める）。** いまのスクリプトは「不足が無ければ `sudo` を使わない」などの約束を満たし、テストもある
- B. macOS の defaults だけを `[bootstrap.settings.macos]` に移し、`make macos-defaults` から `mise bootstrap --only macos-defaults` を呼ぶ。違いだけを書き込めるので、C の中では得るものがいちばん大きい。利用者の Mac での確認が要る
- C. apt も移す。必須と任意を分けて 2 回に分けて実行する工夫が要る

### 5.3 ロックファイル（D）

- **A. 採用しない（勧める）。** `mise upgrade` のたびに差が出て、最新を使うといういまの運用と合わない
- B. `MISE_ENV` で分けて採用する。`make upgrade` のあとに差を読んでコミットする運用を受け入れる場合に選ぶ

### 5.4 shims と activate（E、R-2）

- **A. いまの併用を続け、R-2 を閉じる（勧める）。** 3.5 節の表で、両方を満たすのは併用だけである
- B. shims だけにする。プロジェクトの `[env]` を使わず、ツールの実行が 1 回 7 ms ほど遅くなってもよい場合に選ぶ。利用者の Mac では起動が最大でおよそ 19 ms 短くなる見込みだが、確かめていない
- C. 公式の形にする。`~/.zprofile` を管理することになり、`zsh -c` でツールが見つからなくなるので勧めない

### 5.5 見つかったことへの対応

いまの配置でも、共通の設定にあるツールに `mise use -g` を実行すると、リンクをたどって**リポジトリの設定が書き換わる**（`mise use -g --dry-run python@3.12` が `would update ~/.config/mise/conf.d/dotfiles.toml` と表示した）。
自分の `~/.config/mise/config.toml` があっても同じである。

- **A. `docs/setup.md` に注意を書く（勧める）**
- B. 何もしない。`git status` で気づける

## 6. 確かめられなかったこと

- macOS の動き。Brewfile、defaults、ログインシェル、`path_helper` が `PATH` の順を変えたときの shims の位置、起動時間
- cask 24 個と tap 3 つが mise で導入できるか
- `[bootstrap.apt.sources]` で GitHub CLI の鍵を照合する動き
- パスワードを聞ける端末での `sudo` の動き
- 公開のリポジトリからの `--from` の実際の取得と、`--review` の画面
- dnf と pacman、Windows での動き
- `jq`、`ripgrep`、`fd` でのロックファイルの動き（2.3 節の接続の制限のため）
- `mise dot` の安定版の宣言が、`mise bootstrap` の宣言に含まれるのか

## 7. 決定

利用者が 2027-01-02 に次のように決めた。

| 番号 | 決めること | 決定 |
|---|---|---|
| 1 | 配置と導入（5.1 節） | いまの `make deploy` を続ける |
| 2 | `make init`（5.2 節） | どれも置き換えない |
| 3 | ロックファイル（5.3 節） | 採用しない |
| 4 | shims と `activate`（5.4 節） | いまの併用を続け、R-2 を閉じる |
| 5 | `mise use -g` でリポジトリの設定が書き換わること（5.5 節） | `docs/setup.md` に注意を書く |
| 6 | 新しすぎる版を入れない設定 | `minimum_release_age` を 7 日にする |
| 7 | 機械ごとに入れるものを分ける仕組み（`MISE_ENV` や `env`） | いまは入れない。ロードマップが一通り終わってから議論する |

6 と 7 はこの評価の対象に無かった項目である。利用者が次の記事を読んで足した。

- 6：[普段使ってる開発環境 2027 年初](https://blog.64p.org/entry/2027/01/01/101550)。`mise.lock` と `minimum_release_age = "7d"` を併用している例
- 7：[私物Macと仕事Macのdotfilesとアプリ管理をmise bootstrapで管理しやすくした](https://blog.shibayu36.org/entry/2026/10/13/173000)。`miserc.local.toml` の `env` で私物と仕事の Mac を分けている例

6 の設定の内容と残るリスクは `05b-sources.md` 6.2 節にある。
7 を議論するときは 3.4 節の `MISE_ENV` の実験が材料になる。
