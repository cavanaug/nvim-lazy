#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
TMPDIR=/tmp/opencode nvim --headless -u NONE -l tests/herdr-navigation.lua
