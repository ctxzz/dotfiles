# Phase 5b-1 設計：取得元の固定と検証

| 項目 | 内容 |
|---|---|
| 版 | 第 1 版（2026-12-30） |
| 基準 | `master` @ `1cd4c15`（PR #86 マージ後） |
| 位置づけ | `00-roadmap.md` の Phase 5b のうち、取得元の固定と検証（5b-1）。課題 S-3 の一部を解消する |
| 分割 | PR-10A は、Linux で取得するものの検証（この文書の 3 章から 5 章）。PR-10B は、zinit の固定 |

## 1. 目的

`make init` などが外部から取得したものを、実行や配置の前に検証する。
検証も固定もしないものは、その理由と残るリスクを書き残す。

PR-10A で変えるのは、Linux の初期化が取得する次の 2 つである。

| 対象 | 変更前 | 変更後 |
|---|---|---|
| mise のインストーラ | `curl https://mise.run \| sh` | 署名付きのファイルを取得し、GPG の署名を検証してから実行する |
| GitHub CLI の apt の署名鍵 | 取得できたことだけを確かめて置く | 中の主鍵の指紋を照合してから置く |

## 2. 取得元の一覧

| 対象 | 取得元 | 管理する人 | 固定と検証（現状） | 更新の方法 |
|---|---|---|---|---|
| mise のインストーラ（Linux） | `https://mise.jdx.dev/install.sh.sig` | mise の開発者 | GPG の署名を検証する（3 章）。版は固定せず、インストーラが、公開から 24 時間たった版を選ぶ | `make init` は、mise があれば何もしない。mise 自体は `mise self-update` で更新する |
| mise のツール | `etc/init/linux/mise-tools.toml`、`.config/mise/config.toml` にあるツールの、それぞれの配布元 | 各ツールの開発者 | 固定しない（`latest`、Node.js は `lts`）。検証は mise に任せる | `make upgrade` |
| Homebrew のインストーラ | `raw.githubusercontent.com/Homebrew/install/HEAD/install.sh` | Homebrew | 固定も検証もしない（6.1 節）。HTTPS だけに頼る | Homebrew が無いときだけ使う |
| Brewfile の項目 | Homebrew の本体、3 つの tap（`felixkratz/formulae`、`nikitabobko/tap`、`typewhisper/tap`）、Mac App Store、VS Code の拡張 | Homebrew、tap の管理者、各配布元 | 版は固定しない。formula と cask のチェックサムは Homebrew が照合する | `make upgrade` |
| zinit の本体とプラグイン | GitHub の各リポジトリ（`.zsh/60_zinit.zsh`） | 各プラグインの開発者 | 固定しない。**PR-10B で対応** | `zinit self-update`、`zinit update` |
| TPM | GitHub の `tmux-plugins/tpm` | tmux-plugins | submodule のコミットで固定 | Dependabot の PR |
| tmux のプラグイン | GitHub の各リポジトリ（`.tmux.conf` の `@plugin`） | 各プラグインの開発者 | 固定しない（6.3 節） | TPM の `prefix + U` |
| lazy.nvim と Neovim のプラグイン | GitHub の各リポジトリ | 各プラグインの開発者 | `nvim/lazy-lock.json` のコミットで固定。lazy.nvim 自身も、最初の取得のあとに同じコミットへ合わせる | `:Lazy update` のあと、`lazy-lock.json` をコミットする |
| LSP サーバー、Treesitter のパーサ | mason.nvim と nvim-treesitter が決める配布元 | 各配布元 | このリポジトリでは固定しない | `:Mason`、`:TSUpdate` |
| GitHub CLI の apt の署名鍵 | `https://cli.github.com/packages/githubcli-archive-keyring.gpg` | GitHub | 主鍵の指紋を照合する（4 章）。パッケージの署名は、この鍵で apt が検証する | 5 章 |
| Linux の OS のパッケージ | 各ディストリビューションのリポジトリ | 各ディストリビューション | パッケージマネージャーが署名を検証する。版は固定しない | 利用者が `apt-get upgrade` などを実行する |
| `@antfu/ni` | npm | 開発者 | 固定しない（6.3 節）。npm が、レジストリの記録と内容の一致を確かめる | 利用者が `npm install -g @antfu/ni` を実行する |
| Windows のスクリプトの取得元 | winget、Chocolatey の `install.ps1`、mise の `latest` の zip | 各配布元 | 固定も検証もしない（6.4 節） | 変えない |
| GitHub Actions | GitHub の各 Action | 各 Action の開発者 | コミットの SHA で固定 | Dependabot の PR |
| CI の Neovim | GitHub の `neovim/neovim` のリリース | Neovim | 版を固定し、SHA-256 を照合する（`test.yml`） | 版と 2 つのハッシュを、手で一緒に変える |

## 3. mise のインストーラの検証

検証の関数は `etc/lib/verify_source.sh` に置く。
Linux の `20_mise.sh` が、次の順に使う。

1. `https://mise.jdx.dev/install.sh.sig` を、一時ディレクトリに取得する。
2. リポジトリに置いた公開鍵（`etc/init/linux/keys/mise-release.asc`）で検証し、中身を取り出す。
3. 検証に通ったときだけ、取り出した `install.sh` を実行する。

検証できなければ、理由を示して終了コード 1 で終わる。
検証なしの方法には切り替えない。
切り替えると、署名を壊すだけで検証を避けられるためである。

インストーラは、版、待機の長さ、導入先、OS、取得元などを、`MISE_` で始まる環境変数で変えられる。
利用者の普段の設定（`MISE_MINIMUM_RELEASE_AGE=0h` など）に左右されないよう、`MISE_` で始まる環境変数をすべて消してから、次の 2 つだけを設定する。

| 変数 | 値 | 理由 |
|---|---|---|
| `MISE_SELF_UPDATE_MINIMUM_RELEASE_AGE` | `24h` | 公開から 24 時間たっていない版を選ばせない。インストーラは、この変数を `MISE_MINIMUM_RELEASE_AGE` や既定値より優先する |
| `MISE_INSTALL_PATH` | `$HOME/.local/bin/mise` | dotfiles が `PATH` に入れる場所に導入する。インストーラは、指定された場所の既存のファイルを消すため、利用者の値は使わない |

`MISE_VERSION` は設定せず、版は固定しない。
消すのは、インストーラを実行するサブシェルの中だけである。
続く `mise install` などには、利用者の環境変数がそのまま渡る。

mise がすでにある機械では、取得も検証も行わない。

### 3.1 条件

次のすべてを満たしたときだけ、中身を呼び出し元に渡す。

1. 取り込む前に、公開鍵のファイルの主鍵が、期待した指紋の 1 つだけである。
2. `--status-fd` の出力に、`GOODSIG` の行がある。
3. `VALIDSIG` の行の最後の欄（主鍵の指紋）が、期待した指紋と一致する。
4. gpg の終了コードが 0 である。

gpg は、一時的な GNUPGHOME（権限 0700）で動かす。
利用者の `~/.gnupg` と設定は使わず、鍵サーバーにも問い合わせない。
GNUPGHOME だけは、呼び出し元の一時ディレクトリの中ではなく、`/tmp` の直下に作る。
gpg はソケットを GNUPGHOME に置き、そのパスには約 100 文字の上限がある。
`TMPDIR` のパスが長いと、正しい公開鍵も取り込めない。
`/tmp` に作れなければ、理由を示して失敗する。
どの一時ファイルも、成功、失敗、途中の中断のいずれでも片付ける。

取り出す場所は、呼び出し元の一時ディレクトリの直下に限り、ファイルの名前だけを受け取る。
パスを受け取ると、`..` やリンクを経由して、外に書けてしまうためである。
公開鍵をリポジトリに置いたのは、鍵サーバーに届かない環境（プロキシの内側など）でも動くようにするためである。

### 3.2 `gpg --decrypt` の終了コードだけで判定しない理由

公式の文書の手順は、`gpg --decrypt` を実行し、有効な署名だと表示されたことを人が確かめる。
スクリプトで終了コードだけを見ると、次の場合を見逃す（gpg 2.4.4 で確かめた）。

| 渡したもの | 終了コード | `--status-fd` の出力 |
|---|---|---|
| 正しい署名 | 0 | `GOODSIG`、`VALIDSIG` |
| 署名の無い OpenPGP のファイル（`gpg --store`） | **0** | 署名の行が無い |
| 別の鍵の署名（その鍵が鍵束にある） | **0** | `GOODSIG`、`VALIDSIG`（指紋が違う） |
| 期限の切れた鍵の署名 | **0** | `EXPKEYSIG`、`VALIDSIG` |
| 別の鍵の署名（鍵束に無い） | 2 | `ERRSIG` |
| ただのテキスト、途中で切れたファイル | 2 | `NODATA` など |

期限の切れた鍵は、`VALIDSIG` だけを見ても分からない。
検証に失敗しても、出力のファイルは作られる。
そのため、出力は作業用の場所に書き、すべての条件を満たしてから、呼び出し元の場所へ移す。

### 3.3 鍵の期限

mise の鍵の期限は 2028-01-02 である。
期限が切れると、新しい Linux の機械の `make init` が、mise を入れられずに失敗する（すでに mise がある機械には影響しない）。
更新の手順は `etc/init/linux/keys/README.md` に書いた。
期限切れのときは、`make init` がこのファイルの場所を示す。

## 4. GitHub CLI の署名鍵の照合

`10_install.sh` は、取得した鍵を `/usr/share/keyrings/` に置く前に、中の主鍵の指紋を一覧にする。
条件は、**すべての主鍵が許可した一覧にあり、いまの鍵を含む**ことである。
満たさなければ、`sudo` で鍵を置くことも、リポジトリの設定を書くこともせずに失敗する。

| 指紋 | 状態 |
|---|---|
| `7F38BBB59D064DBCB3D84D725612B36462313325` | いまの鍵。期限なし。必ず含まれていること |
| `2C6106201985B60E6C7AC87323F3D4EA75716059` | 以前の鍵。2026-09-05 に期限が切れた。含まれていてもよい |

値の出どころは、cli/cli の [`docs/install_linux.md`](https://github.com/cli/cli/blob/trunk/docs/install_linux.md) である。
一覧は `etc/lib/verify_source.sh` に置き、`10_install.sh` と `make doctor` が使う。

ファイルの SHA-256 では固定しない。
鍵が足されたり、期限の切れた鍵が除かれたりするたびに失敗するためである。
一覧に無い鍵が足された場合は、指紋の照合でも失敗する。
新しい鍵を受け入れるかどうかは、5 章の手順で人が決める。

照合には gpg を使う。
gpg は、最小の構成の Ubuntu には無いため、必須のパッケージに足した（apt と pacman は `gnupg`、dnf は `gnupg2`）。
照合は、必須のパッケージの導入のあとに行う。

## 5. GitHub CLI の鍵が変わったとき

`make init` が「GitHub CLI の署名鍵を確認できない」と表示した場合は、次の順に確かめる。

1. リポジトリを最新にする（`make update`）。一覧が更新されていれば、これだけで直る。
2. cli/cli の `docs/install_linux.md` に載っている指紋を見る。
3. 専用の一時ディレクトリに鍵を取得し、主鍵の数、指紋、期限を、2 と比べる。

   ```bash
   tmp="$(mktemp -d /tmp/key.XXXXXXXX)"
   curl -fsSL -o "$tmp/gh.gpg" https://cli.github.com/packages/githubcli-archive-keyring.gpg
   gpg --homedir "$tmp" --show-keys "$tmp/gh.gpg"
   ```

4. 公式の文書と一致した場合だけ、`etc/lib/verify_source.sh` の `GH_APT_KEY_CURRENT` と `GH_APT_KEY_OLD`、`etc/test/init_helpers.sh` の `stub_gpg`、4 章の表を更新する。一致しなければ、更新しない。
5. 一時ディレクトリを片付け（`rm -rf "$tmp"`）、`make test` を実行する。

`GH_APT_KEY_CURRENT` には、**00 か 0A のバイトを含む指紋を使えない**。
`make doctor` は、指紋をバイト列にして `grep` で探す（5.1 節）。
00 はシェルの変数に入れられず、0A は `grep` が 2 つのパターンの区切りとみなすためである。
含む鍵に替わった場合は、VS-13 が失敗するので、探し方を変える。

確かめた鍵を機械に置く手順は、README の「GitHub CLI の apt の署名鍵を置き直す」にある。

### 5.1 以前の鍵しか無い機械

いまの apt のリポジトリは、新しい鍵だけで署名されている。
新しい鍵が配られる前に鍵を置いた機械には、以前の鍵しか無い。
`10_install.sh` は `gh` があれば何もしないので、鍵は更新されない。

ubuntu:24.04 のコンテナに以前の鍵だけを置いて、`apt-get update` を試した（2026-12-30）。

| 状態 | 結果 |
|---|---|
| GitHub CLI の一覧をまだ取得していない | `NO_PUBKEY 5612B36462313325`。「is not signed」のエラーになり、終了コード 100 |
| 以前に取得した一覧が残っている | 同じ `NO_PUBKEY` の**警告**を出し、古い一覧を使い続ける。終了コードは 0 |

長く使っている機械は、ふつう 2 つ目にあたる。
`apt-get update` は成功したように見えるが、`gh` の新しい版は入らなくなる。

`make init` では鍵を置き直さない。
「不足が無ければ `sudo` を実行しない」という決まり（`05a-init-upgrade.md` 3.9 節）に反するためである。
代わりに、`make doctor` の Platform (Linux) が警告し、README の手順の場所を示す（`01-doctor.md` の LNX-04）。

doctor は、この確認に gpg を使わない。
gpg は、`--show-keys` で一覧を出すだけでも、鍵束の置き場所に書き込む。
書き込めない場所を指定すると、一覧を出さずに失敗する（gpg 2.4.4 で確かめた）。
そのため、鍵の自己署名に入っている指紋の 20 バイトを `grep` で探す。
これは鍵の有無の目安であり、鍵が正しいことの検証ではない。
鍵のファイルがバイナリの形式であることと、自己署名に発行者の指紋が入っていることを前提にしている。
ASCII Armor の形式で置かれていると、いまの鍵があっても見つからない。
そのため、警告は「確認できません」とし、鍵が古いとは断定しない。

## 6. 固定や検証をしないもの

### 6.1 Homebrew のインストーラ

固定しない。
このインストーラは、Homebrew の無い新しい Mac でしか動かず、コンテナでも CI でも試せない。
試せない経路を固定すると、古くなって壊れたときに気づけない。

残るリスク：`raw.githubusercontent.com` の内容、または Homebrew のリポジトリが改変された場合、そのまま実行する。
取得の失敗と空のファイルは、実行の前に見つける。

### 6.2 mise のツールのロックファイル

採用しない。
`latest` のままにする。

グローバルのロックファイル（`~/.config/mise/mise.lock`）をリポジトリへのリンクにして、使い捨てのコンテナで試した（mise 2026.12.20）。

| 操作 | リポジトリのロックファイル |
|---|---|
| `mise install`（すべて記録済み） | 変わらない |
| `mise install`（記録の無いツールがある） | 追記される |
| `mise install`（自分の設定に無いツールの記録がある） | その記録が消える |
| `mise upgrade` | 版、URL、チェックサムが変わる |
| `mise use -g <ツール>` | 利用者のツールが追記される |

いまの配置（`conf.d` へのリンク）では、共通の設定と Linux の設定、利用者の設定が、1 つのロックファイルを共有する。
そのため、macOS の `make init` で Linux のツールの記録が消えるなど、普段の操作でリポジトリに差が出る。

設定を `config.<環境>.toml` に分け、`MISE_ENV` で選ぶと、ロックファイルも設定ごとに分かれた。
この配置では、`mise install` と `mise use -g` で、リポジトリに差は出なかった。
ただし、`MISE_ENV` をシェルと `make init` の両方で設定することと、doctor とテストの変更が要る。
採用するかどうかは、設定の配置を見直す Phase 5b-2（mise bootstrap と mise dot の評価）で決める。

残るリスク：ツールの開発元が悪意のある版を公開した場合、`make init` と `make upgrade` で入る。

### 6.3 tmux のプラグイン、`@antfu/ni`

固定しない。

- tmux のプラグイン：TPM には、コミットを記録する仕組みが無い。`make init` の対象ではなく、利用者が `prefix + I` を押したときだけ取得する。
- `@antfu/ni`：無いときに 1 度だけ入れる、個人用の補助のコマンドである。固定すると、版を手で上げ続ける必要がある。

残るリスク：各リポジトリやパッケージが改変された場合、その内容が利用者の権限で動く。

### 6.4 Windows のスクリプト

変えない。
Windows ネイティブは限定対応で（`00-roadmap.md` の判断事項 1）、CI で実行していない。

残るリスク：winget が無い機械では、Chocolatey の `install.ps1` と mise の `latest` の zip を、検証せずに使う。

## 7. 検証しても残るリスク

- **mise の本体のチェックサム**：署名付きの `install.sh` には、作られた時点の最新版のチェックサムが入っている。それと違う版を入れるとき（24 時間の待機で 1 つ前の版を選んだときなど）は、チェックサムを GitHub Releases から取得し、その署名は検証しない。GitHub のリリースが改変された場合は、見つけられない。
- **古いインストーラ**：以前に公開された、正しい署名の付いたインストーラを渡されても、区別できない。版の後退は検出しない。
- **公開鍵の信頼の起点**：リポジトリに置いた鍵の指紋は、mise の公式の文書と突き合わせた。鍵、文書、インストーラの置き場所が同時に改変された場合は、更新のときに見つけられない。
- **GitHub CLI の鍵の失効**：指紋だけを照合し、失効の情報を取りに行かない。

## 8. テスト

| ファイル | 内容 |
|---|---|
| `etc/test/verify_source_test.sh` | 本物の gpg と、その場で作る使い捨ての鍵で、検証の関数を確かめる |
| `etc/test/init_linux_test.sh` | gpg のスタブで、初期化のスクリプトの流れを確かめる（LX-10、LX-34 から LX-36） |
| `etc/test/doctor_test.sh` | GitHub CLI のいまの鍵が見つからない機械の警告（T-43） |

`verify_source_test.sh` は、gpg が無ければ、手元ではスキップし、CI では失敗する。
`ubuntu-latest` と `macos-latest` のランナーには、はじめから gpg がある。

| ID | 条件 | 期待 |
|---|---|---|
| VS-01 | 正しい署名、署名なし、別の鍵、ただのテキスト、空、途中で切れた、改変した、期限の切れた鍵、ファイルが無い | 正しい署名だけが成功する。失敗したときは、中身も作業用のファイルも残らず、理由がある |
| VS-02 | 別の鍵が鍵束に入っている状態での、その鍵の署名 | 失敗する |
| VS-03 | 署名は正しいが、gpg の終了コードが 0 ではない | 失敗する |
| VS-04 | 公開鍵のファイルの指紋が違う、主鍵が 2 つある、鍵ではない、無い | 取り込む前に失敗する |
| VS-05 | 署名の無い内容を、署名付きのファイルの前か後ろに足す | 前なら失敗する。後ろなら、署名された内容だけを取り出す |
| VS-06 | 取り出す名前が空、`.`、`..`、`/` を含む（`../別の場所/a`、別の場所へのリンクを経由した `alias/b` など）、すでにファイルかリンクがある | 失敗し、書き込まない |
| VS-07 | GitHub CLI の鍵の条件（2 つとも正しい、いまの鍵だけ、いまの鍵が無い、一覧に無い鍵が混ざる） | はじめの 2 つだけが成功する |
| VS-08 | リポジトリに置いた mise の公開鍵 | 主鍵は 1 つで、`20_mise.sh` と `keys/README.md` の指紋と一致する |
| VS-09 | gpg が無い | そのことを理由に失敗する |
| VS-10 | `~/.gnupg` がある、`GNUPGHOME` が設定されている | どちらにも書き込まない |
| VS-11 | 呼び出し元の一時ディレクトリのパスが 100 文字以上で、空白を含む | 成功する |
| VS-12 | GNUPGHOME の場所と権限、作れない場合 | `/tmp` の直下に権限 0700 で作り、残さない。作れなければ、そのことを理由に失敗する |
| VS-13 | `GH_APT_KEY_CURRENT` のバイト列 | 00 と 0A を含まない |
