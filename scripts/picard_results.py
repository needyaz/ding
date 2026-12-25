"""Results lines that scripts/picard/results.py has no reader for. Run from the app's folder.

  python3 -B scripts/picard_results.py deno REPORT   the JUnit XML of `deno test --junit-path=REPORT`
  python3 -B scripts/picard_results.py fill          nothing ran: each test PICARD_TESTS lists gets "did not run"

A deno report that is missing or cut short (the run died before writing it) counts as no lines, so the listed tests
are still filled in. Ends with status 1 and a FAIL: line only when the results file cannot be written or PICARD_TESTS
is malformed.
"""
import os
import sys
from xml.etree import ElementTree

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "picard"))
import results  # noqa: E402
import step  # noqa: E402


def deno_lines(report):
    """(status, file, name) for each testcase; a Deno.test step is its own case, named "test > step"."""
    if not os.path.exists(report):
        return []
    try:
        root = ElementTree.parse(report).getroot()
    except ElementTree.ParseError:
        return []
    lines = []
    for case in root.iter("testcase"):
        status = results.PASSED
        if case.find("skipped") is not None:
            status = results.NOT_RUN
        if case.find("failure") is not None or case.find("error") is not None:
            status = results.FAILED
        lines.append((status, results.relative(case.get("classname", "")), case.get("name", "")))
    return lines


def main(argv):
    if argv[:1] == ["deno"] and len(argv) == 2:
        lines = deno_lines(argv[1])
    elif argv == ["fill"]:
        lines = []
    else:
        return step.fail("results", "usage: picard_results.py deno REPORT | fill")
    try:
        results.write(lines)
    except (OSError, ValueError) as error:
        return step.fail("results", str(error))
    return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
