#!/usr/bin/env python3
"""Helper CLI for sheikh-robin.calendar-panel: local ICS events and local tasks."""

import fcntl
import json
import os
import re
import sys
import tempfile
import uuid
from contextlib import contextmanager
from datetime import datetime, timedelta, timezone


@contextmanager
def _file_lock(path: str):
    parent = os.path.dirname(os.path.abspath(path))
    os.makedirs(parent, exist_ok=True)
    lock_path = path + ".lock"
    with open(lock_path, "w", encoding="utf-8") as lf:
        fcntl.flock(lf.fileno(), fcntl.LOCK_EX)
        try:
            yield
        finally:
            fcntl.flock(lf.fileno(), fcntl.LOCK_UN)


def default_local_ics_path() -> str:
    data_home = os.environ.get("XDG_DATA_HOME") or os.path.join(os.path.expanduser("~"), ".local", "share")
    return os.path.join(data_home, "omarchy", "calendar", "events.ics")


def default_tasks_path() -> str:
    data_home = os.environ.get("XDG_DATA_HOME") or os.path.join(os.path.expanduser("~"), ".local", "share")
    return os.path.join(data_home, "omarchy", "calendar", "tasks.json")


def atomic_write(path: str, content: str) -> None:
    parent = os.path.dirname(os.path.abspath(path))
    os.makedirs(parent, exist_ok=True)
    fd, tmp_path = tempfile.mkstemp(dir=parent, prefix=".tmp_", suffix=".tmp")
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as f:
            f.write(content)
        os.replace(tmp_path, path)
    except Exception:
        if os.path.exists(tmp_path):
            os.unlink(tmp_path)
        raise


def escape_ics_text(text: str) -> str:
    return (
        str(text or "")
        .replace("\\", "\\\\")
        .replace("\r\n", "\\n")
        .replace("\n", "\\n")
        .replace(";", "\\;")
        .replace(",", "\\,")
    )


def ensure_ics_skeleton(path: str) -> str:
    if os.path.exists(path):
        with open(path, "r", encoding="utf-8", errors="replace") as f:
            content = f.read()
        if "BEGIN:VCALENDAR" in content and "END:VCALENDAR" in content:
            return content
    return (
        "BEGIN:VCALENDAR\r\n"
        "VERSION:2.0\r\n"
        "PRODID:-//Omarchy//sheikh-robin.calendar-panel//EN\r\n"
        "CALSCALE:GREGORIAN\r\n"
        "END:VCALENDAR\r\n"
    )


def parse_hhmm(time_str: str):
    s = str(time_str or "").strip()
    if not s:
        return None
    m = re.match(r"^(\d{1,2}):(\d{2})$", s)
    if not m:
        raise ValueError(f"Invalid time format '{s}' (expected HH:MM)")
    h, mn = int(m.group(1)), int(m.group(2))
    if h < 0 or h > 23 or mn < 0 or mn > 59:
        raise ValueError(f"Time out of range: '{s}'")
    return h, mn


def cmd_add_event(date_key: str, title: str, start_time: str = "", end_time: str = "", ics_path: str = "") -> None:
    if not re.match(r"^\d{4}-\d{2}-\d{2}$", date_key):
        raise ValueError("Invalid date format (expected YYYY-MM-DD)")
    clean_title = str(title or "").strip()[:200]
    if not clean_title:
        raise ValueError("Event title is required")

    target_path = os.path.expanduser(ics_path.strip()) if ics_path.strip() else default_local_ics_path()
    base_date = datetime.strptime(date_key, "%Y-%m-%d")
    ymd = base_date.strftime("%Y%m%d")

    start_hm = parse_hhmm(start_time)
    end_hm = parse_hhmm(end_time)

    if start_hm is None:
        # All-day event (RFC 5545 exclusive DTEND = next day)
        next_ymd = (base_date + timedelta(days=1)).strftime("%Y%m%d")
        dtstart_line = f"DTSTART;VALUE=DATE:{ymd}"
        dtend_line = f"DTEND;VALUE=DATE:{next_ymd}"
    else:
        sh, sm = start_hm
        start_dt = base_date.replace(hour=sh, minute=sm, second=0)
        if end_hm is not None:
            eh, em = end_hm
            end_dt = base_date.replace(hour=eh, minute=em, second=0)
            if end_dt <= start_dt:
                end_dt = start_dt + timedelta(hours=1)
        else:
            end_dt = start_dt + timedelta(hours=1)
        dtstart_line = f"DTSTART:{start_dt.strftime('%Y%m%dT%H%M%S')}"
        dtend_line = f"DTEND:{end_dt.strftime('%Y%m%dT%H%M%S')}"

    uid = f"{uuid.uuid4()}@omarchy.calendar"
    dtstamp = datetime.now(timezone.utc).strftime("%Y%m%dT%H%M%SZ")

    event_block = (
        "BEGIN:VEVENT\r\n"
        f"UID:{uid}\r\n"
        f"DTSTAMP:{dtstamp}\r\n"
        f"{dtstart_line}\r\n"
        f"{dtend_line}\r\n"
        f"SUMMARY:{escape_ics_text(clean_title)}\r\n"
        "END:VEVENT\r\n"
    )

    with _file_lock(target_path):
        existing = ensure_ics_skeleton(target_path)
        idx = existing.rfind("END:VCALENDAR")
        if idx == -1:
            updated = existing.rstrip() + "\r\n" + event_block + "END:VCALENDAR\r\n"
        else:
            updated = existing[:idx] + event_block + existing[idx:]

        atomic_write(target_path, updated)
    print(json.dumps({"ok": True, "uid": uid, "path": target_path}))


def cmd_delete_event(uid: str, ics_path: str = "") -> None:
    clean_uid = str(uid or "").strip()
    if not clean_uid:
        raise ValueError("UID is required")
    target_path = os.path.expanduser(ics_path.strip()) if ics_path.strip() else default_local_ics_path()
    with _file_lock(target_path):
        if not os.path.exists(target_path):
            print(json.dumps({"ok": True, "deleted": False}))
            return

        with open(target_path, "r", encoding="utf-8", errors="replace") as f:
            content = f.read()

        # Unfold lines to check UID safely, rebuild keeping line structure
        pattern = re.compile(r"BEGIN:VEVENT\r?\n.*?END:VEVENT\r?\n?", re.DOTALL)
        deleted = False

        def replacer(match):
            nonlocal deleted
            block = match.group(0)
            unfolded = re.sub(r"\r?\n[ \t]", "", block)
            for line in unfolded.splitlines():
                if line.startswith("UID:") and line[4:].strip() == clean_uid:
                    deleted = True
                    return ""
            return block

        updated = pattern.sub(replacer, content)
        if deleted:
            atomic_write(target_path, updated)
    print(json.dumps({"ok": True, "deleted": deleted}))


def _resolve_tasks_path(tasks_path: str = "") -> str:
    return os.path.expanduser(tasks_path.strip()) if tasks_path and tasks_path.strip() else default_tasks_path()


def _load_tasks(path: str) -> list:
    if not os.path.exists(path):
        return []
    try:
        with open(path, "r", encoding="utf-8", errors="replace") as f:
            data = json.load(f)
    except json.JSONDecodeError as exc:
        print(f"warning: failed to parse {path}: {exc}", file=sys.stderr)
        return []
    if isinstance(data, dict) and isinstance(data.get("tasks"), list):
        return data["tasks"]
    if isinstance(data, list):
        return data
    return []


def _save_tasks(path: str, tasks: list) -> None:
    atomic_write(path, json.dumps({"version": 1, "tasks": tasks}, indent=2) + "\n")


def cmd_add_task(date_key: str, title: str, time_str: str = "", priority: str = "normal", tasks_path: str = "") -> None:
    clean_title = str(title or "").strip()
    if not clean_title:
        raise ValueError("Task title cannot be empty")
    clean_date = str(date_key or "").strip()
    if clean_date and not re.match(r"^\d{4}-\d{2}-\d{2}$", clean_date):
        raise ValueError("Invalid date format (expected YYYY-MM-DD)")
    if clean_date:
        datetime.strptime(clean_date, "%Y-%m-%d")

    clean_time = ""
    if time_str and time_str.strip():
        hm = parse_hhmm(time_str)
        if hm is None:
            raise ValueError("Invalid time format (expected HH:MM)")
        clean_time = f"{hm[0]:02d}:{hm[1]:02d}"

    clean_prio = str(priority or "normal").strip().lower()
    if clean_prio not in ("low", "normal", "high"):
        clean_prio = "normal"

    target_path = _resolve_tasks_path(tasks_path)
    task = {
        "id": uuid.uuid4().hex[:12],
        "title": clean_title[:200],
        "dueDate": clean_date,
        "time": clean_time,
        "priority": clean_prio,
        "done": False,
        "createdAt": datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
    }
    with _file_lock(target_path):
        tasks = _load_tasks(target_path)
        tasks.append(task)
        _save_tasks(target_path, tasks)
    print(json.dumps({"ok": True, "task": task, "path": target_path}))


def cmd_toggle_task(task_id: str, tasks_path: str = "") -> None:
    clean_id = str(task_id or "").strip()
    if not clean_id:
        raise ValueError("Task ID is required")
    target_path = _resolve_tasks_path(tasks_path)
    with _file_lock(target_path):
        tasks = _load_tasks(target_path)
        toggled = None
        for t in tasks:
            if str(t.get("id", "")) == clean_id:
                t["done"] = not bool(t.get("done", False))
                toggled = t
                break
        if toggled is not None:
            _save_tasks(target_path, tasks)
    print(json.dumps({"ok": True, "found": toggled is not None, "done": toggled["done"] if toggled else False}))


def cmd_set_task_date(task_id: str, date_key: str, tasks_path: str = "") -> None:
    clean_id = str(task_id or "").strip()
    clean_date = str(date_key or "").strip()
    if not clean_id:
        raise ValueError("Task ID is required")
    if clean_date and not re.match(r"^\d{4}-\d{2}-\d{2}$", clean_date):
        raise ValueError("Invalid date format (expected YYYY-MM-DD)")
    if clean_date:
        datetime.strptime(clean_date, "%Y-%m-%d")
    target_path = _resolve_tasks_path(tasks_path)
    with _file_lock(target_path):
        tasks = _load_tasks(target_path)
        updated = False
        for t in tasks:
            if str(t.get("id", "")) == clean_id:
                t["dueDate"] = clean_date
                updated = True
                break
        if updated:
            _save_tasks(target_path, tasks)
    print(json.dumps({"ok": True, "updated": updated}))


def cmd_delete_task(task_id: str, tasks_path: str = "") -> None:
    clean_id = str(task_id or "").strip()
    if not clean_id:
        raise ValueError("Task ID is required")
    target_path = _resolve_tasks_path(tasks_path)
    with _file_lock(target_path):
        tasks = _load_tasks(target_path)
        remaining = [t for t in tasks if str(t.get("id", "")) != clean_id]
        deleted = len(remaining) != len(tasks)
        if deleted:
            _save_tasks(target_path, remaining)
    print(json.dumps({"ok": True, "deleted": deleted}))


def cmd_clear_done_tasks(tasks_path: str = "") -> None:
    target_path = _resolve_tasks_path(tasks_path)
    with _file_lock(target_path):
        tasks = _load_tasks(target_path)
        remaining = [t for t in tasks if not bool(t.get("done", False))]
        removed = len(tasks) - len(remaining)
        if removed > 0:
            _save_tasks(target_path, remaining)
    print(json.dumps({"ok": True, "removed": removed}))


def main() -> int:
    if len(sys.argv) < 2:
        print("Usage: manage.py <add-event|delete-event|add-task|toggle-task|set-task-date|delete-task|clear-done-tasks> ...", file=sys.stderr)
        return 1

    cmd = sys.argv[1]
    try:
        if cmd == "add-event":
            date_key = sys.argv[2]
            title = sys.argv[3]
            start_time = sys.argv[4] if len(sys.argv) > 4 else ""
            end_time = sys.argv[5] if len(sys.argv) > 5 else ""
            ics_path = sys.argv[6] if len(sys.argv) > 6 else ""
            cmd_add_event(date_key, title, start_time, end_time, ics_path)
        elif cmd == "delete-event":
            uid = sys.argv[2]
            ics_path = sys.argv[3] if len(sys.argv) > 3 else ""
            cmd_delete_event(uid, ics_path)
        elif cmd == "add-task":
            date_key = sys.argv[2] if len(sys.argv) > 2 else ""
            title = sys.argv[3] if len(sys.argv) > 3 else ""
            time_str = sys.argv[4] if len(sys.argv) > 4 else ""
            priority = sys.argv[5] if len(sys.argv) > 5 else "normal"
            tasks_path = sys.argv[6] if len(sys.argv) > 6 else ""
            cmd_add_task(date_key, title, time_str, priority, tasks_path)
        elif cmd == "toggle-task":
            task_id = sys.argv[2]
            tasks_path = sys.argv[3] if len(sys.argv) > 3 else ""
            cmd_toggle_task(task_id, tasks_path)
        elif cmd == "set-task-date":
            task_id = sys.argv[2]
            date_key = sys.argv[3] if len(sys.argv) > 3 else ""
            tasks_path = sys.argv[4] if len(sys.argv) > 4 else ""
            cmd_set_task_date(task_id, date_key, tasks_path)
        elif cmd == "delete-task":
            task_id = sys.argv[2]
            tasks_path = sys.argv[3] if len(sys.argv) > 3 else ""
            cmd_delete_task(task_id, tasks_path)
        elif cmd == "clear-done-tasks":
            tasks_path = sys.argv[2] if len(sys.argv) > 2 else ""
            cmd_clear_done_tasks(tasks_path)
        else:
            raise ValueError(f"Unknown command: {cmd}")
        return 0
    except Exception as exc:
        print(json.dumps({"ok": False, "error": str(exc)}), file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
