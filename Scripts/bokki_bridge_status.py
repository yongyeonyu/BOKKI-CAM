"""Read local BOKKI bridge summaries without executing any instructions."""
from pathlib import Path
import re
import sys

ROOT = Path(__file__).resolve().parents[1]


def report(root):
    errors = 0
    for app, folder in (("CAM", root), ("Encoder", root.parent / "BOKKI Encoder"),
                        ("Filter", root.parent / "BOKKI Filter"),
                        ("Editor", root.parent / "BOKKI Editor"),
                        ("Color", root.parent / "BOKKI Color")):
        print(f"[{app}]")
        for queue in ("inbox", "done"):
            directory = folder / "pickle-bridge" / queue
            try:
                files = sorted(directory.iterdir())
            except OSError as exc:
                print(f"  {queue} 조회 불가: {exc}")
                errors += 1
                continue
            for path in files:
                if path.suffix != ".md" or path.is_symlink():
                    continue
                try:
                    content = path.read_text(encoding="utf-8")
                except (OSError, UnicodeError) as exc:
                    print(f"  {path.name} 조회 불가: {exc}")
                    errors += 1
                    continue
                header = re.match(r"\A---\n(.*?)\n---(?:\n|$)", content, re.S)
                fields = dict(re.findall(r"^(id|status|title):[ \t]*(.+)$",
                                         header[1] if header else "", re.M))
                if len(fields) != 3 or fields.get("status") not in ("pending", "blocked", "done"):
                    print(f"  {queue}/{path.name} 헤더 확인 필요")
                    errors += 1
                    continue
                replies = re.findall(r"^- 처리:[ \t]*(.+)$", content, re.M)
                result = f" / {replies[-1][:90]}" if replies else ""
                print(f"  {queue}/{path.name} [{fields['status']}] {fields['title']}{result}")
    return int(errors > 0)


if __name__ == "__main__":
    sys.exit(report(ROOT))
