@echo off
chcp 65001 >nul
setlocal
echo ============================================================
echo   CustomMapLabels - Sync In-Game Mod Map Drafts & Rebuild
echo ============================================================
python "%~dp0sync_mod_drafts.py" %*
set "ERR=%ERRORLEVEL%"
echo.
if not "%ERR%"=="0" (
    echo [FAILED] Sync exited with code %ERR%.
) else (
    echo [DONE] Ready for in-game reload or Steam Workshop upload!
)
pause
exit /b %ERR%
