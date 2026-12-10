#!/usr/bin/env python3
"""Replace a hub note's `## Status` section with a fresh, dated status.

Usage:
  update_hub_status.py --hub <hub-id | path to hub note> --date YYYY-MM-DD \
      (--status "text" | --status-file <path> | --status-file -)

Hub statuses go stale because sessions only ever *append* to a hub (a link
under ## Sessions / ## Captures) and nothing rewrites the summary at the
top. This is the one place that does, so the edit is mechanical and safe:

- Only the body of the `## Status` section changes (from that heading up to
  the next `## ` heading). Everything else in the hub is left byte-for-byte.
- The heading becomes `## Status (as of YYYY-MM-DD)`, so a reader can see
  how fresh it is at a glance.
- No Status section yet: one is inserted before the hub's first `## `
  heading (right after its description paragraph).
- Shrink guard: if the old status is substantial (>400 chars) and the new
  one is under 40% of its length, refuse -- that pattern is almost always a
  model writing a one-line delta instead of the full status, which would
  silently delete hand-written context. Pass --force to override.

The text should be the COMPLETE current status (what is true now), not a
diff. Previous versions stay recoverable from the vault's git history.
"""
import argparse
import re
import subprocess
import sys
from pathlib import Path

HELPERS = Path(__file__).resolve().parent
STATUS_RE = re.compile(r"^## Status\b.*$", re.MULTILINE)
H2_RE = re.compile(r"^## ", re.MULTILINE)
PLACEHOLDER_RE = re.compile(r"^_\(fill in:.*\)_\s*$", re.MULTILINE)
DATE_RE = re.compile(r"^\d{4}-\d{2}-\d{2}$")
SHRINK_MIN_OLD = 400
SHRINK_RATIO = 0.4


def vault_root() -> Path:
    out = subprocess.run([sys.executable, str(HELPERS / "vault_paths.py")],
                         capture_output=True, text=True, check=True)
    return Path(out.stdout.strip())


def resolve_hub(hub: str) -> Path:
    p = Path(hub).expanduser()
    if p.suffix == ".md" and p.is_file():
        return p
    vault = vault_root()
    for folder in ("Projects", "Notes/Topics"):
        for f in sorted((vault / folder).glob("*.md")):
            head = f.read_text(encoding="utf-8").split("\n---", 1)[0]
            if re.search(rf"^id:\s*['\"]?{re.escape(hub)}['\"]?\s*$", head, re.MULTILINE):
                return f
    raise SystemExit(f"error: no hub with id or path {hub!r}")


def replace_status(text: str, status: str, date: str, force: bool = False) -> str:
    heading = f"## Status (as of {date})"
    block = f"{heading}\n\n{status.strip()}\n\n"

    m = STATUS_RE.search(text)
    if m:
        nxt = H2_RE.search(text, m.end())
        end = nxt.start() if nxt else len(text)
        # The new_hub.py placeholder line carries no information, so it
        # doesn't count toward what a replacement could lose.
        old_body = PLACEHOLDER_RE.sub("", text[m.end():end]).strip()
        if (not force and len(old_body) > SHRINK_MIN_OLD
                and len(status.strip()) < SHRINK_RATIO * len(old_body)):
            raise SystemExit(
                f"refused: new status ({len(status.strip())} chars) is under "
                f"{int(SHRINK_RATIO * 100)}% of the old one ({len(old_body)} chars). "
                "Write the complete status, or pass --force.")
        if not nxt:
            block = block.rstrip("\n") + "\n"
        return text[:m.start()] + block + text[end:]

    # No Status section: insert before the first H2 (after the description).
    first = H2_RE.search(text)
    if first:
        return text[:first.start()] + block + text[first.start():]
    return text.rstrip("\n") + "\n\n" + block.rstrip("\n") + "\n"


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__,
                                 formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--hub", required=True, help="Hub ID (e.g. running) or path to the hub note")
    ap.add_argument("--date", required=True, help="YYYY-MM-DD, the as-of date")
    src = ap.add_mutually_exclusive_group(required=True)
    src.add_argument("--status", help="The complete new status text (markdown)")
    src.add_argument("--status-file", help="File holding the status text, or - for stdin")
    ap.add_argument("--force", action="store_true", help="Skip the shrink guard")
    args = ap.parse_args(argv)

    if not DATE_RE.match(args.date):
        raise SystemExit(f"error: --date must be YYYY-MM-DD, got {args.date!r}")
    if args.status is not None:
        status = args.status
    elif args.status_file == "-":
        status = sys.stdin.read()
    else:
        status = Path(args.status_file).read_text(encoding="utf-8")
    if not status.strip():
        raise SystemExit("error: empty status")

    hub = resolve_hub(args.hub)
    text = hub.read_text(encoding="utf-8")
    new = replace_status(text, status, args.date, force=args.force)
    if new == text:
        print(f"unchanged: {hub.name}")
        return
    hub.write_text(new, encoding="utf-8")
    print(f"updated: {hub}")


if __name__ == "__main__":
    main()
