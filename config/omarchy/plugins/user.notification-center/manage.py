#!/usr/bin/env python3
"""
Notification Center helper script.
Provides actions for clearing history, deleting single notifications,
toggling DND, quick controls (keep awake, nightlight, screenshot, clipboard),
state persistence, and executing notification action callbacks.
"""

import sys
import os
import json
import subprocess
import tempfile
import re
import time
import fcntl
import contextlib

STATE_DIR = os.path.join(
    os.environ.get("XDG_STATE_HOME") or os.path.expanduser("~/.local/state"),
    "omarchy",
    "notifications",
)
HISTORY_FILE = os.path.join(STATE_DIR, "history.json")
LIVE_FILE = os.path.join(STATE_DIR, "live.json")
USER_STATE_FILE = os.path.join(STATE_DIR, "user-state.json")
QUIET_FILE = os.path.join(STATE_DIR, "quiet.json")
LOCK_FILE = os.path.join(STATE_DIR, ".manage.lock")

DEFAULT_STATE = {
    "pinned": {},
    "snoozed": {},
    "wokeAt": {},
    "mutedApps": {},
    "readKeys": {},
    "deletedKeys": {},
    "clearedBefore": 0,
    "focusUntil": 0,
    "focusPreset": "",
}


@contextlib.contextmanager
def state_lock():
    os.makedirs(STATE_DIR, exist_ok=True)
    with open(LOCK_FILE, "a", encoding="utf-8") as lf:
        fcntl.flock(lf, fcntl.LOCK_EX)
        try:
            yield
        finally:
            fcntl.flock(lf, fcntl.LOCK_UN)


def read_json(path, default):
    try:
        with open(path, "r", encoding="utf-8") as f:
            return json.load(f)
    except (OSError, ValueError):
        return default


def atomic_write_json(file_path, data):
    dir_name = os.path.dirname(file_path)
    os.makedirs(dir_name, exist_ok=True)
    fd, temp_name = tempfile.mkstemp(dir=dir_name, prefix=".tmp-", suffix=".json")
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as tf:
            if isinstance(data, str):
                tf.write(data)
            else:
                json.dump(data, tf, separators=(",", ":"))
            tf.flush()
            os.fsync(tf.fileno())
        os.chmod(temp_name, 0o600)
        os.replace(temp_name, file_path)
    except BaseException:
        try:
            os.unlink(temp_name)
        except OSError:
            pass
        raise


def update_user_state(mutator):
    """Locked read-modify-write; creates the file with defaults if missing."""
    with state_lock():
        s = read_json(USER_STATE_FILE, None)
        if not isinstance(s, dict):
            s = {}
        for k, v in DEFAULT_STATE.items():
            s.setdefault(k, type(v)() if isinstance(v, (dict, list)) else v)
        mutator(s)
        atomic_write_json(USER_STATE_FILE, s)


def clear_all(include_pinned=False):
    cutoff = int(time.time())
    deleted_keys = set()

    with state_lock():
        state = read_json(USER_STATE_FILE, {})
        pinned = state.get("pinned", {}) if isinstance(state, dict) else {}
        keep = set() if include_pinned else set(pinned)
        for path in (HISTORY_FILE, LIVE_FILE):
            items = read_json(path, None)
            if not isinstance(items, list):
                continue
            deleted_keys.update(
                i.get("key") for i in items
                if isinstance(i, dict) and i.get("key") and i.get("key") not in keep
            )
            kept_items = [
                i for i in items
                if isinstance(i, dict) and i.get("key") in keep
            ]
            atomic_write_json(path, kept_items)

    # Dismiss live cards from screen
    try:
        subprocess.run(["omarchy-shell", "notifications", "dismissAll"], check=False, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    except Exception:
        pass

    def mutate(s):
        if include_pinned:
            s["pinned"] = {}
        s["snoozed"] = {k: v for k, v in s["snoozed"].items() if k in keep}
        s["wokeAt"] = {k: v for k, v in s["wokeAt"].items() if k in keep}
        s["readKeys"] = {k: v for k, v in s["readKeys"].items() if k in keep}
        s["clearedBefore"] = max(int(s.get("clearedBefore") or 0), cutoff)
        s["deletedKeys"].update({k: True for k in deleted_keys})

    update_user_state(mutate)
    print("cleared")

def delete_key(key):
    if not key:
        return
    delete_keys([key])

def delete_keys(keys):
    key_set = set(k for k in (keys or []) if k)
    if not key_set:
        print("deleted 0 keys")
        return

    with state_lock():
        for path in (HISTORY_FILE, LIVE_FILE):
            items = read_json(path, None)
            if isinstance(items, list):
                filtered = [item for item in items if not (isinstance(item, dict) and item.get("key") in key_set)]
                if len(filtered) != len(items):
                    atomic_write_json(path, filtered)

    def mutate(s):
        s["deletedKeys"].update({k: True for k in key_set})
        for field in ("pinned", "snoozed", "wokeAt", "readKeys"):
            for k in key_set:
                s[field].pop(k, None)

    update_user_state(mutate)
    print(f"deleted {len(key_set)} keys")

def stop_focus_timer():
    subprocess.run(["systemctl", "--user", "stop", "omarchy-focus-timer.timer"],
                   check=False, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    subprocess.run(["systemctl", "--user", "reset-failed", "omarchy-focus-timer.service"],
                   check=False, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)

def set_focus(seconds):
    stop_focus_timer()
    script_path = os.path.abspath(__file__)

    if seconds > 0:
        try:
            r = subprocess.run(
                [
                    "systemd-run", "--user", "--collect", "--unit=omarchy-focus-timer",
                    f"--on-active={seconds}",
                    sys.executable, script_path, "set-focus", "--", "-1",
                ],
                capture_output=True, text=True, check=False,
            )
            if r.returncode != 0:
                print(f"error-set-focus: {r.stderr.strip() or 'systemd-run failed'}", file=sys.stderr)
                sys.exit(1)
            subprocess.run(["omarchy-shell", "notifications", "setDnd", "on"],
                           check=False, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            update_user_state(lambda s: s.update(focusUntil=int(time.time()) + seconds))
            print(f"focus-set-{seconds}s")
        except Exception as e:
            print(f"error-set-focus: {e}", file=sys.stderr)
            sys.exit(1)
    elif seconds == 0:
        try:
            subprocess.run(["omarchy-shell", "notifications", "setDnd", "on"],
                           check=False, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            update_user_state(lambda s: s.update(focusUntil=0, focusPreset="0"))
            print("focus-on-indefinite")
        except Exception as e:
            print(f"error-focus-on: {e}", file=sys.stderr)
            sys.exit(1)
    else:
        try:
            subprocess.run(["omarchy-shell", "notifications", "setDnd", "off"],
                           check=False, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            update_user_state(lambda s: s.update(focusUntil=0, focusPreset=""))
            print("focus-off")
        except Exception as e:
            print(f"error-focus-off: {e}", file=sys.stderr)
            sys.exit(1)


def toggle_dnd():
    stop_focus_timer()
    try:
        res = subprocess.run(["omarchy-shell", "notifications", "toggleDnd"],
                             capture_output=True, text=True, check=False)
        update_user_state(lambda s: s.update(focusUntil=0, focusPreset=""))
        print(res.stdout.strip())
    except Exception as e:
        print(f"error: {e}")

def toggle_idle():
    try:
        subprocess.run(["omarchy", "toggle", "idle"], check=False, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        print("idle-toggled")
    except Exception as e:
        print(f"error: {e}")

def toggle_nightlight():
    try:
        subprocess.run(["omarchy", "toggle", "nightlight"], check=False, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        print("nightlight-toggled")
    except Exception as e:
        print(f"error: {e}")

def capture_snip():
    try:
        subprocess.run(["omarchy-shell", "user.notification-center", "close"], check=False, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        subprocess.Popen(["sh", "-c", "sleep 0.3; exec omarchy capture screenshot smart copy"],
                         start_new_session=True, stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        print("snip-started")
    except Exception as e:
        print(f"error: {e}")

def open_clipboard():
    try:
        subprocess.run(["omarchy-shell", "user.notification-center", "close"], check=False, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        subprocess.Popen(["sh", "-c", "sleep 0.2; exec omarchy-shell shell summon omarchy.clipboard"],
                         start_new_session=True, stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        print("clipboard-opened")
    except Exception as e:
        print(f"error: {e}")

def desktop_launcher_id(app, desktop_entry=""):
    entry = str(desktop_entry or "").strip()
    if entry:
        return entry if entry.endswith(".desktop") else f"{entry}.desktop"
    normalized = " ".join(str(app or "").lower().split())
    if normalized in ("telegram", "telegram desktop"):
        return "org.telegram.desktop.desktop"
    if normalized:
        return f"{normalized.replace(' ', '-')}.desktop"
    return ""


def _hyprctl_dispatch_ok(arg):
    res = subprocess.run(
        ["hyprctl", "dispatch", arg],
        check=False,
        capture_output=True,
        text=True,
    )
    out = (res.stdout or "").strip().lower()
    return res.returncode == 0 and (out == "" or out == "ok")


def _focus_client(client):
    address = str(client.get("address") or "")
    if not re.fullmatch(r"0x[0-9a-f]+", address, re.IGNORECASE):
        return False

    ws = client.get("workspace")
    ws_id = ws.get("id") if isinstance(ws, dict) else None
    if isinstance(ws_id, int) and ws_id > 0:
        if not _hyprctl_dispatch_ok(f'hl.dsp.focus({{ workspace = "{ws_id}" }})'):
            _hyprctl_dispatch_ok(f"workspace {ws_id}")

    if _hyprctl_dispatch_ok(f'hl.dsp.focus({{ window = "address:{address}" }})'):
        return True
    return _hyprctl_dispatch_ok(f"focuswindow address:{address}")


def _match_app_client(clients, app):
    words = re.findall(r"[a-z0-9]+", str(app or "").lower())
    if not words:
        return []
    slug = "".join(words)
    tail = "." + ".".join(words) if len(words) > 1 else ""
    aliases = {slug}
    if "chrome" in words or "chromium" in words:
        aliases.update(["googlechrome", "chromium", "chrome", "bravebrowser"])
    matched = []
    for client in clients:
        identities = [
            str(client.get("class") or "").lower(),
            str(client.get("initialClass") or "").lower(),
        ]
        for identity in identities:
            norm = re.sub(r"[^a-z0-9]+", "", identity)
            dotted = "." + re.sub(r"[^a-z0-9]+", ".", identity)
            if norm in aliases or identity == slug or (tail and dotted.endswith(tail)):
                matched.append(client)
                break
    return matched


def focus_notification_window(app, sender_pid=0, title_hint=""):
    try:
        result = subprocess.run(
            ["hyprctl", "clients", "-j"],
            check=False,
            capture_output=True,
            text=True,
        )
        if result.returncode != 0:
            return False
        clients = json.loads(result.stdout)
    except (OSError, json.JSONDecodeError):
        return False

    if not isinstance(clients, list):
        return False

    candidates = []
    try:
        pid = int(sender_pid or 0)
    except (TypeError, ValueError):
        pid = 0

    if pid > 0:
        candidates = [client for client in clients if client.get("pid") == pid]

    if not candidates:
        candidates = _match_app_client(clients, app)

    if not candidates and title_hint:
        needle = str(title_hint).strip().lower()
        if needle:
            candidates = [
                client for client in clients
                if needle in str(client.get("title") or "").lower()
            ]

    if not candidates:
        return False

    # Lower focusHistoryID means more recently focused (0 is active).
    candidates.sort(key=lambda client: int(client.get("focusHistoryID", 999999)))
    return _focus_client(candidates[0])


def run_action(key, action_id=""):
    if not key:
        return
    item = None
    for path in (LIVE_FILE, HISTORY_FILE):
        if not os.path.isfile(path):
            continue
        try:
            with open(path, "r", encoding="utf-8") as f:
                items = json.load(f)
            if isinstance(items, list):
                for it in items:
                    if isinstance(it, dict) and it.get("key") == key:
                        item = it
                        break
        except Exception:
            pass
        if item:
            break

    if not item:
        print(f"item {key} not found")
        return

    # 1. If an action_id starting with exec_ is given
    if action_id and action_id.startswith("exec_"):
        try:
            idx = int(action_id[5:])
            exec_actions_raw = item.get("execActions", "")
            if exec_actions_raw:
                ea = json.loads(exec_actions_raw) if isinstance(exec_actions_raw, str) else exec_actions_raw
                if isinstance(ea, list) and 0 <= idx < len(ea) and isinstance(ea[idx], dict):
                    argv = ea[idx].get("argv")
                    if isinstance(argv, list) and all(isinstance(x, str) for x in argv) and len(argv) > 0:
                        subprocess.Popen(argv, start_new_session=True,
                                         stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
                                         stderr=subprocess.DEVNULL)
                        print("exec-action-launched")
                        return
        except Exception as e:
            print(f"error-exec-action: {e}")

    # 1b. Check actions[].argv
    acts = item.get("actions")
    if action_id and isinstance(acts, list):
        for i, a in enumerate(acts):
            if isinstance(a, dict) and str(a.get("id") or a.get("key") or i) == action_id:
                argv = a.get("argv")
                if isinstance(argv, list) and argv and all(isinstance(x, str) for x in argv):
                    subprocess.Popen(argv, start_new_session=True,
                                     stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
                                     stderr=subprocess.DEVNULL)
                    print("action-argv-launched")
                    return

    # 2. Check default execArgv
    exec_argv_raw = item.get("execArgv", "")
    if exec_argv_raw:
        try:
            argv = json.loads(exec_argv_raw)
            if isinstance(argv, list) and all(isinstance(x, str) for x in argv) and len(argv) > 0:
                subprocess.Popen(argv, start_new_session=True,
                                 stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
                                 stderr=subprocess.DEVNULL)
                print("exec-argv-launched")
                return
        except Exception as e:
            print(f"error-argv: {e}")

    # 3. Focus the application window if an app name is associated
    app = (item.get("app") or item.get("source") or "").strip()
    if app and app != "notify-send" and app != "System":
        try:
            subprocess.run(["omarchy-shell", "user.notification-center", "close"], check=False, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            if focus_notification_window(app, item.get("senderPid")):
                print(f"app-focused: {app}")
                return
            focus_result = subprocess.run(
                ["omarchy-hyprland-focus-app", app],
                check=False,
                stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL,
            )
            if focus_result.returncode == 0:
                print(f"app-focused: {app}")
                return
        except Exception as e:
            print(f"error-focus-app: {e}")

        launcher_id = desktop_launcher_id(app, item.get("desktopEntry", ""))
        if launcher_id:
            try:
                launch_result = subprocess.run(
                    ["gtk-launch", launcher_id],
                    check=False,
                    stdout=subprocess.DEVNULL,
                    stderr=subprocess.PIPE,
                    text=True,
                )
                if launch_result.returncode == 0:
                    print(f"desktop-app-launched: {launcher_id}")
                    return
                print(f"error-desktop-launch: {launch_result.stderr.strip()}")
            except Exception as e:
                print(f"error-desktop-launch: {e}")

    print("no-executable-action")

def send_test():
    try:
        subprocess.run([
            "notify-send",
            "Notification Center",
            "Welcome! SwayNC-style notification center is active.",
            "-i", "preferences-desktop-notification"
        ], check=False)
        print("sent")
    except Exception as e:
        print(f"error: {e}")

def main():
    if len(sys.argv) < 2:
        print("Usage: manage.py [clear [--all] | delete <key> | delete-keys <keys...> | set-focus <sec> | toggle-dnd | toggle-idle | toggle-nightlight | snip | clipboard | run-action <key> [action_id] | send-test]")
        sys.exit(1)

    cmd = sys.argv[1]
    if cmd == "clear":
        clear_all(include_pinned="--all" in sys.argv[2:])
    elif cmd == "delete":
        key = sys.argv[2] if len(sys.argv) > 2 else ""
        delete_key(key)
    elif cmd == "delete-keys":
        keys = sys.argv[2:]
        if keys[:1] == ["--"]:
            keys = keys[1:]
        delete_keys(keys)
    elif cmd == "set-focus":
        args = sys.argv[2:]
        if args[:1] == ["--"]:
            args = args[1:]
        try:
            sec = int(args[0]) if args else 0
        except ValueError:
            print(f"error: invalid focus duration: {args[0]}", file=sys.stderr)
            sys.exit(1)
        set_focus(sec)
    elif cmd == "toggle-dnd":
        toggle_dnd()
    elif cmd == "toggle-idle":
        toggle_idle()
    elif cmd == "toggle-nightlight":
        toggle_nightlight()
    elif cmd == "snip":
        capture_snip()
    elif cmd == "clipboard":
        open_clipboard()
    elif cmd == "run-action":
        args = sys.argv[2:]
        if args[:1] == ["--"]:
            args = args[1:]
        key = args[0] if args else ""
        act_id = args[1] if len(args) > 1 else ""
        run_action(key, act_id)
    elif cmd == "send-test":
        send_test()
    elif cmd == "focus-app":
        args = sys.argv[2:]
        if args[:1] == ["--"]:
            args = args[1:]
        app_name = args[0] if args else ""
        title_hint = args[1] if len(args) > 1 else ""
        if app_name or title_hint:
            focus_notification_window(app_name, 0, title_hint)
    else:
        print(f"Unknown command: {cmd}")
        sys.exit(1)

if __name__ == "__main__":
    main()
