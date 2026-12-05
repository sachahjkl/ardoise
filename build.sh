#!/usr/bin/env bash
# Shortcut: ./build.sh [debug|release] is ardoisetool build.
# Every other step: ./build/ardoisetool <command> (help lists them).
cd "$(dirname "$0")" && mkdir -p build && formula build --emit-obj --collection trame=ext/gui_toolkit/src --collection vendor=ext/gui_toolkit/vendor tools/ardoisetool -o build/ardoisetool.o && cc -no-pie build/ardoisetool.o -lm -ldl -lpthread -o build/ardoisetool && rm -f build/ardoisetool.o && exec ./build/ardoisetool build "$@"
