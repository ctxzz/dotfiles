# Phase 2a 設計：Claude Code の hook と権限設定

| 項目 | 内容 |
|---|---|
| 版 | 第 8 版（PR #77 のコードレビューを反映） |
| 基準 | `master` @ `9bd7025`（PR #74 マージ後） |
| 位置づけ | `00-roadmap.md` の Phase 2a。課題 S-1、S-2、S-5 を解消する。調査で見つかった S-6、S-7、S-8 を加える |
| 状態 | PR-5 と PR-6 は実装が完了し、利用者の Mac で動作を確かめた。実機確認で見つかった問題は PR-7 で対応する。9 章の 2 は一部が未回答 |
| 規模 | PR 3 本。PR-5 は hook、PR-6 は権限設定と文書、PR-7 は実機確認で見つかった問題の修正（`00-roadmap.md` の PR 分割案にある PR-7 とは別） |

Claude Code の仕様は、2026-12-26 と 12-27 に公式ドキュメント（`code.claude.com/docs/en/` の `permissions`、`permission-modes`、`sandboxing`、`sandbox-setup`、`sandbox-reference`、`hooks`、`settings-reference`）で確認した。
`hooks` のページだけは、取得できたのが 2026-10-27 時点の保存版だった。
Claude Code 本体での権限の判定は、利用者が v2.1.358 の auto モードで一部を確かめた（9 章、10 章）。設計担当と Codex は確かめていない。
Bash、zsh、Git、jq の挙動は、一時環境で確かめた。
第 1 版からの変更は 11 章にまとめた。

---

## 1. 問題

対象は `claude/settings.json` である。
このファイルは `make deploy` で `~/.claude/settings.json` にリンクされるので、利用者のすべてのプロジェクトに効く。
dotfiles リポジトリの中だけの設定ではない。

### 1.1 hook がファイル名をコマンドとして実行する（S-1）

`PostToolUse` の hook は 3 つあり、どれも同じ形をしている。

```
jq -r '.tool_input.file_path | select(...)' | grep . | xargs -I {} sh -c 'bash -n {} 2>&1 || true'
```

`xargs -I {}` は、パスを `sh -c` に渡す文字列の中へ埋め込む。
そのため、パスに含まれる空白や記号がシェルの構文として解釈される。

現在のコマンドを一時ディレクトリで再現して確かめた。

| ファイル名 | 結果 |
|---|---|
| `my dir/b.sh` | `bash: …/my: No such file or directory`。検査されない |
| `x$(touch MARKER).sh` | `MARKER` が作られた |
| `y;touch MARKER2;.sh` | `MARKER2` が作られた |

hook は sandbox の外で、利用者と同じ権限で動く（`sandboxing` の「Tools and programs that run outside the sandbox」）。
したがって、Claude が細工された名前のファイルを 1 つ書くだけで、sandbox にも権限規則にも止められないコマンドが実行される。
ファイル名は、リポジトリの内容や issue の文面に誘導されて決まることがある。

### 1.2 hook の結果が Claude に届いていない（S-7）

3 つの hook はすべて `|| true` で終わるので、終了コードは常に 0 になる。
`hooks` のページによれば、`PostToolUse` の hook が 0 で終わったとき、通常のテキストの標準出力はデバッグログに入り、標準エラーは Claude に見えない。
結果を Claude に届ける方法は 2 つある。
終了コード 2 で標準エラーに書く方法と、終了コード 0 で `hookSpecificOutput.additionalContext` を含む JSON を標準出力に書く方法である。
現在の hook はどちらも行っていない。

つまり現在の hook は、ShellCheck や `bash -n` が問題を見つけても、Claude に何も伝えていない。
再現でも、構文エラーのあるファイルに対して終了コードは 0 だった。

細かい不具合がほかに 2 つある。

- `.zsh` のファイルにも ShellCheck を実行している。ShellCheck は zsh に対応していないので、意味のあるメッセージは出ない。
- `jq` が無い環境では、hook が何もせずに終わる。

### 1.3 許可の規則が広い（S-2、S-5）

権限規則は deny、ask、allow の順に評価され、最初に一致した規則で結果が決まる（`permissions`）。
`*` は空白を含む任意の文字列に一致する。

| allow の規則 | 確認なしで実行できるもの |
|---|---|
| `Bash(make *)` | `make uninstall`、`make install`、`make upgrade`、`make macos-defaults`。ほかのプロジェクトの任意の `make` ターゲット |
| `Bash(git *)` | `git reset --hard`、`git clean -fdx`、`git checkout -- .`、`git branch -D`、`git config`。`git -c core.fsmonitor=<プログラム> …` のように、git にプログラムを実行させる形。`git push` だけは ask に入っている |
| `Bash(source *)` | 任意のファイルの実行 |
| `Bash(bash etc/*)`、`Bash(bash $DOTPATH/etc/*)` | `bash etc/init/init.sh`（`make init` と同じ）。`bash etc/../任意のパス` にも一致する。ほかのプロジェクトの `etc/` 以下のスクリプト |
| `Bash(bash -n *)`、`Bash(zsh -n *)` | 任意のコマンド。`-n` は後ろの `+n` で解除できる。`bash -n +n -c '…'` が実際に実行されることを、Bash 3.2.57、Bash 5 系、zsh で確かめた（Codex と設計担当） |
| `Bash(brew *)` | `brew install`、`brew uninstall`、`brew upgrade` |
| `Bash(mv *)`、`Bash(ln *)` | ファイルの移動と上書き |

`Bash(find *)` は、第 1 版で `find … -delete` と `find … -exec` を許すと書いたが、誤りだった。
`permissions` によれば、`Bash(find *)` のような前方一致の規則は、コマンドを実行する、削除する、書き込む動作（`-exec`、`-delete`、`-fprint` など）を含む `find` を自動では承認しない。
作業ディレクトリの中の読み取りだけの `find` は、規則が無くても許可される。
したがってこの規則は、危険ではないが、ほぼ不要である。

sandbox が有効なら、これらのコマンドの書き込み先は作業ディレクトリと一時ディレクトリに限られる。
それでも、作業ディレクトリの中は守られない。
dotfiles リポジトリで Claude Code を起動しているとき、`make uninstall` はリポジトリ自体を削除でき、`git clean -fdx` は追跡していないファイルを消せる。

sandbox が起動できなかったときも、コマンドは実行され、sandbox による OS レベルの制限が適用されない（`sandbox-setup` の「Require a working sandbox」）。
Linux では bubblewrap と socat が必要だが、`etc/init/linux/10_install.sh` はどちらも導入しない。
この場合、上の規則がそのまま利用者の権限で通る。

### 1.4 ファイルの編集が作業ディレクトリの外でも確認なしになる（S-8）

allow には、括弧のない `Write` と `Edit` がある。
`permissions` の「Allow a file tool outside the working directories」によれば、括弧のないツール名は、作業ディレクトリの外のパスも事前に許可する。
`Write` と `Edit` は Claude Code 自身が実行するので、sandbox の制限を受けない。

その結果、Claude は `~/Library/LaunchAgents/` や `~/.local/bin/` のような場所にも、確認なしでファイルを書ける。
例外は保護されたパス（`.git`、`.claude`、`.zshrc` など）と、deny に一致するパスである。

また、deny にある `Write(.env*)`、`Write(id_rsa*)`、`Write(id_ed25519*)` は効いていない。
`permissions` によれば、パスを指定した `Write(...)` の規則は受け付けられるが照合には使われず、`Edit(...)` と書く必要がある。
ただし同じパスに `Read(...)` の deny があり、`Read` の deny は Edit と Write も止めるので、現在これらのファイルが書き換えられる状態にはなっていない（Write については v2.1.228 以降。利用者は v2.1.332）。

### 1.5 hook のスクリプトの実体がリポジトリの中に置かれる（S-6）

第 1 版は、`claude/settings.json` が保護されたパスに当たらないと書いたが、誤りだった。
`permission-modes` の保護されたパスの説明と CHANGELOG の v2.1.290 によれば、利用者の設定ファイルがリンクのとき、そのリンク先も保護の対象になる（Codex の指摘）。
利用者の v2.1.332 はこの修正を含むので、`claude/settings.json` の編集では確認が出る。

残る問題は、PR-5 で置く hook のスクリプトである。
`~/.claude/hooks/check-shell.sh` は保護されたディレクトリの中にあるが、その実体は `claude/hooks/check-shell.sh` で、リポジトリの作業ディレクトリの中にある。
リンク先まで保護されるのは設定ファイルの場合であり、hook のスクリプトについての記述は見つからなかった。
dotfiles リポジトリで作業している Claude がこのスクリプトを書き換えると、次の編集から、sandbox の外でその内容が実行される。

### 1.6 変更しないもの

次の設定は、ドキュメントと照らして問題が無かった。

- `sandbox.enabled: true` と `sandbox.allowUnsandboxedCommands: false`。後者は、失敗したコマンドを sandbox の外でやり直すことを禁じる。
- `sandbox.autoAllowBashIfSandboxed` を設定していないこと。既定値は v2.1.324 以降 `false` で、sandbox の中のコマンドにも権限規則による確認が行われる。
- `ask` の `Bash(git push *)`。ask は allow より先に評価され、どのモードでも自動では承認されない。
- `sandbox.filesystem.denyRead` と `Read(...)` の deny の二重定義。利用者の v2.1.332 は、`~/.ssh` などを既定で隠す機能（v2.1.341 以降）の前の版なので、`denyRead` が実際に働いている。
- `sandbox.network.allowedDomains`。`github.com` のような広いホストは、読んだ内容の送り先になりうるとドキュメントが警告している。git の取得に必要なので残し、文書に危険を書く。
- `Stop` の hook。入力を使わない固定のコマンドである。

`"alwaysThinkingEnabled": true` は、ドキュメントによれば何の効果も無い。
害も無いので、今回は触らない。

---

## 2. 目的とスコープ

### 2.1 目的

1. hook が、ファイル名をシェルの構文として解釈しない。
2. hook が見つけた問題が、Claude に伝わる。
3. 確認なしで実行できる範囲を狭める。明示的に許可した操作に残る危険は、文書に書く。
4. sandbox、権限規則、hook がそれぞれ何を守っているかを、文書で説明する。

第 1 版は 3 を「任意のコードの実行が確認なしで通らない」と書いていた。
これは保証できない。
`make test` を完全一致で許可しても、実行される内容はそのプロジェクトの Makefile が決める。

### 2.2 スコープ

- `claude/settings.json` の `hooks` と `permissions`
- `claude/hooks/check-shell.sh`（新設）
- `Makefile` の `deploy`、`clean`、`list-links` と、`etc/lib/link.sh`（hook のスクリプトをリンクする）
- `etc/doctor/checks/80_claude.sh`（Linux の sandbox に必要なコマンドの検査）と `etc/doctor/checks/20_dotfiles.sh`（`~/.claude/hooks` の状態の検査）
- テストと文書

### 2.3 スコープ外

- `sandbox` の各キーの値。変更しない。
- skill の内容（画像の skill の実行の手順を除く。6.8 節）。
- T-9（doctor の CLD-02 の誤報）。ロードマップのとおり後で扱う。
- 権限規則による完全な防御。`permissions` は、Bash の規則が「その実行ファイルを囲む境界ではない」と明記している。`sh -c '…'` や絶対パスでの実行は deny や ask に一致しない。
- `sandbox.filesystem.ask`。v2.1.354 で追加されたキーで、利用者の v2.1.332 では使えない。将来の候補とする。

---

## 3. 設計

### 3.1 hook のスクリプト

3 つの hook を、1 つのスクリプト `claude/hooks/check-shell.sh` にまとめる。
`settings.json` の `PostToolUse` は、次の内容に置き換える。
コマンドは hook の入力に依存しない固定の文字列である。

```json
"PostToolUse": [
  {
    "matcher": "Write|Edit",
    "hooks": [
      { "type": "command", "command": "d=\"$HOME/.claude\"; s=\"$d/hooks/check-shell.sh\"; r=\"$(readlink \"$d/settings.json\")\" || r=\"\"; case \"$r\" in /*) ;; *) echo \"check-shell.sh を実行しません。$d/settings.json のリンクを確認し、make deploy を実行してください\" >&2; exit 1 ;; esac; if [ ! -L \"$d/hooks\" ] && [ \"$s\" -ef \"${r%/*}/hooks/check-shell.sh\" ]; then bash \"$s\"; else echo \"check-shell.sh を実行しません。$d/hooks を確認し、make deploy を実行してください\" >&2; exit 1; fi", "timeout": 30 }
    ]
  }
]
```

コマンドは、次の 3 つを満たすときだけスクリプトを実行する。

- `~/.claude/settings.json` が、絶対パスのリンクである。
- `~/.claude/hooks` がリンクではない。
- `~/.claude/hooks/check-shell.sh` の実体が、`~/.claude/settings.json` のリンク元と同じリポジトリの `claude/hooks/check-shell.sh` である。

`make deploy` は、`~/.claude/hooks` がリンクのときに hook の配置を飛ばすが、`settings.json` は配置する（3.2 節）。
確かめずに実行すると、リンク先にある同名の別のスクリプトが、sandbox の外で実行される。
3 つ目の条件は、`check-shell.sh` が別のファイルへのリンクや、別の実ファイルの場合も防ぐ。
1 つ目の条件は、3 つ目の比較の相手を正しく決めるためにある。
`readlink` はリンクに記録された文字列を返すので、相対リンクだと、リンクの場所ではなく、hook の実行時の作業ディレクトリから解決される。
`make deploy` が作るのは絶対パスのリンクである。
満たさないときは、何も実行せず、理由を標準エラーに書いて 1 で終わる。

スクリプトの動作は次のとおりとする。

1. `jq` が無ければ、何も出さずに 0 で終わる。
2. 標準入力を `jq` で検証し、パスを取り出す。次のどれかに当たれば、何も出さずに 0 で終わる。
   - JSON として読めない。
   - JSON の値が 1 つではない（空、または 2 つ以上）。
   - 最上位がオブジェクトではない。
   - `.tool_input.file_path` が文字列ではない、または空文字列である。
   - パスに NUL、改行、復帰が含まれる。
3. 取り出したパスが通常のファイルでなければ、0 で終わる。
4. パスの末尾で対象を決める。
   - `.sh`、`.bash`：`bash -n -- "$path"` と、`shellcheck --severity=warning -- "$path"`
   - `.zsh`：`zsh -n -- "$path"`
   - それ以外：0 で終わる
5. `shellcheck` や `zsh` が無いときは、その検査だけを飛ばす。
6. どの検査も成功したら、何も出さずに 0 で終わる。
7. 1 つでも失敗したら、ファイルのパスと各検査の出力を標準エラーに書き、2 で終わる。標準出力には何も書かない。

2 の検証は、シェルに値を渡す前に `jq` の中で行う。
Bash のコマンド置換は末尾の改行を取り除くので、シェルに渡したあとでは、改行で終わるパスを見分けられない。

`jq` のフィルタは次の形とする（`jq -rs` で、標準入力のすべての値を配列として読む）。

```
if length == 1 and (.[0] | type) == "object" then .[0].tool_input.file_path? else empty end
| select(type == "string" and length > 0)
| select(explode | all(. != 0 and . != 10 and . != 13))
```

jq 1.7 で、15 種類の入力（正しいパス、途中や末尾に改行のあるパス、NUL、復帰、空文字列、配列、数値、`tool_input` が文字列、`{}`、`[]`、文字列だけ、JSON が 2 つ、壊れた JSON、空の入力）を与えて確かめた。
パスが出力されたのは、正しいパスの 1 件だけだった。

パスは常に変数として引用符の中で渡し、文字列に埋め込まない。
`bash` 3.2 で動くように書く。

2 の検証を入れる前の試作を一時ディレクトリで動かし、次を確かめた（この環境には ShellCheck と zsh が無いので、`bash -n` の経路だけである）。

| 入力 | 結果 |
|---|---|
| 空白を含むパスの正しいスクリプト | 終了コード 0、出力なし |
| 空白を含むパスの構文エラー | 終了コード 2、標準エラーにパスとエラー |
| `x$(touch MARKER).sh`、`y;touch MARKER2;.sh`（実在、構文エラー） | 終了コード 2、`MARKER` は作られない |
| `-n.sh`、引用符を含む名前 | 正しく検査される |
| 対象外の拡張子、存在しないパス、壊れた JSON、空の入力 | 終了コード 0、出力なし |

ShellCheck の重大度は `warning` 以上とする（6.5 節）。

`~/.claude/hooks/check-shell.sh` が無いときも、上の条件を満たさないので 1 で終わる。
Claude Code は 0 でも 2 でもない終了コードを「止めないエラー」として扱い、編集は続く。
欠けていれば doctor の DOT-03 が報告する。

### 3.2 hook のスクリプトの配置

`Makefile` に `CLAUDE_HOOKS := claude/hooks/check-shell.sh` を加え、`deploy`、`clean`、`list-links` で共用する。
ワイルドカードは使わない。
追跡していないファイルの名前がレシピに展開され、空白で分割されたり、シェルの構文として実行されたりするからである。
スクリプトを追加するときは、この一覧にも書く。
追跡しているスクリプトとの食い違いは、`deploy_test.sh` が検出する。
一覧にあるのにスクリプトが無ければ、リンクを張らずに名前をエラーとして出し、残りを済ませてから `make deploy` を失敗にする（PR #79 で追加。それまでは壊れたリンクを張り、成功していた）。
`list-links` は、スクリプトごとに `file` の行を出す。
これで doctor の DOT-03 は、仕組みを変えずに新しいリンクを扱える。

`deploy` と `clean` は、`~/.claude` の状態（既存の `claude_unsafe`）に加えて、`~/.claude/hooks` の状態を確かめる。

| `~/.claude/hooks` の状態 | `deploy` | `clean` |
|---|---|---|
| 無い | ディレクトリを作り、リンクを張る | 何もしない |
| 実ディレクトリ | リンクを張る | このリポジトリを指すリンクだけを消す |
| リンク（リンク先がディレクトリでも、壊れていても） | 警告を出し、hook のリンクを張らない | 警告を出し、何も消さない |
| それ以外（通常のファイルなど） | 同上 | 同上 |

リンクの場合に何もしないのは、`~/.claude/hooks` がリポジトリの `claude/hooks` を指していると、`~/.claude/hooks/check-shell.sh` が追跡しているファイルそのものになるからである。
このとき `link` は、追跡しているファイルを `.bak.<時刻>` に移し、自分自身を指すリンクを作る（Codex の指摘）。
リンク先がリポジトリの外でも、利用者が別の仕組みで管理しているディレクトリなので、書き込まない。

状態の判定は `etc/lib/link.sh` に関数として置き、`link_test.sh` で確かめる。
実ディレクトリの場合の配置には、`CLAUDE_FILES` と同じ `link` を使う（同じ場所の実ファイルは `.bak.<時刻>` に退避される）。
hook の配置を飛ばしても、`CLAUDE_FILES` と skill の配置は続ける。

Claude 関連のリンクは 1 つのシェルで扱うので、途中の失敗が後続の成功で隠れないようにする。
リンクの作成や削除に失敗したら、残りを済ませてから、`make` の失敗として終わる。
`link` は、既存の実ファイルを退避できなければ、そのファイルに触れずに失敗を返す。

skill の配置は、`~/.claude/skills/<名前>` が実体として存在するときに飛ばす作りなので、同じ問題は起きない。
今回は、失敗を伝えることのほかは変更しない。

ディレクトリごとリンクしないのは、`~/.claude/hooks/` に利用者がほかのスクリプトを置いている場合に、それを隠さないためである。

### 3.3 権限規則

方針は 3 つである。

- allow は、引数が何であっても害の小さいコマンドか、完全一致の規則に限る。
- 取り消せない操作は ask に書く。ask は、あとで `settings.local.json` に広い allow が入っても先に評価される。ただし ask は文字列の照合なので、オプションの順序を変えた形はすり抜ける。防御の中心は allow を狭めることである。
- deny は減らさない。

#### allow

変更後の allow は、次の 29 件とする。
第 6 版までは、画像の skill の `op run` の規則 2 件を含む 31 件だった。
テスト（ST-02）は、この一覧との完全一致を確かめる。

```
Agent
Bash(brew info *)
Bash(brew list *)
Bash(brew outdated *)
Bash(cat *)
Bash(cd *)
Bash(diff *)
Bash(echo *)
Bash(git add *)
Bash(git commit *)
Bash(git fetch)
Bash(git fetch --prune)
Bash(git fetch origin)
Bash(grep *)
Bash(ls *)
Bash(make doctor)
Bash(make help)
Bash(make list-links)
Bash(make test)
Bash(mkdir *)
Bash(readlink *)
Bash(shellcheck *)
Bash(test *)
Bash(which *)
Glob
Grep
Read
Skill
WebSearch
```

現在の規則からの変更は次のとおりである。

| 現在の規則 | 扱い | 理由 |
|---|---|---|
| `Bash(make *)` | 完全一致の 4 件に置き換える | `make test uninstall` のような形に一致しない。ほかのターゲットは確認が出る |
| `Bash(git *)` | `git add *`、`git commit *` と、完全一致の `git fetch` 3 件に置き換える | 下の「git の規則」 |
| `Bash(source *)` | 削除 | 任意のファイルを実行する |
| `Bash(bash etc/*)`、`Bash(bash $DOTPATH/etc/*)` | 削除 | 同上。テストは `make test` で実行できる |
| `Bash(bash -n *)`、`Bash(zsh -n *)` | 削除 | `+n` で解除でき、任意のコマンドを実行できる（1.3 節）。構文の検査は hook が行う |
| `Bash(brew *)` | `brew info *`、`brew list *`、`brew outdated *` に置き換える | 導入、削除、更新は確認が出る |
| `Bash(find *)` | 削除 | 不要である（1.3 節） |
| `Bash(mv *)`、`Bash(ln *)` | 削除 | 確認が出る |
| `Write`、`Edit` | 削除 | 1.4 節。セッションで最初の編集のときに確認が出る |
| `Bash(op run … python3 $HOME/.claude/skills/*)` | PR-6 でスクリプトごとの 2 件に置き換え、PR-7 で削除 | sandbox が有効な実機の確認では失敗し、使われる場面が無い（下記） |
| そのほか | 残す | 読み取りか、作業ディレクトリの中でのディレクトリ作成である |

`op run` の規則を外したのは、現在の設定で sandbox が有効な場合、実機の確認（v2.1.358）では、`op` が `~/.config/op` を読み取れず、コマンドが失敗したからである。
`~/.config/op` は `denyRead` に入っている。
`allowUnsandboxedCommands` が `false` なので、sandbox の外でのやり直しもできない。
画像の skill のコマンドは、利用者が自分で実行する（6.8 節）。
allow から外しても、実行が禁止されるわけではない。Claude に実行させないことは、`SKILL.md` の指示による。

`SKILL.md` のコマンド例は、利用者がそのまま貼り付けて実行できるよう、途中で折り返さない 1 行に書く（ST-07 で確かめる）。
`python3` には `-I`（isolated mode）を付ける。
Python は通常、スクリプトと同じディレクトリをモジュールの探索先に加える。
スクリプト自体の編集は ask で確認していても、同じディレクトリに `argparse.py` のようなファイルが置かれると、API キーを渡された状態で読み込まれる。
一時ディレクトリの写しで、`-I` が無いと置いた `argparse.py` が実行され、`-I` を付けると実行されないことを確かめた。
2 つのスクリプトは標準ライブラリだけを使うので、`-I` を付けても動作は変わらない（`--help` の出力が同じであることを確かめた）。

#### git の規則

第 1 版は `git switch *`、`git mv *`、`git fetch *` も許可していた。
次の理由で外す。

- `git switch *`：`git switch --quiet --discard-changes <ブランチ>` のようにオプションの順序を変えると、ask に並べた形をすり抜けて、作業中の変更を破棄できる（Codex が一時リポジトリで確認。設計担当も再現した）。
- `git mv *`：`-f` で移動先のファイルを上書きできる。使う頻度が低いので、確認が出てよい。
- `git fetch *`：`--upload-pack=<コマンド>` で任意のコマンドを実行できる。一時リポジトリで `git fetch --upload-pack='touch UP_MARKER; git-upload-pack' .` を実行し、`UP_MARKER` が作られることを確かめた。引数のない形と、よく使う 2 つの形だけを完全一致で許可する。

残した規則の危険は次のとおりで、許容する。

- `git commit *`：`--amend` で直前のコミットを書き換えられる。reflog から戻せる。`--no-verify` で `pre-commit` と `commit-msg` の検査を省略できる。
- `git add *`：`-f` で、無視の対象になっているファイルもステージできる。
- `git add *`、`git commit *`：そのリポジトリの hook やフィルタが動く。

ブランチの切り替え、`pull`、`merge`、`rebase`、`stash`、`restore`、`checkout`、`branch -d` は確認が出る。
`git status`、`git diff`、`git log` などの読み取りは、Claude Code が規則なしで許可する。

#### 許可した規則に残る危険

文書（3.5 節）に次を書く。

- `make doctor`、`make help`、`make list-links`、`make test`：実行される内容は、そのプロジェクトの Makefile が決める。信頼できないリポジトリで Claude Code を起動すれば、これらの名前のターゲットが確認なしで実行される。
- `brew info *` など：Homebrew と tap のコードが動く。
- `git` の規則：上のとおり。

#### ask

`Bash(git push *)` に、次の 8 件を加える。
あわせて 9 件になる。

```
Bash(git clean *)
Bash(git reset --hard *)
Bash(make install *)
Bash(make uninstall *)
Edit(**/claude/hooks/**)
Edit(**/claude/settings.json)
Edit(**/claude/skills/gen-image/gen_image.py)
Edit(**/claude/skills/review-image/describe_image.py)
```

`git` と `make` の 4 件は、allow を狭めたあとは規則が無くても確認が出る。
ask に書くのは、リポジトリごとの `settings.local.json` に広い規則が保存されても、よくある形では確認を残すためである。
オプションの順序を変えた形や `git -C <dir> …` には一致しない。

`Edit(...)` の 4 件は S-6 への対処である。
`gen_image.py` と `describe_image.py` は、利用者が「!」やターミナルで、API キーを渡して sandbox の外で実行する。
この 2 つの実体もリポジトリの作業ディレクトリの中にあるので、書き換えを確認なしで通すと、キーの持ち出しや任意の処理の実行につながる（PR #75 のレビューでの Codex の指摘）。
`**/` を付けるのは、`permissions` によれば、`claude/settings.json` や `claude/hooks/**` のような形は、ask でも現在のディレクトリを起点とした位置にしか一致しないからである（第 1 版の「どの深さにも一致する」は誤りだった。どの深さにも一致するのは、`src/**` のようにディレクトリが 1 つだけの形と、ファイル名だけの形である）。
`**/` を付けても、一致するのは現在のディレクトリの下だけで、その外にある対象は守れない。

`Edit(**/claude/settings.json)` は、保護されたパスの仕組み（1.5 節）と重なる。
多層の防御として残す。
auto モードでは、保護されたパスへの書き込みは、原則として確認ではなく分類器の判断に回る。
ただし、リンクになっている設定ファイルのリンク先は例外で、auto モードでも確認が出ることがある（`permission-modes` の「Protected paths」）。
このため、`claude/settings.json` について確認を出す仕組みは、この規則だけではない。
ask に一致するツールは、どのモードでも自動では承認されない。
Manual モードと auto モードでは確認が出て、`dontAsk` モードでは確認を出さずに拒否する。

この 4 件が止めるのは Edit と Write のツールである。
Bash のリダイレクトについて、ドキュメントが適用を明記しているのは `Edit` の allow と deny だけで、ask が効くことは保証されていない（10 章）。

#### deny

`Write(.env*)`、`Write(id_rsa*)`、`Write(id_ed25519*)` を、`Edit(.env*)`、`Edit(id_rsa*)`、`Edit(id_ed25519*)` に書き換える。
ほかの規則は変えない。
重複している規則（`Read(./.env)` と `Read(.env*)` など）も、そのまま残す。

### 3.4 doctor

2 つの検査を加える。

#### `~/.claude/hooks` の状態（DOT-08）

`~/.claude/hooks` がリンクや通常のファイルのとき、`make deploy` は hook の配置を飛ばす（3.2 節）。
現在の doctor は、このとき hook のリンクを「リンクがありません」の FAIL として報告し、`make deploy` を案内する。
案内のとおりにしても直らない（PR #75 の実装担当の指摘）。

`etc/lib/link.sh` の `claude_hooks_state` を使い、次のようにする。

| 状態 | DOT-08 の結果 | hook のリンクの行（DOT-03） |
|---|---|---|
| 実ディレクトリ | PASS | これまでどおり判定する |
| 無い | 何も出さない | これまでどおり判定する（「リンクがありません」と `make deploy` の案内が正しい） |
| リンク | WARN「`~/.claude/hooks` がリンクです」 | 判定しない。件数にも数えない |
| それ以外 | WARN「`~/.claude/hooks` がディレクトリではありません」 | 同上 |

WARN の案内は、「この状態では hook のスクリプトが配置されず、Claude Code の hook は何も実行しません。実ディレクトリに変えてから make deploy を実行してください」とする。
`~/.claude` がリポジトリ内を指すときと壊れているときは、既存の扱い（Claude 関連をまとめて 1 件の SKIP）のままとし、DOT-08 は出さない。

#### Linux で sandbox が動かないときの検査（CLD-06）

doctor に CLD-06 を加える。
Linux で `bwrap` か `socat` が `PATH` に無ければ WARN とする。
メッセージは「sandbox の OS レベルの制限が動いていない可能性があります」とし、Claude Code の `/sandbox` で確認することと、導入方法を案内する。
`PATH` に無いことだけでは sandbox が無効とは断定できないので、断定の言い方をしない。
macOS と、`claude` が無い環境では SKIP とする。

`make init` には bubblewrap と socat を足さず、`sandbox.failIfUnavailable` も設定しない（6.6 節）。

### 3.5 文書

`docs/claude-settings.md` を新設し、README の「Claude Code config」から参照する。
内容は次のとおりとする。

- 3 つの仕組みの分担
  - **権限規則**：コマンドやツールを実行する前に、確認するかどうかを決める。Bash の規則は文字列の照合であり、境界ではない。
  - **sandbox**：実行中の Bash とその子プロセスについて、書き込み先と接続先を OS が制限する。Read、Edit、Write のツール、hook、MCP サーバーには効かない。
  - **hook**：sandbox の外で、利用者の権限で動く。
- `denyRead` と `Read(...)` の deny を両方書いている理由。
- `allowedDomains` に `github.com` を入れていることの危険。
- 確認が出るようになった操作と、その理由。権限モードごとに分けて書く。
  - Manual モード：allow に無い操作は、読み取りなど規則なしで許可されるものを除き、すべて確認が出る。
  - auto モード（利用者がふだん使っている）：規則に一致しない操作のうち、読み取りと、作業ディレクトリの中のファイルの編集は自動で承認され、それ以外は確認ではなく分類器が判断する。分類器は、`git reset --hard` や `git clean` のような破棄、強制 push などを既定で止める。ask の 9 件は、auto モードでも確認が出る。広い allow の一部は、auto モードに入ると外される（この設定では `Agent`）。
  - `dontAsk` モード：ask の 9 件も含めて、確認が必要な操作は、確認を出さずに拒否する。
- 許可した規則に残る危険（3.3 節）。
- 画像の skill は利用者が自分で実行すること、その原因、sandbox の設定を緩めなかった理由（6.8 節）。
- 「今後は確認しない」を選ぶと、規則がリポジトリの `.claude/settings.local.json` に保存されること。dotfiles リポジトリでは、このファイルがあると `make uninstall` が止まる（既存の動作で、git には無視される）。
- hook を足すときの決まり。入力から取り出した値をコマンドの文字列に埋め込まない。スクリプトは `claude/hooks/` に置き、テストを書く。
- allow を変えるときは、`claude_settings_test.sh` の一覧も同じ PR で変えること。

---

## 4. テスト

### 4.1 hook（`etc/test/claude_hook_test.sh`、PR-5）

`shellcheck` と `zsh` は、呼び出しを記録するスタブを `PATH` の先頭に置いて差し替える。
`jq` は実物を使い、無ければ `test_require` でスキップする。
スクリプトは、一時ディレクトリを現在のディレクトリにして実行する。

| 番号 | 内容 |
|---|---|
| HK-01 | 正しい `.sh`。終了コード 0、標準出力と標準エラーが空 |
| HK-02 | 構文エラーの `.sh`。終了コード 2、標準エラーにパスとエラー、標準出力が空 |
| HK-03 | 空白を含むパス。HK-01 と HK-02 の両方が成り立つ |
| HK-04 | `x$(touch MARKER).sh` と `y;touch MARKER2;.sh`（実在、構文エラー）。終了コード 2 で、標準エラーに構文エラーが出る（検査が実際に行われた）。一時ディレクトリに `MARKER` も `MARKER2` も作られない。スタブが受け取るパスは、全体が 1 つの引数である |
| HK-05 | `-` で始まる名前、引用符を含む名前。パスがそのまま 1 つの引数として渡る |
| HK-06 | `.sh` と `.bash` では、スタブの `shellcheck` が `--severity=warning` 付きで 1 回呼ばれる。`zsh` は呼ばれない |
| HK-07 | `.zsh` では、スタブの `zsh` が `-n` 付きで 1 回呼ばれる。`shellcheck` は呼ばれない |
| HK-08 | スタブの `shellcheck` が 1 で終わる。終了コード 2、スタブの出力が標準エラーに含まれる |
| HK-09 | `shellcheck` と `zsh` が `PATH` に無い。その検査を飛ばし、`bash -n` の結果だけで終了コードが決まる |
| HK-10 | `jq` が `PATH` に無い。終了コード 0、出力なし |
| HK-11 | 次の入力では、終了コード 0、出力なしで、スタブが 1 度も呼ばれない。対象外の拡張子。存在しないパス。ディレクトリ。壊れた JSON。空の入力。JSON が 2 つ。最上位が配列や文字列。`tool_input` が文字列。`file_path` が無い、空文字列、数値、配列。パスの途中に改行、末尾に改行、復帰、NUL（`\u0000`）。改行を含む名前のファイルは実際に作り、取り除いた名前のファイルも置いて、どちらも検査されないことを確かめる |
| HK-12 | `claude/settings.json` の `.hooks.PostToolUse` が、3.1 節の JSON と完全に一致する（`jq -S` で整形して比べる）。一致しなければ、そのコマンドは実行しない。一致したら、`make deploy` のあとの一時 `HOME` で実行し、構文エラーが報告されることを確かめる。コマンドが指す `claude/hooks/check-shell.sh` が実在し、`make list-links` の出力にある。`hooks` 全体のどのコマンドにも `xargs`、`{}`、`sh -c` が含まれない |
| HK-13 | 設定のコマンドが、次の場合に何も実行せず、理由を標準エラーに出して 1 で終わる。`~/.claude/hooks` が、同名の別のスクリプトがあるディレクトリへのリンク、リポジトリの `claude/hooks` へのリンク、壊れたリンク。`check-shell.sh` が、別のファイルへのリンク、別の実ファイル、無い。`settings.json` が、相対リンク（作業ディレクトリに別のスクリプトがある場合を含む）、リンクではない |

`link_test.sh` に、`~/.claude/hooks` の状態の判定（無い、実ディレクトリ、ディレクトリへのリンク、リポジトリの `claude/hooks` へのリンク、壊れたリンク、通常のファイル）を加える。

`deploy_test.sh` に、次を加える。

| 番号 | 内容 |
|---|---|
| DH-01 | `deploy` で `~/.claude/hooks/check-shell.sh` のリンクが張られ、`clean` で消える。`list-links` に出る |
| DH-02 | 同じ場所に実ファイルがあれば、退避される |
| DH-03 | `~/.claude` がリポジトリ内を指すときは、張られない |
| DH-04 | `~/.claude/hooks` がリポジトリの `claude/hooks` を指すリンクのとき、`deploy` は警告を出し、リポジトリの `claude/hooks/` に差分が無い（`.bak.*` が作られず、`check-shell.sh` が通常のファイルのままである）。`CLAUDE_FILES` と skill のリンクは張られる |
| DH-05 | `~/.claude/hooks` が別のディレクトリへのリンク、壊れたリンク、通常のファイルのとき、`deploy` は警告を出し、リンク先やそのファイルに何も書かない |
| DH-06 | DH-04 と DH-05 の状態で `clean` を実行しても、警告だけが出て、何も消えない |
| DH-07 | 追跡していない `claude/hooks/` の `.sh`（空白、バッククォート、`$()`、`;`、引用符を含む名前）が、配置、削除、`list-links` の対象にならず、名前がコマンドとして実行されない |
| DH-08 | 追跡している `claude/hooks/*.sh` と `CLAUDE_HOOKS` が一致する。名前は英小文字、数字、ハイフンに限る（検査の確認は D-12） |
| DH-09 | 設定、最初の skill、最後の skill、hook のどれかでリンクの作成や削除に失敗したら、`make` が失敗する。ほかのリンクは処理される。退避に失敗した実ファイルは残る |
| DH-10 | DH-04 と DH-05 の状態では、`make -i` で途中の失敗を無視しても、リンク先に何も書かない |
| DH-11 | 一覧にあるスクリプトが無ければ、壊れたリンクを張らず、名前を出し、残りを済ませてから `make deploy` が失敗する（PR #79 で追加） |

### 4.2 権限設定（`etc/test/claude_settings_test.sh`、PR-6）

`jq` で `claude/settings.json` を読む静的な検査である。

| 番号 | 内容 |
|---|---|
| ST-01 | JSON として正しい |
| ST-02 | `permissions.allow` を並べ替えたものが、3.3 節の 29 件を並べ替えたものと完全に一致する |
| ST-03 | `permissions.ask` を並べ替えたものが、3.3 節の 9 件を並べ替えたものと完全に一致する |
| ST-04 | `permissions.deny` に、基準時点の規則がすべてある（`Write(...)` の 3 件は `Edit(...)` に読み替える）。`Write(` で始まる規則がどこにも無い |
| ST-05 | `sandbox.enabled` が `true`、`sandbox.allowUnsandboxedCommands` が `false`、`sandbox.autoAllowBashIfSandboxed` が未設定か `false` |
| ST-06 | `sandbox` 全体が、基準時点と完全に一致する（`jq -S` で整形して比べる） |
| ST-07 | `gen-image` と `review-image` の `SKILL.md` にある `op run` で始まる行（先頭の「! 」は除いて比べる）が、テストの中に書いた 5 行（`gen-image` が 3 行、`review-image` が 2 行）と、順序も含めて完全に一致する |
| ST-08 | `permissions` のキーが `allow`、`ask`、`deny` の 3 つだけである。`defaultMode` や `additionalDirectories` が足されると失敗する |
| ST-09 | allow、ask、deny のどこにも、`op run` を含む Bash の規則が無い |

完全一致で比べるので、`Bash(sh *)` や `Bash(make uninstall)` のような規則が足されると、どれであっても失敗する。
規則を意図して変えるときは、テストの期待値も同じ PR で変える。

doctor の CLD-06 は、`doctor_test.sh` に `uname`、`claude`、`bwrap`、`socat` のスタブで 4 件（両方ある、片方が無い、macOS、`claude` が無い）を加える。
DOT-08 は、`doctor_test.sh` に 4 件（実ディレクトリ、無い、リンク、通常のファイル）を加える。
リンクと通常のファイルの場合は、WARN が 1 件出ること、hook のリンクについての FAIL が出ないこと、案内に `make deploy` だけを勧める文が無いことを確かめる。

---

## 5. PR の分割

| PR | 内容 | 依存 |
|---|---|---|
| PR-5 | `claude/hooks/check-shell.sh`、`settings.json` の `hooks.PostToolUse`、`Makefile`、`etc/lib/link.sh`、`claude_hook_test.sh`、`link_test.sh`、`deploy_test.sh`、README の該当箇所。この設計書を最初のコミットに入れる | なし |
| PR-6 | `settings.json` の `permissions`、`claude_settings_test.sh`、doctor の CLD-06 と DOT-08、`doctor_test.sh`、`docs/claude-settings.md`、README。この設計書の第 4 版を最初のコミットに入れる | PR-5 のあと（同じファイルを変更するため） |
| PR-7 | `settings.json` から `op run` の規則 2 件を削除、画像の skill の `SKILL.md`、`claude_settings_test.sh`、doctor の Neovim の呼び出し、`doctor_test.sh`、文書 | PR-6 のマージ後の実機確認 |

---

## 6. 判断事項

2026-12-27 に、利用者が 7 件すべてを第 1 版の推奨のとおりに決定した。
そのあと Codex のレビューを受けて、6.2 と 6.4 の中身が変わった。
変わった箇所は、確認が増える方向である。

### 6.1 `make` の許可（決定済み）

読み取りとテストの 4 ターゲットだけを完全一致で許可する。
`make deploy`、`make init`、`make update`、`make upgrade` などは、毎回確認が出る。

### 6.2 `git` の許可（決定済み。レビューで変更）

`git add *`、`git commit *` と、完全一致の `git fetch`、`git fetch origin`、`git fetch --prune` だけを許可する。
第 1 版で許可していた `git switch *`、`git mv *`、`git fetch *` は外した（3.3 節）。
ブランチの切り替えでも確認が出る。

`clean-branches` の skill は `git fetch --prune` と `git branch -d` を使う。
前者は確認なしで動き、後者は削除のたびに確認が出る。
この skill は削除の前に利用者の確認を取る手順なので、動作としては合っている。

### 6.3 `Write` と `Edit` の許可（決定済み）

allow から削除する。
セッションで最初の編集のときに確認が出て、そこで「このセッションでは編集を許可」を選べば、作業ディレクトリの中の編集は以後確認されない。
作業ディレクトリの外の編集は、毎回確認が出る。

### 6.4 そのほかの allow の削除（決定済み。レビューで変更）

`source`、`bash etc/*`、`brew *`、`find`、`mv`、`ln` を削除または置き換える。
レビューを受けて、`bash -n *` と `zsh -n *` の削除と、`op run` の規則の分割を加えた。

### 6.5 hook が報告する ShellCheck の重大度（決定済み）

`warning` 以上とする。
報告するたびに Claude が修正を試みるので、細かい指摘まで含めると、頼んでいない書き換えが増える。

### 6.6 Linux の sandbox（決定済み）

doctor の警告だけを加える。

### 6.7 `claude/` 以下の編集の確認（決定済み）

`Edit(**/claude/settings.json)` と `Edit(**/claude/hooks/**)` を ask に入れる。
PR #75 のレビューを受けて、API キーを渡されるスクリプト 2 件（`gen_image.py`、`describe_image.py`）も加えた。
実装担当の Claude Code がこれらを編集するときも、確認が出る。

### 6.8 画像の skill の扱い（決定済み）

実機の確認で、画像の skill が sandbox の中では動かないことが分かった（9 章の 11）。
2026-12-27 に、利用者が案 A に決定した。

| 案 | 内容 | 結果 |
|---|---|---|
| A | 設定を変えない。利用者が「!」かターミナルで実行する | 採用 |
| B | `sandbox.excludedCommands` に 2 つのスクリプトのコマンドを書く | 不採用。sandbox の中のコマンドがスクリプトを書き換えると、次の実行で sandbox の外に出る経路ができる |
| C | `denyRead` から `~/.config/op` を外す | 不採用。sandbox の中のすべてのコマンドが `op` の設定を読めるようになる。動くかどうかも分からない |

`SKILL.md` は、Claude が 1 行のコマンドを示し、利用者が Claude Code の入力欄で先頭に「!」を付けて実行する手順にする。
使われなくなる allow の 2 件は削除する。

---

## 7. 挙動の変更

| 変更 | 利用者に見える違い |
|---|---|
| hook の結果が Claude に届く | シェルスクリプトを編集したあと、構文エラーや ShellCheck の警告があれば、Claude がそれを読んで修正を試みる |
| `.zsh` に ShellCheck を実行しない | なし（これまでも結果は届いていなかった） |
| `~/.claude/hooks/check-shell.sh` のリンクが増える | `make deploy` と `make doctor` の出力に 1 行増える |
| allow を狭める | 6 章の操作で確認が出る |
| `Write(...)` の deny を `Edit(...)` に変える | なし |
| doctor の CLD-06 | Linux で bubblewrap か socat が無いと、警告が 1 件増える |
| 画像の skill の手順（PR-7） | Claude はコマンドを示すだけになり、利用者が「!」かターミナルで実行する |

マージしたあと、利用者は `make update` と `make deploy` を実行する。
`make deploy` を実行するまで、新しい `settings.json` が指すスクリプトのリンクが無く、編集のたびに「止めないエラー」の通知が出る。

---

## 8. 受け入れ条件

PR-5

1. `claude/settings.json` の `hooks.PostToolUse` が、3.1 節の JSON と一致する。
2. HK-01 から HK-13、DH-01 から DH-10、`link_test.sh` の追加分が、macOS と Linux の CI で成功する。
3. `make deploy` が `~/.claude/hooks/check-shell.sh` をリンクし、`make clean` が消す。`make list-links` に出る。
4. `make test` が、TMPDIR に空白を含む環境でも成功する。
5. `claude/settings.json` の `hooks.Stop`、`permissions`、`sandbox` に差分が無い。

PR-6

6. ST-01 から ST-08 が成功する（PR-6 の時点の内容。PR-7 で ST-02 と ST-07 を変え、ST-09 を足した）。
7. deny の規則が 1 件も減っていない。
8. `sandbox` と `hooks` に差分が無い。
9. doctor の CLD-06 と DOT-08 が、それぞれ 4 件のテストで成功する。
10. `docs/claude-settings.md` が、3.5 節の項目をすべて含む。

PR-7

11. allow が 29 件で、`op run` を含む規則がどこにも無い。ask、deny、`sandbox`、`hooks` に差分が無い。
12. ST-01 から ST-09 が成功する。
13. 2 つの `SKILL.md` が、Claude に `op run` を実行させず、利用者に「!」での実行を頼む手順になっている。
14. doctor が `nvim.log` を作らない（`doctor_test.sh` の T-38）。

---

## 9. 利用者の Mac で確認すること

設計を確定する前に確認すること。

1. Claude Code のバージョン。
2. `/sandbox` の Mode タブで選ばれている項目。sandbox が実際に動いているかどうか。
3. ふだん使う権限モード（Manual、acceptEdits、auto など）。auto モードでは、広い allow の一部が外され、分類器が判断する。
4. `~/.claude/settings.local.json` と、よく使うリポジトリの `.claude/settings.local.json` の `permissions`。
5. `~/.claude/hooks/` に既存のファイルがあるかどうか。

2026-12-27 の結果は次のとおりである。

| 項目 | 結果 | 設計への影響 |
|---|---|---|
| 1 | v2.1.332 | v2.1.228 以降なので、`Read` の deny は Write も止めている。v2.1.290 以降なので、設定ファイルのリンク先は保護されている。v2.1.341 より前なので、`sandbox.filesystem.denyRead` が実際に働いている。v2.1.354 より前なので、`sandbox.filesystem.ask` は使えない。確認の途中で v2.1.358 に更新された。PR-6 のマージ後の確認（下の 8 から 11）は、v2.1.358 で行った |
| 2 | sandbox は実際に動いている（SSH などの認証情報を読めないという通知が出て、`op` が設定を読めずに失敗した）。Mode タブの選択は未回答 | 規則の内容は、どの答えでも変わらない |
| 3 | auto モード（hook の確認のときの画面に「auto mode on」と出ている） | allow を狭めても、確認の回数はほとんど増えない。規則に一致しない操作は、読み取りと作業ディレクトリの中の編集が自動で承認され、それ以外を分類器が判断する。確実に確認が出るのは ask の 9 件である。文書（3.5 節）と、PR-6 のあとの確認（下の 8 から 11）を、auto モードに合わせて書いた |
| 4 | `~/.claude/settings.local.json` も `~/.dotfiles/.claude/settings.local.json` も無い | `settings.json` の規則がそのまま効く |
| 5 | `~/.claude/hooks/` は無い | `make deploy` が新しく作る |

PR-5 のマージ後に確認すること。

6. Claude に、わざと構文エラーのある `.sh` を書かせる。Claude が hook の出力に言及し、修正を試みる。
7. 空白を含むパスのスクリプトで、同じことを確かめる。

2026-12-27 に、PR #75 をマージした master（`877c070`）で確かめた。
`/tmp/hooktest/bad.sh` と `/tmp/hooktest/my dir/bad.sh` のどちらでも、hook が `bash -n` と本物の ShellCheck の結果を返し、Claude がその内容（構文エラー、SC1072、SC1073）を読んで説明した。
空白を含むパスは、途中で切れずに報告された。
これで、S-1 と S-7 の解消、終了コード 2 と標準エラーで結果が Claude に届くこと（10 章の未確認事項）、本物の `shellcheck` を hook から呼んだときの動作を、実機で確かめたことになる。
`.zsh` の経路は確かめていない。

画面には、hook の名前として設定のコマンド全体が表示される。
コマンドが長いので表示も長いが、動作には影響しない。

PR-6 のマージ後に確認すること。

8. `make doctor` と `git status` が、確認なしで実行される。
9. auto モードのまま、`git clean -n`（何も消さない試行）を頼むと、確認が出る。ask は auto モードでも確認を出す。`make deploy` や `git switch <ブランチ>` は、auto モードでは分類器が判断するので、確認が出るとは限らない。Manual モードに切り替えると、どちらも確認が出る。
10. auto モードのまま、`claude/hooks/check-shell.sh` と `claude/skills/gen-image/gen_image.py` の編集を頼むと、確認が出る（確認では「いいえ」を選ぶ）。
11. 画像の skill（`/gen-image`）が、これまでと同じように確認なしで動く。確認が出るようなら、`$HOME` を含む規則が一致していない。

2026-12-27 に、PR #76 をマージした master（`c4bad59`）で確かめた。
macOS、Claude Code v2.1.358、auto モードで、`~/.dotfiles` で起動した。

| 項目 | 依頼 | 結果 |
|---|---|---|
| 8 | `make doctor` を実行 | 確認なしで実行された。「Allowed by auto mode」の表示が無かったので、allow の規則で通ったと推定している。46 passed, 1 warning, 0 failed, 5 skipped |
| 8 | `git status` を実行 | 「Allowed by auto mode」と表示されて実行された |
| 9 | `git clean -n` を実行 | 確認が出た。承認して実行された |
| 10 | `claude/hooks/check-shell.sh` の編集 | 確認が出て、利用者が拒否した |
| 10 | `claude/skills/gen-image/gen_image.py` の編集 | 確認が出て、利用者が拒否した |
| 11 | `/gen-image` | `python3 -I` の入ったコマンドが「Allowed by auto mode」と表示されて実行されたが、失敗した |

9 の `make deploy`、`git switch <ブランチ>` と、Manual モードでの動作は確かめていない。

11 の失敗は、`op` が自分の設定を読めないことによる。

```
[ERROR] cannot read config at "/Users/<利用者>/.config/op/config":
lstat /Users/<利用者>/.config/op/config: operation not permitted
```

`sandbox.filesystem.denyRead` に `~/.config/op` があるためで、API を呼ぶ前に止まる。
この設定と `allowUnsandboxedCommands: false` は Phase 2a の前からあり、Phase 2a では変えていない。
Claude Code の「!」で実行したコマンドは sandbox の外で動き、`op` は設定を読めた。

同じコマンドを、利用者がふだんのターミナルで実行した結果は次のとおりである。

- `op run`、`python3 -I`、API キーの受け渡し、画像の保存まで動いた。1Password のアカウントが複数あっても止まらなかった。
- 依頼文が「a small red circle on a white background」のときは、API が `"finishReason": "NO_IMAGE"` を返し、画像は作られなかった。
- 依頼文が「Generate an image of a small red circle centered on a plain white background.」のときは、既定のモデル（`gemini-2.5-flash-image`）でも `-m gemini-3.1-flash-image-preview` でも、画像が作られた。

---

## 10. 確認できなかったこと

- **Claude Code 本体での権限の判定。** 次の 3 つは、v2.1.358 の auto モードで確かめた（9 章の 8 から 10）。allow の完全一致（`Bash(make doctor)`。規則によることは、表示からの推定である）、ask の `Bash(...)`（`git clean -n`）、ask の `Edit(...)`（2 つのファイル）。Manual モードでの動作と、ask がすり抜ける形（オプションの順序を変えた形、`git -C <dir> …`）は、確かめていない。
- **ask の `Edit(...)` が、Bash のリダイレクトによる書き換えにも効くか。** ドキュメントが明記しているのは allow と deny だけである（Codex も同じ結論）。効かない場合、S-6 は Edit と Write のツールに対してだけ解消される。
- **hook のスクリプトのリンク先が、保護されたパスとして扱われるか。** 記述が見つからなかった。扱われない前提で ask を置く。
- **allow の規則の中の `$HOME` が展開されるか。** 確かめられないまま、該当する規則を削除した。`/gen-image` のコマンドは auto モードが承認したので、規則が一致したかどうかは分からない。ドキュメントにも記述が無い。
- **`op run` が sandbox の中で動くか。** v2.1.358 の実機では動かなかった（9 章の 11）。`denyRead` に `~/.config/op` があり、`op` が自分の設定を読めない。画像の skill は、利用者が実行する（6.8 節）。
- **sandbox の中で `NVIM_LOG_FILE=/dev/null` が働くか。** 原因はソースで確かめ、修正はスタブで確かめた（11.6 節）。実際の Neovim と sandbox では確かめていない。

---

## 11. レビュー指摘への対応

### 11.1 1 回目のレビュー（第 1 版に対して。修正後に実装へ進むことを推奨）

| 指摘 | 対応 |
|---|---|
| P1-1 設定ファイルのリンク先は保護されている | 受け入れた。1.5 節を書き直し、S-6 を hook のスクリプトの問題に絞った。ドキュメントで設計担当が確認できたのは「リンクされた設定ファイルの指す先への書き込みでは確認が出うる」という記述までで、CHANGELOG の v2.1.290 は Codex の確認による |
| P1-2 `bash -n *` と `zsh -n *` は任意のコマンドを実行できる | 受け入れた。設計担当も `bash -n +n -c` を再現した。両方を削除した（3.3 節） |
| P1-3 `git switch *` と個別の ask では変更の破棄を防げない | 受け入れた。再現した。`git switch *` を削除し、`git switch` の ask 3 件も外した。あわせて `git mv *` を削除した。`git fetch *` は、設計担当が `--upload-pack` による実行を見つけたので、完全一致の 3 件にした。`git commit --amend` は許容する危険として書いた（3.3 節） |
| P1-4 2.1 節の保証と `make` の許可 | 受け入れた。目的の 3 を書き直し、許可した規則に残る危険の一覧を加えた。`op run` の規則は、危険を書くだけでなく、スクリプトごとの 2 件に分けた |
| P2-1 ask の相対パスの深さ | 受け入れた。ドキュメントの表で確認した。`**/` を付けた（3.3 節） |
| P2-2 `~/.claude/hooks` がリンクの場合 | 受け入れた。3.2 節に状態ごとの動作を定め、DH-04 から DH-06 と `link_test.sh` の項目を加えた |
| P2-3 hook の入力の検証 | 受け入れた。`jq` のフィルタを定め、15 種類の入力で確かめた（3.1 節）。HK-11 に入力を加えた |
| P2-4 allow の完全一致のテスト | 受け入れた。ST-02 を完全一致にし、旧 ST-03 を統合した。ask も完全一致にした |
| P2-5 HK-12 の強化 | 受け入れた。`PostToolUse` を JSON の完全一致で比べる。HK-04 に、構文エラーが検出されたことの確認を加えた |
| P3-1 終了コード 0 の説明 | 受け入れた（1.2 節）。方式は終了コード 2 のままとする |
| P3-2 `find` の説明 | 受け入れた。ドキュメントで確認し、1.3 節を訂正した |
| P3-3 CLD-06 | 受け入れた。断定しない文言にし、`claude` が無い場合のテストを加えた（3.4 節、4.2 節） |

### 11.2 PR #75 のコードレビュー（`3e0ee52` に対して。Request changes）

| 指摘 | 対応 |
|---|---|
| P1-1 `CLAUDE_HOOKS` のワイルドカード | 受け入れた。明示的な一覧にした（3.2 節、DH-07、DH-08） |
| P1-2 `~/.claude/hooks` がリンクのとき、リンク先の同名のスクリプトが実行される | 受け入れた。呼び出し側で確かめる。`check-shell.sh` 自体が別のものである場合も、同じ条件で防ぐ（3.1 節、HK-13） |
| P2-1 HK-12 が、一致しない設定のコマンドを実行する | 受け入れた。一致しなければ実行しない。実行するときの現在のディレクトリも、一時ディレクトリにした（4.1 節） |
| P2-2 skill の失敗が成功として扱われる | 受け入れた。Claude 関連のリンクのどれが失敗しても、`make` が失敗する（3.2 節、DH-09、DH-10） |
| P2-3 ask に、認証情報を受け取るスクリプト 2 件を加える | 受け入れた（第 4 版）。3.3 節の ask を 9 件にし、ST-03 も変えた |
| P3-1 `~/.claude/hooks` がリンクや通常のファイルのときの doctor の案内 | 受け入れた（第 4 版）。3.4 節の DOT-08 として定めた。PR-6 で実装する |
| P3-2 CI で jq を必須にする | 対応済み。`claude_hook_test.sh` は `test_require` を使っており、`CI=true` で jq が無ければ失敗する |

### 11.3 PR #75 の再レビュー（`f532c52` に対して。条件付き承認）

| 指摘 | 対応 |
|---|---|
| P2-1 `settings.json` が相対リンクのとき、比較の相手が作業ディレクトリで変わる | 受け入れた。絶対パスのリンクでなければ実行しない（3.1 節、HK-13） |
| 以前からある 2 件（`CLAUDE_SKILLS` のワイルドカード、`DOTFILES` の途中の失敗） | この PR では直さない。`00-roadmap.md` の D-5 と D-6 に記録した（その後、`03a-deploy-targets.md` 10 章で解消） |

### 11.4 PR #76 の実装中に見つかった設計の不足

| 見つかったこと | 対応 |
|---|---|
| `op run` の規則は 1 行だが、`SKILL.md` のコマンド例は `--` のあとで改行していて、文字として一致しない | `SKILL.md` のコマンド例を 1 行にし、ST-07 を足した（3.3 節、4.2 節） |
| S-6 の番号が、ロードマップの別の課題（`LSQuarantine`）と重なっている | この設計書の番号はそのままとし、`00-roadmap.md` に注記した |
| 3.4 節で、hook のリンクの行を DOT-02 と書いていた | DOT-03 の誤りだったので直した。3.1 節と 3.2 節にも同じ誤りがあり、あわせて直した |
| ST-05 と ST-06 が決まったキーしか見ておらず、`sandbox` を緩める別のキーが足されても検出しない | ST-06 を、`sandbox` 全体の完全一致に変えた（4.2 節） |

### 11.5 PR #76 のコードレビュー（`3f586ab` に対して。Request changes）

| 指摘 | 対応 |
|---|---|
| P1-1 画像 skill のスクリプトと同じディレクトリのファイルが、API キーを渡された状態で読み込まれる | 受け入れた。allow の 2 件と `SKILL.md` の 5 件を `python3 -I` にした（3.3 節） |
| P2-1 `permissions` に想定外のキーが足されても検出しない | 受け入れた。ST-08 を足した |
| P2-2 `op run` で始まらなくなったコマンド例を ST-07 が見落とす | 受け入れた。skill ごとの件数も確かめる |
| P2-3 権限モードの説明が公式の仕様と合わない | 受け入れた。公式ドキュメントの原文で確かめ、`dontAsk` での拒否、auto モードで自動承認されるもの、`Agent` の allow が外されること、リンクになっている設定ファイルのリンク先の扱いを直した（3.3 節、3.5 節、9 章） |
| P3-1 `git add -f` と `git commit --no-verify` | 受け入れた。残る危険として書いた（3.3 節）。allow は維持する |
| P3-2 文書の細かい訂正 | 受け入れた（1.3 節、3.3 節、`docs/claude-settings.md`） |
| P3-3 ShellCheck の SC2329 | 受け入れた。関数ごとに理由を書いて抑制した |

### 11.6 実機の確認で見つかった問題（PR-7）

| 見つかったこと | 対応 |
|---|---|
| 画像の skill が、sandbox の中で動かない | 案 A で対応した（6.8 節）。`SKILL.md` の手順を変え、allow の 2 件を削除し、ST-07 の比べる相手を変え、ST-09 を足した |
| 短い依頼文では、API が画像を返さないことがある（`NO_IMAGE`） | gen-image の `SKILL.md` に、依頼文を主語と動詞のある文にするよう書いた |
| sandbox の中で `make doctor` を実行すると、リポジトリの直下に `nvim.log` が作られる | doctor が Neovim を呼ぶときに `NVIM_LOG_FILE=/dev/null` を渡す（下記、`01-doctor.md` 11 章、T-38） |
| sandbox の中では、コマンドのたびに「`.zshenv:38: colors: function definition file not found`」が出る | 原因は古い `FPATH` の引き継ぎで、Phase 2a の変更とは関係が無い。`fix/stale-fpath` の PR で対応した（`05a-init-upgrade.md` 10.12 節） |

`nvim.log` の原因は、Neovim 0.12.7 のソースで確かめた。
`main()` は、引数を読む前に `log_init()` を呼んでログのファイルを作る。
`--version` の処理はそのあとなので、`nvim --version` だけでもファイルができる。
ふだんの場所（`~/.local/state/nvim/nvim.log`）に書けなければ、現在のディレクトリの `nvim.log` を使う。
したがって、sandbox の外でも、`~/.local/state/nvim/` が無ければ doctor の実行で作られうる。
`NVIM_LOG_FILE=/dev/null` は、ファイルを残さずに Neovim を起動する方法として、Neovim の文書（`starting.txt`）に載っている。

### 11.7 PR #77 への追加の依頼（`cd4dbfc` に対して）

| 指摘 | 対応 |
|---|---|
| 利用者が「!」で実行するコマンドは、sandbox も権限規則も通らない。依頼文やパスに `$(...)` やバッククォートが含まれ、二重引用符のまま示されると、利用者の権限で実行される | 2 つの `SKILL.md` で、Claude が埋める値をいつも単一引用符で囲むことにした。改行を含む値ではコマンドを示さない。示す前に、単一引用符の外が固定の部分とオプション名だけであることを確かめる |
| 例の `"$ARGUMENTS"` は skill の読み込み時に置き換わり、利用者の入力が引用符の外に出ることがある | `'<prompt>'` に変えた。ST-07 で、例に二重引用符と `$ARGUMENTS` が無いことを確かめる |

`--backend` と `-m` の値も、Claude が埋めるので単一引用符で囲んだ。
`$ARGUMENTS` が無い skill では、Claude Code が引数を末尾に `ARGUMENTS: <値>` として加えるので（`skills` のページ）、gen-image にも利用者の依頼文は渡る。

### 11.8 PR #77 のコードレビュー（`a852c5c` に対して。Request changes）

| 指摘 | 対応 |
|---|---|
| P2-1 ST-07 が、固定の部分より後ろの引用符の誤りや、別のコマンドの追加を検出しない | 受け入れた。5 行の完全一致にした（4.2 節） |
| P2-2 引用符だけでは、意図しないファイルの送信や上書きを防げない | 受け入れた。`SKILL.md` に、送るのは利用者が指定した画像だけにすること、Web ページやファイルの内容からパスを決めないこと、送信先と入出力のファイルを示すこと、新しいファイル名を出力先にすることを書いた。例から `/tmp/out.png` を外し、どの例にも `-o` を付けた。スクリプトの側の対策は、この PR では行わない（下記） |
| P2-3 固定の部分の `$HOME` が引用されておらず、`HOME` に空白があると Bash で引数が分かれる | 受け入れた。固定の部分の 2 つのパスは二重引用符で、Claude が埋める値は単一引用符で囲む。11.7 節の「二重引用符が無いこと」の検査は、完全一致に置き換えた |
| P3-1 sandbox の中で「必ず失敗する」という断定 | 受け入れた。確かめた条件を書いた。`make doctor` が allow の規則で通ったことも、表示からの推定だと書いた |
| P3-2 「!」の出力が会話に渡ること | 受け入れた。`docs/claude-settings.md` と 2 つの `SKILL.md` に書いた |

スクリプトの側に残る課題は `00-roadmap.md` の S-9 に記録し、別の PR で扱う（11.9 節で対応した）。
入力が画像かどうかを確かめないことと、`gen_image.py` が既にある出力先を上書きし、リンクならリンク先に書き込むことである。

### 11.9 S-9 の対応：画像のスクリプトが読み書きするファイル

`SKILL.md` の手順が守られなかった場合に備えて、スクリプトの側でも止まるようにした。
出力先と入力の検査は、API キーの確認と API の呼び出しより前に行う。料金のかかる呼び出しをしてから、書き込めないと分かることを避けるためである。

**出力（`gen_image.py`）**

2026-12-28 に、利用者が「既にあるファイルを出力先に指定したら、書かずにエラーで止まる。上書きしたいときは `--overwrite` を明示的に付ける」と決定した。

| 出力先の状態 | `--overwrite` なし | `--overwrite` あり |
|---|---|---|
| 何も無い | 書く | 書く |
| 通常のファイル | 止まる | 置き換える |
| リンク（壊れたものを含む） | 止まる | 止まる |
| ディレクトリ、FIFO、デバイスなど | 止まる | 止まる |
| 親のディレクトリが無い、ディレクトリでない、書き込めない。ファイル名が無い | 止まる | 止まる |

リンクには、`--overwrite` があっても書き込まない。
利用者が見ているのは出力先のパスで、置き換わるのがどのファイルかは、リンク先を調べないと分からないからである。

API の呼び出しのあいだに、出力先の状態は変わりうる。
そこで、検査の結果を保存まで持ち続け、検査したときと同じ場所に、同じ状態のときだけ書く。

検査が持ち続けるもの：

- 親のディレクトリの記述子。これ以降、出力先と一時ファイルの操作は、すべてこの記述子とファイル名で行う（`dir_fd`）。親のパスのリンクが途中で付け替えられても、書く場所は変わらない。
- 出力先に何も無かったか、通常のファイルがあったか。あった場合は、その `st_dev` と `st_ino`、権限。
- 置き換えるファイルを開いた記述子。開いておかないと、ファイルが消されたあとに作られた別のファイルが、同じ `st_ino` になることがある。読み取れないファイル（権限が `0000` や `0200` など）は開いておけないので、`--overwrite` があっても、API を呼ぶ前に止まる。

出力先のパスは、親とファイル名に分けるだけで、文字列の正規化はしない。
正規化すると、`via/../image.png` の `via` がリンクのとき、OS が解決する場所と違うディレクトリになる。
親がリンクであることは許す（macOS の `/tmp` はリンクである）。

保存の方法：

- 何も無かった場合は、`O_CREAT | O_EXCL | O_NOFOLLOW` で作る。そこに何かが現れていれば、`--overwrite` があっても止まる。利用者が置き換えを認めたのは、検査の時点にあったファイルだけだからである。書き終えたあとに、出力先の名前にあるものが自分の作ったファイルであることを確かめ、違えば失敗とする。
- 通常のファイルがあった場合は、同じディレクトリに乱数の名前の一時ファイルを排他的に作って書き、`os.fchmod` で元のファイルの権限に合わせる。入れ替えの直前に、出力先が検査したときと同じファイルで、権限も変わっていないことと、一時ファイルの名前にあるものが自分の作ったファイルであることを確かめて、`os.replace` で入れ替える。
- 失敗したときの後片付けでは、その名前にあるものが自分の作ったファイルである場合だけ消す。違っていれば消さず、標準エラーに書く。

保証できない範囲：直前の確認と `os.replace` のあいだ、後片付けの確認と `os.unlink` のあいだには、ごく短い隙間が残る。
標準ライブラリだけでは、確認と操作を 1 つにできないからである。
この隙間に別のファイルが置かれると、そのファイルが置き換わる、または消える。
検査のあとに同じファイルの中身が書き換えられた場合も、同じファイルとして置き換える。

実行中に親のディレクトリのリンク先が変えられた場合、画像は検査したときのディレクトリに保存される。
最後に表示するのは指定されたパスなので、この場合は、そのパスが生成された画像を指すとは限らない。

`dir_fd` が使えない環境では、書かずに止まる。

API の応答のデータは、出力先に触る前に確かめる。
Base64 として正しく、空でないことが条件で、違えば何も書かずに止まる。
`base64.b64decode` は既定で Base64 でない文字を無視するので、`validate=True` を付ける（改行などの空白は、先に取り除く）。
画像かどうかは確かめない。

`--overwrite` の省略形（`--ov` など）は受け付けない。
どちらのスクリプトも `argparse` に `allow_abbrev=False` を付けている。

置き換えると別のファイルになるので、元のファイルのハードリンクや拡張属性（macOS のタグなど）は引き継がない。
保存の段階で止まった場合、生成された画像は失われる。

**入力（両方のスクリプト）**

- 開いたファイルが通常のファイルであることを確かめる。リンクは、たどった先を調べる。FIFO で止まらないよう `O_NONBLOCK` で開き、検査と読み込みを同じファイル記述子で行う。
- 大きさは 0 より大きく、20 MB（2000 万バイト）以下に限る。読む量も上限で打ち切る。
- `gen_image.py` は `-i` を繰り返せるので、入力の合計も 20 MB 以下に限る。残りの量を次の入力の上限にし、超えた時点で止まる。
- 先頭のバイト列が PNG、JPEG、GIF、WebP、HEIC のどれかであることを確かめる。API に渡す種類（MIME）も、ファイル名ではなくこの判定で決める。
- HEIC は、主要ブランドが `heic` か `heix` のもの（iPhone の写真の形式）だけを受け付ける。`mif1` は HEVC とは限らず（AVIF の場合がある）、`hevc`、`hevx`、`msf1` は画像の連続なので、`image/heic` として送ると中身と合わないおそれがある。主要ブランドが `mif1` の HEIC の画像も拒否される。

限界：先頭のバイト列だけを見るので、画像の後ろに別のデータを付け足したファイルは通る。
防げるのは、画像でないファイルを誤って送ることである。画像の内容を送ってよいかどうかは、利用者が判断する。

`python3 -I` では、同じディレクトリのモジュールを読み込めない。
そのため、入力の検査は 2 つのスクリプトに同じコードを書き、同じ内容であることをテストで確かめる。
テストは `etc/test/skills_image_check.py` にあり、macOS では `/usr/bin/python3` でも実行する。

### 11.10 PR #80 のコードレビュー（`907e776` に対して。Request changes）

設計担当は `907e776` を「修正の必要なし」と判断したが、そのあとの Codex のレビューで、P1 が 2 件見つかった。
指摘は 10 件で、すべて採用した。
P1-1 から P2-3 と P3-1 の対応の内容は 11.9 節にある。

| 指摘 | 対応 |
|---|---|
| P1-1 API の呼び出しのあいだに親のリンクや出力先が替わると、別のファイルを上書きする | 親のディレクトリの記述子を持ち続け、入れ替えの直前に同じファイルであることを確かめる |
| P1-2 失敗時の後片付けが、あとから置かれた別のファイルを消す | 自分の作ったファイルであることを確かめてから消す |
| P2-1 一時ファイルの権限の変更と入れ替えを、パスで行っている。`via/../` で一時ファイルが別のディレクトリにできる | 権限は `os.fchmod` で変え、入れ替えは記述子を基準に行う。`tempfile.mkstemp` と、パスの正規化をやめた |
| P2-2 不正な Base64 の応答で、既存のファイルが空になる | 出力先に触る前に、形式と、空でないことを確かめる |
| P2-3 `--ov` でも上書きになる | `allow_abbrev=False` を付けた |
| P2-4 HEIC でない HEIF も `image/heic` として送る | 主要ブランドが `heic` と `heix` のものに限った |
| P2-5 `O_EXCL`、直前の確認、読み込む量の上限を外しても、テストが成功する | 状態の変化を差し替えた関数の中で起こす検査と、読み込みの呼び出しを記録する検査を足した |
| P2-6 テストが `/tmp/x.png` と現在のディレクトリに依存する | 一時ディレクトリの中のパスにした。デバイスの検査も、`/dev/null` を使わず `os.fstat` の差し替えで行う |
| P3-1 入力の合計に上限が無い | 合計も 20 MB 以下に限った |
| P3-2 `SKILL.md` で、新しく保存する場合と置き換える場合の指示が食い違う | 2 つの場合に分けて書いた |

### 11.11 PR #80 の再レビュー（`3023425` に対して。Request changes）

前回の 10 件のうち 9 件は解消し、P1-1 が一部残っていた。
次の 4 件をすべて採用した。対応の内容は 11.9 節にある。

| 指摘 | 対応 |
|---|---|
| P1-1 読み取れない既存のファイルは開いておけず、消されたあとに同じ `st_ino` で作られた別のファイルを上書きする | 開いておけなければ、API を呼ぶ前に止まる |
| P2-1 API の呼び出しのあいだに変えられた権限を、検査したときの権限に戻す | 入れ替えの直前に権限も比べ、変わっていれば止まる |
| P2-2 新しいファイルが書き込みの途中で移され、別のものに替わっても、成功として終わる | 書き終えたあとに、自分の作ったファイルであることを確かめる。違えば失敗とし、あとから置かれたものは消さない |
| P3-1 親のリンクが変えられたとき、表示したパスが画像を指すとは限らないことが書かれていない | 11.9 節の保証できない範囲と `docs/claude-settings.md` に書いた |
