#!/usr/bin/env bash
# Shortcut: ./build.sh [release] is ardoisetool build.
# Every other step: odin run tools/ardoisetool -collection:gt=ext/gui_toolkit/src -out:build/ardoisetool -- <command> (help lists them).
cd "$(dirname "$0")" && mkdir -p build && exec odin run tools/ardoisetool -collection:gt=ext/gui_toolkit/src -out:build/ardoisetool -keep-executable -- build "$@"
