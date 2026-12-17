@echo off
chcp 65001 >nul
setlocal
echo ============================================================
echo   CustomMapLabels - Auto-Watch In-Game Mod Map Drafts
echo   Keep this window open while labeling maps in PZ!
echo ============================================================
python "%~dp0sync_mod_drafts.py" --watch %*
pause
