# 検証に使う公開鍵

## mise-release.asc

[mise](https://mise.jdx.dev/) の公式のインストーラ（`https://mise.jdx.dev/install.sh.sig`）の署名を確かめる公開鍵である。
`etc/init/linux/20_mise.sh` が使う。

| 項目 | 値 |
|---|---|
| 主鍵の指紋 | `24853EC9F655CE80B48E6C3A8B81C9D17413A06D` |
| 利用者 ID | `mise releases <release@mise.jdx.dev>` |
| 作成 | 2024-01-02 |
| 期限 | 2028-01-02 |
| 取得した日 | 2026-12-30 |
| 取得した場所 | `https://keys.openpgp.org/vks/v1/by-fingerprint/24853EC9F655CE80B48E6C3A8B81C9D17413A06D` |
| 指紋の確認 | mise の公式の文書（<https://mise.jdx.dev/installing-mise.html>）に載っている指紋と一致した |

取得したファイルを、変更せずに置いている。

## 更新の手順

鍵の期限が近づいたとき、または `make init` が「鍵の期限が切れています」「署名ではありません」と表示したときに行う。

確かめ終わるまで、正式な場所のファイルには触れない。

1. リポジトリを最新にする（`make update`）。すでに更新されていれば、これだけで直る。
2. 公式の文書（<https://mise.jdx.dev/installing-mise.html>）で、いまの指紋を確かめる。
   - 指紋が上の表と同じなら、主鍵は替わっていない。ただし、期限のほかに、利用者 ID、副鍵、失効の情報が変わっている可能性がある。4 で、いまの鍵と見比べる。
   - 指紋が違えば、鍵が替わっている。mise のリポジトリ（<https://github.com/jdx/mise>）の `docs/installing-mise.md` の履歴やお知らせでも、交代が公式のものであることを確かめる。確かめられなければ、更新しない。
3. 専用の一時ディレクトリに、公開鍵を取得する。`FPR` には、2 で確かめた指紋を書く。リポジトリの最上位で、同じシェルのまま 6 まで進める。

   ```bash
   FPR=24853EC9F655CE80B48E6C3A8B81C9D17413A06D
   tmp="$(mktemp -d /tmp/key.XXXXXXXX)" &&
     curl -fsSL -o "$tmp/new.asc" "https://keys.openpgp.org/vks/v1/by-fingerprint/$FPR"
   ```

   ここで失敗したら、先に進まず、6 で片付けてからやり直す。一時ディレクトリを作れなかった場合は、このあとのコマンドも、`tmp` が空だと表示して何もしない。

4. いまの鍵と新しい鍵の内容を表示する。`--homedir` は、`~/.gnupg` を使わないための指定である。

   ```bash
   gpg --homedir "${tmp:?}" --show-keys --with-subkey-fingerprint etc/init/linux/keys/mise-release.asc
   gpg --homedir "${tmp:?}" --show-keys --with-subkey-fingerprint "$tmp/new.asc"
   ```

   新しい鍵について、次のすべてを確かめる。1 つでも満たさなければ、5 に進まず、6 で片付ける。
   - 主鍵（`pub`）が 1 つだけである
   - 主鍵の指紋が、2 で確かめたものと同じである
   - 期限が先の日付で、失効（`revoked`）の表示が無い
   - いまの鍵との違いを、すべて説明できる
5. 確かめられた場合だけ、正式な場所に置く。

   ```bash
   cp "${tmp:?}/new.asc" etc/init/linux/keys/mise-release.asc
   ```

6. 一時ディレクトリを片付ける。

   ```bash
   rm -rf "${tmp:?}"
   ```

7. 鍵が替わった場合は、`etc/init/linux/20_mise.sh` の `MISE_KEY_FINGERPRINT` も変える。
8. この文書を更新する。鍵が替わった場合は、指紋が書かれている次のファイルを、すべて直す。

   | ファイル | 直すところ |
   |---|---|
   | `etc/init/linux/20_mise.sh` | `MISE_KEY_FINGERPRINT`（7 で変えたもの） |
   | `etc/init/linux/keys/README.md` | この文書の表と、手順 3 の `FPR` |
   | `etc/test/init_helpers.sh` | `stub_gpg` の `gpg_mise_fprs` |

   最後に `make test` を実行する。`verify_source_test.sh` が、鍵のファイルと指紋の一致と、この一覧が実際と同じであることを確かめる。
