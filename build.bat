@echo off
rem Shortcut: build.bat [release] is ardoisetool build.
rem Every other step: odin run tools/ardoisetool -collection:gt=ext/gui_toolkit/src -out:build/ardoisetool -- <command> (help lists them).
cd /d "%~dp0"
if not exist build mkdir build
odin run tools/ardoisetool -collection:gt=ext/gui_toolkit/src -out:build/ardoisetool -keep-executable -- build %*
