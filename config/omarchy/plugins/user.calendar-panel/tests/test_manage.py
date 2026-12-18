#!/usr/bin/env python3
import importlib.util
import json
import os
import tempfile
import unittest

MODULE_PATH = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", "manage.py"))
spec = importlib.util.spec_from_file_location("calendar_manage", MODULE_PATH)
manage = importlib.util.module_from_spec(spec)
spec.loader.exec_module(manage)


class TestCalendarManage(unittest.TestCase):
    def test_add_toggle_reschedule_delete_and_clear_tasks(self):
        with tempfile.TemporaryDirectory() as tmpdir:
            tasks_path = os.path.join(tmpdir, "tasks.json")
            manage.cmd_add_task("2026-12-07", "Overdue report", "09:30", "high", tasks_path)
            manage.cmd_add_task("2026-12-08", "Ship panel update", "", "normal", tasks_path)

            tasks = manage._load_tasks(tasks_path)
            self.assertEqual(len(tasks), 2)
            self.assertEqual(tasks[0]["title"], "Overdue report")
            self.assertEqual(tasks[0]["priority"], "high")
            self.assertEqual(tasks[0]["time"], "09:30")
            self.assertFalse(tasks[0]["done"])

            # Toggle first task done
            manage.cmd_toggle_task(tasks[0]["id"], tasks_path)
            tasks = manage._load_tasks(tasks_path)
            self.assertTrue(tasks[0]["done"])

            # Reschedule second task to another date
            manage.cmd_set_task_date(tasks[1]["id"], "2026-12-10", tasks_path)
            tasks = manage._load_tasks(tasks_path)
            self.assertEqual(tasks[1]["dueDate"], "2026-12-10")

            # Clear done tasks removes only the completed one
            manage.cmd_clear_done_tasks(tasks_path)
            tasks = manage._load_tasks(tasks_path)
            self.assertEqual(len(tasks), 1)
            self.assertEqual(tasks[0]["title"], "Ship panel update")

            # Delete remaining task
            manage.cmd_delete_task(tasks[0]["id"], tasks_path)
            tasks = manage._load_tasks(tasks_path)
            self.assertEqual(len(tasks), 0)

    def test_add_and_delete_event(self):
        with tempfile.TemporaryDirectory() as tmpdir:
            ics_path = os.path.join(tmpdir, "events.ics")
            manage.cmd_add_event("2026-11-26", "Team Demo", "14:00", "15:30", ics_path)
            manage.cmd_add_event("2026-11-27", "All Day Offsite", "", "", ics_path)

            with open(ics_path, "r", encoding="utf-8") as f:
                content = f.read()

            self.assertIn("SUMMARY:Team Demo", content)
            self.assertIn("DTSTART:20261126T140000", content)
            self.assertIn("DTEND:20261126T153000", content)
            self.assertIn("DTSTART;VALUE=DATE:20261127", content)
            self.assertIn("DTEND;VALUE=DATE:20261128", content)

            # Extract first UID and delete it
            uid = None
            for line in content.splitlines():
                if line.startswith("UID:"):
                    uid = line[4:].strip()
                    break
            self.assertIsNotNone(uid)

            manage.cmd_delete_event(uid, ics_path)
            with open(ics_path, "r", encoding="utf-8") as f:
                after = f.read()
            self.assertNotIn("Team Demo", after)
            self.assertIn("All Day Offsite", after)

if __name__ == "__main__":
    unittest.main()
