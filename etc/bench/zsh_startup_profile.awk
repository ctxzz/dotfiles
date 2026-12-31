# zsh_startup_loop.zsh の記録（DIR/trace）から、起動の内訳を集計する。設計: docs/design/04-startup.md
#
# 記録の 1 行は、コマンドを実行する直前の「時刻、深さ、行番号、名前、コマンド」である。次の行までの時間を、
# その行のものとする（途中で PS4 が変わったあとは、記録を読んだ時刻を使う）。名前は、設定ファイルの直接の行ではファイルのパス、関数の中では関数の名前になる。
# 出力は「種類、割合（1 万分率）、名前」のタブ区切り。コマンドの内容は、秘密の値を含みうるので、出力しない。
#
# 環境変数: HOME、RC_DIR（.zshenv、.zshrc などの場所）、RUNS（起動の回数）

BEGIN {
    FS = "\037"
    home = ENVIRON["HOME"]; rc_dir = ENVIRON["RC_DIR"]
    # eval "$(コマンド)" の形で実行するもの
    split("brew shellenv|path_helper -s|direnv hook|mise activate|zoxide init", evals, "|")
}

# unit_of NAME: NAME が設定ファイルのパスなら、表示する名前を返す。そうでなければ空を返す
function unit_of(name) {
    if (index(name, rc_dir "/.") == 1 && substr(name, length(rc_dir) + 2) ~ /^\.(zshenv|zprofile|zshrc|zlogin|zlogout)$/)
        return substr(name, length(rc_dir) + 2)
    # macOS では /etc、Debian と Ubuntu では /etc/zsh にある
    if (name ~ /^\/etc\/(zsh\/)?(zshenv|zprofile|zshrc|zlogin|zlogout)$/) return name
    if (name == home "/.zshrc.local") return ".zshrc.local"
    if (index(name, home "/.zsh/") == 1) return ".zsh/" substr(name, length(home) + 7)
    return ""
}

# item_of COMMAND: 名前を付けて表示する処理なら、その名前を返す
function item_of(command,    i) {
    for (i = 1; i in evals; i++)
        if (index(" " command " ", " " evals[i] " ") || index(command " ", "/" evals[i] " ")) return evals[i]
    if (command ~ /^fzf --zsh/) return "fzf --zsh（実行と、出力の読み込み）"
    if (command ~ /^compinit( |$)/) return "compinit"
    if (command ~ /^source .*\/zinit\.zsh['"]? *$/) return "zinit: 本体の読み込み"
    if (command ~ /^zinit light [A-Za-z0-9._\/-]+ *$/) { sub(/^zinit light /, "", command); sub(/ *$/, "", command); return "zinit: " command }
    if (command ~ /^zinit cdreplay/) return "zinit: cdreplay"
    return ""
}

# pure_line: pure（プロンプトテーマ）が変えた PS4 の行なら、もとの形に直して 1 を返す。色を除くと、
# 「+++ ファイル:行番号> コマンド」か「+++ ファイル:行番号 @関数:行番号> コマンド」で、+ の数が深さである
function pure_line(    head, command, plus) {
    if (!match($0, />\033\[[0-9;]*m /)) return 0
    head = substr($0, 1, RSTART - 1)
    command = substr($0, RSTART + RLENGTH)
    if (head !~ /^(\033\[|\+)/) return 0
    gsub(/\033\[[0-9;]*m/, "", head)
    if (!match(head, /^\+* /)) return 0
    plus = RLENGTH - 1
    head = substr(head, RLENGTH + 1)
    if (!match(head, /:[0-9]+$/)) return 0
    $0 = arrival "\037" plus "\037" substr(head, RSTART + 1) "\037" \
        (head ~ /:[0-9]+ @/ ? "" : substr(head, 1, RSTART - 1)) "\037" command
    return 1
}

# charge T: 前の行から T までの時間を、前の行の分に足す
function charge(t,    d) {
    d = t - last
    total += d
    by_unit[unit] += d
    if (line != "") { by_line[line] += d; by_part[line, part] += d }
    last = t
}

# 読んだ時刻の印を取り除く。行の途中にある印は、次の行からの時刻である
{
    arrival = next_arrival
    while ((at = index($0, "\035")) && (rest = index(substr($0, at + 1), "\035"))) {
        next_arrival = substr($0, at + 1, rest - 1)
        if (at == 1) arrival = next_arrival
        $0 = substr($0, 1, at - 1) substr($0, at + rest + 1)
    }
    at = index($0, "\036")
    if (at) $0 = substr($0, at + 1)
    # 複数の行にわたるコマンドの続きと、起動した zsh の出力は、読み飛ばす
    else if (!open || !pure_line()) next
}

$1 == "B" { if (open) bad = 1; open = 1; seen = ended = 0; last = $2; unit = "zsh 本体の起動"; line = ""; part = ""; next }

$1 == "E" { charge($2); if (!open || !seen || !ended || $3 > 128) bad = 1; open = 0; runs++; next }

{
    if (!open || $1 !~ /^[0-9]+\.[0-9]+$/) { bad = 1; next }
    charge($1)
    depth = $2; number = $3; name = $4
    command = substr($0, length($1 $2 $3 $4) + 5)

    label = unit_of(name)
    if (label != "") {
        if (label == ".zshrc") seen = 1
        unit = label
        if (line != label ":" number) { line = label ":" number; part = "" }
        # eval の中身にもコマンドの名前が現れるので、先に見る
        if (command ~ /^eval /) { if (part == "run") part = "eval" }
        else if ((found = item_of(command)) != "") { item[line] = found; part = "run" }
        # 関数の定義は記録に出ない。ファイルを読む時間を .zshrc の分にしないよう、source の行で切り替える
        if (label == ".zshrc" && command ~ /^(source|\.) .*\/\.zsh\/[0-9][A-Za-z0-9_.-]*\.(sh|zsh)['"]? *$/) {
            sub(/^.*\/\.zsh\//, "", command); sub(/['"]? *$/, "", command)
            unit = ".zsh/" command
            line = unit ":読み込み"
        }
    } else if (depth <= 1 && name ~ /^\//) {
        unit = "そのほかの設定ファイル"; line = ""
    } else if (depth == 0) {
        unit = "zsh 本体の終了"; line = ""; ended = 1
    }
}

function row(kind, value, label) { printf "%s\t%.0f\t%s\n", kind, value / total * 10000, label }

END {
    if (bad || open || runs != ENVIRON["RUNS"] + 0 || total <= 0) {
        print "記録の形式が違うか、最後まで記録されていません" > "/dev/stderr"
        exit 1
    }
    printf "mean\t%.0f\t1 回の平均（マイクロ秒）\n", total / runs * 1000000
    for (u in by_unit) row("file", by_unit[u], u (u == ".zshrc" ? "（本体）" : ""))
    for (l in by_line) {
        row("line", by_line[l], l)
        if (!(l in item)) continue
        if ((l, "eval") in by_part) {
            items[item[l] "（実行）"] += by_line[l] - by_part[l, "eval"]
            items[item[l] "（eval）"] += by_part[l, "eval"]
        } else items[item[l]] += by_line[l]
    }
    for (i in items) row("item", items[i], i)
}
