# 実装担当向け指示書：Phase 1 `make doctor`

この文書は、実装担当の Claude Code セッションに渡す指示書である。
この文書と `docs/design/01-doctor.md` だけを読めば実装を始められるように書いてある。
以前の会話や別の指示を前提にしていない。

---

## 1. 役割と成果物

あなたは ctxzz/dotfiles リポジトリの実装担当である。
設計担当が作成した `docs/design/01-doctor.md` に従って、環境診断コマンド `make doctor` を実装し、テストを追加し、PR を作成する。

設計の変更は行わない。
設計書と実際の挙動が食い違った場合の扱いは 7 章に従う。

成果物は 1 つの PR である。

| 項目 | 値 |
|---|---|
| リポジトリ | https://github.com/ctxzz/dotfiles |
| ベースブランチ | `master` |
| 設計時点のコミット | `ac6d49f2e9175af578a42d3d2a1b9cb2024b8d5a` |
| 作業ブランチ名 | `feat/doctor` |
| PR タイトル | `doctor: add read-only environment diagnostics (make doctor)` |

---

## 2. 作業を始める前に

次の順で確認する。

1. `git fetch origin && git log -1 --format='%H' origin/master` を実行する。設計時点のコミットから進んでいる場合は、`git diff --stat ac6d49f origin/master` で差分を確認する。`Makefile`、`etc/lib/`、`etc/test/test.sh`、`etc/test/shellcheck_targets.sh` に変更があれば、作業を始める前にユーザーへ報告する。
2. `docs/design/00-roadmap.md`、`docs/design/01-doctor.md`、この文書がリポジトリに存在するか確認する。存在しない場合は、ユーザーから渡された 3 つのファイルを `docs/design/` に置き、最初のコミットにする（コミットメッセージ：`docs: add improvement roadmap and doctor design`）。
3. 次のファイルを読む。設計書はこれらの書き方と関数を前提にしている。
   - `docs/design/01-doctor.md`（全体）
   - `Makefile`
   - `etc/lib/vital.sh`
   - `etc/lib/mise.sh`
   - `etc/test/test.sh`
   - `etc/test/mise_config_test.sh`（テストの書式の手本）
   - `etc/test/deploy_test.sh`
   - `etc/test/shellcheck_targets.sh`
   - `etc/test/shellcheck_test.sh`（ShellCheck の除外ルール）
4. `git switch -c feat/doctor origin/master` で作業ブランチを作る。

---

## 3. 守るべき制約

### 3.1 doctor の性質

1. **読み取り専用にする。** doctor はファイルの作成、変更、削除をしない。一時ファイルも作らない。`mktemp` を doctor の本体で使わない（テストでは使ってよい）。
2. **ネットワークに接続させない。** 実行してよい外部コマンドは `01-doctor.md` 11 章の表にあるものだけである。特に次の呼び出しは、副作用があるため使わない。
   - `zsh -i`、`zsh -l`、`zsh -c`（zinit の `git clone` と `.zcompdump` の書き込みが起きる）
   - `nvim --headless` などの起動（lazy.nvim の `git clone` が起きる）
   - `brew update`、`brew doctor`、`brew list`
   - `mise install`、`mise where`、`mise which`、`mise doctor`
   - `claude` の実行
   - tmux サーバーへの問い合わせ（`tmux -V` 以外）
3. **mise は必ず `$HOME` に移動してから、`MISE_OFFLINE=1` を付けて実行する。** リポジトリのディレクトリで実行すると、`.config/mise/config.toml` がプロジェクト設定として読まれ、診断結果が変わる。
4. **秘密情報を出力しない。** `01-doctor.md` 8.4 節に従う。外部コマンドの標準エラーは捨てる。
5. **`sudo` を使わない。**

### 3.2 コードの書き方

1. **bash 3.2 で動くように書く。** macOS の `/bin/bash` は 3.2 である。次のものを使わない。
   - 連想配列（`declare -A`）
   - `mapfile`、`readarray`
   - `${var,,}`、`${var^^}`
   - `local -n`、`declare -n`
   - `&>>`、`|&`
   - `[[ -v var ]]`
   - 負の添字（`${arr[-1]}`）
   空の配列を `set -u` のもとで `"${arr[@]}"` と展開すると、bash 3.2 ではエラーになる。`${arr[@]+"${arr[@]}"}` と書くか、要素数を先に確認する。
2. **`set -e` と `ERR` の trap を使わない。** `doctor.sh` は `set -u` だけを有効にする。外部コマンドの成否は `if` か `|| rc=$?` で受け取る。
3. **変数は引用符で囲む。** `$HOME` に空白を含むパスで動く必要がある。
4. **メッセージは日本語、コマンド名と識別子は原文のままにする。** `etc/lib/mise.sh` の文体に合わせる。
5. **インデントは空白 4 つにする。** `etc/lib/` と `etc/test/` の既存ファイルに合わせる。
6. **新しい依存を追加しない。** jq、python3、shellcheck は「あれば使う」扱いにする。
7. **ShellCheck の警告を出さない。** 除外してよいルールは `etc/test/shellcheck_test.sh` の `custom_rules` にあるものだけである。ファイル単位の `# shellcheck disable=` は、理由をコメントに書いたうえで最小限にする。

### 3.3 変更してよい範囲

変更、追加してよいファイルは次のものだけである。

| ファイル | 操作 |
|---|---|
| `etc/doctor/doctor.sh` | 新規 |
| `etc/doctor/lib.sh` | 新規 |
| `etc/doctor/checks/10_system.sh` から `90_platform.sh`（9 ファイル） | 新規 |
| `etc/lib/link.sh` | 新規 |
| `etc/test/doctor_test.sh` | 新規（mode 100755） |
| `etc/test/link_test.sh` | 新規（mode 100755） |
| `Makefile` | `doctor` `doctor-verbose` `list-links` の追加と `help` の更新だけ |
| `etc/test/shellcheck_targets.sh` | `list_shellcheck_targets` に `etc/doctor/*.sh` と `etc/doctor/checks/*.sh` を追加するだけ |
| `README.md` | 「Doctor」の節を追加 |
| `STRUCTURE.md` | `etc/doctor/` と `etc/lib/link.sh` を追記 |
| `docs/design/*.md` | 7 章の場合に限り修正 |

次のものは変更しない。

- 既存のターゲット（`deploy` `init` `test` `clean` `update` `install` `uninstall`）の挙動
- `etc/init/` 配下
- 既存のテストファイル（`shellcheck_targets.sh` への追加を除く）
- `.github/workflows/`
- `claude/`、`.zsh*`、`.tmux.conf`、`.gitconfig`、`nvim/`、`.config/`

作業中に既存コードの不具合を見つけた場合は、直さずに PR の説明の「気付いた点」に書く。
`docs/design/00-roadmap.md` 2 章に記載済みの課題は書かなくてよい。

### 3.4 実行してはいけない操作

- 実 `$HOME` を対象にした `make deploy`、`make init`、`make install`、`make clean`、`make uninstall`
- ツールのインストールと更新（`brew install`、`mise install`、`npm install -g` など）
- `git push --force`、`master` への直接 push、PR のマージ

`make test` は、現状では実 `$HOME` に `make deploy` を実行する（`etc/test/deploy_test.sh` の `unit1`）。
手元で全体を実行するときは、次のように一時 `HOME` を指定する。

```bash
SKIP_NETWORK_TESTS=1 HOME="$(mktemp -d)" make test
```

---

## 4. 実装の手順

次の順に進め、各段階でコミットする。
各段階の終わりに、5 章の確認コマンドのうち該当するものを実行する。

### 手順 1：`link_state`

- `etc/lib/link.sh` に `link_state SRC DST` を実装する。仕様は `01-doctor.md` 9.7 節のとおりである。
- `etc/test/link_test.sh` に L-01 から L-09 を実装する。
- コミットメッセージ：`lib: add link_state to classify symlink state without side effects`

### 手順 2：`make list-links`

- `Makefile` に `list-links` を追加する。レシピは `01-doctor.md` 7.1 節のものを使う。
- `etc/test/doctor_test.sh` を作り、T-24 を実装する。
- コミットメッセージ：`make: add list-links as the machine-readable source of deploy targets`

### 手順 3：ランナーと結果の整形

- `etc/doctor/lib.sh` に `01-doctor.md` 9.6 節の関数を実装する。`doc_timeout` は同節のコードをそのまま使う。
- `etc/doctor/doctor.sh` に、オプション解析、診断ファイルの読み込み、セクションの実行、集計、終了コードを実装する。セクションの実行は `01-doctor.md` 9.5 節の構造（サブシェル、プロセス置換、`__END__` による終了確認）に従う。
- この段階では、診断ファイルは中身が空の `check_<name>` を定義するだけでよい。
- テスト T-08、T-11、T-12、T-13、T-22、T-23 を実装する。
- `Makefile` に `doctor` と `doctor-verbose` を追加し、`help` を更新する。
- `etc/test/shellcheck_targets.sh` に対象を追加する。
- コミットメッセージ：`doctor: add runner, result protocol and output formatting`

セクションの一覧は、`doctor.sh` に次の形で 1 箇所だけ定義する（bash 3.2 では連想配列が使えないため、`名前:見出し` の配列にする）。

```bash
DOC_SECTIONS=(
    "system:System"
    "dotfiles:Dotfiles"
    "git:Git"
    "zsh:Zsh"
    "tmux:Tmux"
    "mise:Mise"
    "nvim:Neovim"
    "claude:Claude Code"
    "platform:Platform"
)
```

`platform` の見出しは、実行時に `Platform (macOS)` `Platform (Linux)` `Platform (Windows)` `Platform` のいずれかに置き換える。

### 手順 4：system と dotfiles

- `10_system.sh` と `20_dotfiles.sh` を実装する（`01-doctor.md` 12.1 節、12.2 節）。
- テストの補助関数（一時 `HOME` の作成、スタブの配置、`make_sandbox_path`、doctor の実行と出力の取得）を `doctor_test.sh` に用意する。
- テスト T-01 から T-07、T-09、T-10、T-14、T-19 を実装する。T-07 は、この段階で存在する診断の範囲で検査し、以降の手順で対象を広げる。
- コミットメッセージ：`doctor: add system and dotfiles checks`

### 手順 5：git、zsh、tmux

- `30_git.sh`、`40_zsh.sh`、`50_tmux.sh` を実装する（12.3 節から 12.5 節）。
- テスト T-17 のうち tmux と zinit の部分、T-18 のうち `~/.gitconfig.local` の部分を実装する。
- コミットメッセージ：`doctor: add git, zsh and tmux checks`

### 手順 6：mise

- `60_mise.sh` を実装する（12.6 節）。
- テスト T-16、T-20、T-21 を実装する。
- コミットメッセージ：`doctor: add mise checks`

### 手順 7：nvim と claude

- `70_nvim.sh`、`80_claude.sh` を実装する（12.7 節、12.8 節）。
- テスト T-15、T-17 の残り、T-18 の残りを実装する。
- コミットメッセージ：`doctor: add neovim and claude code checks`

### 手順 8：platform

- `90_platform.sh` を実装する（12.9 節）。
- T-07 に `--deep` の有無による `brew bundle` の呼び出しの検査を加える。
- コミットメッセージ：`doctor: add platform-specific checks`

### 手順 9：文書

- `README.md` に「Doctor」の節を追加する。内容は、`make doctor` の目的、`make test` との違い（doctor は実マシンの診断、test はリポジトリの検証）、主なオプション、終了コードである。
- `STRUCTURE.md` に `etc/doctor/` と `etc/lib/link.sh` を追記する。
- コミットメッセージ：`docs: document make doctor`

---

## 5. 確認コマンド

各手順の終わりと、PR を作る前に実行する。

```bash
# 構文と静的解析
bash -n etc/doctor/doctor.sh etc/doctor/lib.sh etc/doctor/checks/*.sh etc/lib/link.sh
shellcheck -e SC1090 -e SC1091 -e SC2006 -e SC2086 -e SC2088 -e SC2155 \
    etc/doctor/doctor.sh etc/doctor/lib.sh etc/doctor/checks/*.sh etc/lib/link.sh \
    etc/test/doctor_test.sh etc/test/link_test.sh

# 追加したテストだけを実行
DOTPATH="$PWD" bash etc/test/link_test.sh
DOTPATH="$PWD" bash etc/test/doctor_test.sh

# 全テスト（一時 HOME を使う）
SKIP_NETWORK_TESTS=1 HOME="$(mktemp -d)" make test

# 実行権限の確認（100755 であること）
git ls-files -s etc/test/doctor_test.sh etc/test/link_test.sh

# 作業ツリーが汚れていないこと
git status --porcelain

# 実機での動作（読み取り専用のため実 HOME で実行してよい）
make doctor
make doctor-verbose
time bash etc/doctor/doctor.sh --quiet; echo "exit=$?"
bash etc/doctor/doctor.sh | cat      # 色が付かないこと
```

macOS で作業している場合は、bash 3.2 での動作も確認する。

```bash
/bin/bash --version
/bin/bash etc/doctor/doctor.sh
```

実行権限は、ファイルの作成後に次のコマンドで付ける。

```bash
chmod +x etc/test/doctor_test.sh etc/test/link_test.sh
git add etc/test/doctor_test.sh etc/test/link_test.sh
git update-index --chmod=+x etc/test/doctor_test.sh etc/test/link_test.sh
```

---

## 6. 実機で確認して記録する事項

設計時に実機で確認できなかった点が 3 つある。
実装中に確認し、結果を PR の説明に書く。

| 番号 | 確認する内容 | 確認方法 | 設計と異なる場合 |
|---|---|---|---|
| 1 | zinit のプラグインディレクトリの名前が `<owner>---<repo>` である（ZSH-04） | `ls "${XDG_DATA_HOME:-$HOME/.local/share}/zinit/plugins"` | 実際の命名に合わせて実装し、`01-doctor.md` 12.4 節を修正する |
| 2 | `mise ls --installed --no-header` の 1 列目が、設定ファイルに書いたツール名と一致する（MIS-05） | `cd ~ && MISE_OFFLINE=1 mise ls --installed --no-header` と `.config/mise/config.toml` を比較 | 一致しないツールについて、対応を `60_mise.sh` に追加し、`01-doctor.md` 12.6 節を修正する |
| 3 | GNU Make 3.81（macOS 標準）で `make list-links` が動く | macOS で `/usr/bin/make --version` と `/usr/bin/make -s list-links` | 動かない場合は 7 章に従う |

---

## 7. 設計書と食い違ったとき

| 状況 | 対応 |
|---|---|
| 設計書の記述が実際のツールの挙動と違う（パス、出力形式、オプション名など） | 実際の挙動に合わせて実装する。同じ PR で `01-doctor.md` の該当箇所を修正し、PR の説明の「設計からの変更」に、変更点と理由を書く |
| 設計書に書かれていない細部（文言、表示の並び順、補助関数の名前など） | 設計の意図に沿って決めてよい。報告は不要 |
| 結果の分類（PASS、WARN、FAIL、SKIP）、終了コード、実行してよい外部コマンド、変更してよいファイルの範囲を変える必要がある | 実装を止め、理由と選択肢をユーザーに報告して判断を待つ |
| 読み取り専用、ネットワーク非接続の制約を守れない診断項目がある | その項目を実装せず、ユーザーに報告する |
| テストが環境の都合で実装できない | テストを省略せず、ユーザーに報告する |

---

## 8. PR の作成

### 8.1 作成前の確認

`01-doctor.md` 16 章の受け入れ条件 1 から 10 を、1 つずつ確認する。
満たせない条件がある場合は、PR を作る前にユーザーへ報告する。

### 8.2 PR の説明

次の構成で書く。

```markdown
## 概要

`make doctor` を追加する。実マシンが dotfiles の期待どおりに構成されているかを、
読み取り専用で診断する。設計は docs/design/01-doctor.md。

## 変更内容

- （追加したファイルと役割）
- （Makefile への追加）

## 挙動の変更

既存のターゲットの挙動は変わらない。追加されたターゲット: doctor, doctor-verbose, list-links

## テスト

- 追加したテスト: link_test.sh（N 件）、doctor_test.sh（N 件）
- `SKIP_NETWORK_TESTS=1 HOME="$(mktemp -d)" make test` の結果
- CI の結果

## 実機での確認

- 実行環境（OS、アーキテクチャ、bash のバージョン）
- `make doctor` の集計行と実行時間
- FAIL、WARN が出た場合は、その内容と、実環境の問題か誤検知かの判断
- 確認事項 1（zinit のディレクトリ名）: 結果
- 確認事項 2（mise のツール名）: 結果
- 確認事項 3（GNU Make 3.81）: 結果

## 設計からの変更

（なければ「なし」）

## 気付いた点

（既存コードの不具合など。00-roadmap.md 2 章に記載済みのものは除く）

## レビューで見てほしい点

- 読み取り専用であること（etc/doctor/ 配下に書き込みや削除が無いこと）
- 01-doctor.md 11 章の許可リスト外のコマンドを実行していないこと
- bash 3.2 で動かない構文が無いこと
- 秘密情報が出力されないこと
```

`make doctor` の出力を PR に貼るときは、ユーザー名やホスト名が含まれていないことを確認する。

### 8.3 レビューへの対応

- レビューの指摘には、指摘ごとに追加のコミットで対応する。履歴を書き換えない。
- 指摘が設計の変更を求めるものである場合は、対応する前にユーザーへ報告する。
- 対応後、5 章の確認コマンドを再度実行する。
