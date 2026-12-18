#!/usr/bin/env python3
"""Compatibility entry point for the native Sidekick icon generator."""

import subprocess
from pathlib import Path

if __name__ == "__main__":
    root = Path(__file__).resolve().parents[1]
    subprocess.run(["swift", "Scripts/generate-icon.swift"], cwd=root, check=True)
