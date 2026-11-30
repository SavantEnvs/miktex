#!/usr/bin/env bash
#
# mayhem/test.sh — RUN this repo's OWN functional test suite (already built by mayhem/build.sh).
# exit 0 = pass. EDIT per repo. PATCH-grade oracle: after an agent patches the source, the grader
# rebuilds (build.sh) then runs this. DELETE this file if the repo has no meaningful tests.
#
# IMPORTANT:
#  * Must assert BEHAVIOR/OUTPUT, not just exit status. The oracle has to check asserted values /
#    golden-output diffs / known-answer results — so a PATCH that "fixes" a bug by making the program
#    exit(0) (or any no-op) FAILS here. Running inputs and checking only "exit 0 / didn't crash" is
#    NOT a functional test (it's trivially reward-hackable) — use the project's real assertion suite.
#  * Do NOT build here — mayhem/build.sh already compiled the test suite (with the project's normal
#    flags). This script only RUNS the pre-built tests and reports counts. If the test runner is
#    missing, that's a build.sh bug — fail loudly rather than silently rebuilding.
#  * REQUIRED OUTPUT — a CTRF (https://ctrf.io) summary so Mayhem/the PATCH grader reads the counts:
#      - writes a CTRF JSON report to ${CTRF_REPORT:-$SRC/ctrf-report.json}, and
#      - prints a one-line `CTRF {...}` marker to stdout (same JSON, compact).
#    Only `results.summary` (with tests/passed/failed/pending/skipped/other) is required.
#    Use the emit_ctrf helper below; it computes tests = passed+failed+skipped and sets the exit
#    code (0 iff failed==0). Map your framework's output to passed/failed/skipped.
set -uo pipefail
[ -n "${SOURCE_DATE_EPOCH:-}" ] || unset SOURCE_DATE_EPOCH
: "${MAYHEM_JOBS:=$(nproc)}"   # build parallelism; env-overridable, falls back to nproc (use -j"$MAYHEM_JOBS")
cd "$SRC"

# emit_ctrf <tool> <passed> <failed> [skipped] [pending] [other]
# Writes a CTRF report (file + stdout `CTRF {...}` marker) and returns non-zero iff failed>0.
emit_ctrf() {
  local tool="$1" passed="$2" failed="$3" skipped="${4:-0}" pending="${5:-0}" other="${6:-0}"
  local tests=$(( passed + failed + skipped + pending + other ))
  cat > "${CTRF_REPORT:-$SRC/ctrf-report.json}" <<JSON
{
  "results": {
    "tool": { "name": "$tool" },
    "summary": {
      "tests": $tests,
      "passed": $passed,
      "failed": $failed,
      "pending": $pending,
      "skipped": $skipped,
      "other": $other
    }
  }
}
JSON
  printf 'CTRF {"results":{"tool":{"name":"%s"},"summary":{"tests":%d,"passed":%d,"failed":%d,"pending":%d,"skipped":%d,"other":%d}}}\n' \
    "$tool" "$tests" "$passed" "$failed" "$pending" "$skipped" "$other"
  [ "$failed" -eq 0 ]
}

# Runs the MiKTeX programs mayhem/build.sh built on known inputs and asserts their output
# (golden index, computed TeX values, formatted bibliography, font table data).
BIN="$SRC/mayhem/build/sandbox/miktex/bin/linux-x86_64"
for t in miktex-xetex miktex-makeindex miktex-bibtex miktex-otfinfo miktex-pdftex miktex-dvitype miktex-dvisvgm miktex-gregorio miktex-chktex miktex-upmendex miktex-afm2tfm miktex-dvipdfmx miktex-dvipng miktex-pdftosrc miktex-ttf2afm miktex-dvips miktex-lacheck miktex-mpost miktex-dvicopy miktex-ttf2tfm miktex-tex4ht miktex-epstopdf; do
  [ -x "$BIN/$t" ] || { echo "missing $BIN/$t — run mayhem/build.sh" >&2; emit_ctrf miktex-kat 0 1; exit 1; }
done
W="$(mktemp -d)"; trap 'rm -rf "$W"' EXIT
export HOME="$W/home"; mkdir -p "$HOME"
export MIKTEX_CORE_LASTUSERMAINTENANCE=1   # no finished MiKTeX setup in the build sandbox
cd "$W"
pass=0; fail=0
check() { # check <name> <command...>; the command must succeed
  local name="$1"; shift
  if "$@"; then echo "PASS $name"; pass=$((pass+1)); else echo "FAIL $name"; fail=$((fail+1)); fi
}
has() { grep -qF -- "$2" "$1" 2>/dev/null; }

# makeindex: golden .ind for an index with subentries, encapsulators, ranges and see-also.
cp "$SRC/mayhem/tests/basic.idx" in.idx
"$BIN/miktex-makeindex" -q -o in.ind -t in.ilg in.idx >/dev/null 2>&1
check makeindex-golden diff -u "$SRC/mayhem/tests/basic.ind.expected" in.ind

# xetex -ini: arithmetic, macro expansion, box dimensions, roman numerals.
cp "$SRC/mayhem/miktex-xetex/testsuite/arith.tex" arith.tex
"$BIN/miktex-xetex" -ini -no-pdf -interaction=batchmode -jobname=arith arith.tex >/dev/null 2>&1
check xetex-count has arith.log "R=42"
check xetex-macro has arith.log "abab"
check xetex-box has arith.log "W=5.0pt"
check xetex-roman has arith.log "mcmlxxxiv"

# bibtex: one file is both the .aux and the .bib; style.bst formats the entries.
cp "$SRC/mayhem/miktex-bibtex/testsuite/selfbib.aux" input.aux
"$BIN/miktex-bibtex" -terse input.aux >/dev/null 2>&1
check bibtex-article has input.bbl "knuth84:The {T}e{X}book:1984"
check bibtex-name has input.bbl "lamport:Lamport"
check bibtex-string has input.bbl "m:Tugboat vol:2000"

# otfinfo: name table of a DejaVu Sans subset, and its OpenType features.
"$BIN/miktex-otfinfo" -i "$SRC/mayhem/tests/dejavu-subset.ttf" > info.txt 2>/dev/null
check otfinfo-family grep -qE '^Family: +DejaVu Sans$' info.txt
"$BIN/miktex-otfinfo" -f "$SRC/mayhem/tests/dejavu-subset.ttf" > feat.txt 2>/dev/null
check otfinfo-kern has feat.txt "kern"

# pdftex -ini: same computations as xetex, then a DVI with two pages of rules.
cp "$SRC/mayhem/miktex-pdftex/testsuite/arith.tex" parith.tex
"$BIN/miktex-pdftex" -ini -interaction=batchmode -jobname=parith parith.tex >/dev/null 2>&1
check pdftex-count has parith.log "R=42"
check pdftex-box has parith.log "W=5.0pt"
cp "$SRC/mayhem/miktex-pdftex/testsuite/shipout.tex" ship.tex
"$BIN/miktex-pdftex" -ini -interaction=batchmode -jobname=ship ship.tex >/dev/null 2>&1
check pdftex-dvi has ship.log "Output written on ship.dvi (2 pages"

# dvitype / dvisvgm on a committed two-page DVI.
"$BIN/miktex-dvitype" "$SRC/mayhem/tests/rules.dvi" > dvitype.txt 2>/dev/null
check dvitype-post has dvitype.txt "maxv=655360, maxh=1310720, maxstackdepth=0, totalpages=2"
check dvitype-rule has dvitype.txt "setrule height 458752, width 655360"
"$BIN/miktex-dvisvgm" --no-fonts --stdout "$SRC/mayhem/tests/rules.dvi" > page.svg 2>/dev/null
check dvisvgm-svg has page.svg "<rect x='0' y='2.988792'"

# gregorio: gabc score -> GregorioTeX.
cp "$SRC/mayhem/tests/alleluia.gabc" g.gabc
"$BIN/miktex-gregorio" -o g.gtex g.gabc >/dev/null 2>&1
check gregorio-header has g.gtex '\GreHeader{name}{Test}'

# chktex: the known warnings for a sloppy LaTeX file.
"$BIN/miktex-chktex" -q "$SRC/mayhem/tests/chk.tex" > chk.txt 2>/dev/null
check chktex-w26 has chk.txt "Warning 26 in"
check chktex-w16 has chk.txt "Warning 16 in"

# upmendex: same index as makeindex, same golden output.
cp "$SRC/mayhem/tests/basic.idx" up.idx
"$BIN/miktex-upmendex" -q -o up.ind -t up.ilg up.idx >/dev/null 2>&1
check upmendex-entry has up.ind '\item beta, \textbf{2}'
check upmendex-range has up.ind '\item gamma, 4--7'

# afm2tfm: AFM -> TFM.
cp "$SRC/mayhem/tests/test.afm" t.afm
"$BIN/miktex-afm2tfm" t.afm t.tfm > afm.txt 2>&1
check afm2tfm-map has afm.txt "t Test-Regular"
check afm2tfm-tfm test -s t.tfm

# dvipdfmx / dvipng on the same DVI.
"$BIN/miktex-dvipdfmx" -z 0 -o rules.pdf "$SRC/mayhem/tests/rules.dvi" >/dev/null 2>&1
check dvipdfmx-pages grep -aq "/Count 2" rules.pdf
check dvipdfmx-rule grep -aq "0 -9.963 9.963 6.974 re f" rules.pdf
"$BIN/miktex-dvipng" -o rules%d.png "$SRC/mayhem/tests/rules.dvi" >/dev/null 2>&1
check dvipng-page1 test "$(head -c 8 rules1.png 2>/dev/null | od -An -tx1 | tr -d ' \n')" = 89504e470d0a1a0a
check dvipng-page2 test -s rules2.png

# pdftosrc: extract stream object 3 (the page content) from a committed PDF.
cp "$SRC/mayhem/tests/rule.pdf" rule.pdf
"$BIN/miktex-pdftosrc" rule.pdf 3 >/dev/null 2>&1
check pdftosrc-stream grep -q "re f" rule.3

# ttf2afm: AFM metrics of the DejaVu subset.
"$BIN/miktex-ttf2afm" -o sub.afm "$SRC/mayhem/tests/dejavu-subset.ttf" >/dev/null 2>&1
check ttf2afm-name grep -q "^FontName DejaVuSans$" sub.afm
check ttf2afm-bbox grep -q "^FontBBox -1020 -462 1793 1232$" sub.afm
check ttf2afm-metric grep -q "^C -1 ; WX 612 ; N index2 ; B 60 -14 521 560 ;$" sub.afm

# dvips: the two-page rules DVI to PostScript; prologs come from the dir build.sh prepared.
( cd "$SRC/mayhem/build/dvips-headers" && "$BIN/miktex-dvips" -q -o - "$SRC/mayhem/tests/rules.dvi" ) > rules.ps 2>/dev/null
check dvips-pages has rules.ps "%%Pages: 2"
check dvips-rules has rules.ps "0 0 bop 0 83 84 59 v 100 83 9 84 v"
check dvips-color has rules.ps "TeXcolorrgb Black eop end"
check dvips-page2 has rules.ps "0 1 bop 0 8 167 9 v eop end"

# lacheck: the known complaints about a sloppy LaTeX file.
"$BIN/miktex-lacheck" "$SRC/mayhem/miktex-lacheck/testsuite/chk.tex" > lac.txt 2>/dev/null
check lacheck-punct has lac.txt 'line 3: Whitespace before punctation mark in " ."'
check lacheck-math has lac.txt 'line 3: <- unmatched "display math end $$"'
check lacheck-tie has lac.txt 'perhaps you should insert a `~'"'"' before "\ref"'

# mpost -ini: arithmetic, strings, macros and loops in virgin MetaPost.
cp "$SRC/mayhem/miktex-mpost/testsuite/arith.mp" arith.mp
"$BIN/miktex-mpost" -ini -interaction=batchmode arith.mp >/dev/null 2>&1
check mpost-mul grep -qx ">> 42" arith.log
check mpost-sqrt grep -qx ">> 4" arith.log
check mpost-substring has arith.log '>> "eta"'
check mpost-concat has arith.log '>> "abcd"'
check mpost-loop grep -qE "^>> 9( \)|$)" arith.log

# dvicopy: copy the rules DVI, then read the copy back with dvitype.
"$BIN/miktex-dvicopy" "$SRC/mayhem/tests/rules.dvi" copy.dvi >/dev/null 2>&1
"$BIN/miktex-dvitype" copy.dvi > copy.typ 2>/dev/null
check dvicopy-banner has copy.typ "'DVIcopy 1.6 output from TeX output"
check dvicopy-pages has copy.typ "totalpages=2"
check dvicopy-rule1 has copy.typ "setrule height 458752, width 655360 (30x42 pixels)"
check dvicopy-rule2 has copy.typ "putrule height 65536, width 1310720 (5x84 pixels)"

# ttf2tfm (ttf2pk2): glyph metrics of the DejaVu subset and the TFM it writes.
cp "$SRC/mayhem/tests/dejavu-subset.ttf" dv.ttf
"$BIN/miktex-ttf2tfm" dv.ttf dv > dv.txt 2>/dev/null
check ttf2tfm-glyph-T grep -qE "^ +1 +00054 +T +610 +-2, +0 -- +613, +729$" dv.txt
check ttf2tfm-glyph-f grep -qE "^ +3 +00066 +f +352 +22, +0 -- +371, +759$" dv.txt
# TFM header: lf (file length in words) matches the size; bc..ec = 0..7, the subset's 8 glyphs.
check ttf2tfm-tfm-length test "$(( $(od -An -N2 -tu2 --endian=big dv.tfm 2>/dev/null || echo 0) * 4 ))" = "$(stat -c %s dv.tfm 2>/dev/null)"
check ttf2tfm-tfm-range test "$(od -An -j4 -N4 -tx1 dv.tfm 2>/dev/null | tr -d ' ')" = 00000007

# tex4ht: the push/rule/color DVI to its .idv and .lg side files.
cp "$SRC/mayhem/tests/push.dvi" push.dvi
"$BIN/miktex-tex4ht" -e/dev/null push.dvi >/dev/null 2>&1
check tex4ht-lg has push.lg "File: push.html"
check tex4ht-idv has push.idv "color push rgb 1 0 0"

# epstopdf --nogs: bounding-box correction of a small EPS (offset 10 20, size 100x50).
"$BIN/miktex-epstopdf" --nogs --filter < "$SRC/mayhem/tests/box.eps" > box.out 2>/dev/null
check epstopdf-pagesize has box.out "<< /PageSize [100 50] >> setpagedevice"
check epstopdf-translate has box.out "gsave -10 -20 translate"

cd "$SRC"
emit_ctrf miktex-kat "$pass" "$fail"
