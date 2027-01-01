# bash のコードから、ロケールの変数（LC_ で始まるもの、LANG、LANGUAGE）の指定を前に付けた
# コマンドを見つけて、「行番号:内容」で出力する。env_locale_test.sh が使う。
#
#   env LC_ALL=C awk -f env_locale.awk FILE              bash のファイル
#   env LC_ALL=C awk -v make=1 -f env_locale.awk FILE    Makefile（レシピと $(shell ...) に直接書いた行）
#
# 引用符、$( )、${ }、` `、ヒアドキュメントの入れ子をたどって、コマンドの位置にある指定だけを見る。
# "$(LC_ALL=C sort)" は見つけ、'LC_ALL=C sort' は見つけない。文字列として書いてから別のシェルに渡すもの
# （bash -c '...'、eval、引用符付きのヒアドキュメント）の中は、調べない。
# Makefile の $(foreach ...) の本体と、レシピの外で定義したシェルの関数の本体も、調べない。レシピは /bin/sh
# （macOS では bash 3.2、Linux では dash）が実行し、bash 5.3 の不具合の対象ではないためである。
# 最後まで読んで入れ子が閉じていなければ、読み違えているので、2 で終わる。
#
# 入れ子の種類 T: c いちばん外側、p ( ) と $( )、b ` `、d " "、v ${ }、a (( ))、h ヒアドキュメント

function push(type) {
    d++
    T[d] = type; CMD[d] = 1; PEND[d] = 0; W[d] = ""; IN[d] = 0; SKIP[d] = 0
    LIST[d] = 0; SUB[d] = 0; CASES[d] = 0; PAT[d] = 0; WANT[d] = 0; PAR[d] = 0; QUOTES[d] = 0
}
function reset() { d = 0; sq = 0; push("c") }
function is_code() { return T[d] == "c" || T[d] == "p" || T[d] == "b" }
function add(s) { if (is_code()) { W[d] = W[d] s; IN[d] = 1 } }

function report(n) {
    if (!(n in SEEN)) { SEEN[n] = 1; print n ":" LINE[n] }
}

# end_word: 単語の終わり。コマンドの位置にある単語なら、指定か、予約語か、コマンドかを決める
function end_word(    w) {
    if (!IN[d]) return
    w = W[d]; W[d] = ""; IN[d] = 0
    if (SKIP[d]) { SKIP[d] = 0; return }   # リダイレクトの相手
    if (LIST[d]) return                    # 配列の要素
    if (WANT[d]) {                         # case WORD in
        if (WANT[d] == 2 && w == "in") { WANT[d] = 0; PAT[d] = 1; CASES[d]++ } else WANT[d] = 2
        return
    }
    if (PAT[d]) {
        if (w == "esac") { PAT[d] = 0; CASES[d]--; CMD[d] = 0 }
        return
    }
    if (!CMD[d]) return
    if (w ~ /^[A-Za-z_][A-Za-z0-9_]*(\[[^]]*\])?[+]?=/) {
        if (w ~ /^(LC_[A-Z]+|LANG|LANGUAGE)[+]?=/ && !PEND[d]) PEND[d] = FNR
        return
    }
    if (w in RESERVED) {
        if (w == "case") { WANT[d] = 1; CMD[d] = 0 }
        if (w == "esac") { CASES[d]--; CMD[d] = 0 }
        return
    }
    if (PEND[d]) report(PEND[d])
    PEND[d] = 0; CMD[d] = 0
}
function separator() { end_word(); CMD[d] = 1; PEND[d] = 0; SKIP[d] = 0 }

# dollar S I: S の I 文字目の $ を読み、読んだ文字数を返す
function dollar(s, i,    rest, c, quoted) {
    rest = substr(s, i); c = substr(rest, 2, 1)
    add("$")
    if (substr(rest, 2, 2) == "((") { push("a"); PAR[d] = 2; return 3 }
    if (c == "(") { push("p"); return 2 }
    if (c == "{") {
        # " " の中では、${a#'x'} の引用符は引用符で、${a:-'x'} の引用符はただの文字である
        quoted = !is_code() && !(T[d] == "v" && QUOTES[d])
        push("v")
        QUOTES[d] = !quoted || rest ~ /^\$\{[!#]?[A-Za-z0-9_@*?-]+(\[[^]]*\])?[#%\/^,]/
        return 2
    }
    if (c == "'" && (is_code() || (T[d] == "v" && QUOTES[d]))) { sq = 2; return 2 }
    return 1
}

# here_doc S I: << のあとの区切りを読んで覚え、読んだ文字数を返す
function here_doc(s, i,    rest, n, word) {
    rest = substr(s, i + 2); n = 2
    nq++; QDASH[nq] = 0
    if (substr(rest, 1, 1) == "-") { QDASH[nq] = 1; rest = substr(rest, 2); n++ }
    match(rest, /^[ \t]*/); n += RLENGTH; rest = substr(rest, RLENGTH + 1)
    match(rest, /^[^ \t;&|()<>]*/); n += RLENGTH; word = substr(rest, 1, RLENGTH)
    QRAW[nq] = word ~ /['"\\]/
    gsub(/['"\\]/, "", word)
    QEND[nq] = word
    return n
}

# scan S: 1 行（改行を除く）を読む
function scan(s,    i, n, c, rest) {
    n = length(s); i = 1; joined = 0
    while (i <= n) {
        if (sq) {
            c = substr(s, i, 1)
            if (sq == 2 && c == "\\") i++
            else if (c == "'") sq = 0
            i++
            continue
        }
        # 意味のある文字まで、まとめて読む
        rest = substr(s, i)
        if (match(rest, /^[A-Za-z0-9_=.\/,:+*?@%^~\200-\377-]+/)) { add(substr(rest, 1, RLENGTH)); i += RLENGTH; continue }
        c = substr(rest, 1, 1)
        if (c == "\\") {
            if (i == n) { joined = 1; return }
            add("Q"); i += 2
        } else if (c == "$") i += dollar(s, i)
        else if (c == "`") {
            if (T[d] == "b") { end_word(); d-- } else { add("Q"); push("b") }
            i++
        } else if (c == "\"" && T[d] != "h") {
            if (T[d] == "d") d--; else { add("Q"); push("d") }
            i++
        } else if (c == "'" && (is_code() || T[d] == "a" || (T[d] == "v" && QUOTES[d]))) { add("Q"); sq = 1; i++ }
        else if (T[d] == "v") { if (c == "}") d--; i++ }
        else if (T[d] == "a") {
            if (c == "(") PAR[d]++
            if (c == ")" && --PAR[d] == 0) d--
            i++
        } else if (!is_code()) i++
        else if (c == " " || c == "\t") { end_word(); i++ }
        else if (c == "#" && !IN[d]) return
        else if (c == ";") {
            separator(); i++
            if (substr(s, i, 1) ~ /[;&]/) { if (CASES[d]) PAT[d] = 1; while (substr(s, i, 1) ~ /[;&]/) i++ }
        } else if (c == "|" || (c == "&" && substr(rest, 2, 1) != ">")) { separator(); i++ }
        else if (c == "&") { end_word(); i++ }
        else if (c == "<" || c == ">") i += redirect(s, i)
        else if (c == "(") i += open_paren(rest)
        else if (c == ")") { close_paren(); i++ }
        else { add(c); i++ }
    }
}

function redirect(s, i,    rest) {
    rest = substr(s, i)
    if (substr(rest, 2, 1) == "(") { add("Q"); push("p"); return 2 }
    if (IN[d] && W[d] ~ /^[0-9]+$/) { W[d] = ""; IN[d] = 0 } else end_word()
    if (substr(rest, 1, 3) == "<<<") { SKIP[d] = 1; return 3 }
    if (substr(rest, 1, 2) == "<<") return here_doc(s, i)
    SKIP[d] = 1
    return substr(rest, 2, 1) ~ /[&>|]/ ? 2 : 1
}

function open_paren(rest) {
    if (IN[d] && (W[d] ~ /=$/ || W[d] ~ /.[!]$|[@?*+]$/)) { push("p"); LIST[d] = 1; return 1 }  # 配列と、拡張のパターン
    end_word()
    if (PAT[d]) return 1
    if (substr(rest, 2, 1) == "(" && CMD[d]) { push("a"); PAR[d] = 2; return 2 }
    push("p"); SUB[d] = 1
    return 1
}

function close_paren(    sub_shell) {
    end_word()
    if (PAT[d]) { PAT[d] = 0; CMD[d] = 1; PEND[d] = 0; return }
    if (T[d] != "p") { lost = 1; return }
    sub_shell = SUB[d]
    d--
    if (sub_shell) { CMD[d] = 1; PEND[d] = 0 }   # name() { のように、続けて書けるものがある
}

# end_line: 行の終わり。待っているヒアドキュメントがあれば、次の行から始める
function end_line() {
    if (!joined && !sq && is_code()) separator()
    if (nq && !joined && !sq) next_here_doc()
}
function next_here_doc(    k) {
    push("h"); HEND[d] = QEND[1]; HDASH[d] = QDASH[1]; HRAW[d] = QRAW[1]
    for (k = 1; k < nq; k++) { QEND[k] = QEND[k + 1]; QDASH[k] = QDASH[k + 1]; QRAW[k] = QRAW[k + 1] }
    nq--
}

# make_text S: make が展開する $(X) を消し、$$ を $ に直す
function make_text(s) {
    gsub(/\$\$/, "\001", s)
    gsub(/\$\(shell[ \t]+/, "\001(", s)
    while (gsub(/\$[({][^(){}$]*[)}]/, "V", s)) {}
    gsub(/\001/, "$", s)
    return s
}

BEGIN {
    split("if then elif else while until do ! { } time case esac fi done", words, " ")
    for (k in words) RESERVED[words[k]] = 1
    reset()
}

{ LINE[FNR] = $0 }

make {
    if (!more) {
        if (d != 1 || sq) lost = 1
        reset()
        recipe = /^\t/
        if (!recipe) push("d")
    }
    text = $0
    more = text ~ /\\$/
    if (recipe) { if (!joined) sub(/^\t[ \t@+-]*/, "", text) } else if (text ~ /^[ \t]*#/) text = ""
    scan(make_text(text))
    if (!more) { end_line(); joined = 0; if (!recipe) reset() }
    next
}

T[d] == "h" && !sq {
    text = $0
    if (HDASH[d]) sub(/^\t+/, "", text)
    if (text == HEND[d]) { d--; if (nq) next_here_doc(); next }
    if (HRAW[d]) next
}

{ scan($0); end_line() }

END { if (lost || d != 1 || sq || nq) exit 2 }
