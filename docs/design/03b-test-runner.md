# Phase 3a-1 設計：テストランナーの信頼性

| 項目 | 内容 |
|---|---|
| 版 | 第 2 版（Codex の設計レビューを反映） |
| 基準 | `master` @ `ec06acd`（PR #66 マージ後） |
| 位置づけ | `00-roadmap.md` の Phase 3a の残り。課題 T-2、T-3、T-4、T-5、T-6、T-8 を解消する |
| 規模 | PR 2 本。PR-A はランナーと静的解析、PR-B は OS 別テストの整理 |

行番号は `ec06acd` のものである。
第 1 版からの変更は 10 章にまとめた。

---

## 1. 問題

`make test` が「成功」と報告しても、実際には実行されていないテストや、見逃されうる失敗がある。

| ID | 問題 | 根拠 |
|---|---|---|
| T-2 | 実行権限のないテストファイルを無言で飛ばし、全体を成功とする。`ob_test.sh`（244 行）と `etc/test/win/` の 3 本は mode 100644 で、一度も実行されていない | `etc/test/test.sh` 47–51 行目 |
| T-3 | ShellCheck や zsh が無いと静的解析を丸ごと省き、成功として報告する。CI でツールの導入に失敗しても気付けない | `etc/test/shellcheck_test.sh` 17–20 行目、87–90 行目 |
| T-4 | ShellCheck の出力に `warning` という文字列があると、error が同時に出ていても失敗にしない | `etc/test/shellcheck_test.sh` 53–60 行目 |
| T-5 | OS 別テストの多くは、リポジトリではなく実行中のマシンを調べている。`brew doctor`、`brew list`、`brew cleanup -n` を実行するものもある | `etc/test/osx/init_brew_test.sh`、`etc/test/linux/linux_install_test.sh` の `unit1` `unit4` `unit5` など |
| T-6 | テストがリポジトリのファイルの実行権限を変更しうる | `etc/test/osx/init_bundle_test.sh` 28 行目の `chmod +x` |
| T-8 | 集計の「テストケース数」は `grep` で数えた関数定義の数で、実行した数ではない | `etc/test/test.sh` 98 行目 |
| T-10（新規） | `make HOME=<パス> test` と起動すると、`doctor_test.sh` が指定先の `HOME` とリポジトリの中にリンクを作る。make のコマンドライン変数が `MAKEFLAGS` で子の make に伝わり、`HOME="$T_HOME" make ...` の指定より優先されるためである | `etc/test/doctor_test.sh` 158 行目、643 行目。PR #66 の実装中に発生を確認 |
| T-11（新規） | `osx/init_workspace_test.sh` が `/tmp/ws_test_$$` のような固定の形の名前を一時ディレクトリに使い、終了時に `rm -rf` する。同じ名前のディレクトリが実行前からあると、それを使って削除する | レビュー担当の指摘 |

このほか、OS 別テストは `get_os` の結果に対応するディレクトリのものしか実行されない。
そのため、PowerShell スクリプトの構文検査（`etc/test/win/win_install_test.sh` の `unit2`）と、外部コマンドの終了コードを確認しているかの静的検査（`win_mise_test.sh` の `unit5`）は、リポジトリを対象とする検査でありながら、CI では実行されていない。

### 1.1 これまで実行されていなかった検査の現状

設計担当の環境には zsh、ShellCheck、PowerShell が無い。
レビュー担当が `ec06acd` を Linux の一時環境で確かめた結果を記す。

| 検査 | 環境 | 結果 |
|---|---|---|
| `bash etc/test/ob_test.sh` | zsh 5.9 | 全件成功、終了コード 0 |
| 現行の対象と除外ルールでの `shellcheck --severity=error` | ShellCheck 0.12.0 | 53 ファイルで error 0 件 |
| `etc/init/win/` の 3 つのスクリプトの構文検査 | PowerShell 7.4.19 | すべて構文 OK |
| `win_mise_test.sh` `unit5` の静的検査 | awk | 成功 |

したがって、これらの検査を有効にしても、既存の初期化スクリプトの修正は必要にならない見込みである。
macOS での結果と、GitHub Actions のランナーに `pwsh` が入っているかどうかは未確認であり、実装後の CI で確かめる。

---

## 2. 目的とスコープ

### 2.1 目的

- `make test` の「失敗なし」が、「実行すべき検査をすべて実行し、失敗が無かった」ことを意味するようにする。
- 実行しなかった検査は、件数と理由を一覧に出す。CI では、実行されるべき検査の不足を失敗にする。
- `make test` が、実行中のマシンに何が入っているかに左右されないようにする。マシンの診断は `make doctor` に任せる。

### 2.2 スコープ

- `etc/test/test.sh`（ランナー）
- テスト用の共通関数（新規 `etc/test/test_lib.sh`）
- `etc/test/shellcheck_test.sh` の判定
- 既存のテストのスキップ表示を共通関数に置き換える
- `etc/test/doctor_test.sh` の make の呼び出し
- OS 別テストの整理（`etc/test/osx/` `linux/` `win/`）
- 関連する文書

### 2.3 スコープ外

- `.dockerignore` の修正（課題 T-7）。コンテナテストは CI で実行されておらず、直しても確かめる手段が無い。コンテナを CI に載せる Phase 3b で扱う
- doctor の CLD-02 の誤分類（課題 T-9）。doctor の診断精度の問題であり、別の PR で扱う
- 新しい統合テスト（冪等性、起動確認）。Phase 3b で扱う
- ShellCheck の warning を失敗にする変更。現在の方針（error だけを失敗にする）を保つ
- `redirect_test.sh` の `wget` を `curl` に置き換える変更
- 新しいテストフレームワーク、JSON の報告、汎用的なテスト管理の仕組み
- `etc/init/`、`.zsh/` など、テスト以外のコードの修正。有効にした検査が既存コードの問題を見つけた場合の扱いは 6 章に定める

---

## 3. 設計

### 3.1 スキップの記録

**スキップ**を、「検査を実行する前提が満たされないため、実行しなかった」ことと定義する。
スキップは成功ではない。ランナーは件数と理由を表示する。

新しいファイル `etc/test/test_lib.sh` に、次の関数を置く。
各テストファイルはこれを読み込む。

| 関数 | 動作 |
|---|---|
| `test_skip LABEL REASON` | `! SKIP: LABEL: REASON` と表示する。環境変数 `TEST_SKIP_LOG` が設定されていれば、そのファイルに 1 行（テストファイル名、LABEL、REASON をタブで区切ったもの）を追記する。戻り値は 0 |
| `test_require CMD LABEL` | コマンド `CMD` があれば 0 を返す。無ければ、`CI` が `true` のときは失敗として表示し、`ERR=1` を設定して 1 を返す。それ以外のときは `test_skip` を呼んで 1 を返す |

`test_require` は、「CI では必ず実行されるべき検査」に使う。
手元ではツールが無くても作業を続けられるが、CI では不足が失敗になる。

呼び出し側は、関数の中では必ず次の形で書く。

```bash
test_require shellcheck "ShellCheck による静的解析" || return 0
```

`|| return` と書くと、直前の終了コード 1 が関数の戻り値になる。
既存のテストは `ERR` の trap を設定しているため、手元でのスキップが失敗に変わってしまう。
CI での失敗は、戻り値ではなく、`test_require` が設定する `ERR=1` で伝える。

ファイル全体を飛ばす場合は、`test_require ... || exit "$ERR"` と書く。
手元では `ERR` が 0 のままなので正常終了し、CI では 1 で終了する。

記録の扱いを定める。

- `TEST_SKIP_LOG` はランナーが用意し、絶対パスで渡す。テストファイルを単独で実行した場合は未設定であり、`test_skip` は表示だけを行う。
- `TEST_SKIP_LOG` が設定されているのに追記できない場合、`test_skip` は理由を表示し、`ERR=1` を設定する。スキップが記録から漏れたまま「失敗なし」と報告しないためである。
- `TEST_SKIP_LOG` が通常ファイルとして存在しない場合も、作り直さずに、理由を表示して `ERR=1` を設定する。`>>` は無いファイルを作り直すため、記録が途中で削除されると、それまでのスキップが失われたことに気付けないためである（PR-A のレビューで追加）。
- `LABEL` と `REASON` に含まれるタブと改行は、空白に置き換えて記録する。

スキップの記録をファイルで受け渡すのは、テストが別プロセスで実行され、変数では件数を返せないためである。
終了コードで表さないのは、1 つのテストファイルの中で一部だけを飛ばす場合があるためである。

### 3.2 既存のスキップの置き換え

既存のテストにある次の箇所を、共通関数に置き換える。

| ファイル | 現在の動作 | 置き換え |
|---|---|---|
| `shellcheck_test.sh` `unit1` | `shellcheck` が無ければ警告を表示して成功 | `test_require shellcheck` |
| `shellcheck_test.sh` `unit2` | `zsh` が無ければ警告を表示して成功 | `test_require zsh` |
| `ob_test.sh` | `zsh` が無ければ警告を表示して `exit 0` | `test_require zsh` |
| `mosh_test.sh` | `zsh` に依存する（レビュー担当が確認） | `test_require zsh` |
| `skills_image_test.sh` | `python3` が無ければ飛ばす（18–21 行目） | `test_require python3` |
| `redirect_test.sh` | `SKIP_NETWORK_TESTS=1` なら警告を表示して `exit 0` | `test_skip`。続いて、`wget` が無ければ `test_skip`（CI ではネットワークのテスト自体を飛ばすため、`test_require` にしない） |
| `deploy_test.sh` D-02 | `.git` が無ければ警告を表示 | `test_skip` |
| `deploy_test.sh` U-10 | `CI` が `true` でなければ警告を表示 | `test_skip` |
| `doctor_test.sh` T-23 | `/bin/bash` が 3.x でなければ `ok "SKIP: ..."`（成功として数えている） | `test_skip` |
| `link_test.sh` | root で実行した場合に警告を表示 | `test_skip` |

上の表に無いスキップが見つかった場合も、同じ規則で置き換える。
`doctor_test.sh` が検査している「doctor の出力に SKIP の行が出ること」は、doctor の動作の確認であり、テストのスキップではない。これらは変更しない。

### 3.3 ランナー

`etc/test/test.sh` を次のように改める。

1. **入れ子の深さを確かめる。** 環境変数 `DOTFILES_TEST_DEPTH`（未設定なら 0）を、テストを集める前に調べる。2 以上なら、理由を表示して終了コード 1 で終わる。そうでなければ 1 を足して export する。
2. **make の変数を引き継がない。** `unset MAKEFLAGS MFLAGS MAKEOVERRIDES MAKELEVEL` を実行する。`make HOME=<パス> test` と起動された場合、`HOME` は環境変数としてテストに渡るが、テストの中の make がそれをコマンドライン変数として受け取ることは無くなる。
3. **テストの置き場所を差し替えられるようにする。** 環境変数 `DOTFILES_TEST_DIR`（既定は `$DOTPATH/etc/test`）から、共通のテストと OS 別のテストの両方を集める。ランナー自身のテスト（4.1 節）で使う。
4. **実行の対象を確かめる。** `DOTFILES_TEST_DIR` が存在しなければ失敗とする。共通と OS 別を合わせた対象が 0 件でも失敗とする。OS 別のディレクトリが無い、または空であることは正常とし、展開されなかったパターンをファイル名として表示しない（77–80 行目）。
5. **スキップの記録を用意する。** 親から `TEST_SKIP_LOG` が渡されていても使わず、必ず `mktemp` で新しいファイルを作り、絶対パスを `TEST_SKIP_LOG` として export する。`mktemp` に失敗したら、テストを 1 つも実行せずに終了コード 1 で終わる。終了時には自分が作ったファイルだけを削除する。削除の対象は、あとから変わらない専用の変数で持つ（`deploy_test.sh` の `TEST_HOME` と同じ形）。
6. **実行権限を見ない。** `*_test.sh` はすべて `bash` で実行する。47–51 行目の分岐を削除する。
7. **集計を実数にする。** `grep` による関数定義の数（98–100 行目）を削除し、次を表示する。

```text
テスト結果の集計
  実行したファイル: 12
  失敗したファイル: 0
  スキップした検査: 3 件
    - deploy_test.sh: U-10: 使い捨ての環境（CI=true）でだけ実行する
    - doctor_test.sh: T-23: /bin/bash は 3.x ではありません
    - redirect_test.sh: リダイレクト: SKIP_NETWORK_TESTS=1
  時間のかかったファイル（上位 5 件）:
    - deploy_test.sh: 200 秒
    - doctor_test.sh: 100 秒
```

   ファイルごとの所要時間（秒）は、それぞれの結果の行にも表示する。CI の時間切れの原因を調べるためである。

8. **終了コード。** 失敗したファイルが 1 つでもあれば 1、無ければ 0。記録を読めないなど、集計自体に失敗した場合も 1 とする。スキップは終了コードに影響しない（`test_require` が CI で失敗にするものを除く）。

「成功したファイル」の数は表示しない。
検査を 1 件も実行せずに終わったファイル（`redirect_test.sh` など）を成功として数えないためである。
全体を飛ばしたファイルは、スキップの一覧に理由とともに現れる。

テストファイルの出力は、これまでどおりそのまま端末に流す。
ランナーは出力を解釈しない。

### 3.4 入れ子の実行とスキップの記録

テストの中には、検証のために別のテストファイルを起動するものがある（`deploy_test.sh` の X-01、X-02、X-03 が自分自身を再実行する。この設計で加える X-05 は `doctor_test.sh` を再実行する）。
`TEST_SKIP_LOG` をそのまま引き継ぐと、再実行した先のスキップが親の集計に重ねて記録される。
たとえば手元では、U-10 のスキップが 4 件になる。

規則を 2 つ定める。

- 検証のために別のテストファイルを起動するときは、`env -u TEST_SKIP_LOG` を付けて、親の記録から切り離す。`deploy_test.sh` の `run_self` と、X-05 に適用する。
- 入れ子のランナーは、3.3 節の 5 により、必ず自分専用の記録を作る。

記録を読むときに重複を取り除く方法（`sort -u` など）は採らない。
同じ理由のスキップが実際に複数回起きた場合と区別できなくなるためである。

### 3.5 ShellCheck の判定

判定を、出力の文字列ではなく終了コードで行う。
判定の処理を関数 `shellcheck_judge FILE` として、新しいファイル `etc/test/shellcheck_lib.sh` に置く。
除外ルール（`custom_rules`）もこのファイルへ移す。内容は変えない。

`shellcheck_judge` は、次の 1 語を標準出力に返す。

| 出力 | 条件 |
|---|---|
| `ok` | 通常の実行（除外ルール付き）の終了コードが 0 |
| `warning` | 通常の実行の終了コードが 1 で、`--severity=error` を付けた実行の終了コードが 0 |
| `error` | 通常の実行の終了コードが 1 で、`--severity=error` を付けた実行の終了コードが 1 |
| `abnormal` | どちらかの実行の終了コードが 2 以上（ファイルを処理できない、オプションが不正など） |

`shellcheck_test.sh` `unit1` は、`error` と `abnormal` を失敗とし、`warning` は「警告あり」として数える。
warning 以下を失敗にしない方針は変えない。
`--severity` を受け付けない古い ShellCheck は `abnormal` になり、失敗として表示される。

`--severity=error` の実行は、通常の実行で指摘があったファイルに対してだけ行う。

判定を別のファイルの関数にするのは、判定のテスト（4.2 節）を `shellcheck_test.sh` を再実行せずに書けるようにするためである。
`shellcheck_targets.sh` は `make lint-fix` も使うため、変更しない。

### 3.6 make の呼び出し

`doctor_test.sh` の中で make を直接呼んでいる箇所（158 行目の `make deploy`、643 行目の `make list-links`）を、`deploy_helpers.sh` の `run_make` に置き換える。

3.3 節の 2 により、ランナー経由では `MAKEFLAGS` は引き継がれない。
それでも置き換えるのは、テストファイルを単独で実行した場合にも隔離を保つためである。

`etc/test/` の中で make を直接呼んでいる箇所がほかに無いことを確かめ、あれば同じように置き換える。
ただし、次の 2 つは対象外とする。

- `deploy_test.sh` 362 行目の `make list-links`。X-02 の前提（`MAKEFLAGS` の `HOME` がシェルの `HOME` より優先されること）を確かめるための呼び出しであり、`run_make` に置き換えると `MAKEFLAGS` が消えて前提を確かめられなくなる。読み取りだけの `list-links` に限る。
- スタブの `make` を `PATH` に置いて呼び出しを記録するテスト（X-04 など）。

### 3.7 OS 別テストの整理

規則を 1 つ定める。

> `make test` の検査は、リポジトリのファイルと、テストが自分で作った一時環境だけを対象にする。
> 実行中のマシンに何が入っているか、どのディレクトリがあるかを調べる検査は、`make test` に置かない。

この規則に従い、既存の OS 別テストの各 unit を次のように扱う。

| ファイル | unit | 内容 | 扱い |
|---|---|---|---|
| `osx/init_brew_test.sh` | 全体 | `brew` の有無、`brew doctor`、`brew --prefix`、`brew list`、`brew cleanup -n` | 削除 |
| `osx/init_bundle_test.sh` | `unit1` | 初期化スクリプトの存在、実行権限の確認と `chmod +x`、Brewfile の書式 | 存在の確認と Brewfile の書式を共通のテストへ移す。実行権限の確認と `chmod` は削除する |
| `osx/init_workspace_test.sh` | `unit1` `unit2` `unit6` | `ws_setup.sh` と `30_workspace.sh` の存在と `bash -n` | 共通のテストへ移す |
| 同上 | `unit3` `unit4` `unit5` | モック環境でのディレクトリ作成、Google Drive の検出、冪等性 | 残す。一時ディレクトリを `deploy_helpers.sh` の `make_test_home` で作る形に改める（T-11） |
| `linux/linux_install_test.sh` | `unit1` | パッケージマネージャーの検出 | 削除 |
| 同上 | `unit2` `unit3` | 初期化スクリプトの存在と `bash -n` | 共通のテストへ移す |
| 同上 | `unit4` `unit5` | 開発ツールとユーティリティの有無 | 削除 |
| `linux/linux_settings_test.sh` | `unit1` `unit4` | 設定スクリプトの存在と `bash -n` | 共通のテストへ移す |
| 同上 | `unit2` `unit3` `unit5` | ディレクトリの有無、`gsettings` の有無、ワークスペースの有無 | 削除 |
| `win/win_install_test.sh` | `unit1` `unit2` | PowerShell スクリプトの存在と構文検査 | 共通のテストへ移す |
| 同上 | `unit3` | `winget` `choco` の有無 | 削除 |
| `win/win_mise_test.sh` | `unit1` | スクリプトの存在 | 共通のテストへ移す |
| 同上 | `unit2` から `unit4` | `mise` `node` `npm` `ni` の有無 | 削除 |
| 同上 | `unit5` | 外部コマンドの直後に `$LASTEXITCODE` を確認しているかの静的検査 | 共通のテストへ移す |
| `win/win_settings_test.sh` | `unit1` | スクリプトの存在 | 共通のテストへ移す |
| 同上 | `unit2` `unit3` | ディレクトリとレジストリの確認 | 削除 |

移す先は、新しい共通のテスト `etc/test/init_static_test.sh` とする。
このファイルは、どの OS でも、`etc/init/` 配下の全 OS 分のスクリプトを静的に検査する。

- 存在の確認と `bash -n`：前提なしで実行する。
- Brewfile の書式：前提なしで実行する。
- `$LASTEXITCODE` の静的検査：`awk` だけを使うため、前提なしで実行する。
- PowerShell の構文検査：`pwsh`（無ければ `powershell.exe`）を使う。どちらも無い場合の扱いは次のとおりとする。

| 環境 | `pwsh` が無いとき |
|---|---|
| CI（`CI=true`）の Linux | 失敗 |
| CI の macOS | `test_skip` |
| 手元 | `test_skip` |

少なくとも 1 つの CI 環境で構文検査が必ず実行されるようにするためである。
macOS の CI にも `pwsh` が入っていると実装時に確かめられた場合は、macOS でも失敗にしてよい。

移したあと、`etc/test/linux/` と `etc/test/win/` は空になるので削除する。
`etc/test/osx/` には、`init_workspace_test.sh` の `unit3` から `unit5` だけが残る。

削除する診断と doctor の関係を記す。
doctor がすべてを引き継ぐわけではない。

| 削除する診断 | doctor の診断 |
|---|---|
| `brew` の有無、Homebrew の場所 | OSX-01、OSX-02 が担う |
| `brew doctor`、`brew list`、`brew cleanup -n` | 対応するものは無い。doctor は副作用と所要時間を避けるため、これらを実行しない（`01-doctor.md` 11 章）。Brewfile の充足は OSX-04（`--deep`）が調べる |
| パッケージマネージャーの検出 | LNX-01 が担う |
| 開発ツールとユーティリティの有無 | SYS-04、SYS-05 が担う。`wget` は含まれない。`wget` を使うのは `redirect_test.sh` だけであり、そこで前提として確かめる（3.2 節） |
| Linux のデスクトップ設定、ワークスペースのディレクトリ | 対応するものは無い。必要になった時点で doctor に足す |
| Windows のツール、ディレクトリ、レジストリ | 対応するものは無い。追加しない（9.1 節） |

`etc/test/run_container.sh`、`Containerfile`、`etc/test/mock/` が、削除または移動するファイルを名前で参照していないことを確かめる。
参照していれば、参照を直す。

### 3.8 呼び出し元の環境変数

> テストは、意図して受け取る変数のほかは、呼び出し元の環境変数の値を使わない。
> 代入の前に読む変数と、条件付きでしか代入しない変数は、先頭で消すか初期化する。または、関数のローカル変数にする。

シェルの変数は、代入しなければ環境変数の値がそのまま読める。
PR #85 では、`run_integration_test.sh` のスタブが、環境変数 `STORE` の指すディレクトリのファイルを消しうることが見つかった。
そこで、`etc/test/` のすべてのテストと、読み込む共通のファイルを調べた（ロードマップの T-14）。

**直したもの**

| 変数 | ファイル | 影響 | 対応 |
|---|---|---|---|
| `INIT_ARGS` | `container_context_test.sh` | `git init` の引数になる。`--separate-git-dir=<パス>` なら、テストの外にファイルを作る | 先頭で消す |
| `BUILD_RC`、`KILL_AT` | `container_context_test.sh` | podman と git のスタブの動作が変わり、テストが失敗する | 先頭で消す |
| `OUT` | `run_integration_test.sh` | 環境にあった変数は、代入しても環境に残る。大きな出力を代入したあと、ほかのコマンドを起動できず、テストが途中で止まる | 先頭で消す |
| `GIT_DIR` などの `GIT_*` | `deploy_test.sh`、`doctor_test.sh`、`init_static_test.sh` | 別のリポジトリを調べる。Git の hook から `make test` を実行すると設定されている | `test_lib.sh` を読み込んだ時点で、すべて消す |
| `.zshenv`、`ZDOTDIR` | `ob_test.sh`、`mosh_test.sh`、`run_integration_test.sh` | `zsh -c` も利用者の `.zshenv` を読む。`OBSIDIAN_VAULT` を設定していると、`ob_test.sh` が本物の Vault にノートを作る。`ZDOTDIR` があると、`HOME` を替えても利用者の設定を読む | `ob_test.sh` と `mosh_test.sh` は `zsh -f` で実行し、`ob_test.sh` は `HOME` も替える。`ZDOTDIR` は `test_lib.sh` で消す |
| `CDPATH` | `test.sh`、`run_container.sh`、`run_integration.sh`、`mosh_test.sh`、`ob_test.sh`、`zsh_fpath_test.sh`、`integration/run.sh`、`mock/setup_mocks.sh` | 相対パスで起動すると、別の場所を自分の場所とみなす | `cd` の前に消す。`test_lib.sh` でも消す |

回帰テストは、`container_context_test.sh` の RC-06、`run_integration_test.sh` の IN-10、`runner_test.sh` の N-16、`deploy_test.sh` の X-03、`ob_test.sh` の `unit8`、`mosh_test.sh` の `unit4` である。

**意図して受け取るもの**

| 変数 | 受け取る理由 |
|---|---|
| `DOTPATH` | テストの対象のリポジトリ。`make` とランナーが渡す |
| `TMPDIR` | 一時ディレクトリの置き場所。CI と X-03 が変える。扱えないパスなら、何も作らずに止まる |
| `HOME`、`PATH` | 実行環境そのもの。`make test` は使い捨ての `HOME` で実行できる。`HOME` に書くテストは、一時ディレクトリに替えてから書く |
| `CI` | `true` なら、道具が無いときに失敗にする（3.1 節） |
| `TEST_SKIP_LOG` | スキップの記録。ランナーが作って渡す（3.1 節） |
| `DOTFILES_TEST_DIR`、`DOTFILES_TEST_DEPTH` | ランナーのテストと、入れ子の深さの確認に使う（3.3 節） |
| `SKIP_NETWORK_TESTS` | `1` なら、ネットワークに接続する検査をしない |
| `DEPLOY_TEST_NESTED`、`CONTEXT_TEST_NESTED` | テストが自分自身を起動したときの目印。検査を繰り返さないために使う。外から渡すと、自分自身を起動する検査を行わず、スキップにも数えない |
| `MAKEFLAGS` | ランナーと `run_make` が消す（3.6 節） |
| `LANG`、`LC_*`、プロキシの変数など | コマンドが直接読むもので、テストは値を使わない。並び順や文言に依存する箇所は、`LC_ALL=C` を付ける |

---

## 4. テスト

### 4.1 ランナーのテスト

新しいファイル `etc/test/runner_test.sh` で、`DOTFILES_TEST_DIR` を一時ディレクトリに向けてランナーを実行する。
一時ディレクトリには、数行の小さなテストファイルを置く。

| ID | 条件 | 期待 |
|---|---|---|
| N-01 | 成功するファイルが 2 つ | 終了コード 0。「実行したファイル: 2」「失敗したファイル: 0」 |
| N-02 | 成功するファイルと失敗するファイル | 終了コード 1。「失敗したファイル: 1」。失敗したファイルの名前が出る |
| N-03 | 実行権限の無い、成功するファイル | 実行される（ファイルが残す目印で確かめる） |
| N-04 | 実行権限の無い、失敗するファイル | 終了コード 1 |
| N-05 | `test_skip` を呼ぶファイル | 終了コード 0。「スキップした検査: 1 件」と、ファイル名、ラベル、理由が出る |
| N-06 | 既存のテストと同じ構造（`ERR` の trap、`main` から unit を呼ぶ）で、最後の unit が `test_require <存在しないコマンド> ... \|\| return 0` を呼ぶファイル。`CI` は未設定 | 終了コード 0。スキップとして数えられる |
| N-07 | N-06 と同じ。`CI=true` | 終了コード 1 |
| N-08 | 環境変数 `MAKEFLAGS` の値を表示するファイル。ランナーを `MAKEFLAGS='HOME=/nonexistent'` で起動 | 表示された値が空 |
| N-09a | 共通のテストがあり、OS 別のディレクトリが無い | 終了コード 0。展開されなかったパターンがファイル名として表示されない |
| N-09b | `DOTFILES_TEST_DIR` が存在しない | 終了コード 1 |
| N-09c | `DOTFILES_TEST_DIR` はあるが、テストファイルが 1 つも無い | 終了コード 1 |
| N-10 | ランナーの終了後 | ランナーが作った記録のファイルが残っていない |
| N-11 | `test_skip` を呼ぶ別のファイルを、`env -u TEST_SKIP_LOG` を付けて起動するファイル | 起動された側のスキップが、集計に入らない |
| N-12 | 入れ子のランナーを起動し、その中で `test_skip` を呼ぶ。親の側でも別の `test_skip` を呼ぶ | 親の集計には親のスキップだけが出る。親が作った記録のファイルは、入れ子のランナーの終了後も残っている |
| N-13 | `DOTFILES_TEST_DEPTH=2` でランナーを起動 | 終了コード 1。テストファイルは実行されない（目印で確かめる） |
| N-14 | `TEST_SKIP_LOG` を書き込めないパスにして、`test_skip` を呼ぶファイルを単独で実行 | 終了コード 1 |
| N-15 | `test_skip` のあとに記録を削除し、もう一度 `test_skip` を呼ぶファイル（PR-A のレビューで追加） | 終了コード 1。理由が表示される。記録のファイルが作り直されない |
| N-16 | `GIT_*`、`CDPATH`、`ZDOTDIR` を設定して、ランナーとテストを起動する。`DOTPATH` なしで、ランナーを相対パスで起動する | テストに渡らない。別の場所を `DOTPATH` にしない |
| N-17 | 成功するファイルが 6 つと、失敗するファイルが 1 つ。2 つは、数秒待つ | それぞれの結果の行に秒数が出る。集計に、時間のかかった 5 件が、長い順に並ぶ |

`runner_test.sh` は、入れ子のランナーに `DOTFILES_TEST_DIR` を必ず渡す。
渡さずに起動すると、ランナーが `runner_test.sh` 自身を実行して繰り返すためである。
渡し忘れた場合も、3.3 節の 1 の深さの確認によって 2 段目で止まる。

### 4.2 ShellCheck の判定のテスト

新しいファイル `etc/test/shellcheck_judge_test.sh` で、`shellcheck_judge` を直接呼ぶ。
`shellcheck_test.sh` を再実行しない。
対象のスクリプトは一時ディレクトリに作り、リポジトリには置かない。
`test_require shellcheck` を前提とする。

| ID | 対象のスクリプト | 期待 |
|---|---|---|
| C-01 | 指摘の無いスクリプト | `ok` |
| C-02 | warning 水準の指摘だけがあるスクリプト（例：使われない変数、SC2034） | `warning` |
| C-03 | error 水準の指摘だけがあるスクリプト（例：`echo $@`、SC2068） | `error` |
| C-04 | 両方の指摘があるスクリプト（`unused=1` と `echo $@`） | `error`（T-4 の再発防止） |
| C-05 | 存在しないファイル | `abnormal` |

### 4.3 隔離のテスト

| ID | 内容 | 期待 |
|---|---|---|
| X-05 | 目印を置いた一時ディレクトリを `MAKEFLAGS='HOME=<そのディレクトリ>'` に指定して、`doctor_test.sh` を単独で実行する（`env -u TEST_SKIP_LOG` を付ける） | 終了コード 0。指定したディレクトリの `find` による一覧と目印の内容が変わっていない。リポジトリの `git status --porcelain` の出力が変わっていない |

X-05 は `deploy_test.sh` に置く。
`doctor_test.sh` に置くと、自分自身を再実行する形になるためである。

X-03 と X-05 の「リポジトリが変わらない」は、`deploy_test.sh` の `remember_repo` と `repo_is_unchanged` で確かめる。

- `.git` と `git` があるときは、直下の一覧と `git status --porcelain` を比べる。`git status` が失敗したら、前後が同じでも、その検査を失敗にする。
  この比べ方では、`git status --porcelain` の出力が変わらない変化は分からない。無視対象のファイルの変化（直下での追加と削除を除く）、既に変更されている追跡ファイルのさらなる内容の変更、既にある未追跡のファイルの内容の変更である。
- `.git` か `git` が無いとき（`make test-container` の中など）は、すべてのファイルの種類、モード、リンク先、内容を比べる。`find`、`ls`、`readlink`、`cksum` だけを使い、`jq` と `python3` は使わない。読めないファイルがあれば、失敗にする。時刻と所有者は比べない。

これらの部品が変化と失敗を見落とさないことは、同じファイルの T-13 のテスト（`unit37`）で確かめる。時間がかかるので、入れ子の実行では行わない。

### 4.4 共通の静的テスト

`init_static_test.sh` 自体のテストは作らない。
移す前の unit と同じ検査を行っていることを、差分のレビューで確かめる。

---

## 5. PR の分割

| PR | 内容 | 解消する課題 |
|---|---|---|
| PR-A | `test_lib.sh`、ランナー、既存のスキップの置き換え、`shellcheck_lib.sh` と判定、make の呼び出し、`runner_test.sh`、`shellcheck_judge_test.sh`、X-05 | T-2、T-3、T-4、T-8、T-10 |
| PR-B | OS 別テストの整理、`init_static_test.sh`、`init_workspace_test.sh` の一時ディレクトリ | T-5、T-6、T-11 |

PR-B は PR-A の `test_lib.sh` を使うため、PR-A のマージ後に作る。

---

## 6. 有効にした検査が既存の問題を見つけた場合

この変更は、これまで実行されていなかった検査を有効にする。
1.1 節のとおり、Linux では既存コードの問題は見つかっていないが、macOS の CI で初めて失敗する可能性は残る。

| 状況 | 対応 |
|---|---|
| 原因がテスト側にある（テストが古い、前提が変わった） | この PR でテストを直す。PR の説明に内容を書く |
| 原因が `etc/test/` 以外の既存コードにあり、修正の前後で期待する動作が変わらないことを、テストか実行結果で確かめられる | この PR で直してよい。1 件ごとに独立したコミットにし、PR の説明に、修正の内容と確かめた方法を書く |
| 上に当たらない（動作の変更を伴う、確かめる手段が無い、修正が大きい） | 修正せずに報告し、判断を待つ。その検査を一時的に無効にして先へ進めない |

修正が数行であることは、条件にしない。
引用符を足すだけでも動作が変わる場合があるためである。

どの場合も、検査を有効にした最初の実行結果（実行した数、失敗した数、失敗の内容）を PR の説明に記録する。

---

## 7. 挙動の変更

| 対象 | 変更前 | 変更後 |
|---|---|---|
| `make test` | 実行権限の無いテストファイルを飛ばす | すべての `*_test.sh` を実行する |
| `make test` の集計 | テストファイル数と、関数定義の数 | 実行したファイルと失敗したファイルの数、スキップした検査の一覧 |
| `make test`（`CI=true`） | ShellCheck、zsh、python3 が無くても成功 | 失敗 |
| `make test` | テストファイルが 1 つも無くても成功 | 失敗 |
| `make HOME=<パス> test` | `doctor_test.sh` が指定先とリポジトリの中にリンクを作る | 作らない |
| ShellCheck の判定 | 出力に `warning` があれば、error があっても成功 | error 水準の指摘、または ShellCheck の異常終了があれば失敗 |
| OS 別テスト（PR-B） | 実行中のマシンのツールやディレクトリを調べる | 調べない。リポジトリの静的検査は全 OS で実行する |
| PowerShell の構文検査（PR-B） | Windows でだけ実行（実質的に未実行） | `pwsh` がある環境すべてで実行。CI の Linux では必須 |

---

## 8. 受け入れ条件

**PR-A**

1. `make test` が ubuntu-latest と macos-latest の CI で成功する。
2. CI のログで、`ob_test.sh` が実行されている。
3. CI のログの集計に出るスキップが、PR の説明に OS ごとに列挙したものと一致する。想定していないスキップと、重複したスキップが無い。
4. `CI=true` で `shellcheck` を `PATH` から外すと、実際の `shellcheck_test.sh` が失敗する。`CI` が未設定なら、終了コード 0 でスキップとして記録される。この 2 つを 1 度ずつ確かめ、結果を PR の説明に書く。
5. N-01 から N-14、C-01 から C-05、X-05 が、両 OS の CI で実行されて成功する。
6. `make test` の実行後、作業ツリーに変更が無い。
7. macOS での `ob_test.sh` の結果と、error 水準の ShellCheck の指摘の有無が、PR の説明に記録されている。
8. `README.md` のテストの節と `docs/design/00-roadmap.md`（T-2、T-3、T-4、T-8 を解消済みに、T-10 を追加して解消済みに）が更新されている。

**PR-B**

9. `make test` が両 OS の CI で成功する。
10. `etc/test/` の中に、`brew`、`apt-get`、`dnf`、`pacman`、`winget`、`gsettings` を実行する検査が残っていない（スタブを使うテストを除く）。
11. PowerShell の構文検査が、ubuntu-latest の CI で実行されて成功する。macos-latest で実行されたかどうかと、ランナーに `pwsh` が入っているかどうかが、PR の説明に書かれている。
12. `etc/test/` の中に、リポジトリのファイルの実行権限や内容を変更する処理が無い。
13. `etc/test/` の中に、`mktemp` を使わずに決めた名前の一時ディレクトリを作って削除する処理が無い。
14. `README.md`、`STRUCTURE.md`、`docs/design/00-roadmap.md`（T-5、T-6 を解消済みに、T-11 を追加して解消済みに、判断事項 1 を確定に）が更新されている。

---

## 9. 判断事項

### 9.1 Windows 用テストのうち、マシンを調べる unit の削除（決定済み）

3.7 節は、Windows のツール、ディレクトリ、レジストリを調べる unit を削除する。
利用者は 2026-12-25 に、この削除を承認した。
これにより、`00-roadmap.md` の判断事項 1（Windows ネイティブのサポート水準）は、推奨案の「ベストエフォート」で確定する。
WSL は Linux として扱い、Windows ネイティブ向けの診断は作らない。
PowerShell スクリプトの構文検査と静的検査は残す。

---

## 10. レビュー指摘への対応

| 指摘 | 対応 |
|---|---|
| P1-1 `test_require ... \|\| return` がスキップを失敗に変える | 採用。`\|\| return 0` に統一し、理由を書いた。既存のテストと同じ構造での確認を N-06、N-07 にした（3.1 節、4.1 節） |
| P1-2 全体を飛ばしたファイルが成功に数えられる | 採用（B 案）。成功したファイルの数を表示しない（3.3 節） |
| P1-3 入れ子の実行でスキップが重複して記録される | 採用。再実行は `env -u TEST_SKIP_LOG` で切り離し、入れ子のランナーは自分の記録を作る。N-11、N-12 を追加した（3.4 節） |
| P2-1 X-02 の `make list-links` は置き換えの対象外 | 採用（3.6 節） |
| P2-2 テストが 0 件のときの成功を防ぐ | 採用。変数名を `DOTFILES_TEST_DIR` にした（3.3 節、N-09a から N-09c） |
| P2-3 スキップの記録の異常時の仕様 | 採用（3.1 節、3.3 節、N-14） |
| P2-4 PowerShell を CI で必須にする方針の統一 | 採用。CI の Linux で必須、macOS と手元では無ければスキップ（3.7 節、条件 11） |
| P2-5 OS 別テストと既存のスキップの仕分け | 採用。doctor が引き継がない診断を明記し、`init_workspace_test.sh` の静的な unit の移動と一時ディレクトリの修正（T-11）、`skills_image_test.sh` と `mosh_test.sh` を加えた（3.2 節、3.7 節） |
| P3-1 ShellCheck の実行回数と異常終了 | 採用。指摘があったファイルだけ再実行し、終了コード 2 以上を `abnormal` として失敗にする（3.5 節） |
| P3-2 再帰の防止 | 採用。深さを export してテストを集める前に確かめる。N-13 を追加した。判定を関数に分け、テストは別のファイルから呼ぶ（3.3 節、3.5 節、4.2 節） |
| P3-3 既存の問題を同じ PR で直す条件 | 採用。行数ではなく、動作が変わらないことを確かめられるかを条件にした（6 章） |
| 1.1 節の未確認事項 | レビュー担当の実行結果を記録した（1.1 節） |
