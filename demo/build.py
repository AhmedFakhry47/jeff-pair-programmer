#!/usr/bin/env python3
"""Rebuild demo/slides.md from the template plus freshly captured output.

The deck must never be hand-edited: every panel, completion and timing in it
comes from demo/captured/, which demo/capture.sh produces by running the real
tool. If the deck and the tool disagree, one of them is wrong - this script
makes that impossible to do by accident.

    ./demo/capture.sh --model     # capture real output
    python3 demo/build.py         # rebuild the deck
"""

from pathlib import Path
import sys

ROOT = Path(__file__).resolve().parent
TEMPLATE = ROOT / "slides.template.md"
CAPTURED = ROOT / "captured"
OUTPUT = ROOT / "slides.md"


def main() -> int:
    if not TEMPLATE.exists():
        print(f"missing template: {TEMPLATE}", file=sys.stderr)
        return 1

    text = TEMPLATE.read_text()
    used, missing = [], []

    for name in sorted(p.name for p in CAPTURED.glob("*.txt")):
        token = f"@@{name}@@"
        if token in text:
            text = text.replace(token, (CAPTURED / name).read_text().rstrip())
            used.append(name)

    for line in text.splitlines():
        if "@@" in line:
            missing.append(line.strip())

    if missing:
        print("unresolved placeholders - run ./demo/capture.sh first:", file=sys.stderr)
        for line in missing:
            print(f"  {line}", file=sys.stderr)
        return 1

    OUTPUT.write_text(text)
    slides = text.count("<!-- end_slide -->") + 1
    print(f"wrote {OUTPUT.relative_to(ROOT.parent)}: {slides} slides, {len(used)} captured blocks")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
