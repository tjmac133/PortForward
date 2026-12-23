@echo off
chcp 65001 >nul
setlocal

set "DIR=%~dp0"
set "CSC=C:\Windows\Microsoft.NET\Framework64\v4.0.30319\csc.exe"
set "SRC=%DIR%src\PortForwardManager.cs"
set "OUT=%DIR%PortForwardManager.exe"

if not exist "%CSC%" (
    echo [ERROR] 未找到 .NET Framework 4.x 编译器: %CSC%
    echo 请下载安装 .NET Framework 4.8: https://dotnet.microsoft.com/download/dotnet-framework/net48
    pause
    exit /b 1
)

"%CSC%" /nologo /target:winexe /optimize+ /utf8output /out:"%OUT%" ^
  /reference:System.dll ^
  /reference:System.Drawing.dll ^
  /reference:System.Windows.Forms.dll ^
  /reference:System.Web.Extensions.dll ^
  "%SRC%"

if errorlevel 1 (
    echo [ERROR] 编译失败。
    exit /b 1
)

echo [OK] 编译成功: %OUT%
