import asyncio
import os
import platform

import decky


class Plugin:
    # A normal method. It can be called from the TypeScript side using @decky/api.
    # Keep the return shape in sync with `BackendStatus` in src/index.tsx.
    async def get_status(self) -> dict:
        return {
            "hostname": platform.node(),
            "kernel": platform.release(),
            "user": os.environ.get("USER") or os.environ.get("LOGNAME") or "unknown",
            "root": os.geteuid() == 0,
        }

    # Asyncio-compatible long-running code, executed in a task when the plugin is loaded
    async def _main(self):
        self.loop = asyncio.get_event_loop()
        decky.logger.info("system-management loaded (root=%s)", os.geteuid() == 0)

    # Function called first during the unload process, utilize this to handle your plugin being stopped, but not
    # completely removed
    async def _unload(self):
        decky.logger.info("system-management unloading")

    # Function called after `_unload` during uninstall, utilize this to clean up processes and other remnants of your
    # plugin that may remain on the system
    async def _uninstall(self):
        decky.logger.info("system-management uninstalling")

    # Migrations that should be performed before entering `_main()`.
    async def _migration(self):
        decky.logger.info("system-management migrating")
