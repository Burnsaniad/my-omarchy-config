#!/usr/bin/env bash
set -u

exec python3 - <<'PYEOF'
import concurrent.futures
import datetime
import glob
import json
import os
import re
import shutil
import subprocess
import time

CACHE_DIR = os.environ.get("XDG_CACHE_HOME") or os.path.expanduser("~/.cache")
CACHE_PATH = os.path.join(CACHE_DIR, "omarchy-update-center.json")


def run_cmd(cmd, timeout=25):
    try:
        res = subprocess.run(cmd, text=True, capture_output=True, timeout=timeout)
        return res.returncode, (res.stdout or "").strip()
    except Exception:
        return 1, ""


def check_system_and_omarchy():
    sys_items = []
    oma_items = []

    omarchy_pkg = ""
    for pkg_name in ("omarchy-dev", "omarchy"):
        rc, _ = run_cmd(["pacman", "-Qq", pkg_name], timeout=5)
        if rc == 0:
            omarchy_pkg = pkg_name
            break

    omarchy_path = os.environ.get("OMARCHY_PATH", "/usr/share/omarchy")
    if omarchy_path != "/usr/share/omarchy" and os.path.isdir(os.path.join(omarchy_path, ".git")):
        rc, upstream = run_cmd(["git", "-C", omarchy_path, "rev-parse", "--abbrev-ref", "--symbolic-full-name", "@{upstream}"], timeout=6)
        if rc == 0 and upstream:
            run_cmd(["git", "-C", omarchy_path, "fetch", "--quiet"], timeout=10)
            rc2, behind = run_cmd(["git", "-C", omarchy_path, "rev-list", "--count", f"HEAD..{upstream}"], timeout=6)
            if rc2 == 0 and behind.isdigit() and int(behind) > 0:
                n = int(behind)
                oma_items.append({"name": "omarchy-dev-checkout", "detail": f"{n} commit{'s' if n != 1 else ''}"})

    if shutil.which("checkupdates"):
        rc, out = run_cmd(["checkupdates", "--nocolor"], timeout=35)
        if rc not in (0, 2):
            try:
                with open(CACHE_PATH, "r", encoding="utf-8") as f:
                    prev = json.load(f)
                for src in prev.get("sources", []):
                    if src.get("id") == "system" and isinstance(src.get("items"), list):
                        sys_items = src["items"]
                        break
            except Exception:
                pass
        elif out:
            for line in out.splitlines():
                line = line.strip()
                if not line:
                    continue
                parts = line.split()
                if len(parts) >= 4 and parts[2] == "->":
                    entry = {"name": parts[0], "detail": f"{parts[1]} → {parts[3]}"}
                else:
                    entry = {"name": parts[0] if parts else line, "detail": ""}
                if omarchy_pkg and entry["name"] == omarchy_pkg:
                    oma_items.append(entry)
                else:
                    sys_items.append(entry)

    return sys_items, oma_items


def check_aur():
    helper = shutil.which("yay") or shutil.which("paru")
    if not helper:
        return []
    rc, out = run_cmd([helper, "-Qua"], timeout=25)
    items = []
    if out:
        for line in out.splitlines():
            line = line.strip()
            if not line:
                continue
            parts = line.split()
            if len(parts) >= 4 and parts[2] == "->":
                items.append({"name": parts[0], "detail": f"{parts[1]} → {parts[3]}"})
            else:
                items.append({"name": line, "detail": ""})
    return items


def check_mise():
    if not shutil.which("mise"):
        return []
    rc, out = run_cmd(["mise", "outdated", "--json"], timeout=25)
    items = []
    if out:
        try:
            data = json.loads(out)
            if isinstance(data, dict):
                for key, val in data.items():
                    if not isinstance(val, dict):
                        continue
                    curr = val.get("current")
                    latest = val.get("latest")
                    if curr and latest and curr != latest:
                        items.append({"name": str(val.get("name") or key), "detail": f"{curr} → {latest}"})
        except Exception:
            pass
    return items


def check_flatpak():
    if not shutil.which("flatpak"):
        return []
    rc, out = run_cmd(["flatpak", "remote-ls", "--updates", "--columns=application,version"], timeout=25)
    items = []
    if out:
        for line in out.splitlines():
            line = line.strip()
            if not line:
                continue
            parts = line.split("\t")
            items.append({"name": parts[0], "detail": parts[1] if len(parts) > 1 else ""})
    return items


def check_plugins():
    plugins_dir = os.path.expanduser("~/.config/omarchy/plugins")
    items = []
    if not os.path.isdir(plugins_dir):
        return items
    for git_dir in sorted(glob.glob(os.path.join(plugins_dir, "*", ".git"))):
        repo = os.path.dirname(git_dir)
        name = os.path.basename(repo)
        rc, upstream = run_cmd(["git", "-C", repo, "rev-parse", "--abbrev-ref", "--symbolic-full-name", "@{upstream}"], timeout=8)
        if rc != 0 or not upstream:
            continue
        run_cmd(["git", "-C", repo, "fetch", "--quiet"], timeout=12)
        rc2, behind_raw = run_cmd(["git", "-C", repo, "rev-list", "--count", f"HEAD..{upstream}"], timeout=8)
        if rc2 == 0 and behind_raw.isdigit() and int(behind_raw) > 0:
            n = int(behind_raw)
            items.append({"name": name, "detail": f"{n} commit{'s' if n != 1 else ''}"})
    return items


def last_pacman_upgrade_epoch():
    log_path = "/var/log/pacman.log"
    if not os.path.exists(log_path):
        return 0
    last_ts = 0
    try:
        with open(log_path, "r", encoding="utf-8", errors="replace") as f:
            for line in f:
                if "starting full system upgrade" in line:
                    m = re.match(r"^\[([^\]]+)\]", line)
                    if m:
                        try:
                            dt = datetime.datetime.fromisoformat(m.group(1))
                            last_ts = int(dt.timestamp())
                        except ValueError:
                            pass
    except OSError:
        pass
    return last_ts


with concurrent.futures.ThreadPoolExecutor(max_workers=5) as pool:
    fut_sys = pool.submit(check_system_and_omarchy)
    fut_aur = pool.submit(check_aur)
    fut_mise = pool.submit(check_mise)
    fut_flat = pool.submit(check_flatpak)
    fut_plg = pool.submit(check_plugins)

    sys_items, oma_items = fut_sys.result()
    aur_items = fut_aur.result()
    mise_items = fut_mise.result()
    flat_items = fut_flat.result()
    plg_items = fut_plg.result()

# Exclude omarchy package from system list if already reported under Omarchy? Keep System & Omarchy distinct like omarchy-update
sources = [
    {"id": "system", "label": "System", "items": sys_items},
    {"id": "aur", "label": "AUR", "items": aur_items},
    {"id": "mise", "label": "mise", "items": mise_items},
    {"id": "flatpak", "label": "Flatpak", "items": flat_items},
    {"id": "omarchy", "label": "Omarchy", "items": oma_items},
    {"id": "plugins", "label": "Plugins", "items": plg_items},
]

total = sum(len(s["items"]) for s in sources)
payload = {
    "checkedAt": int(time.time()),
    "lastUpdatedAt": last_pacman_upgrade_epoch(),
    "total": total,
    "sources": sources,
}
try:
    os.makedirs(CACHE_DIR, exist_ok=True)
    with open(CACHE_PATH, "w", encoding="utf-8") as f:
        json.dump(payload, f)
except OSError:
    pass

print(json.dumps(payload, separators=(",", ":")))
PYEOF
