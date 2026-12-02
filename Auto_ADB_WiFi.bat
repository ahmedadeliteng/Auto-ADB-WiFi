@echo off
setlocal enabledelayedexpansion
title Smart Universal ADB Wi-Fi Connector (Self-Healing Edition)
color 0B

set "SYS_ADB="
set "LOCAL_ADB=%~dp0adb.exe"
set "ADB_PATH="
set "CACHE_FILE=%~dp0last_phone_ip.txt"
set "LOG_FILE=%~dp0adb_wifi_log.txt"
set "TMP_OUT=%TEMP%\adb_wifi_tmp.txt"

echo ============================================================>>"%LOG_FILE%"
call :LOG "Session Started on PC: %COMPUTERNAME% (User: %USERNAME%)"

:: 1. Search for System ADB (excluding current script folder)
for /f "delims=" %%p in ('where adb.exe 2^>nul') do (
    if /i not "%%~dpp"=="%~dp0" (
        if not defined SYS_ADB set "SYS_ADB=%%p"
    )
)
if not defined SYS_ADB if exist "%LOCALAPPDATA%\Android\Sdk\platform-tools\adb.exe" (
    set "SYS_ADB=%LOCALAPPDATA%\Android\Sdk\platform-tools\adb.exe"
)

:: 2. Auto-heal missing DLLs next to Bundled ADB if System SDK is available
if exist "%LOCAL_ADB%" if defined SYS_ADB (
    for %%F in ("!SYS_ADB!") do set "SYS_DIR=%%~dpF"
    for %%D in (AdbWinApi.dll AdbWinUsbApi.dll) do (
        if not exist "%~dp0%%D" if exist "!SYS_DIR!%%D" (
            copy /y "!SYS_DIR!%%D" "%~dp0%%D" >nul
            echo [AUTO-HEAL] Copied missing %%D from System SDK!
            call :LOG "[AUTO-HEAL] Copied missing %%D from !SYS_DIR!"
        )
    )
)

:: 3. Compare versions safely using temp file
if defined SYS_ADB if exist "%LOCAL_ADB%" (
    set "SYS_VER="
    set "LOC_VER="
    "%SYS_ADB%" version > "%TMP_OUT%" 2>&1
    for /f "usebackq tokens=1,2" %%a in ("%TMP_OUT%") do (
        if "%%a"=="Version" set "SYS_VER=%%b"
    )
    "%LOCAL_ADB%" version > "%TMP_OUT%" 2>&1
    for /f "usebackq tokens=1,2" %%a in ("%TMP_OUT%") do (
        if "%%a"=="Version" set "LOC_VER=%%b"
    )

    echo [*] Found System ADB  : v!SYS_VER!
    echo [*] Found Bundled ADB : v!LOC_VER!
    call :LOG "System ADB (!SYS_ADB!) v!SYS_VER! | Bundled ADB v!LOC_VER!"

    for /f "tokens=1 delims=.-" %%m in ("!SYS_VER!") do set /a SYS_MAJOR=%%m
    for /f "tokens=1 delims=.-" %%m in ("!LOC_VER!") do set /a LOC_MAJOR=%%m

    if !LOC_MAJOR! GTR !SYS_MAJOR! (
        set "ADB_PATH=%LOCAL_ADB%"
    ) else if !LOC_MAJOR! EQU !SYS_MAJOR! (
        if "!LOC_VER!" GTR "!SYS_VER!" (
            set "ADB_PATH=%LOCAL_ADB%"
        ) else (
            set "ADB_PATH=!SYS_ADB!"
        )
    ) else (
        set "ADB_PATH=!SYS_ADB!"
    )
) else if defined SYS_ADB (
    set "ADB_PATH=!SYS_ADB!"
) else if exist "%LOCAL_ADB%" (
    set "ADB_PATH=%LOCAL_ADB%"
) else (
    set "ERR_CODE=ADB_NOT_FOUND"
    set "ERR_DESC=No adb.exe found on system or next to this script."
    goto :FAIL
)

:: 4. Verify required DLLs if Bundled ADB was selected
if /i "!ADB_PATH!"=="%LOCAL_ADB%" (
    if not exist "%~dp0AdbWinApi.dll" (
        set "ERR_CODE=MISSING_DLL"
        set "ERR_DESC=AdbWinApi.dll is missing next to adb.exe. Copy all 3 files from platform-tools."
        goto :FAIL
    )
    if not exist "%~dp0AdbWinUsbApi.dll" (
        set "ERR_CODE=MISSING_DLL"
        set "ERR_DESC=AdbWinUsbApi.dll is missing next to adb.exe. Copy all 3 files from platform-tools."
        goto :FAIL
    )
)

echo [+] Active ADB: !ADB_PATH!
call :LOG "Selected ADB: !ADB_PATH!"
echo.

:: 5. Ensure ADB Daemon is healthy
"%ADB_PATH%" start-server > "%TMP_OUT%" 2>&1
set "D_OUT="
for /f "usebackq delims=" %%d in ("%TMP_OUT%") do set "D_OUT=!D_OUT! %%d"
if defined D_OUT (
    if not "!D_OUT!"=="!D_OUT:fault=!" (
        echo [^!] ADB Daemon protocol fault detected. Auto-fixing...
        call :LOG "[WARN] Daemon fault detected (!D_OUT!). Restarting server..."
        "%ADB_PATH%" kill-server >nul 2>&1
        timeout /t 1 /nobreak >nul
        "%ADB_PATH%" start-server >nul 2>&1
    )
)

:: 6. Check if wireless device (:5555) is already connected
"%ADB_PATH%" devices > "%TMP_OUT%" 2>&1
set "ACTIVE_WIFI="
for /f "usebackq tokens=1,2" %%a in ("%TMP_OUT%") do (
    if "%%b"=="device" (
        set "DEV_ID=%%a"
        if not "!DEV_ID!"=="!DEV_ID::5555=!" set "ACTIVE_WIFI=!DEV_ID!"
    )
)
if defined ACTIVE_WIFI (
    echo [SUCCESS] Phone ^(!ACTIVE_WIFI!^) is already connected wirelessly!
    call :LOG "[SUCCESS] Already connected wirelessly: !ACTIVE_WIFI!"
    goto :END
)

:: 7. Try Cached IP first
set "TARGET_IP="
if exist "%CACHE_FILE%" (
    set /p TARGET_IP=<"%CACHE_FILE%"
    if defined TARGET_IP (
        echo [1/3] Trying cached IP ^(!TARGET_IP!:5555^)...
        call :LOG "Attempting cached IP: !TARGET_IP!:5555"
        "%ADB_PATH%" connect !TARGET_IP!:5555 > "%TMP_OUT%" 2>&1
        set "CONN_OUT="
        for /f "usebackq delims=" %%c in ("%TMP_OUT%") do set "CONN_OUT=!CONN_OUT! %%c"
        call :LOG "Cached connect result: !CONN_OUT!"
        if defined CONN_OUT if not "!CONN_OUT!"=="!CONN_OUT:connected to=!" (
            timeout /t 1 /nobreak >nul
            call :VERIFY_WIFI_ONLINE "!TARGET_IP!"
            if "!WIFI_OK!"=="1" (
                echo [SUCCESS] Connected wirelessly to !TARGET_IP!:5555!
                goto :END
            ) else (
                echo [^!] Cached connection went offline. Switching to USB recovery...
                "%ADB_PATH%" disconnect !TARGET_IP!:5555 >nul 2>&1
            )
        )
    )
)

:: 8. USB Setup with Smart State Detection & Auto-Retry Loop
echo [INFO] Wireless connection not active.
echo.
echo ========================================================================
echo  [FIRST-TIME / USB CHECKLIST] Before plugging in your phone:
echo   1. Enable "USB debugging" in Developer Options.
echo   2. Huawei / Honor: Enable "Allow ADB debugging in charge only mode".
echo   3. Xiaomi / Redmi: Enable "USB debugging (Security settings)".
echo   4. Unlock phone screen and tap "Allow" on the popup.
echo ========================================================================
echo.
echo [*] Waiting for USB cable connection...
call :LOG "Polling for USB device..."

set /a USB_TRIES=0
:POLL_USB
"%ADB_PATH%" devices > "%TMP_OUT%" 2>&1
set "USB_STATE="
for /f "usebackq tokens=1,2" %%a in ("%TMP_OUT%") do (
    set "ID=%%a"
    set "ST=%%b"
    if not "!ID!"=="List" if "!ID::5555=!"=="!ID!" (
        set "USB_STATE=!ST!"
    )
)

if "!USB_STATE!"=="device" goto :USB_READY

if "!USB_STATE!"=="unauthorized" (
    set /a USB_TRIES+=1
    color 0E
    echo [ACTION REQUIRED] Phone detected but UNAUTHORIZED! ^(Attempt !USB_TRIES!/5^)
    echo  -^> Look at your phone screen and tap "Allow USB debugging".
    call :LOG "[WARN] Device unauthorized (attempt !USB_TRIES!/5)"
    if !USB_TRIES! GEQ 5 (
        set "ERR_CODE=UNAUTHORIZED_DEVICE"
        set "ERR_DESC=Phone stayed unauthorized. You did not tap Allow on the phone screen."
        goto :FAIL
    )
    timeout /t 4 /nobreak >nul
    goto :POLL_USB
)

if "!USB_STATE!"=="offline" (
    set /a USB_TRIES+=1
    echo [^!] USB device detected as OFFLINE. Auto-healing ADB server... ^(Attempt !USB_TRIES!/3^)
    call :LOG "[WARN] USB device offline, restarting ADB daemon (attempt !USB_TRIES!/3)"
    "%ADB_PATH%" kill-server >nul 2>&1
    timeout /t 1 /nobreak >nul
    "%ADB_PATH%" start-server >nul 2>&1
    if !USB_TRIES! GEQ 3 (
        set "ERR_CODE=USB_DEVICE_OFFLINE"
        set "ERR_DESC=USB connection is stuck offline. Try another USB cable/port or switch USB mode to File Transfer."
        goto :FAIL
    )
    timeout /t 2 /nobreak >nul
    goto :POLL_USB
)

timeout /t 2 /nobreak >nul
goto :POLL_USB

:USB_READY
color 0B
"%ADB_PATH%" -d shell getprop ro.product.model > "%TMP_OUT%" 2>&1
set "MODEL="
for /f "usebackq delims=" %%m in ("%TMP_OUT%") do if not defined MODEL set "MODEL=%%m"
echo [+] Detected USB Device: !MODEL!
call :LOG "USB Device Ready: !MODEL!"

:: 9. Check if Phone Wi-Fi Radio is turned ON (and auto-enable if OFF)
call :CHECK_WIFI_RADIO
if "!WIFI_RADIO!"=="0" (
    color 0E
    echo [^!] ALERT: Wi-Fi is turned OFF on !MODEL!!
    echo [*] Attempting to turn Wi-Fi ON automatically...
    call :LOG "[WARN] Wi-Fi is turned OFF on !MODEL!. Executing 'svc wifi enable'..."
    "%ADB_PATH%" -d shell svc wifi enable >nul 2>&1
    timeout /t 4 /nobreak >nul
    color 0B
)

:: 10. Extract Wi-Fi IP (4 fallback methods + 3s retry if Wi-Fi is waking up)
set "TARGET_IP="
set /a IP_TRIES=0

:GET_IP_LOOP
set /a IP_TRIES+=1

:: Method 1: ip addr show wlan0
"%ADB_PATH%" -d shell ip addr show wlan0 > "%TMP_OUT%" 2>&1
for /f "usebackq tokens=1,2" %%a in ("%TMP_OUT%") do (
    if "%%a"=="inet" (
        for /f "tokens=1 delims=/" %%i in ("%%b") do if not defined TARGET_IP set "TARGET_IP=%%i"
    )
)

:: Method 2: Android DHCP property (reliable on Huawei / EMUI)
if not defined TARGET_IP (
    "%ADB_PATH%" -d shell getprop dhcp.wlan0.ipaddress > "%TMP_OUT%" 2>&1
    for /f "usebackq tokens=1" %%i in ("%TMP_OUT%") do (
        if not "%%i"=="" if not defined TARGET_IP set "TARGET_IP=%%i"
    )
)

:: Method 3: ip route
if not defined TARGET_IP (
    "%ADB_PATH%" -d shell ip route > "%TMP_OUT%" 2>&1
    for /f "usebackq tokens=1-9" %%a in ("%TMP_OUT%") do (
        if "%%h"=="src" if not defined TARGET_IP set "TARGET_IP=%%i"
    )
)

:: Method 4: Any non-loopback IPv4 interface
if not defined TARGET_IP (
    "%ADB_PATH%" -d shell ip -f inet addr > "%TMP_OUT%" 2>&1
    for /f "usebackq tokens=1,2" %%a in ("%TMP_OUT%") do (
        if "%%a"=="inet" (
            for /f "tokens=1 delims=/" %%i in ("%%b") do (
                if not "%%i"=="127.0.0.1" if not defined TARGET_IP set "TARGET_IP=%%i"
            )
        )
    )
)

:: Validate that TARGET_IP is an actual IPv4 address (contains a dot)
if defined TARGET_IP (
    if "!TARGET_IP!"=="!TARGET_IP:.=!" set "TARGET_IP="
)

if not defined TARGET_IP if !IP_TRIES! LSS 2 (
    echo [*] Waiting 3 seconds for phone Wi-Fi to connect and obtain an IP...
    timeout /t 3 /nobreak >nul
    goto :GET_IP_LOOP
)

:: Diagnose exact Wi-Fi failure if IP is still missing
if not defined TARGET_IP (
    call :LOG "[ERROR] Failed to get IP. Dumping ip addr:"
    "%ADB_PATH%" -d shell ip addr >>"%LOG_FILE%" 2>&1
    call :CHECK_WIFI_RADIO
    if "!WIFI_RADIO!"=="0" (
        set "ERR_CODE=WIFI_TURNED_OFF"
        set "ERR_DESC=Wi-Fi is turned OFF on !MODEL!. Please turn ON Wi-Fi on your phone and run again."
    ) else (
        set "ERR_CODE=WIFI_NOT_CONNECTED"
        set "ERR_DESC=Wi-Fi is ON on !MODEL!, but it is NOT connected to any router. Connect to the same Wi-Fi network as this PC."
    )
    goto :FAIL
)

echo !TARGET_IP!>"%CACHE_FILE%"
echo [+] Phone Wi-Fi IP: !TARGET_IP!
call :LOG "Phone IP: !TARGET_IP!"

:: 11. Enable TCP/IP and connect with Auto-Recovery
set /a WIFI_TRIES=0
:RETRY_WIFI_SETUP
set /a WIFI_TRIES+=1
echo [2/3] Enabling wireless port 5555...
"%ADB_PATH%" -d tcpip 5555 > "%TMP_OUT%" 2>&1
type "%TMP_OUT%"
type "%TMP_OUT%" >> "%LOG_FILE%"
timeout /t 2 /nobreak >nul

echo [3/3] Connecting wirelessly to !TARGET_IP!:5555...
"%ADB_PATH%" connect !TARGET_IP!:5555 > "%TMP_OUT%" 2>&1
type "%TMP_OUT%"
type "%TMP_OUT%" >> "%LOG_FILE%"
set "CONN_OUT="
for /f "usebackq delims=" %%c in ("%TMP_OUT%") do set "CONN_OUT=!CONN_OUT! %%c"

if defined CONN_OUT if not "!CONN_OUT!"=="!CONN_OUT:10061=!" (
    set "ERR_CODE=NETWORK_UNREACHABLE"
    set "ERR_DESC=Target refused connection (10061). Make sure PC and Phone are on the SAME Wi-Fi network."
    goto :FAIL
)

timeout /t 1 /nobreak >nul
call :VERIFY_WIFI_ONLINE "!TARGET_IP!"
if "!WIFI_OK!"=="0" (
    if !WIFI_TRIES! LSS 2 (
        echo [^!] Wireless state showed offline. Auto-recovering and retrying...
        call :LOG "[WARN] Wi-Fi went offline after connect. Running auto-recovery..."
        "%ADB_PATH%" disconnect !TARGET_IP!:5555 >nul 2>&1
        "%ADB_PATH%" kill-server >nul 2>&1
        timeout /t 1 /nobreak >nul
        goto :RETRY_WIFI_SETUP
    ) else (
        set "ERR_CODE=WIFI_PORT_BLOCKED"
        set "ERR_DESC=Phone keeps going offline over Wi-Fi. On Huawei/Honor, enable 'Allow ADB debugging in charge only mode' in Developer Options."
        goto :FAIL
    )
)

echo.
echo [DONE] !MODEL! is connected over Wi-Fi. Unplug the USB cable now!

:END
echo.
"%ADB_PATH%" devices -l
"%ADB_PATH%" devices -l >>"%LOG_FILE%" 2>&1
call :LOG "Session Finished Successfully."
if exist "%TMP_OUT%" del /f /q "%TMP_OUT%" >nul 2>&1
pause
exit /b 0

:: ================= HELPER FUNCTIONS =================

:CHECK_WIFI_RADIO
set "WIFI_RADIO=1"
"%ADB_PATH%" -d shell settings get global wifi_on > "%TMP_OUT%" 2>&1
for /f "usebackq tokens=1" %%w in ("%TMP_OUT%") do (
    if "%%w"=="0" set "WIFI_RADIO=0"
)
if "!WIFI_RADIO!"=="1" (
    "%ADB_PATH%" -d shell dumpsys wifi > "%TMP_OUT%" 2>&1
    findstr /C:"Wi-Fi is disabled" "%TMP_OUT%" >nul 2>&1
    if !errorlevel!==0 set "WIFI_RADIO=0"
)
goto :eof

:VERIFY_WIFI_ONLINE
set "WIFI_OK=0"
set "CHK_IP=%~1"
"%ADB_PATH%" devices > "%TMP_OUT%" 2>&1
for /f "usebackq tokens=1,2" %%a in ("%TMP_OUT%") do (
    if "%%a"=="!CHK_IP!:5555" if "%%b"=="device" set "WIFI_OK=1"
)
goto :eof

:FAIL
color 0C
echo.
echo ========================================================================
echo  [ERROR_TYPE: !ERR_CODE!]
echo  [DETAILS]    !ERR_DESC!
echo  [LOG FILE]   Check adb_wifi_log.txt for full technical details.
echo ========================================================================
call :LOG "[FATAL] ERROR_TYPE=!ERR_CODE! | DETAILS=!ERR_DESC!"
if exist "%TMP_OUT%" del /f /q "%TMP_OUT%" >nul 2>&1
pause
exit /b 1

:LOG
set "MSG=%~1"
echo [%DATE% %TIME%] !MSG!>>"%LOG_FILE%"
goto :eof