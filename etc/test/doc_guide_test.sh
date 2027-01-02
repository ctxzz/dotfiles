#!/bin/bash

# -- START sh test
#
trap 'echo Error: $0: stopped; exit 1' ERR INT

# DOTPATHが未設定の場合はスクリプトのパスから推測
if [ -z "$DOTPATH" ]; then
    DOTPATH=$(unset CDPATH; cd "$(dirname "$0")"/../.. && pwd)
    export DOTPATH
fi

. "$DOTPATH"/etc/lib/vital.sh
. "$DOTPATH"/etc/test/test_lib.sh
. "$DOTPATH"/etc/test/shellcheck_targets.sh

ERR=0
export ERR
#
# -- END

# 案内の文が指す文書と見出しが、実際にあることの検査。
# 対象は、リポジトリが追跡している、etc/、Makefile、.zsh/ のファイル。
# 案内は、1 行の中に「文書の名前（リポジトリの直下からのパス。.md まで書く）、の、かぎ括弧で囲んだ見出し」の順で書く。
# 文書の名前と見出しの中のバッククォートは、無いものとして比べる。コードブロックの中の # の行は、見出しではない。
# 次の書き方は、案内を拾えないか、文書が分からないので、失敗にする。
#   - README のように、.md を省いた名前
#   - 名前のあとで改行したもの
#   - 見出しを囲む閉じかぎ括弧が、同じ行に無いもの
#   - docs/ の直下の文書の見出しをかぎ括弧で囲み、文書の名前を前に付けていないもの（名前があとにあるものを含む）。
#     README.md や docs/design/ などの見出しとは比べない。「概要」のようなありふれた語が多く、案内と区別できないため
# SKILL.md のように、ディレクトリを省いた名前で、同じ名前の文書がいくつもあるものは、1 つの文書を指していないので、
# 案内として扱わない。同じ名前の文書が 1 つなら、ディレクトリの書き忘れとして、失敗にする
#
# 限界：docs/ の直下の文書の見出しと同じ語をかぎ括弧で囲むと、案内でなくても失敗になる。
# たとえば、その見出しと同じ語を画面に表示する、と書いたコメントである。案内の書き忘れと区別できないため、そのままにしている。
# 失敗したときは、次のように直す。
#   - 案内なら、見出しの前に文書の名前を付ける
#   - 案内でなければ、かぎ括弧を使わないか、別の語に言い換える
# 文書の名前と見出しの間（「の」の前後）に書ける空白は、半角の空白だけである。
# タブや全角の空白があると案内として拾わないので、見出しが無くても、閉じかぎ括弧が無くても失敗にならない。

TMP="$(mktemp -d "${TMPDIR:-/tmp}/doc_guide_test.XXXXXX")"
trap 'rm -rf "${TMP:?}"' EXIT

# 引数は、リポジトリの場所と、ファイルの一覧（NUL 区切り）。
# 拾った案内を「ok、ファイル:行、文書、見出し」、誤りを「ng、ファイル:行、理由」のタブ区切りで出力する。
# 文字はバイトの列のまま扱う（環境のロケールに左右させない）
cat > "$TMP/scan.pl" <<'E_PERL'
use strict;
use warnings;
my ($root, $list) = @ARGV;

sub slurp {
    my ($path) = @_;
    open(my $fh, '<', $path) or die "開けません: $path: $!\n";
    local $/;
    my $text = <$fh>;
    close($fh) or die "読めません: $path: $!\n";
    return defined $text ? $text : '';
}
sub plain { my ($s) = @_; $s =~ s/[\\`]//g; return $s; }

my @files = split /\0/, slurp($list);
my (%headings, %known, %same_name);
for my $doc (grep { /\.md\z/ } @files) {
    my $fence = '';
    $headings{$doc} = {};
    $same_name{$1}++ if $doc =~ m{([^/]+)\z};
    for (split /\n/, slurp("$root/$doc")) {
        if ($fence ne '') {
            $fence = '' if /^\s*(`{3,}|~{3,})\s*$/ && index($1, $fence) == 0;
        } elsif (/^\s*(`{3,}|~{3,})/) {
            $fence = $1;
        } elsif (/^#{1,6}\s+(.*?)(?:\s+#+)?\s*$/) {
            my $name = plain($1);
            $headings{$doc}{$name} = 1;
            $known{$name} = $doc if $doc =~ m{\Adocs/[^/]+\z};
        }
    }
}

my $quoted = qr/(?<quoted>「((?:(?!「|」).|(?&quoted))*)」)/;
for my $file (grep { m{\A(?:etc/|\.zsh/|Makefile\z)} } @files) {
    my @lines = split /\n/, slurp("$root/$file");
    for my $i (0 .. $#lines) {
        my $at = "$file:" . ($i + 1);
        my $line = $lines[$i];
        # 正しい形の案内を拾い、残りの部分で、拾えない書き方を探す
        while ($line =~ s/([A-Za-z0-9_.\/-]+\.md)\\?`? *の *$quoted/<案内>/) {
            my ($doc, $name) = ($1, plain($3));
            if (!$headings{$doc}) {
                next if ($same_name{$doc} || 0) > 1;
                print "ng\t$at\t文書がありません: $doc\n";
            } elsif (!$headings{$doc}{$name}) {
                print "ng\t$at\t$doc に見出しがありません: $name\n";
            } else {
                print "ok\t$at\t$doc\t$name\n";
            }
        }
        while ($line =~ /[A-Za-z0-9_.\/-]+\.md\\?`? *の *「/g) {
            print "ng\t$at\t見出しを囲む閉じかぎ括弧（」）がありません\n";
        }
        if ($line =~ /README\\?`? *の *「/) {
            print "ng\t$at\t文書の名前を .md まで書いてください\n";
            next;
        }
        if ($line =~ /(?:README|\.md)\\?`? *(?:の)? *\z/ && $i < $#lines && $lines[$i + 1] =~ /\A[\s#]*「/) {
            print "ng\t$at\t文書の名前と見出しを、1 行に書いてください\n";
        }
        while ($line =~ /$quoted/g) {
            my $name = plain($2);
            print "ng\t$at\t見出しの前に、文書の名前がありません: ${name}（$known{$name}）\n" if $known{$name};
        }
    }
}
E_PERL

# check DESCRIPTION COMMAND...
check() {
    local desc="$1"; shift
    if "$@"; then
        e_success "$desc"
    else
        e_failure "$desc"
        ERR=1
    fi
}
# check で間接的に呼ぶ
# shellcheck disable=SC2317,SC2329
is_equal() { [ "$1" = "$2" ] || { printf '期待: %s\n実際: %s\n' "$2" "$1" | e_indent; return 1; }; }

# scan ROOT LIST: 検査の結果を $TMP/out に書く
scan() { perl "$TMP/scan.pl" "$1" "$2" > "$TMP/out"; }
count() { awk -F '\t' -v kind="$1" '$1 == kind { n++ } END { print n + 0 }' "$TMP/out"; }
errors() { awk -F '\t' '$1 == "ng" { print $2 ": " $3 }' "$TMP/out"; }

repo_checks() {
    local file total uses broken title="zinit の固定"
    e_header "案内の文が指す文書と見出しが、実際にある"
    if ! write_repo_files "$TMP"; then
        e_failure "ファイルの一覧を作れない"
        ERR=1
        return 0
    fi
    check "すべてのファイルを調べられる" scan "$DOTPATH" "$TMP/files"
    total="$(count ok)"
    check "案内を 1 件以上拾う（${total} 件）" [ "$total" -gt 0 ]
    check "案内の文書と見出しが、すべて実際にある" is_equal "$(errors)" ""

    e_header "対照: 本物の文書の写しで、見出しの名前を変える"
    while IFS= read -r -d '' file; do
        case "$file" in
            etc/*|.zsh/*|Makefile|*.md) ;;
            *) continue ;;
        esac
        mkdir -p "$TMP/copy/$(dirname "$file")"
        cp "$DOTPATH/$file" "$TMP/copy/$file"
        printf '%s\0' "$file" >> "$TMP/copy.list"
    done < "$TMP/files"
    scan "$TMP/copy" "$TMP/copy.list"
    check "写しでも、同じ数の案内を拾い、誤りが無い" is_equal "$(count ok) $(count ng)" "$total 0"
    file=docs/troubleshooting.md
    uses="$(awk -F '\t' -v doc="$file" '$1 == "ok" && $3 == doc && $4 == "zinit の固定" { n++ } END { print n + 0 }' "$TMP/out")"
    check "名前を変える見出しへの案内がある（${uses} 件）" [ "$uses" -gt 0 ]
    sed 's/^## zinit の固定$/## zinit を固定する/' "$DOTPATH/$file" > "$TMP/copy/$file"
    scan "$TMP/copy" "$TMP/copy.list"
    check "見出しの名前を変えると、それを指す案内だけが、すべて失敗する" is_equal \
        "$(errors | grep -c "$file に見出しがありません: zinit の固定\$") $(count ng)" "$uses $uses"

    e_header "対照: 本物のスクリプトの写しで、案内の閉じかぎ括弧を消す"
    cp "$DOTPATH/$file" "$TMP/copy/$file"
    file=etc/doctor/checks/40_zsh.sh
    broken="$(grep -n "の「${title}」を見てください" "$DOTPATH/$file" | cut -d : -f 1)"
    check "閉じかぎ括弧を消す案内が、1 件ある" is_equal "$(printf '%s\n' "$broken" | grep -c .)" 1
    sed "s/の「${title}」を見てください/の「${title}を見てください/" "$DOTPATH/$file" > "$TMP/copy/$file"
    scan "$TMP/copy" "$TMP/copy.list"
    check "閉じかぎ括弧を消すと、その案内だけが失敗する" is_equal "$(count ok) $(errors)" \
        "$((total - 1)) $file:$broken: 見出しを囲む閉じかぎ括弧（」）がありません"
}

# expect_scan DESCRIPTION LINE WANT: etc/sample.sh の内容が LINE のときの結果（誤りの理由か、ok と見出し）を確かめる
expect_scan() {
    printf '%s\n' "$2" > "$TMP/fixture/etc/sample.sh"
    scan "$TMP/fixture" "$TMP/fixture.list"
    check "$1" is_equal "$(awk -F '\t' '{ print ($1 == "ok") ? "ok " $3 " " $4 : $3 }' "$TMP/out")" "$3"
}

# このファイルも検査の対象なので、試す文は、文書の名前と見出しを変数で組み立てる
form_checks() {
    local doc=docs/a.md none=docs/b.md name="直し方" bare=README word
    local root="$bare.md" design=docs/design/b.md short=a.md many=GUIDE.md
    local unclosed="見出しを囲む閉じかぎ括弧（」）がありません"
    e_header "案内の書き方ごとの結果"
    mkdir -p "$TMP/fixture/etc" "$TMP/fixture/docs/design" "$TMP/fixture/claude/x" "$TMP/fixture/claude/y"
    # shellcheck disable=SC2016
    printf '%s\n' '# 題名' '```bash' '# 注釈' '```' '### `x` の直し方' '## 直し方' '## 「警告」と出たとき' > "$TMP/fixture/$doc"
    echo '## Tests' > "$TMP/fixture/$root"
    echo '## 概要' > "$TMP/fixture/$design"
    echo '## 目的' | tee "$TMP/fixture/claude/x/$many" > "$TMP/fixture/claude/y/$many"
    printf '%s\0' "$doc" "$root" "$design" "claude/x/$many" "claude/y/$many" etc/sample.sh > "$TMP/fixture.list"
    expect_scan "見出しがある" "echo '$doc の「${name}」を見てください'" "ok $doc $name"
    expect_scan "見出しの深さが違い、バッククォートを含む" "# \`$doc\` の「\`x\` の${name}」" "ok $doc x の$name"
    expect_scan "見出しがかぎ括弧を含む" "# $doc の「「警告」と出たとき」" "ok $doc 「警告」と出たとき"
    expect_scan "1 行に 2 つある" "# $doc の「${name}」と、$doc の「題名」" "ok $doc $name"$'\n'"ok $doc 題名"
    expect_scan "見出しが無い" "# $doc の「${name}2」" "$doc に見出しがありません: ${name}2"
    expect_scan "コードブロックの中の注釈は、見出しではない" "# $doc の「注釈」" "$doc に見出しがありません: 注釈"
    expect_scan "文書が無い" "# $none の「${name}」" "文書がありません: $none"
    expect_scan "文書の名前に .md が無い" "# $bare の「無い見出し」" "文書の名前を .md まで書いてください"
    expect_scan "文書の名前があとにある" "# see 「${name}」 in $doc" "見出しの前に、文書の名前がありません: ${name}（${doc}）"
    expect_scan "閉じかぎ括弧が無い" "# $doc の「${name}を見てください" "$unclosed"
    expect_scan "閉じかぎ括弧が無く、文書の名前がバッククォートの中にある" "# \`$doc\` の「${name}" "$unclosed"
    expect_scan "かぎ括弧を含む見出しの、外側の閉じかぎ括弧が無い" "# $doc の「「警告」と出たとき" "$unclosed"
    expect_scan "閉じかぎ括弧が無い案内のあとに、正しい案内がある" "# $doc の「${name}と、$doc の「題名」" \
        "ok $doc 題名"$'\n'"$unclosed"
    expect_scan "閉じかぎ括弧が次の行にある" "# $doc の「${name}"$'\n'"# 」を見てください" "$unclosed"
    expect_scan "文書の名前のあとで改行している" "# $doc の"$'\n'"# 「無い見出し」" "文書の名前と見出しを、1 行に書いてください"
    expect_scan "ディレクトリを省いた名前で、文書が 1 つ" "# $short の「${name}」" "文書がありません: $short"
    expect_scan "ディレクトリを省いた名前で、文書がいくつもある" "# $many の「手引」で始まる行" ""
    for word in Tests 概要 目的; do
        expect_scan "docs/ の直下ではない文書の見出しと同じ語は、調べない: $word" "# 利用者が「${word}」と入力した場合" ""
    done
    expect_scan "docs/ の直下ではない文書の見出しも、案内なら確かめる" \
        "# $root の「Tests」と、$design の「概要」と、$root の「概要」" \
        "ok $root Tests"$'\n'"ok $design 概要"$'\n'"$root に見出しがありません: 概要"
    expect_scan "案内ではないかぎ括弧は、調べない" "# 「はい」と答える。$doc は別の文書" ""
}

test_require perl "案内の文の検査" || exit "$ERR"
can_list_repo_files "案内の文の検査" || exit "$ERR"
repo_checks
form_checks

if [ "$ERR" -eq 0 ]; then
    e_success "すべての案内の文の検査が成功しました"
else
    e_failure "一部の案内の文の検査が失敗しました"
fi
exit "$ERR"
