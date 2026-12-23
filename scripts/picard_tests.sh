#!/bin/sh
# Turns PICARD_TESTS (newline-separated test references) into a test filter for one runner.
#
#   picard_tests.sh swift    filters for `swift test`, as `--filter '<regex>'` words for the command line, quoted (Tests/ entries)
#   picard_tests.sh xctest   the -XCTest list for `xcrun xctest`, same names xcodebuild -only-testing:DingTests/<name> takes
#                            (DingTests/ entries)
#
# An entry is `Path/FooTests.swift` (every test class in the file) or `Path/FooTests.swift::FooTests/testBar` (one class,
# or one test). Paths are relative to the repository root (this script's parent folder; PICARD_ROOT overrides it).
#
# Exit status: 0 and the filter on stdout; 0 and nothing printed when PICARD_TESTS is unset or blank (run everything);
# 3 when the entries are all for the other runner (nothing to run here); 1 with a `FAIL:` line on stderr when an entry
# names a file or test that does not exist or cannot be matched. Every entry is checked, whichever runner is asked for.
mode=$1
case "$mode" in swift|xctest) ;; *) echo "FAIL: usage: picard_tests.sh swift|xctest" >&2; exit 1;; esac
root=${PICARD_ROOT:-$(cd "$(dirname "$0")/.." && pwd)}
list=${PICARD_TESTS:-}
printf '%s' "$list" | grep -q '[^[:space:]]' || exit 0

out=
failed=0
fail() { echo "FAIL: PICARD_TESTS entry '$1': $2" >&2; failed=1; }

entries=$(printf '%s\n' "$list" | tr -d '\r' | sed 's/^[[:space:]]*//; s/[[:space:]]*$//' | grep -v '^$')
OLDIFS=$IFS
IFS='
'
for entry in $entries; do
  IFS=$OLDIFS
  file=${entry%%::*}
  ref=
  case "$entry" in *::*) ref=${entry#*::};; esac
  case "$file" in
    Tests/*/*.swift) runner=swift; module=$(printf '%s' "$file" | cut -d/ -f2);;
    DingTests/*.swift) runner=xctest; module=DingTests;;
    *) fail "$entry" "not a .swift file under Tests/<target>/ or DingTests/"; continue;;
  esac
  case "$file" in *..*) fail "$entry" "path escapes the repository"; continue;; esac
  if [ ! -f "$root/$file" ]; then fail "$entry" "no such test file $file"; continue; fi
  classes=$(sed -nE 's/^[[:space:]]*(final[[:space:]]+)?(public[[:space:]]+)?(open[[:space:]]+)?class[[:space:]]+([A-Za-z0-9_]*Tests?)[[:space:]]*:.*/\4/p' "$root/$file" | sort -u)
  if [ -z "$classes" ]; then fail "$entry" "no test class (a class named ...Tests) in $file"; continue; fi
  names=
  if [ -z "$ref" ]; then
    names=$classes
  else
    cls=${ref%%/*}
    method=
    case "$ref" in */*) method=${ref#*/};; esac
    case "$cls$method" in *[!A-Za-z0-9_]*) fail "$entry" "'$ref' is not Class or Class/testName"; continue;; esac
    if ! printf '%s\n' "$classes" | grep -qx "$cls"; then fail "$entry" "no test class $cls in $file"; continue; fi
    if [ -n "$method" ] && ! grep -Eq "func[[:space:]]+$method[[:space:]]*\(" "$root/$file"; then
      fail "$entry" "no test $method in $file"; continue
    fi
    names=$cls${method:+/$method}
  fi
  [ "$runner" = "$mode" ] || continue
  for n in $names; do
    if [ "$mode" = swift ]; then
      case "$n" in */*) pat="^$module[.]${n%%/*}/${n#*/}\$";; *) pat="^$module[.]$n/";; esac
      out="$out--filter '$pat' "
    else
      out="$out$n,"
    fi
  done
done
IFS=$OLDIFS
[ "$failed" = 0 ] || exit 1
[ -n "$out" ] || exit 3
if [ "$mode" = swift ]; then printf '%s\n' "${out% }"; else printf '%s\n' "${out%,}"; fi
