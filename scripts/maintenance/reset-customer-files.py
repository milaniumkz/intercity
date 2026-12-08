import re
import shutil
import sys
from pathlib import Path

shared = Path(sys.argv[1]).resolve(strict=True)
backup = Path(sys.argv[2]).resolve(strict=True)
action = sys.argv[3]
uuid = re.compile(r"[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}", re.I)
private_file = re.compile(r"[0-9a-f]{32}\.bin")
admins = set((backup / "admin-ids").read_text().splitlines())
files = (backup / "user-file-paths").read_text().splitlines()
if not admins or not all(private_file.fullmatch(name) for name in files):
    raise SystemExit("Invalid reset manifest")

roots = [shared / "uploads", shared / "technical-data" / "identity"]
technical = shared / "technical-data"
if technical.resolve(strict=True) != technical or any(
    path.resolve(strict=True) != path for path in roots
):
    raise SystemExit("Unexpected storage path")

directories = [
    item for root in roots for item in root.iterdir()
    if uuid.fullmatch(item.name) and item.name not in admins
]
originals = [technical / name for name in files]
if action == "verify":
    print(f"Customer storage selected: {len(directories)} directories, {len(originals)} file records")
elif action == "remove":
    for item in directories:
        if item.is_symlink() or item.is_file():
            item.unlink(missing_ok=True)
        else:
            shutil.rmtree(item)
    for item in originals:
        item.unlink(missing_ok=True)
    if any(item.exists() or item.is_symlink() for item in directories + originals):
        raise SystemExit("Customer storage cleanup incomplete")
    print("Customer storage cleanup verified")
else:
    raise SystemExit("Unknown storage action")
