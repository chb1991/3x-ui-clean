#!/usr/bin/env python3
"""Record a release in CHANGELOG-CLEAN.md (idempotent).

usage: changelog-release.py <changelog> <tag> <date> <upstream-sha> <xray-version> <SHA256SUMS.txt> <clean-repo>

* If a hand-written "## <tag> (" section already exists (added in the upgrade PR),
  only its "### SHA256 Checksums" block is inserted or refreshed, so the checksums
  recorded in the changelog always match the assets actually published.
* Otherwise a generic section is prepended (unattended daily upstream sync).
"""
import re
import sys

path, tag, date, sha, xray, sums_file, repo = sys.argv[1:8]
sums = open(sums_file).read().strip()
block = f"### SHA256 Checksums\n```text\n{sums}\n```\n"
try:
    text = open(path).read()
except FileNotFoundError:
    text = ""

head = re.search(rf"^## {re.escape(tag)} \(.*$", text, re.M)
if head:
    start = head.end()
    nxt = re.search(r"^#{1,2} ", text[start:], re.M)
    end = start + nxt.start() if nxt else len(text)
    section = text[start:end]
    if "### SHA256 Checksums" in section:
        section = re.sub(r"### SHA256 Checksums\n```text\n.*?```\n", lambda _: block, section, count=1, flags=re.S)
    else:
        section = section.rstrip("\n") + "\n\n" + block + "\n"
    text = text[:start] + section + text[end:]
else:
    entry = (
        f"## {tag} ({date})\n\n"
        f"- **Upstream Release**: [`MHSanaei/3x-ui@{tag}`](https://github.com/MHSanaei/3x-ui/releases/tag/{tag})\n"
        f"- **Upstream Commit**: `{sha}`\n"
        f"- **Bundled Xray-core**: `{xray}` (pinned by upstream `.github/workflows/release.yml`)\n"
        "- **License**: GNU GPL v3.0\n"
        "- **Modifications Applied**: see `patches/callsites.patch` and `patches/remove-files.txt`\n"
        "  - Removed sponsor/ad backend service and outbound requests to `MHSanaei/sponsors`.\n"
        "  - Removed `/sponsors` and `/sponsors/logo/:name` endpoints, sponsor page, menu entry, slots and Donate link.\n"
        f"  - Redirected in-panel & CLI self-updater (`panel.go`, `x-ui.sh`, `update.sh`, `install.sh`) to `{repo}`.\n\n"
        f"{block}\n"
    )
    text = entry + text
open(path, "w").write(text)
print(f"CHANGELOG-CLEAN.md: recorded {tag} ({'updated existing section' if head else 'new section'})")
