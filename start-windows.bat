@echo off
chcp 65001 >nul 2>&1
setlocal enabledelayedexpansion

echo ====================================
echo   SuperBizAgent - Start All Services
echo ====================================
echo.

REM Check Python
echo [1/4] Checking Python...
.venv\Scripts\python.exe --version >nul 2>&1
if errorlevel 1 (
    echo [ERROR] Virtual env not found. Run: python -m venv .venv
    echo         Then: .venv\Scripts\pip install -e .
    pause
    exit /b 1
)
echo [OK] Python venv ready
echo.

REM Start Milvus via Docker
echo [2/4] Starting Milvus (Docker)...
docker ps --format "{{.Names}}" 2>nul | findstr "milvus-standalone" >nul 2>&1
if not errorlevel 1 (
    echo [OK] Milvus already running
) else (
    docker compose -f vector-database.yml up -d
    if errorlevel 1 (
        echo [ERROR] Docker failed. Is Docker Desktop running?
        pause
        exit /b 1
    )
    echo Waiting 10s for Milvus to start...
    timeout /t 10 /nobreak >nul
    echo [OK] Milvus started
)
echo.

REM Start MCP Servers
echo [3/4] Starting MCP servers...
start "CLS-MCP" /min .venv\Scripts\python.exe mcp_servers/cls_server.py
start "Monitor-MCP" /min .venv\Scripts\python.exe mcp_servers/monitor_server.py
timeout /t 2 /nobreak >nul
echo [OK] MCP servers launched
echo.

REM Start FastAPI
echo [4/4] Starting FastAPI...
start "SuperBizAgent-API" .venv\Scripts\python.exe -m uvicorn app.main:app --host 0.0.0.0 --port 9900
echo Waiting 10s for API to start...
timeout /t 10 /nobreak >nul
echo.

REM Verify and upload docs
echo Verifying API health...
curl -s http://localhost:9900/api/health >nul 2>&1
if errorlevel 1 (
    echo [WARN] API may still be starting, check http://localhost:9900/docs
) else (
    echo [OK] API is running
    echo.
    echo Uploading AIOps docs to vector store...
    for %%f in (aiops-docs\*.md) do (
        echo   Uploading: %%~nxf
        curl -s -X POST http://localhost:9900/api/upload -F "file=@%%f" >nul 2>&1
    )
    echo [OK] Docs uploaded
)

echo.
echo ====================================
echo   All services started!
echo ====================================
echo   Web UI : http://localhost:9900
echo   API doc: http://localhost:9900/docs
echo.
echo   Stop: .\stop-windows.bat
echo ====================================
pause
