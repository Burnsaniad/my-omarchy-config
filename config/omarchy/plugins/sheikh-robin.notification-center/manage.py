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
import sqlite3
import subprocess
import tempfile
import hashlib
import re
import time
import contextlib

SUBPROCESS_TIMEOUT = 10

_XDG_STATE = os.environ.get("XDG_STATE_HOME") or os.path.expanduser("~/.local/state")
# Upstream Omarchy daemon feed directory (STRICTLY READ-ONLY)
STATE_DIR = os.path.join(_XDG_STATE, "omarchy", "notifications")
HISTORY_FILE = os.path.join(STATE_DIR, "history.json")
LIVE_FILE = os.path.join(STATE_DIR, "live.json")
LEGACY_USER_STATE_FILE = os.path.join(STATE_DIR, "user-state.json")
QUIET_FILE = os.path.join(STATE_DIR, "quiet.json")

# Plugin-owned SQLite store & derived snapshot for Quickshell FileView
PLUGIN_STATE_DIR = os.path.join(_XDG_STATE, "omarchy", "notification-center")
DB_FILE = os.path.join(PLUGIN_STATE_DIR, "store.db")
SNAPSHOT_FILE = os.path.join(PLUGIN_STATE_DIR, "state-snapshot.json")

RECENT_TOMBSTONES_IN_SNAPSHOT = 500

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

DICT_STATE_FIELDS = ("pinned", "snoozed", "wokeAt", "mutedApps", "readKeys", "deletedKeys")


def is_system_app(app):
    norm = str(app or "").strip().lower()
    return norm in ("", "system", "notify-send")


def _run_cmd(argv, timeout=SUBPROCESS_TIMEOUT, **kwargs):
    try:
        return subprocess.run(argv, check=False, timeout=timeout, **kwargs)
    except subprocess.TimeoutExpired:
        return subprocess.CompletedProcess(argv, returncode=124, stdout="", stderr="timeout")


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


def _normalize_ts(val):
    try:
        v = float(val or 0)
    except (TypeError, ValueError):
        return 0
    if v <= 0:
        return 0
    return int(v // 1000) if v > 1e11 else int(v)


def _normalize_urgency(val):
    if isinstance(val, (int, float)):
        return max(0, min(2, int(val)))
    if isinstance(val, str):
        low = val.strip().lower()
        if low in ("low", "0"):
            return 0
        if low in ("critical", "urgent", "2"):
            return 2
    return 1


def _read_feed_items():
    """Read Omarchy's live.json and history.json strictly read-only."""
    by_key = {}
    for is_live, path in ((1, LIVE_FILE), (0, HISTORY_FILE)):
        raw_list = read_json(path, None)
        if not isinstance(raw_list, list):
            continue
        for raw in raw_list:
            if not isinstance(raw, dict):
                continue
            key = str(raw.get("key") or "").strip()
            if not key or key in by_key:
                continue
            by_key[key] = (raw, is_live)
    return by_key


def _upsert_feed_unlocked(conn, feed_by_key=None, now_ts=None):
    """Ingest feed records without ever overwriting user state columns."""
    if feed_by_key is None:
        feed_by_key = _read_feed_items()
    if now_ts is None:
        now_ts = int(time.time())
    if not feed_by_key:
        return feed_by_key
    rows = []
    for key, (raw, is_live) in feed_by_key.items():
        app = str(raw.get("app") or raw.get("source") or "System")[:100]
        summary = str(raw.get("summary") or "")[:500]
        body = str(raw.get("body") or raw.get("rawBody") or "")[:2000]
        urgency = _normalize_urgency(raw.get("urgency", 1))
        ts = _normalize_ts(raw.get("ts")) or _normalize_ts(raw.get("closed_ts"))
        try:
            payload = json.dumps(raw, separators=(",", ":"))
        except (TypeError, ValueError):
            payload = "{}"
        rows.append((key, app, summary, body, urgency, ts, payload, is_live, now_ts))

    conn.executemany(
        """
        INSERT INTO notifications (key, app, summary, body, urgency, ts, payload_json, is_live, updated_at)
        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
        ON CONFLICT(key) DO UPDATE SET
            app = excluded.app,
            summary = excluded.summary,
            body = excluded.body,
            urgency = excluded.urgency,
            ts = CASE WHEN excluded.ts > 0 THEN excluded.ts ELSE notifications.ts END,
            payload_json = excluded.payload_json,
            is_live = excluded.is_live,
            updated_at = excluded.updated_at
        """,
        rows,
    )
    return feed_by_key


def _get_setting(conn, name, default=""):
    row = conn.execute("SELECT value FROM settings WHERE name = ?", (name,)).fetchone()
    return row[0] if row else default


def _set_setting(conn, name, value):
    conn.execute(
        "INSERT INTO settings (name, value) VALUES (?, ?) ON CONFLICT(name) DO UPDATE SET value = excluded.value",
        (name, str(value)),
    )


def _ts_of(val):
    if isinstance(val, bool):
        return 1 if val else 0
    try:
        return int(val or 0)
    except (TypeError, ValueError):
        return 0


def _migrate_legacy_user_state(conn):
    """One-time migration from legacy ~/.local/state/omarchy/notifications/user-state.json."""
    legacy = read_json(LEGACY_USER_STATE_FILE, None)
    now_ts = int(time.time())
    if isinstance(legacy, dict):
        deleted_map = legacy.get("deletedKeys")
        if isinstance(deleted_map, dict):
            for k, v in deleted_map.items():
                if k and v:
                    ts = _ts_of(v)
                    conn.execute(
                        """
                        INSERT INTO notifications (key, deleted_at, updated_at)
                        VALUES (?, ?, ?)
                        ON CONFLICT(key) DO UPDATE SET
                            deleted_at = MAX(notifications.deleted_at, excluded.deleted_at),
                            updated_at = excluded.updated_at
                        """,
                        (str(k), ts if ts > 0 else now_ts, now_ts),
                    )
        pinned_map = legacy.get("pinned")
        if isinstance(pinned_map, dict):
            for k, v in pinned_map.items():
                if k and v:
                    conn.execute(
                        """
                        INSERT INTO notifications (key, is_pinned, updated_at)
                        VALUES (?, 1, ?)
                        ON CONFLICT(key) DO UPDATE SET is_pinned = 1, updated_at = excluded.updated_at
                        WHERE notifications.deleted_at = 0
                        """,
                        (str(k), now_ts),
                    )
        read_map = legacy.get("readKeys")
        if isinstance(read_map, dict):
            for k, v in read_map.items():
                if k and v:
                    conn.execute(
                        """
                        INSERT INTO notifications (key, is_read, updated_at)
                        VALUES (?, 1, ?)
                        ON CONFLICT(key) DO UPDATE SET is_read = 1, updated_at = excluded.updated_at
                        WHERE notifications.deleted_at = 0
                        """,
                        (str(k), now_ts),
                    )
        snoozed_map = legacy.get("snoozed")
        if isinstance(snoozed_map, dict):
            for k, v in snoozed_map.items():
                ts = _ts_of(v)
                if k and ts > 0:
                    conn.execute(
                        """
                        INSERT INTO notifications (key, snooze_until, updated_at)
                        VALUES (?, ?, ?)
                        ON CONFLICT(key) DO UPDATE SET snooze_until = excluded.snooze_until, updated_at = excluded.updated_at
                        WHERE notifications.deleted_at = 0
                        """,
                        (str(k), ts, now_ts),
                    )
        woke_map = legacy.get("wokeAt")
        if isinstance(woke_map, dict):
            for k, v in woke_map.items():
                ts = _ts_of(v)
                if k and ts > 0:
                    conn.execute(
                        """
                        INSERT INTO notifications (key, woke_at, updated_at)
                        VALUES (?, ?, ?)
                        ON CONFLICT(key) DO UPDATE SET woke_at = excluded.woke_at, updated_at = excluded.updated_at
                        WHERE notifications.deleted_at = 0
                        """,
                        (str(k), ts, now_ts),
                    )
        muted_map = legacy.get("mutedApps")
        if isinstance(muted_map, dict):
            for app, v in muted_map.items():
                if app and v:
                    conn.execute(
                        "INSERT OR IGNORE INTO muted_apps (app, muted_at) VALUES (?, ?)",
                        (str(app), now_ts),
                    )
        cleared_before = _ts_of(legacy.get("clearedBefore"))
        if cleared_before > 0:
            _set_setting(conn, "cleared_before", cleared_before)
        focus_until = _ts_of(legacy.get("focusUntil"))
        if focus_until > 0:
            _set_setting(conn, "focus_until", focus_until)
        focus_preset = str(legacy.get("focusPreset") or "")
        if focus_preset:
            _set_setting(conn, "focus_preset", focus_preset)

    _set_setting(conn, "migrated_v1", "1")


def _build_snapshot(conn, feed_keys=None):
    """Build compact derived JSON state for Quickshell FileView.

    Includes ALL tombstones matching current feed keys plus the most recent
    RECENT_TOMBSTONES_IN_SNAPSHOT tombstones so snapshot stays small while
    SQLite retains 100% of tombstones permanently.
    """
    pinned = {}
    snoozed = {}
    woke_at = {}
    read_keys = {}
    deleted_keys = {}

    for (k,) in conn.execute("SELECT key FROM notifications WHERE is_pinned = 1 AND deleted_at = 0"):
        pinned[k] = True
    for k, v in conn.execute("SELECT key, snooze_until FROM notifications WHERE snooze_until > 0 AND deleted_at = 0"):
        snoozed[k] = v
    for k, v in conn.execute("SELECT key, woke_at FROM notifications WHERE woke_at > 0 AND deleted_at = 0"):
        woke_at[k] = v
    for (k,) in conn.execute("SELECT key FROM notifications WHERE is_read = 1 AND deleted_at = 0"):
        read_keys[k] = True

    for k, v in conn.execute(
        "SELECT key, deleted_at FROM notifications WHERE deleted_at > 0 ORDER BY deleted_at DESC LIMIT ?",
        (RECENT_TOMBSTONES_IN_SNAPSHOT,),
    ):
        deleted_keys[k] = v

    if feed_keys:
        feed_list = list(feed_keys)
        for i in range(0, len(feed_list), 500):
            chunk = feed_list[i:i + 500]
            placeholders = ",".join("?" for _ in chunk)
            for k, v in conn.execute(
                f"SELECT key, deleted_at FROM notifications WHERE deleted_at > 0 AND key IN ({placeholders})",
                chunk,
            ):
                deleted_keys[k] = v

    muted_apps = {app: True for (app,) in conn.execute("SELECT app FROM muted_apps")}
    cleared_before = _ts_of(_get_setting(conn, "cleared_before", "0"))
    focus_until = _ts_of(_get_setting(conn, "focus_until", "0"))
    focus_preset = _get_setting(conn, "focus_preset", "")

    return {
        "pinned": pinned,
        "snoozed": snoozed,
        "wokeAt": woke_at,
        "mutedApps": muted_apps,
        "readKeys": read_keys,
        "deletedKeys": deleted_keys,
        "clearedBefore": cleared_before,
        "focusUntil": focus_until,
        "focusPreset": focus_preset,
    }


def _export_snapshot(conn, feed_keys=None, force=False):
    if feed_keys is None:
        feed_keys = _read_feed_items().keys()
    snap = _build_snapshot(conn, feed_keys)
    serialized = json.dumps(snap, separators=(",", ":"), sort_keys=True)
    if not force:
        try:
            with open(SNAPSHOT_FILE, "r", encoding="utf-8") as f:
                if f.read() == serialized:
                    return False
        except OSError:
            pass
    atomic_write_json(SNAPSHOT_FILE, serialized)
    return True


def _init_schema(conn):
    conn.execute(
        """
        CREATE TABLE IF NOT EXISTS notifications (
            key TEXT PRIMARY KEY,
            app TEXT NOT NULL DEFAULT 'System',
            summary TEXT NOT NULL DEFAULT '',
            body TEXT NOT NULL DEFAULT '',
            urgency INTEGER NOT NULL DEFAULT 1,
            ts INTEGER NOT NULL DEFAULT 0,
            payload_json TEXT NOT NULL DEFAULT '{}',
            is_live INTEGER NOT NULL DEFAULT 0,
            is_read INTEGER NOT NULL DEFAULT 0,
            is_pinned INTEGER NOT NULL DEFAULT 0,
            snooze_until INTEGER NOT NULL DEFAULT 0,
            woke_at INTEGER NOT NULL DEFAULT 0,
            deleted_at INTEGER NOT NULL DEFAULT 0,
            updated_at INTEGER NOT NULL DEFAULT 0
        )
        """
    )
    conn.execute("CREATE INDEX IF NOT EXISTS idx_notifications_deleted ON notifications(deleted_at)")
    conn.execute("CREATE INDEX IF NOT EXISTS idx_notifications_ts ON notifications(ts DESC)")
    conn.execute(
        """
        CREATE TABLE IF NOT EXISTS muted_apps (
            app TEXT PRIMARY KEY,
            muted_at INTEGER NOT NULL DEFAULT 0
        )
        """
    )
    conn.execute(
        """
        CREATE TABLE IF NOT EXISTS settings (
            name TEXT PRIMARY KEY,
            value TEXT NOT NULL DEFAULT ''
        )
        """
    )


@contextlib.contextmanager
def open_db(write=False):
    os.makedirs(PLUGIN_STATE_DIR, mode=0o700, exist_ok=True)
    existed = os.path.exists(DB_FILE)
    conn = sqlite3.connect(DB_FILE, timeout=10.0, isolation_level=None)
    try:
        if not existed:
            try:
                os.chmod(DB_FILE, 0o600)
            except OSError:
                pass
        conn.execute("PRAGMA journal_mode=WAL")
        conn.execute("PRAGMA busy_timeout=5000")
        conn.execute("PRAGMA synchronous=NORMAL")
        _init_schema(conn)

        if _get_setting(conn, "migrated_v1", "") != "1":
            conn.execute("BEGIN IMMEDIATE")
            try:
                if _get_setting(conn, "migrated_v1", "") != "1":
                    _migrate_legacy_user_state(conn)
                    _upsert_feed_unlocked(conn)
                conn.execute("COMMIT")
            except BaseException:
                conn.execute("ROLLBACK")
                raise

        if write:
            conn.execute("BEGIN IMMEDIATE")
        try:
            yield conn
            if write:
                conn.execute("COMMIT")
        except BaseException:
            if write:
                conn.execute("ROLLBACK")
            raise
    finally:
        conn.close()


def _update_settings(updates):
    with open_db(write=True) as conn:
        for name, val in updates.items():
            _set_setting(conn, name, val)
        feed_keys = _read_feed_items().keys()
    with open_db(write=False) as conn:
        _export_snapshot(conn, feed_keys)


def sync_feeds():
    """Ingest Omarchy's read-only feeds into SQLite and refresh derived snapshot."""
    with open_db(write=True) as conn:
        feed = _upsert_feed_unlocked(conn)
    with open_db(write=False) as conn:
        _export_snapshot(conn, feed.keys(), force=not os.path.exists(SNAPSHOT_FILE))
    print("synced")


def merge_user_state(patch_json):
    """Transactional partial update of user-state fields directly in SQLite."""
    try:
        patch = json.loads(patch_json)
    except ValueError as e:
        print(f"error: invalid json patch: {e}", file=sys.stderr)
        sys.exit(1)
    if not isinstance(patch, dict):
        print("error: state patch must be a JSON object", file=sys.stderr)
        sys.exit(1)

    now_ts = int(time.time())
    with open_db(write=True) as conn:
        feed = _upsert_feed_unlocked(conn, now_ts=now_ts)
        for k, v in patch.items():
            if k not in DEFAULT_STATE:
                continue
            if k == "deletedKeys" and isinstance(v, dict):
                rows = []
                for key, val in v.items():
                    if not key or not val:
                        continue
                    ts = _ts_of(val)
                    rows.append((str(key), ts if ts > 0 else now_ts, now_ts))
                if rows:
                    conn.executemany(
                        """
                        INSERT INTO notifications (key, deleted_at, is_pinned, snooze_until, woke_at, is_read, updated_at)
                        VALUES (?, ?, 0, 0, 0, 0, ?)
                        ON CONFLICT(key) DO UPDATE SET
                            deleted_at = MAX(notifications.deleted_at, excluded.deleted_at),
                            is_pinned = 0,
                            snooze_until = 0,
                            woke_at = 0,
                            is_read = 0,
                            updated_at = excluded.updated_at
                        """,
                        rows,
                    )
            elif k == "pinned" and isinstance(v, dict):
                conn.execute("UPDATE notifications SET is_pinned = 0 WHERE is_pinned = 1 AND deleted_at = 0")
                keys = [(str(key), now_ts) for key, val in v.items() if key and val]
                if keys:
                    conn.executemany(
                        """
                        INSERT INTO notifications (key, is_pinned, updated_at)
                        VALUES (?, 1, ?)
                        ON CONFLICT(key) DO UPDATE SET is_pinned = 1, updated_at = excluded.updated_at
                        WHERE notifications.deleted_at = 0
                        """,
                        keys,
                    )
            elif k == "readKeys" and isinstance(v, dict):
                conn.execute("UPDATE notifications SET is_read = 0 WHERE is_read = 1 AND deleted_at = 0")
                keys = [(str(key), now_ts) for key, val in v.items() if key and val]
                if keys:
                    conn.executemany(
                        """
                        INSERT INTO notifications (key, is_read, updated_at)
                        VALUES (?, 1, ?)
                        ON CONFLICT(key) DO UPDATE SET is_read = 1, updated_at = excluded.updated_at
                        WHERE notifications.deleted_at = 0
                        """,
                        keys,
                    )
            elif k == "snoozed" and isinstance(v, dict):
                conn.execute("UPDATE notifications SET snooze_until = 0 WHERE snooze_until > 0 AND deleted_at = 0")
                rows = [(str(key), _ts_of(val), now_ts) for key, val in v.items() if key and _ts_of(val) > 0]
                if rows:
                    conn.executemany(
                        """
                        INSERT INTO notifications (key, snooze_until, updated_at)
                        VALUES (?, ?, ?)
                        ON CONFLICT(key) DO UPDATE SET snooze_until = excluded.snooze_until, updated_at = excluded.updated_at
                        WHERE notifications.deleted_at = 0
                        """,
                        rows,
                    )
            elif k == "wokeAt" and isinstance(v, dict):
                conn.execute("UPDATE notifications SET woke_at = 0 WHERE woke_at > 0 AND deleted_at = 0")
                rows = [(str(key), _ts_of(val), now_ts) for key, val in v.items() if key and _ts_of(val) > 0]
                if rows:
                    conn.executemany(
                        """
                        INSERT INTO notifications (key, woke_at, updated_at)
                        VALUES (?, ?, ?)
                        ON CONFLICT(key) DO UPDATE SET woke_at = excluded.woke_at, updated_at = excluded.updated_at
                        WHERE notifications.deleted_at = 0
                        """,
                        rows,
                    )
            elif k == "mutedApps" and isinstance(v, dict):
                conn.execute("DELETE FROM muted_apps")
                rows = [(str(app), now_ts) for app, val in v.items() if app and val]
                if rows:
                    conn.executemany("INSERT OR REPLACE INTO muted_apps (app, muted_at) VALUES (?, ?)", rows)
            elif k == "clearedBefore":
                cur = _ts_of(_get_setting(conn, "cleared_before", "0"))
                _set_setting(conn, "cleared_before", max(cur, _ts_of(v)))
            elif k == "focusUntil":
                _set_setting(conn, "focus_until", _ts_of(v))
            elif k == "focusPreset":
                _set_setting(conn, "focus_preset", str(v or ""))

    with open_db(write=False) as conn:
        _export_snapshot(conn, feed.keys())
    print("merged")


def clear_all(include_pinned=False):
    cutoff = int(time.time())

    with open_db(write=True) as conn:
        feed = _upsert_feed_unlocked(conn, now_ts=cutoff)
        if include_pinned:
            conn.execute(
                """
                UPDATE notifications
                SET deleted_at = ?, is_pinned = 0, snooze_until = 0, woke_at = 0, is_read = 0, updated_at = ?
                WHERE deleted_at = 0
                """,
                (cutoff, cutoff),
            )
        else:
            conn.execute(
                """
                UPDATE notifications
                SET deleted_at = ?, snooze_until = 0, woke_at = 0, is_read = 0, updated_at = ?
                WHERE deleted_at = 0 AND is_pinned = 0
                """,
                (cutoff, cutoff),
            )
        cur = _ts_of(_get_setting(conn, "cleared_before", "0"))
        _set_setting(conn, "cleared_before", max(cur, cutoff))

    with open_db(write=False) as conn:
        _export_snapshot(conn, feed.keys())

    # Dismiss live cards from screen (never modifies history.json/live.json)
    try:
        _run_cmd(["omarchy-shell", "notifications", "dismissAll"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    except Exception:
        pass

    print("cleared")


def delete_key(key):
    if not key:
        return
    delete_keys([key])


def delete_keys(keys):
    key_set = {str(k) for k in (keys or []) if k}
    if not key_set:
        print("deleted 0 keys")
        return

    now_ts = int(time.time())
    with open_db(write=True) as conn:
        feed = _upsert_feed_unlocked(conn, now_ts=now_ts)
        conn.executemany(
            """
            INSERT INTO notifications (key, deleted_at, is_pinned, snooze_until, woke_at, is_read, updated_at)
            VALUES (?, ?, 0, 0, 0, 0, ?)
            ON CONFLICT(key) DO UPDATE SET
                deleted_at = MAX(notifications.deleted_at, excluded.deleted_at),
                is_pinned = 0,
                snooze_until = 0,
                woke_at = 0,
                is_read = 0,
                updated_at = excluded.updated_at
            """,
            [(k, now_ts, now_ts) for k in key_set],
        )

    with open_db(write=False) as conn:
        _export_snapshot(conn, feed.keys())

    print(f"deleted {len(key_set)} keys")


def restore_keys(keys):
    key_set = {str(k) for k in (keys or []) if k}
    if not key_set:
        print("restored 0 keys")
        return
    now_ts = int(time.time())
    with open_db(write=True) as conn:
        feed = _read_feed_items()
        conn.executemany(
            "UPDATE notifications SET deleted_at = 0, updated_at = ? WHERE key = ?",
            [(now_ts, k) for k in key_set],
        )
    with open_db(write=False) as conn:
        _export_snapshot(conn, feed.keys())
    print(f"restored {len(key_set)} keys")

def stop_focus_timer():
    _run_cmd(["systemctl", "--user", "stop", "omarchy-focus-timer.timer"],
             stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    _run_cmd(["systemctl", "--user", "reset-failed", "omarchy-focus-timer.service"],
             stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)

def set_focus(seconds, preset=""):
    script_path = os.path.abspath(__file__)

    if seconds > 0:
        try:
            stop_focus_timer()
            r = _run_cmd(
                [
                    "systemd-run", "--user", "--collect", "--unit=omarchy-focus-timer",
                    f"--on-active={seconds}",
                    sys.executable, script_path, "set-focus", "--", "-1",
                ],
                capture_output=True, text=True,
            )
            if r.returncode != 0:
                print(f"error-set-focus: {(r.stderr or '').strip() or 'systemd-run failed'}", file=sys.stderr)
                sys.exit(1)
            dnd_res = _run_cmd(["omarchy-shell", "notifications", "setDnd", "on"],
                               capture_output=True, text=True)
            if dnd_res.returncode != 0:
                stop_focus_timer()
                print(f"error-set-focus: {(dnd_res.stderr or '').strip() or 'setDnd failed'}", file=sys.stderr)
                sys.exit(1)
            preset_val = str(preset or seconds)
            _update_settings({"focus_until": int(time.time()) + seconds, "focus_preset": preset_val})
            print(f"focus-set-{seconds}s")
        except Exception as e:
            print(f"error-set-focus: {e}", file=sys.stderr)
            sys.exit(1)
    elif seconds == 0:
        try:
            dnd_res = _run_cmd(["omarchy-shell", "notifications", "setDnd", "on"],
                               capture_output=True, text=True)
            if dnd_res.returncode != 0:
                print(f"error-focus-on: {(dnd_res.stderr or '').strip() or 'setDnd failed'}", file=sys.stderr)
                sys.exit(1)
            stop_focus_timer()
            _update_settings({"focus_until": 0, "focus_preset": "0"})
            print("focus-on-indefinite")
        except Exception as e:
            print(f"error-focus-on: {e}", file=sys.stderr)
            sys.exit(1)
    else:
        try:
            dnd_res = _run_cmd(["omarchy-shell", "notifications", "setDnd", "off"],
                               capture_output=True, text=True)
            if dnd_res.returncode != 0:
                print(f"error-focus-off: {(dnd_res.stderr or '').strip() or 'setDnd failed'}", file=sys.stderr)
                sys.exit(1)
            stop_focus_timer()
            _update_settings({"focus_until": 0, "focus_preset": ""})
            print("focus-off")
        except Exception as e:
            print(f"error-focus-off: {e}", file=sys.stderr)
            sys.exit(1)


def toggle_dnd():
    try:
        res = _run_cmd(["omarchy-shell", "notifications", "toggleDnd"],
                       capture_output=True, text=True)
        if res.returncode != 0:
            print(f"error: {(res.stderr or '').strip() or 'toggleDnd failed'}", file=sys.stderr)
            sys.exit(1)
        stop_focus_timer()
        _update_settings({"focus_until": 0, "focus_preset": ""})
        print((res.stdout or "").strip())
    except Exception as e:
        print(f"error: {e}", file=sys.stderr)
        sys.exit(1)

def toggle_idle():
    try:
        _run_cmd(["omarchy", "toggle", "idle"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        print("idle-toggled")
    except Exception as e:
        print(f"error: {e}")

def toggle_nightlight():
    try:
        _run_cmd(["omarchy", "toggle", "nightlight"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        print("nightlight-toggled")
    except Exception as e:
        print(f"error: {e}")

def capture_snip():
    try:
        _run_cmd(["omarchy-shell", "sheikh-robin.notification-center", "close"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        subprocess.Popen(["sh", "-c", "sleep 0.3; exec omarchy capture screenshot smart copy"],
                         start_new_session=True, stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        print("snip-started")
    except Exception as e:
        print(f"error: {e}")

def open_clipboard():
    try:
        _run_cmd(["omarchy-shell", "sheikh-robin.notification-center", "close"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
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
    res = _run_cmd(
        ["hyprctl", "dispatch", arg],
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
        aliases.update(["googlechrome", "chromium", "chrome"])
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
        result = _run_cmd(
            ["hyprctl", "clients", "-j"],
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


def _find_item(key):
    for path in (LIVE_FILE, HISTORY_FILE):
        if not os.path.isfile(path):
            continue
        items = read_json(path, None)
        if isinstance(items, list):
            for it in items:
                if isinstance(it, dict) and it.get("key") == key:
                    return it
    # Fallback to ingested payload stored in SQLite
    try:
        with open_db(write=False) as conn:
            row = conn.execute("SELECT payload_json FROM notifications WHERE key = ?", (key,)).fetchone()
            if row and row[0]:
                parsed = json.loads(row[0])
                if isinstance(parsed, dict):
                    return parsed
    except (sqlite3.Error, ValueError):
        pass
    return None


def _extract_verification_code(summary, body):
    text = f"{summary or ''} {body or ''}"
    if not text.strip():
        return ""
    m1 = re.search(r"\b(?:code|otp|passcode|pin)\b[^0-9\n]{0,25}\b(?:G-)?([0-9]{3}[- ]?[0-9]{3}|[0-9]{4,8})\b", text, re.IGNORECASE)
    if m1 and m1.group(1):
        return re.sub(r"[- ]", "", m1.group(1))
    m2 = re.search(r"\b(?:G-)?([0-9]{3}[- ]?[0-9]{3}|[0-9]{4,8})\b[^0-9\n]{0,25}\b(?:is your |is the )?(?:verification |security |login |confirmation )?(?:code|otp|passcode|pin)\b", text, re.IGNORECASE)
    if m2 and m2.group(1):
        return re.sub(r"[- ]", "", m2.group(1))
    return ""


def _clear_clipboard_if_hash(delay_sec, expected_sha256):
    if delay_sec > 0:
        time.sleep(delay_sec)
    res = _run_cmd(["wl-paste", "--no-newline"], capture_output=True)
    if res.returncode != 0:
        return
    current_hash = hashlib.sha256(res.stdout or b"").hexdigest()
    if current_hash == expected_sha256:
        _run_cmd(["wl-copy", "--clear"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)


def copy_code(key, clear_after_sec=30):
    if not key:
        print("missing-key", file=sys.stderr)
        sys.exit(1)
    item = _find_item(key)
    if not item:
        print("item-not-found", file=sys.stderr)
        sys.exit(1)
    code = _extract_verification_code(item.get("summary", ""), item.get("body") or item.get("rawBody") or "")
    if not code:
        print("no-code-found", file=sys.stderr)
        sys.exit(1)
    code_bytes = code.encode("utf-8")
    res = _run_cmd(["wl-copy", "--sensitive"], input=code_bytes, stderr=subprocess.PIPE)
    if res.returncode != 0:
        print(f"error-wl-copy: {(res.stderr or b'').decode('utf-8', 'replace').strip()}", file=sys.stderr)
        sys.exit(1)
    digest = hashlib.sha256(code_bytes).hexdigest()
    if clear_after_sec > 0:
        subprocess.Popen(
            [sys.executable, os.path.abspath(__file__), "_clear-clipboard", str(int(clear_after_sec)), digest],
            start_new_session=True,
            stdin=subprocess.DEVNULL,
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
        )
    print("copied")


def _close_panel():
    _run_cmd(["omarchy-shell", "sheikh-robin.notification-center", "close"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)


def run_action(key, action_id=""):
    if not key:
        return
    item = _find_item(key)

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
                        _close_panel()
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
                    _close_panel()
                    subprocess.Popen(argv, start_new_session=True,
                                     stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
                                     stderr=subprocess.DEVNULL)
                    print("action-argv-launched")
                    return

    # 2. Check default execArgv
    exec_argv_raw = item.get("execArgv", "")
    if exec_argv_raw:
        try:
            argv = json.loads(exec_argv_raw) if isinstance(exec_argv_raw, str) else exec_argv_raw
            if isinstance(argv, list) and all(isinstance(x, str) for x in argv) and len(argv) > 0:
                _close_panel()
                subprocess.Popen(argv, start_new_session=True,
                                 stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
                                 stderr=subprocess.DEVNULL)
                print("exec-argv-launched")
                return
        except Exception as e:
            print(f"error-argv: {e}")

    # 3. Focus the application window if an app name is associated
    app = (item.get("app") or item.get("source") or "").strip()
    title_hint = str(item.get("summary") or "").strip()
    if not is_system_app(app):
        try:
            if focus_notification_window(app, item.get("senderPid"), title_hint):
                _close_panel()
                print(f"app-focused: {app}")
                return
            focus_result = _run_cmd(
                ["omarchy-hyprland-focus-app", app],
                stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL,
            )
            if focus_result.returncode == 0:
                _close_panel()
                print(f"app-focused: {app}")
                return
        except Exception as e:
            print(f"error-focus-app: {e}")

        launcher_id = desktop_launcher_id(app, item.get("desktopEntry", ""))
        if launcher_id:
            try:
                launch_result = _run_cmd(
                    ["gtk-launch", launcher_id],
                    stdout=subprocess.DEVNULL,
                    stderr=subprocess.PIPE,
                    text=True,
                )
                if launch_result.returncode == 0:
                    _close_panel()
                    print(f"desktop-app-launched: {launcher_id}")
                    return
                print(f"error-desktop-launch: {(launch_result.stderr or '').strip()}")
            except Exception as e:
                print(f"error-desktop-launch: {e}")

    print("no-executable-action")

def send_test():
    try:
        _run_cmd([
            "notify-send",
            "Notification Center",
            "Welcome! SwayNC-style notification center is active.",
            "-i", "preferences-desktop-notification"
        ])
        print("sent")
    except Exception as e:
        print(f"error: {e}")

def main():
    if len(sys.argv) < 2:
        print("Usage: manage.py [sync | clear [--all] | delete <key> | delete-keys <keys...> | restore-keys <keys...> | merge-state <json> | copy-code <key> | set-focus <sec> [preset] | toggle-dnd | toggle-idle | toggle-nightlight | snip | clipboard | run-action <key> [action_id] | focus-app <app> [title] | send-test]")
        sys.exit(1)

    cmd = sys.argv[1]
    if cmd == "sync":
        sync_feeds()
    elif cmd == "clear":
        clear_all(include_pinned="--all" in sys.argv[2:])
    elif cmd == "delete":
        key = sys.argv[2] if len(sys.argv) > 2 else ""
        delete_key(key)
    elif cmd == "delete-keys":
        keys = sys.argv[2:]
        if keys[:1] == ["--"]:
            keys = keys[1:]
        delete_keys(keys)
    elif cmd == "restore-keys":
        keys = sys.argv[2:]
        if keys[:1] == ["--"]:
            keys = keys[1:]
        restore_keys(keys)
    elif cmd == "merge-state":
        args = sys.argv[2:]
        if args[:1] == ["--"]:
            args = args[1:]
        merge_user_state(args[0] if args else "{}")
    elif cmd == "copy-code":
        args = sys.argv[2:]
        if args[:1] == ["--"]:
            args = args[1:]
        copy_code(args[0] if args else "")
    elif cmd == "_clear-clipboard":
        delay_sec = int(sys.argv[2]) if len(sys.argv) > 2 else 30
        digest = sys.argv[3] if len(sys.argv) > 3 else ""
        if digest:
            _clear_clipboard_if_hash(delay_sec, digest)
    elif cmd == "set-focus":
        args = sys.argv[2:]
        if args[:1] == ["--"]:
            args = args[1:]
        try:
            sec = int(args[0]) if args else 0
        except ValueError:
            print(f"error: invalid focus duration: {args[0]}", file=sys.stderr)
            sys.exit(1)
        preset = args[1] if len(args) > 1 else ""
        set_focus(sec, preset)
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
