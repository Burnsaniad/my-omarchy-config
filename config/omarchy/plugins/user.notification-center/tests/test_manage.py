import json
import os
import sqlite3
import subprocess
import sys
import tempfile
import time
from pathlib import Path


PLUGIN_DIR = Path(__file__).resolve().parents[1]
MANAGE = PLUGIN_DIR / "manage.py"


def _make_env(tmp_path):
    env = os.environ.copy()
    env["HOME"] = str(tmp_path)
    env["XDG_STATE_HOME"] = str(tmp_path / ".local/state")
    env["OMARCHY_TESTING"] = "1"
    return env


def _paths(tmp_path):
    feed_dir = tmp_path / ".local/state/omarchy/notifications"
    plugin_dir = tmp_path / ".local/state/omarchy/notification-center"
    feed_dir.mkdir(parents=True, exist_ok=True)
    return {
        "feed_dir": feed_dir,
        "plugin_dir": plugin_dir,
        "history": feed_dir / "history.json",
        "live": feed_dir / "live.json",
        "legacy": feed_dir / "user-state.json",
        "db": plugin_dir / "store.db",
        "snapshot": plugin_dir / "state-snapshot.json",
    }


def _run(env, *args, check=True):
    return subprocess.run(
        [sys.executable, str(MANAGE), *args],
        capture_output=True,
        text=True,
        env=env,
        check=check,
    )


def test_delete_keys_leaves_feeds_untouched_and_persists_tombstone():
    with tempfile.TemporaryDirectory() as directory:
        tmp_path = Path(directory)
        p = _paths(tmp_path)
        hist_content = json.dumps([{"key": "old"}, {"key": "keep"}])
        live_content = json.dumps([{"key": "old"}, {"key": "live"}])
        p["history"].write_text(hist_content)
        p["live"].write_text(live_content)

        env = _make_env(tmp_path)
        res = _run(env, "delete-keys", "--", "old")
        assert "deleted 1 keys" in res.stdout

        # Upstream Omarchy files MUST stay completely untouched (read-only)
        assert p["history"].read_text() == hist_content
        assert p["live"].read_text() == live_content

        snap = json.loads(p["snapshot"].read_text())
        assert snap["deletedKeys"].get("old")
        assert "keep" not in snap["deletedKeys"]

        # Simulate daemon re-dumping history on next notify-send
        p["history"].write_text(json.dumps([{"key": "old"}, {"key": "keep"}, {"key": "new-robin"}]))
        _run(env, "sync")
        snap_after = json.loads(p["snapshot"].read_text())
        assert snap_after["deletedKeys"].get("old")
        assert "new-robin" not in snap_after["deletedKeys"]


def test_restore_keys_undeletes_cleanly():
    with tempfile.TemporaryDirectory() as directory:
        tmp_path = Path(directory)
        p = _paths(tmp_path)
        p["history"].write_text(json.dumps([{"key": "k1"}]))
        env = _make_env(tmp_path)

        _run(env, "delete-keys", "--", "k1")
        assert json.loads(p["snapshot"].read_text())["deletedKeys"].get("k1")

        _run(env, "restore-keys", "--", "k1")
        assert "k1" not in json.loads(p["snapshot"].read_text())["deletedKeys"]


def test_over_2000_tombstones_never_resurrect_old_entry():
    with tempfile.TemporaryDirectory() as directory:
        tmp_path = Path(directory)
        p = _paths(tmp_path)
        p["history"].write_text("[]")
        env = _make_env(tmp_path)

        _run(env, "sync")
        conn = sqlite3.connect(str(p["db"]))
        rows = [(f"dead-{i}", 1000 + i, 1000 + i) for i in range(2500)]
        conn.executemany(
            "INSERT INTO notifications (key, deleted_at, updated_at) VALUES (?, ?, ?)",
            rows,
        )
        conn.commit()
        conn.close()

        # Re-dump the oldest tombstone #0 into history.json
        p["history"].write_text(json.dumps([{"key": "dead-0", "summary": "hello robin"}]))
        _run(env, "sync")
        snap = json.loads(p["snapshot"].read_text())
        assert snap["deletedKeys"].get("dead-0") == 1000
        # Snapshot stays compact instead of exporting all 2,500 rows
        assert len(snap["deletedKeys"]) <= 501


def test_clear_respects_pins_and_leaves_feeds_untouched():
    with tempfile.TemporaryDirectory() as directory:
        tmp_path = Path(directory)
        p = _paths(tmp_path)
        cutoff = int(time.time())
        hist_content = json.dumps([
            {"key": "k1", "ts": cutoff - 10},
            {"key": "k2", "ts": cutoff - 10},
        ])
        live_content = json.dumps([{"key": "live-1", "ts": cutoff - 5}])
        p["history"].write_text(hist_content)
        p["live"].write_text(live_content)
        env = _make_env(tmp_path)

        _run(env, "merge-state", "--", json.dumps({"pinned": {"k2": True}}))
        res = _run(env, "clear")
        assert "cleared" in res.stdout

        assert p["history"].read_text() == hist_content
        assert p["live"].read_text() == live_content

        snap = json.loads(p["snapshot"].read_text())
        assert snap["clearedBefore"] >= cutoff
        assert snap["deletedKeys"].get("k1")
        assert snap["deletedKeys"].get("live-1")
        assert snap["pinned"].get("k2") is True
        assert "k2" not in snap["deletedKeys"]

        _run(env, "clear", "--all")
        snap_all = json.loads(p["snapshot"].read_text())
        assert snap_all["pinned"] == {}
        assert snap_all["deletedKeys"].get("k2")


def test_legacy_user_state_json_migration():
    with tempfile.TemporaryDirectory() as directory:
        tmp_path = Path(directory)
        p = _paths(tmp_path)
        p["history"].write_text(json.dumps([{"key": "old-del"}, {"key": "pin1"}]))
        p["legacy"].write_text(json.dumps({
            "pinned": {"pin1": True},
            "mutedApps": {"Slack": True},
            "deletedKeys": {"old-del": True},
            "clearedBefore": 777,
            "focusUntil": 99999,
            "focusPreset": "1800",
        }))
        env = _make_env(tmp_path)

        _run(env, "sync")
        snap = json.loads(p["snapshot"].read_text())
        assert snap["pinned"] == {"pin1": True}
        assert snap["mutedApps"] == {"Slack": True}
        assert snap["deletedKeys"].get("old-del")
        assert snap["clearedBefore"] == 777
        assert snap["focusUntil"] == 99999
        assert snap["focusPreset"] == "1800"


def test_set_focus_failure_and_preset_storage():
    with tempfile.TemporaryDirectory() as directory:
        tmp_path = Path(directory)
        p = _paths(tmp_path)
        bin_dir = tmp_path / "bin"
        bin_dir.mkdir()
        dnd_marker = tmp_path / "dnd_called"

        (bin_dir / "systemd-run").write_text("#!/bin/sh\nexit 1\n")
        (bin_dir / "systemd-run").chmod(0o755)
        (bin_dir / "omarchy-shell").write_text(f"#!/bin/sh\ntouch {dnd_marker}\n")
        (bin_dir / "omarchy-shell").chmod(0o755)
        (bin_dir / "systemctl").write_text("#!/bin/sh\nexit 0\n")
        (bin_dir / "systemctl").chmod(0o755)

        env = _make_env(tmp_path)
        env["PATH"] = f"{bin_dir}:{env.get('PATH', '')}"

        res = _run(env, "set-focus", "60", check=False)
        assert res.returncode == 1
        assert not dnd_marker.exists()

        # Now succeed with preset
        (bin_dir / "systemd-run").write_text("#!/bin/sh\nexit 0\n")
        (bin_dir / "omarchy-shell").write_text("#!/bin/sh\nexit 0\n")
        _run(env, "set-focus", "--", "1800", "tomorrow")
        snap = json.loads(p["snapshot"].read_text())
        assert snap["focusPreset"] == "tomorrow"
        assert snap["focusUntil"] > 0

        # Failing setDnd must not overwrite focusPreset
        (bin_dir / "omarchy-shell").write_text("#!/bin/sh\nexit 1\n")
        res = _run(env, "set-focus", "--", "60", "60", check=False)
        assert res.returncode == 1
        assert json.loads(p["snapshot"].read_text())["focusPreset"] == "tomorrow"


def test_parallel_delete_keys_no_lost_updates():
    with tempfile.TemporaryDirectory() as directory:
        tmp_path = Path(directory)
        p = _paths(tmp_path)
        keys = [f"k{i}" for i in range(16)]
        p["history"].write_text(json.dumps([{"key": k} for k in keys]))
        p["live"].write_text("[]")
        env = _make_env(tmp_path)

        procs = [
            subprocess.Popen(
                [sys.executable, str(MANAGE), "delete-keys", "--"] + keys[i:i + 4],
                env=env,
                stdout=subprocess.PIPE,
                stderr=subprocess.PIPE,
            )
            for i in range(0, 16, 4)
        ]
        for proc in procs:
            assert proc.wait() == 0

        snap = json.loads(p["snapshot"].read_text())
        for k in keys:
            assert snap["deletedKeys"].get(k)


def test_merge_state_preserves_tombstones_and_validates_types():
    with tempfile.TemporaryDirectory() as directory:
        tmp_path = Path(directory)
        p = _paths(tmp_path)
        p["history"].write_text(json.dumps([{"key": "p1"}, {"key": "r1"}, {"key": "old-robin"}]))
        env = _make_env(tmp_path)

        _run(env, "merge-state", "--", json.dumps({
            "pinned": {"p1": True},
            "focusUntil": 12345,
            "focusPreset": "1800",
            "deletedKeys": {"old-robin": 1000},
            "clearedBefore": 500,
        }))
        _run(env, "merge-state", "--", json.dumps({
            "readKeys": {"r1": True},
            "pinned": ["bad"],
            "deletedKeys": {},
            "clearedBefore": 100,
        }))
        snap = json.loads(p["snapshot"].read_text())
        assert snap["readKeys"] == {"r1": True}
        assert snap["pinned"] == {"p1": True}
        assert snap["focusUntil"] == 12345
        assert snap["focusPreset"] == "1800"
        assert snap["deletedKeys"].get("old-robin") == 1000
        assert snap["clearedBefore"] == 500


def test_run_action_executes_actions_argv_and_uses_db_fallback():
    with tempfile.TemporaryDirectory() as directory:
        tmp_path = Path(directory)
        p = _paths(tmp_path)
        marker = tmp_path / "action_ran"
        p["history"].write_text(json.dumps([{
            "key": "act1",
            "actions": [{"id": "reply", "label": "Reply", "argv": ["touch", str(marker)]}],
        }]))
        env = _make_env(tmp_path)

        # Ingest into SQLite, then remove from upstream history.json
        _run(env, "sync")
        p["history"].write_text("[]")

        res = _run(env, "run-action", "--", "act1", "reply")
        assert "action-argv-launched" in res.stdout
        for _ in range(20):
            if marker.exists():
                break
            time.sleep(0.05)
        assert marker.exists()


def test_match_app_client_does_not_alias_chrome_to_brave():
    sys.path.insert(0, str(PLUGIN_DIR))
    import manage
    clients = [
        {"class": "brave-browser", "initialClass": "brave-browser", "address": "0x1"},
    ]
    assert manage._match_app_client(clients, "Google Chrome") == []
    clients.append({"class": "google-chrome", "initialClass": "google-chrome", "address": "0x2"})
    matched = manage._match_app_client(clients, "Google Chrome")
    assert [c["address"] for c in matched] == ["0x2"]


if __name__ == "__main__":
    test_delete_keys_leaves_feeds_untouched_and_persists_tombstone()
    test_restore_keys_undeletes_cleanly()
    test_over_2000_tombstones_never_resurrect_old_entry()
    test_clear_respects_pins_and_leaves_feeds_untouched()
    test_legacy_user_state_json_migration()
    test_set_focus_failure_and_preset_storage()
    test_parallel_delete_keys_no_lost_updates()
    test_merge_state_preserves_tombstones_and_validates_types()
    test_run_action_executes_actions_argv_and_uses_db_fallback()
    test_match_app_client_does_not_alias_chrome_to_brave()
    print("ok")
