@echo off
chcp 65001 >nul
"%USERPROFILE%\AppData\Local\mise\installs\node\24\node.exe" "%~dp0kook-patcher.cjs" restore
pause
