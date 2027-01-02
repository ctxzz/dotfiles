# このリポジトリで作業する AI への指示

Claude Code と Codex が読む。人が読む説明の要点は README.md にある。導入と更新の詳しい説明は docs/setup.md、テストと診断の詳しい説明は docs/checks.md にある。困ったときの手順は docs/troubleshooting.md、構成は STRUCTURE.md、設計と決定は docs/design/ にある。
作業の前に、docs/design/00-roadmap.md の該当する章を読むこと。

## 確認の方法

- 全体のテスト: `make test`（CI では、Linux で約 5 分、macOS で約 10 分）
- 1 つのテスト: `DOTPATH="$PWD" bash etc/test/名前_test.sh`
- 配置と初期化を変えたとき: `make test-integration`（Podman が要る。Docker では動かない。コミットした内容だけを確かめる。CI では週 1 回と手動だけ）
- 環境の診断: `make doctor`
- zsh の起動時間: `make bench-zsh`

完了の報告には、実行したコマンドと、その出力の要点を書く。
実行できなかった確認は、できなかったと書き、理由を添える。

## 間違えやすい所

- 変数の直後に全角の文字を置かない。`$var（` ではなく `${var}（` と書く。macOS の bash 3.2 は全角の文字の先頭のバイトまでを、zsh は仮名と漢字を、変数名の一部として読むことがある。シェルのファイル、Makefile、文書のシェルのコードブロックが対象で、etc/test/bash32_test.sh が検査する
- ロケールを一時的に指定するときは、`LC_ALL=C sort` ではなく `env LC_ALL=C sort` と書く。macOS の bash 5.3（Homebrew）は、コマンド置換などの中で、前に付けた指定を元に戻すときに、落ちることがある（終了コード 139）。bash のファイルと、Makefile のレシピと `$(shell ...)` に直接書いた行が対象で、etc/test/env_locale_test.sh が検査する。CI では、ジョブ `test (macos-latest, Homebrew bash)` が、この組み合わせでテストを実行する（不具合が起きるよう、macOS の言語と地域を en_JP にしてある）
- macOS の bash は 3.2、make は 3.81 である。`/bin/sh` は、macOS では bash 3.2、Debian と Ubuntu では dash である。連想配列、`mapfile`、`${var,,}` は使えない
- テストは、本物の HOME と、このリポジトリを変えない。一時ディレクトリの中に HOME を作る
- テストは、TMPDIR が空白や `..` を含む場合と、umask 077 の場合にも成功させる
- `make test` は、テストのファイルを同時に実行する（数は CPU の数。`DOTFILES_TEST_JOBS=1` で 1 つずつ）。時間を計るテストや、プロセスが残らないことを確かめるテストには、`# 単独で実行する: 理由` の行を書く
- テストに必要な道具が無いとき、手元ではスキップし、`CI=true` では失敗にする（etc/test/test_lib.sh の決まり）
- `claude/` は、名前にドットが無い。このリポジトリを編集する Claude Code に、配る前の設定とスキルが効かないようにするためである。`claude/CLAUDE.md` は `~/.claude/` に配る全体の設定で、このファイルとは別のものである
- `~/.zprofile` は、このリポジトリが管理しない。`~/.config` は丸ごとは配らない。`make deploy` が配るのは `nvim` だけで、mise、AeroSpace、SketchyBar の設定は `make init` が置く
- mise のツールは `latest`（node は `lts`）で、版を固定しない。zinit の本体とプラグインは、コミットで固定する（`.zsh/zinit.lock`。更新は `make zinit-lock`）
- リンクを張ると、リンク元が見えなくなる場合は、配置先に触れずに失敗させる。配置先が、実ファイルでも、ディレクトリでも、リンクでも、同じである

## してはいけないこと

- force push と、PR のマージ（利用者が行う）
- 依頼に無い、`.github/workflows/` の変更
- 秘密の値（鍵、トークン、`~/.zshrc.local` の中身など）の表示
- 作業環境の安全確認が止めたコマンドの、別の方法での実行

## 書き方

- 文書とコメント、コミットのメッセージ、報告は日本語で書く。docs/setup.md、docs/checks.md、docs/claude-settings.md には英語の部分もある。README.md の Credits と `claude/` の中も同じである
- 読点（、）は読み誤りを防ぐ所と語を並べる所にだけ打つ
- 助詞（は、を、に、で、が、と、も）の直後には原則として読点を打たない
- 短い文には読点を打たない。接続詞の直後にも機械的には打たない
- 1 文に読点が 3 つ以上要るときは文を分けるか箇条書きにする
- コミットのメッセージは「種類: 内容」の形にする（`fix: …`、`feat: …`、`test: …`、`docs: …`）

## レビューをする場合

- P1 と P2 は、通常の使い方か、よくある環境の違いで起きるものに限る
- 作り込んだ状態でしか起きないものは P3 とし、文書への記載で足りるかを書く
- 書き方や好みの指摘は、しない
- 指摘には、再現の手順と、実際の出力を付ける
