#!/usr/bin/env pwsh
<#
  build.ps1 — 编译 bin/sidekey.jar 与 bin/doer.jar

  依赖（任选其一安装方式）：
    * JDK 8 或更新         提供 javac / jar / java
    * Android build-tools  提供 lib/d8.jar
    * android.jar          任意 platform（>= 26 即可）

  用法：
    pwsh -File build.ps1 -AndroidJar C:\sdk\platforms\android-34\android.jar `
                         -D8Jar C:\sdk\build-tools\34.0.0\lib\d8.jar

  也可以用环境变量代替参数：
    $env:ANDROID_JAR = "C:\sdk\platforms\android-34\android.jar"
    $env:D8_JAR      = "C:\sdk\build-tools\34.0.0\lib\d8.jar"
    pwsh -File build.ps1
#>
param(
    [string]$AndroidJar = $env:ANDROID_JAR,
    [string]$D8Jar      = $env:D8_JAR,
    [string]$OutDir     = "bin"
)

$ErrorActionPreference = "Stop"

if (-not $AndroidJar) { throw "缺少 android.jar：用 -AndroidJar 指定，或设置 `$env:ANDROID_JAR" }
if (-not $D8Jar)      { throw "缺少 d8.jar：用 -D8Jar 指定，或设置 `$env:D8_JAR" }
if (-not (Test-Path $AndroidJar)) { throw "android.jar 不存在：$AndroidJar" }
if (-not (Test-Path $D8Jar))      { throw "d8.jar 不存在：$D8Jar" }

foreach ($tool in "javac", "jar", "java") {
    if (-not (Get-Command $tool -ErrorAction SilentlyContinue)) {
        throw "找不到 $tool，请把 JDK 的 bin 目录加到 PATH"
    }
}

$root = $PSScriptRoot
Push-Location $root
try {
    New-Item -ItemType Directory -Path $OutDir -Force | Out-Null

    function Build-One {
        param([string]$SrcDir, [string]$OutJar)

        if (-not (Test-Path $SrcDir)) { throw "源码目录不存在：$SrcDir" }

        $tmp = Join-Path ([IO.Path]::GetTempPath()) ("sidekey_" + [guid]::NewGuid().ToString("N").Substring(0, 8))
        $classes = Join-Path $tmp "classes"
        New-Item -ItemType Directory -Path $classes -Force | Out-Null

        try {
            Write-Host "== javac $SrcDir ==" -ForegroundColor Cyan
            $files = Get-ChildItem $SrcDir -Filter *.java -Recurse | ForEach-Object { $_.FullName }
            if (-not $files) { throw "$SrcDir 下没有 .java" }

            # -source/-target 8 比 --release 8 兼容更老的 JDK（8 本身不支持 --release）
            & javac -source 8 -target 8 -nowarn -cp $AndroidJar -d $classes $files
            if ($LASTEXITCODE -ne 0) { throw "javac 失败：$SrcDir" }

            $clsJar = Join-Path $tmp "classes.jar"
            & jar cf $clsJar -C $classes .
            if ($LASTEXITCODE -ne 0) { throw "jar 打包失败：$SrcDir" }

            Write-Host "== d8 -> $OutJar ==" -ForegroundColor Cyan
            if (Test-Path $OutJar) { Remove-Item $OutJar -Force }

            # 注意：d8 不接受裸目录，必须先 jar 成包；d8.bat 在 PowerShell 里也认不出，
            # 直接用 java -cp d8.jar com.android.tools.r8.D8 最稳
            & java -cp $D8Jar com.android.tools.r8.D8 --lib $AndroidJar --min-api 26 --output $OutJar $clsJar
            if ($LASTEXITCODE -ne 0) { throw "d8 失败：$SrcDir" }

            Write-Host ("   {0}  ({1} bytes)" -f $OutJar, (Get-Item $OutJar).Length) -ForegroundColor Green
        }
        finally {
            Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    Build-One -SrcDir "src\sidekey" -OutJar (Join-Path $OutDir "sidekey.jar")
    Build-One -SrcDir "src\doer"    -OutJar (Join-Path $OutDir "doer.jar")

    Write-Host ""
    Write-Host "编译完成。把整个目录打成 zip 即可安装：" -ForegroundColor Yellow
    Write-Host "  Compress-Archive -Path * -DestinationPath ..\sidekey.zip -Force"
}
finally {
    Pop-Location
}
