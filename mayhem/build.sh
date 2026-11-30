#!/usr/bin/env bash
#
# mayhem/build.sh — build MiKTeX (sanitized + SanCov) and the fuzz targets.
#
# One CMake/Ninja build in mayhem/build (gitignored by mayhem/.gitignore). The whole project is
# compiled with $SANITIZER_FLAGS + -fsanitize=fuzzer-no-link + $DEBUG_FLAGS, so the programs Mayhem
# runs (miktex-xetex, miktex-dvips, miktex-mpost, ...) and the libmiktex-*.so they
# load are instrumented. MiKTeX's build-time translators under BuildUtilities/ (c4p, ctangle, ...)
# are compiled without sanitizers by mayhem/host-tools-unsanitized.cmake.
# The same binaries are the functional oracle (mayhem/test.sh asserts their outputs).
set -euo pipefail
[ -n "${SOURCE_DATE_EPOCH:-}" ] || unset SOURCE_DATE_EPOCH

: "${SANITIZER_FLAGS=-fsanitize=address,undefined -fno-sanitize-recover=all -fno-omit-frame-pointer}"
: "${DEBUG_FLAGS:=-g -gdwarf-3}"
: "${CC:=clang}" ; : "${CXX:=clang++}" ; : "${LIB_FUZZING_ENGINE:=-fsanitize=fuzzer}"
: "${MAYHEM_JOBS:=$(nproc)}"
: "${SRC:=/mayhem}"
export CC CXX

cd "$SRC"
B="$SRC/mayhem/build"
mkdir -p "$B"

# UBSan's vptr check needs RTTI that MiKTeX's hidden-visibility libraries do not export
# (undefined `typeinfo for MiKTeX::Util::Tokenizer` at link time), so that one check is off.
UB_RELAX=""
case "$SANITIZER_FLAGS" in *undefined*) UB_RELAX="-fno-sanitize=vptr" ;; esac
FLAGS="$SANITIZER_FLAGS $UB_RELAX -fsanitize=fuzzer-no-link $DEBUG_FLAGS"
LDSAN=""
case "$SANITIZER_FLAGS" in *address*) LDSAN="-fsanitize=address" ;; esac
case "$SANITIZER_FLAGS" in *undefined*) LDSAN="$LDSAN -fsanitize=undefined" ;; esac

# LeakSanitizer off for every binary (fuzz targets, programs, standalone reproducers).
$CXX $SANITIZER_FLAGS $DEBUG_FLAGS -c "$SRC/mayhem/lsan_off.cc" -o "$B/lsan_off.o"

# Running from the build sandbox there is no finished MiKTeX setup; without a maintenance stamp
# every MiKTeX program (including build-time ctangle) stops with "fresh TeX installation".
# MiKTeX reads config values from MIKTEX_<SECTION>_<VALUE> environment variables.
export MIKTEX_CORE_LASTUSERMAINTENANCE=1

# MiKTeX takes its version stamp from git; the tree may be owned by another uid in a re-run.
export GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=safe.directory GIT_CONFIG_VALUE_0='*'

cmake -G Ninja -S "$SRC" -B "$B" \
  -DWITH_UI_QT=OFF -DMIKTEX_MPM_AUTO_INSTALL=OFF \
  -DUSE_SYSTEM_POPPLER=OFF -DUSE_SYSTEM_POPPLER_QT=OFF \
  -DCMAKE_BUILD_TYPE=Release -DCMAKE_C_FLAGS_RELEASE=-O1 -DCMAKE_CXX_FLAGS_RELEASE=-O1 \
  -DCMAKE_C_FLAGS="$FLAGS" -DCMAKE_CXX_FLAGS="$FLAGS" \
  -DCMAKE_EXE_LINKER_FLAGS="$LDSAN $B/lsan_off.o" -DCMAKE_SHARED_LINKER_FLAGS="$LDSAN" \
  -DCMAKE_PROJECT_INCLUDE="$SRC/mayhem/host-tools-unsanitized.cmake"

# Build-time only: the generated tools (tangle, ...) link the sanitized libmiktex-core, whose
# FileNameDatabase::SplitPath does an overlapping memcpy (self-assignment of a PathName) and whose
# helpers leak. Neither may stop the build; the fuzz targets run under Mayhem's own ASAN_OPTIONS.
export ASAN_OPTIONS=detect_leaks=0:replace_intrin=0:intercept_intrin=0
# The build runs MiKTeX tools (initctangle, tangle, ...) in parallel, and the first ones to start
# race to create the sandbox's data dir and file-name database ("File exists: .../sandbox/miktex/data").
# Run the first generator step alone so the sandbox is initialised before the parallel build.
ninja -C "$B" -j"$MAYHEM_JOBS" initctangle
ninja -C "$B" -j1 BuildUtilities/cweb/common.c
TARGETS="miktex-xetex miktex-makeindex miktex-bibtex miktex-otfinfo miktex-pdftex miktex-dvitype miktex-dvisvgm miktex-gregorio miktex-chktex miktex-upmendex miktex-afm2tfm miktex-dvipdfmx miktex-dvipng miktex-pdftosrc miktex-ttf2afm miktex-dvips miktex-lacheck miktex-mpost miktex-dvicopy miktex-ttf2tfm miktex-tex4ht miktex-epstopdf miktex-core miktex-archive"
# shellcheck disable=SC2086
ninja -C "$B" -j"$MAYHEM_JOBS" $TARGETS
unset ASAN_OPTIONS

BIN="$B/sandbox/miktex/bin/linux-x86_64"
for t in $TARGETS; do case "$t" in miktex-core|miktex-archive) continue ;; esac; [ -x "$BIN/$t" ]; done

# dvips prolog dir. The tree ships only tex.lpro (the unsqueezed tex.pro); special.pro, color.pro &c.
# come from a MiKTeX package that the sandbox does not have. dvips looks for headers in its cwd only
# (DVIPSHEADERS is not honoured here), so its Mayhemfile runs in this dir. Empty prologs are fine:
# dvips copies a header into the PostScript verbatim and never parses it.
H="$B/dvips-headers"
rm -rf "$H"; mkdir -p "$H"
cp "$SRC/Programs/DviWare/dvips/source/tex.lpro" "$H/tex.pro"
for p in special color finclude texps crop hps; do : > "$H/$p.pro"; done

# libFuzzer harness over MiKTeX::Core::Cfg::Read (the INI parser) + its standalone reproducer.
INC="-DHAVE_CONFIG_H -DMIKTEX -DMIKTEX_UNIX -DMIKTEX_CORE_SHARED -DMIKTEX_MD5_SHARED -DMIKTEX_TRACE_SHARED -DMIKTEX_UTIL_SHARED
  -I$SRC/include -I$B/include
  -I$B/Libraries/MiKTeX/Core/include -I$SRC/Libraries/MiKTeX/Core/include
  -I$B/Libraries/MiKTeX/Configuration/include -I$SRC/Libraries/MiKTeX/Configuration/include
  -I$B/Libraries/MiKTeX/Util/include -I$SRC/Libraries/MiKTeX/Util/include
  -I$B/Libraries/3rd/md5/include -I$SRC/Libraries/MiKTeX/Trace/include"
LIBS="-Wl,-rpath,$BIN -L$BIN -lmiktex-core -lmiktex-util -lmiktex-md5 -lmiktex-trace"
$CC $SANITIZER_FLAGS $DEBUG_FLAGS -x c -c "$STANDALONE_FUZZ_MAIN" -o "$B/standalone_main.o"
# shellcheck disable=SC2086
$CXX $SANITIZER_FLAGS $UB_RELAX $DEBUG_FLAGS $LIB_FUZZING_ENGINE -std=gnu++17 $INC \
  "$SRC/mayhem/harnesses/cfg_read_fuzzer.cpp" "$B/lsan_off.o" $LIBS -o "$SRC/mayhem/build/cfg_read_fuzzer"
# shellcheck disable=SC2086
$CXX $SANITIZER_FLAGS $UB_RELAX $DEBUG_FLAGS -std=gnu++17 $INC \
  "$SRC/mayhem/harnesses/cfg_read_fuzzer.cpp" "$B/standalone_main.o" "$B/lsan_off.o" $LIBS -o "$SRC/mayhem/build/cfg_read_fuzzer-standalone"
# libFuzzer harness over MiKTeX::Archive::Extractor (tar and cabinet package extraction) + reproducer.
AINC="$INC -DMIKTEX_ARCHIVE_SHARED -I$B/Libraries/MiKTeX/Archive/include -I$SRC/Libraries/MiKTeX/Archive/include"
ALIBS="-Wl,-rpath,$BIN -L$BIN -lmiktex-archive $LIBS"
# shellcheck disable=SC2086
$CXX $SANITIZER_FLAGS $UB_RELAX $DEBUG_FLAGS $LIB_FUZZING_ENGINE -std=gnu++17 $AINC \
  "$SRC/mayhem/harnesses/archive_extract_fuzzer.cpp" "$B/lsan_off.o" $ALIBS -o "$SRC/mayhem/build/archive_extract_fuzzer"
# shellcheck disable=SC2086
$CXX $SANITIZER_FLAGS $UB_RELAX $DEBUG_FLAGS -std=gnu++17 $AINC \
  "$SRC/mayhem/harnesses/archive_extract_fuzzer.cpp" "$B/standalone_main.o" "$B/lsan_off.o" $ALIBS -o "$SRC/mayhem/build/archive_extract_fuzzer-standalone"
echo "build.sh: done"
