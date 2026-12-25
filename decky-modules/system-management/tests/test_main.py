"""Backend tests for main.py, runnable on the dev machine without Decky.

Run from the plugin root:  python3 -m unittest discover -s tests -v

The `decky` module is only injected by the real plugin loader, so we put the
runtime stub in tests/stubs on sys.path before importing `main`.
"""

import asyncio
import os
import sys
import unittest

TESTS_DIR = os.path.dirname(os.path.abspath(__file__))
PLUGIN_ROOT = os.path.dirname(TESTS_DIR)
# stub first: shadows nothing on purpose, `decky` does not exist off-device
sys.path.insert(0, os.path.join(TESTS_DIR, "stubs"))
sys.path.insert(0, PLUGIN_ROOT)
# vendored backend deps, when pinned (mirrors the loader appending py_modules to sys.path)
sys.path.insert(0, os.path.join(PLUGIN_ROOT, "py_modules"))

import main  # noqa: E402


class TestPluginStatus(unittest.IsolatedAsyncioTestCase):
    async def test_get_status_shape(self):
        plugin = main.Plugin()
        status = await plugin.get_status()
        self.assertEqual(
            set(status), {"hostname", "kernel", "user", "root"},
            "get_status() must keep its contract with BackendStatus in src/index.tsx",
        )
        for key in ("hostname", "kernel"):
            self.assertIsInstance(status[key], str)
            self.assertTrue(status[key], f"{key} should be a non-empty string")
        self.assertIsInstance(status["root"], bool)

    async def test_user_reflects_env(self):
        old = os.environ.get("USER")
        old_logname = os.environ.get("LOGNAME")
        os.environ["USER"] = "tester"
        try:
            status = await main.Plugin().get_status()
            self.assertEqual(status["user"], "tester")
        finally:
            if old is None:
                del os.environ["USER"]
            else:
                os.environ["USER"] = old
            if old_logname is not None:
                os.environ["LOGNAME"] = old_logname

    async def test_user_falls_back_to_logname(self):
        old = os.environ.pop("USER", None)
        old_logname = os.environ.get("LOGNAME")
        os.environ["LOGNAME"] = "logname-tester"
        try:
            status = await main.Plugin().get_status()
            self.assertEqual(status["user"], "logname-tester")
        finally:
            if old is not None:
                os.environ["USER"] = old
            if old_logname is None:
                del os.environ["LOGNAME"]
            else:
                os.environ["LOGNAME"] = old_logname

    async def test_root_flag_matches_effective_uid(self):
        status = await main.Plugin().get_status()
        self.assertEqual(status["root"], os.geteuid() == 0)


class TestPluginLifecycle(unittest.IsolatedAsyncioTestCase):
    async def test_main_unload_roundtrip(self):
        plugin = main.Plugin()
        await plugin._migration()
        await plugin._main()
        self.assertIsInstance(plugin.loop, asyncio.AbstractEventLoop)
        await plugin._unload()


if __name__ == "__main__":
    unittest.main()
