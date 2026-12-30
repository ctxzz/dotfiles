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

1. リポジトリを最新にする（`make update`）。すでに更新されていれば、これだけで直る。
2. 公式の文書（<https://mise.jdx.dev/installing-mise.html>）で、いまの指紋を確かめる。
   - 指紋が上の表と同じなら、期限だけが延びている。
   - 指紋が違えば、鍵が替わっている。mise のリポジトリ（<https://github.com/jdx/mise>）の `docs/installing-mise.md` の履歴やお知らせでも、交代が公式のものであることを確かめる。確かめられなければ、更新しない。
3. 公開鍵を取得し、指紋と期限を表示する。`FPR` には、2 で確かめた指紋を書く。

   ```bash
   FPR=24853EC9F655CE80B48E6C3A8B81C9D17413A06D
   curl -fsSL -o etc/init/linux/keys/mise-release.asc "https://keys.openpgp.org/vks/v1/by-fingerprint/$FPR"
   gpg --show-keys etc/init/linux/keys/mise-release.asc
   ```

4. 表示された主鍵（`pub`）が 1 つで、指紋が 2 と同じであり、期限が先の日付であることを確かめる。
5. 鍵が替わった場合は、`etc/init/linux/20_mise.sh` の `MISE_KEY_FINGERPRINT` も変える。
6. この文書の表を更新し、`make test` を実行する。`verify_source_test.sh` が、鍵のファイルと指紋の一致を確かめる。
