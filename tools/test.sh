#!/bin/bash
# The test suite: every check in Sources/Check.swift that needs nobody (no song playing, no network, nothing shown on
# your screen), run on both builds there are: a release build, as it ships (RELEASE=1), and a development build.
#   tools/test.sh             both builds
#   tools/test.sh --dev       the development build only (--release: the release build only)
#   tools/test.sh --all       also addon, which starts a test copy whose menu-bar icon shows for moments
#   tools/test.sh --list      says what would run, and runs nothing
# A FAIL line or a non-zero exit from any check fails the suite. SKIP lines don't: without a Metal device (a CI runner's
# virtual machine) what draws is skipped.
# A release build can't run the second half of the update test (a signed test release fetched, staged and installed on
# copies): it ignores the AFTERGLOW_UPDATE_* variables by design. There `update` checks signatures, and that it ignores them.
# Not here: tap, settings, buttons, align, clicks and sound need a song playing; panel, lock and notch show a window or
# watch the screen; lyrics and cover go online; film and song need sound files; fullscreen-shots makes pictures to look at.
# The release build is tested from a copy in a scratch folder, so build/Afterglow.app ends as the development build
# (with --release, as the release build). Builds run under nice.
set -uo pipefail
cd "$(dirname "$0")/.."

all=false; list=false; flavours="release dev"
for arg in "$@"; do
  case $arg in
    --all) all=true ;;
    --list) list=true ;;
    --dev) flavours="dev" ;;
    --release) flavours="release" ;;
    *) echo "usage: tools/test.sh [--all] [--dev | --release] [--list]"; exit 2 ;;
  esac
done

checks=(manifest move words songs position nowplaying earbuds beats light colours update render lettering preview shots fullscreen)
$all && checks+=(addon)

if $list; then
  for f in $flavours; do echo "$f: ${checks[*]}"; done
  exit 0
fi

T=$(mktemp -d "${TMPDIR:-/tmp}/afterglow-test.XXXXXX")
trap 'rm -rf "$T"' EXIT

# builds with no warnings, or stops here
build() {
  local out
  if ! out=$( if [ "$1" = release ]; then export RELEASE=1; else unset RELEASE; fi; nice -n 10 ./build.sh 2>&1 ); then
    echo "$out"; echo "✗ the $1 build failed"; exit 1
  fi
  if grep -q "warning:" <<<"$out"; then grep "warning:" <<<"$out"; echo "✗ the $1 build has warnings"; exit 1; fi
  echo "✓ $1 build, no warnings"
}
for f in $flavours; do
  build "$f"
  if [ "$f" = release ] && [ "$flavours" != release ]; then mkdir "$T/release-app" && ditto build/Afterglow.app "$T/release-app/Afterglow.app" || exit 1; fi
done

# what each check is given, and the file a drawing check must leave
run() {   # flavour app name work
  case $3 in
    update)
      if [ "$1" = dev ]; then tools/update-test.sh
      else AFTERGLOW_UPDATE_FEED="file://$4/update.json" AFTERGLOW_UPDATE_TESTKEY=test "$2" --check update; fi ;;
    render) "$2" --check render none "$4/render.png" ;;
    lettering) "$2" --check lettering 6 "$4/lettering.png" ;;
    preview) "$2" --check preview "$4/preview.jpg" ;;
    shots) "$2" --check shots "$4/shots" ;;
    *) "$2" --check "$3" ;;
  esac
}
makes() {
  case $2 in
    render) echo "$1/render.png" ;; lettering) echo "$1/lettering.png" ;; preview) echo "$1/preview.jpg" ;; shots) echo "$1/shots/index.html" ;;
  esac
}
count() { grep -Ec "$1" "$2" || true; }

failed=()
for f in $flavours; do
  app=build/Afterglow.app/Contents/MacOS/Afterglow
  [ "$f" = release ] && [ "$flavours" != release ] && app="$T/release-app/Afterglow.app/Contents/MacOS/Afterglow"
  W="$T/$f"; mkdir -p "$W"
  echo "$f build:"
  i=0
  for c in "${checks[@]}"; do
    log="$W/$c.log" start=$SECONDS
    run "$f" "$app" "$c" "$W" >"$log" 2>&1; rc=$?
    took=$((SECONDS - start))
    pass=$(count '^PASS' "$log"); fail=$(count '(^|[^[:alpha:]])FAIL([^[:alpha:]]|$)' "$log"); skip=$(count '^SKIP' "$log")
    out=$(makes "$W" "$c")
    if [ "$rc" -ne 0 ] || [ "$fail" -gt 0 ]; then
      cell="FAIL $fail/$((pass + fail))"; [ "$fail" -eq 0 ] && cell="FAIL exit $rc"
    elif [ -n "$out" ] && [ "$skip" -eq 0 ] && [ ! -s "$out" ]; then cell="FAIL no picture"
    elif [ "$pass" -eq 0 ] && [ "$skip" -gt 0 ]; then cell="skip"
    elif [ "$pass" -gt 0 ]; then cell="pass $pass"; [ "$skip" -gt 0 ] && cell="$cell, $skip skip"
    else cell="drew"
    fi
    printf '  %-11s %-16s %3d s\n' "$c" "$cell" "$took"
    if [ "${cell%% *}" = FAIL ]; then
      failed+=("$c ($f)")
      tail -n 40 "$log" | sed 's/^/      | /'
    fi
    eval "cell_${f}_$i=\"\$cell\" took_${f}_$i=$took"
    i=$((i + 1))
  done
done

# the table
echo
printf '%-12s' check; for f in $flavours; do printf '%-26s' "$f"; done; echo
i=0
for c in "${checks[@]}"; do
  printf '%-12s' "$c"
  for f in $flavours; do eval "printf '%-17s%3d s    ' \"\$cell_${f}_$i\" \"\$took_${f}_$i\""; done
  echo
  i=$((i + 1))
done
echo
if [ ${#failed[@]} -gt 0 ]; then
  echo "✗ ${#failed[@]} failed: ${failed[*]}"
  exit 1
fi
echo "✓ every check passes ($(echo $flavours | sed 's/ / and /') build$([ "$flavours" = "release dev" ] && echo s))"
