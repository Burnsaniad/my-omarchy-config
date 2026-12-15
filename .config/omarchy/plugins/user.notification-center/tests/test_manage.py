import json
import os
import subprocess
import sys
import time
from pathlib import Path


PLUGIN_DIR = Path(__file__).resolve().parents[1]
MANAGE = PLUGIN_DIR / "manage.py"


def test_delete_keys_removes_history_and_live_entries():
    import tempfile

    with tempfile.TemporaryDirectory() as directory:
        tmp_path = Path(directory)
        state_dir = tmp_path / ".local/state/omarchy/notifications"
        state_dir.mkdir(parents=True)
        history = state_dir / "history.json"
        live = state_dir / "live.json"
        user_state = state_dir / "user-state.json"
        history.write_text(json.dumps([{"key": "old"}, {"key": "keep"}]))
        live.write_text(json.dumps([{"key": "old"}, {"key": "live"}]))
        user_state.write_text(json.dumps({"deletedKeys": {}}))

        env = os.environ.copy()
        env["HOME"] = str(tmp_path)
        env["XDG_STATE_HOME"] = str(tmp_path / ".local/state")
        env["OMARCHY_TESTING"] = "1"
        result = subprocess.run(
            [sys.executable, str(MANAGE), "delete-keys", "--", "old"],
            capture_output=True,
            text=True,
            env=env,
            check=True,
        )

        assert "deleted 1 keys" in result.stdout
        assert json.loads(history.read_text()) == [{"key": "keep"}]
        assert json.loads(live.read_text()) == [{"key": "live"}]
        saved_state = json.loads(user_state.read_text())
        assert saved_state["deletedKeys"].get("old") is True


def test_clear_removes_history_and_live_entries():
    import tempfile

    with tempfile.TemporaryDirectory() as directory:
        tmp_path = Path(directory)
        state_dir = tmp_path / ".local/state/omarchy/notifications"
        state_dir.mkdir(parents=True)
        history = state_dir / "history.json"
        live = state_dir / "live.json"
        user_state = state_dir / "user-state.json"
        cutoff = int(time.time())
        history.write_text(json.dumps([
            {"key": "old-history", "ts": cutoff - 10},
            {"key": "new-history", "ts": cutoff + 10},
        ]))
        live.write_text(json.dumps([
            {"key": "old-live", "ts": cutoff - 10},
            {"key": "new-live", "ts": cutoff + 10},
        ]))
        user_state.write_text(json.dumps({"deletedKeys": {}}))

        env = os.environ.copy()
        env["HOME"] = str(tmp_path)
        env["XDG_STATE_HOME"] = str(tmp_path / ".local/state")
        env["OMARCHY_TESTING"] = "1"
        result = subprocess.run(
            [sys.executable, str(MANAGE), "clear"],
            capture_output=True,
            text=True,
            env=env,
            check=True,
        )

        assert "cleared" in result.stdout
        assert json.loads(history.read_text()) == []
        assert json.loads(live.read_text()) == []
        saved_state = json.loads(user_state.read_text())
        assert saved_state["clearedBefore"] >= cutoff
        assert saved_state["deletedKeys"].get("old-history") is True
        assert saved_state["deletedKeys"].get("old-live") is True


def test_clear_and_delete_keys_create_missing_user_state_and_respect_pins():
    import tempfile

    with tempfile.TemporaryDirectory() as directory:
        tmp_path = Path(directory)
        state_dir = tmp_path / ".local/state/omarchy/notifications"
        state_dir.mkdir(parents=True)
        history = state_dir / "history.json"
        live = state_dir / "live.json"
        user_state = state_dir / "user-state.json"

        history.write_text(json.dumps([{"key": "k1", "ts": 10}, {"key": "k2", "ts": 10}]))
        live.write_text(json.dumps([]))

        env = os.environ.copy()
        env["HOME"] = str(tmp_path)
        env["XDG_STATE_HOME"] = str(tmp_path / ".local/state")

        # delete-keys when user-state.json does not exist
        subprocess.run([sys.executable, str(MANAGE), "delete-keys", "--", "k1"], env=env, check=True, capture_output=True)
        saved = json.loads(user_state.read_text())
        assert saved["deletedKeys"].get("k1") is True

        # Add pin for k2, then clear (should keep k2)
        saved["pinned"]["k2"] = True
        user_state.write_text(json.dumps(saved))
        subprocess.run([sys.executable, str(MANAGE), "clear"], env=env, check=True, capture_output=True)
        saved = json.loads(user_state.read_text())
        assert saved["pinned"].get("k2") is True
        assert json.loads(history.read_text()) == [{"key": "k2", "ts": 10}]

        # clear --all should remove pinned too
        subprocess.run([sys.executable, str(MANAGE), "clear", "--all"], env=env, check=True, capture_output=True)
        saved = json.loads(user_state.read_text())
        assert saved["pinned"] == {}
        assert json.loads(history.read_text()) == []


def test_set_focus_failure_does_not_enable_dnd():
    import tempfile

    with tempfile.TemporaryDirectory() as directory:
        tmp_path = Path(directory)
        bin_dir = tmp_path / "bin"
        bin_dir.mkdir()
        dnd_marker = tmp_path / "dnd_called"

        (bin_dir / "systemd-run").write_text("#!/bin/sh\nexit 1\n")
        (bin_dir / "systemd-run").chmod(0o755)
        (bin_dir / "omarchy-shell").write_text(f"#!/bin/sh\ntouch {dnd_marker}\n")
        (bin_dir / "omarchy-shell").chmod(0o755)
        (bin_dir / "systemctl").write_text("#!/bin/sh\nexit 0\n")
        (bin_dir / "systemctl").chmod(0o755)

        env = os.environ.copy()
        env["HOME"] = str(tmp_path)
        env["XDG_STATE_HOME"] = str(tmp_path / ".local/state")
        env["PATH"] = f"{bin_dir}:{env.get('PATH', '')}"

        res = subprocess.run([sys.executable, str(MANAGE), "set-focus", "60"], env=env, capture_output=True, text=True)
        assert res.returncode == 1
        assert not dnd_marker.exists()


def test_parallel_delete_keys_no_lost_updates():
    import tempfile

    with tempfile.TemporaryDirectory() as directory:
        tmp_path = Path(directory)
        state_dir = tmp_path / ".local/state/omarchy/notifications"
        state_dir.mkdir(parents=True)
        history = state_dir / "history.json"
        live = state_dir / "live.json"
        user_state = state_dir / "user-state.json"

        keys = [f"k{i}" for i in range(16)]
        history.write_text(json.dumps([{"key": k} for k in keys]))
        live.write_text("[]")

        env = os.environ.copy()
        env["HOME"] = str(tmp_path)
        env["XDG_STATE_HOME"] = str(tmp_path / ".local/state")

        procs = [
            subprocess.Popen([sys.executable, str(MANAGE), "delete-keys", "--"] + keys[i:i + 4], env=env, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
            for i in range(0, 16, 4)
        ]
        for p in procs:
            assert p.wait() == 0

        assert json.loads(history.read_text()) == []
        saved = json.loads(user_state.read_text())
        for k in keys:
            assert saved["deletedKeys"].get(k) is True


def test_run_action_executes_actions_argv():
    import tempfile

    with tempfile.TemporaryDirectory() as directory:
        tmp_path = Path(directory)
        state_dir = tmp_path / ".local/state/omarchy/notifications"
        state_dir.mkdir(parents=True)
        history = state_dir / "history.json"
        marker = tmp_path / "action_ran"

        history.write_text(json.dumps([{
            "key": "act1",
            "actions": [{"id": "reply", "label": "Reply", "argv": ["touch", str(marker)]}],
        }]))

        env = os.environ.copy()
        env["HOME"] = str(tmp_path)
        env["XDG_STATE_HOME"] = str(tmp_path / ".local/state")

        res = subprocess.run([sys.executable, str(MANAGE), "run-action", "--", "act1", "reply"], env=env, capture_output=True, text=True, check=True)
        assert "action-argv-launched" in res.stdout
        for _ in range(20):
            if marker.exists():
                break
            time.sleep(0.05)
        assert marker.exists()


if __name__ == "__main__":
    test_delete_keys_removes_history_and_live_entries()
    test_clear_removes_history_and_live_entries()
    test_clear_and_delete_keys_create_missing_user_state_and_respect_pins()
    test_set_focus_failure_does_not_enable_dnd()
    test_parallel_delete_keys_no_lost_updates()
    test_run_action_executes_actions_argv()
    print("ok")
