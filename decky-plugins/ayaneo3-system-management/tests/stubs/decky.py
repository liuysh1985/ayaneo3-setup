"""Test-only runtime stub of the `decky` module the real loader injects.

Decky ships this module to plugins at runtime
(decky-loader: backend/decky_loader/plugin/imports/decky.py); it is nothing
but environment constants, a logger, and file-migration helpers. This stub
mirrors the surface of ../../decky.pyi so `main.py` imports and runs on the
dev machine without Decky. Never package this into the plugin zip.
"""

__version__ = 'stub-1.0.0'

import logging
import os
import shutil
import sys
from typing import Any

HOME: str = os.getenv('HOME', '')
USER: str = os.getenv('USER', '')
DECKY_VERSION: str = os.getenv('DECKY_VERSION', '')
DECKY_USER: str = os.getenv('DECKY_USER', '')
DECKY_USER_HOME: str = os.getenv('DECKY_USER_HOME', '')
DECKY_HOME: str = os.getenv('DECKY_HOME', '')
DECKY_PLUGIN_SETTINGS_DIR: str = os.getenv('DECKY_PLUGIN_SETTINGS_DIR', '')
DECKY_PLUGIN_RUNTIME_DIR: str = os.getenv('DECKY_PLUGIN_RUNTIME_DIR', '')
DECKY_PLUGIN_LOG_DIR: str = os.getenv('DECKY_PLUGIN_LOG_DIR', '')
DECKY_PLUGIN_DIR: str = os.getenv('DECKY_PLUGIN_DIR', '')
DECKY_PLUGIN_NAME: str = os.getenv('DECKY_PLUGIN_NAME', 'stub')
DECKY_PLUGIN_VERSION: str = os.getenv('DECKY_PLUGIN_VERSION', '0.0.0')
DECKY_PLUGIN_AUTHOR: str = os.getenv('DECKY_PLUGIN_AUTHOR', 'stub')
DECKY_PLUGIN_LOG: str = os.getenv('DECKY_PLUGIN_LOG', '')


def migrate_any(target_dir: str, *files_or_directories: str) -> dict:
    """Move each path (or directory contents) under `target_dir`, like the real helper."""
    moves = {}
    for src in files_or_directories:
        if os.path.isdir(src):
            for entry in os.listdir(src):
                old = os.path.join(src, entry)
                new = os.path.join(target_dir, entry)
                if os.path.exists(new):
                    continue
                os.makedirs(target_dir, exist_ok=True)
                shutil.move(old, new)
                moves[old] = new
        elif os.path.exists(src):
            new = os.path.join(target_dir, os.path.basename(src))
            if not os.path.exists(new):
                os.makedirs(target_dir, exist_ok=True)
                shutil.move(src, new)
                moves[src] = new
    return moves


def migrate_settings(*files_or_directories: str) -> dict:
    return migrate_any(DECKY_PLUGIN_SETTINGS_DIR, *files_or_directories)


def migrate_runtime(*files_or_directories: str) -> dict:
    return migrate_any(DECKY_PLUGIN_RUNTIME_DIR, *files_or_directories)


def migrate_logs(*files_or_directories: str) -> dict:
    return migrate_any(DECKY_PLUGIN_LOG_DIR, *files_or_directories)


# The real logger writes to DECKY_PLUGIN_LOG; tests just want to see (or capture) output.
logger = logging.getLogger(DECKY_PLUGIN_NAME or 'decky-stub')
if not logger.handlers:
    _handler = logging.StreamHandler(sys.stderr)
    _handler.setFormatter(logging.Formatter('[%(name)s] %(levelname)s: %(message)s'))
    logger.addHandler(_handler)
logger.setLevel(logging.INFO)


async def emit(event: str, *args: Any) -> None:
    """No-op: there is no frontend attached in tests."""
