param(
    [switch]$FixGradleCache,
    [switch]$CleanMetadata,
    [switch]$CheckAvd
)

$ErrorActionPreference = "Stop"
$RepoRoot = Split-Path -Parent $PSScriptRoot
$AndroidDir = Join-Path $RepoRoot "android"
$Failures = New-Object System.Collections.Generic.List[string]

Write-Host "[1/5] Checking .env..."
$EnvPath = Join-Path $RepoRoot ".env"
if (-not (Test-Path $EnvPath)) {
    Set-Content -Path $EnvPath -Value "API_BASE_URL=http://10.0.2.2:8080/api`n" -NoNewline
    Write-Host "  Created missing .env with API_BASE_URL=http://10.0.2.2:8080/api"
} else {
    Write-Host "  OK: .env present"
}

Write-Host "[2/5] Checking AGP 9 + Built-in Kotlin + JVM 17 alignment..."
$SettingsPath = Join-Path $AndroidDir "settings.gradle.kts"
$AppGradlePath = Join-Path $AndroidDir "app\build.gradle.kts"
$PropsPath = Join-Path $AndroidDir "gradle.properties"

$SettingsText = Get-Content $SettingsPath -Raw
$AppGradleText = Get-Content $AppGradlePath -Raw
$PropsText = Get-Content $PropsPath -Raw

$UsesAgp9 = $SettingsText -match 'com\.android\.application"\)\s+version\s+"9\.'
if ($UsesAgp9) {
    if ($PropsText -notmatch '(?m)^android\.builtInKotlin=true\s*$' -or $PropsText -match '(?m)^android\.builtInKotlin=false\s*$') {
        $Failures.Add("AGP 9.x requires explicit 'android.builtInKotlin=true' and NO 'android.builtInKotlin=false' in android/gradle.properties.")
    }
    if ($SettingsText -match 'org\.jetbrains\.kotlin\.android' -or $AppGradleText -match 'org\.jetbrains\.kotlin\.android') {
        $Failures.Add("AGP 9.x with builtInKotlin=true must not apply org.jetbrains.kotlin.android in settings.gradle.kts or app/build.gradle.kts.")
    }
    if ($AppGradleText -match 'VERSION_17' -and $AppGradleText -notmatch 'JVM_17') {
        $Failures.Add("app/build.gradle.kts uses JavaVersion.VERSION_17 without kotlin { compilerOptions { jvmTarget.set(JvmTarget.JVM_17) } }, which fails under JDK 21.")
    }
}
if ($Failures.Count -eq 0) {
    Write-Host "  OK: Gradle/AGP/Kotlin config consistent (AGP9=$UsesAgp9)"
}

Write-Host "[3/5] Scanning Gradle cache for corrupt .jar and .aar archives..."
$GradleModulesDir = Join-Path $env:USERPROFILE ".gradle\caches\modules-2\files-2.1"
if (Test-Path $GradleModulesDir) {
    $ActionFlag = if ($FixGradleCache) { "1" } else { "0" }
    $ScanScript = @"
import os, shutil, sys, zipfile
root = sys.argv[1]
do_fix = sys.argv[2] == '1'
bad = []
for dp, _, fs in os.walk(root):
    for f in fs:
        if f.endswith(('.jar', '.aar')):
            p = os.path.join(dp, f)
            if not zipfile.is_zipfile(p):
                bad.append(p)
print(f'CORRUPT_COUNT={len(bad)}')
for p in bad:
    print(f'CORRUPT={p}')
    if do_fix:
        shutil.rmtree(os.path.dirname(os.path.dirname(p)), ignore_errors=True)
"@
    $ScanOutput = python -c $ScanScript $GradleModulesDir $ActionFlag
    $ScanOutput | ForEach-Object { Write-Host "  $_" }
    $CorruptLine = $ScanOutput | Where-Object { $_ -like "CORRUPT_COUNT=*" } | Select-Object -First 1
    if ($CorruptLine -and $CorruptLine -ne "CORRUPT_COUNT=0" -and -not $FixGradleCache) {
        $Failures.Add("Found corrupt .jar/.aar in Gradle cache. Re-run with -FixGradleCache to purge them in one pass.")
    }
} else {
    Write-Host "  SKIP: Gradle modules cache not created yet"
}

if ($CleanMetadata) {
    Write-Host "[3b] Cleaning Gradle metadata-* cache..."
    & (Join-Path $AndroidDir "gradlew.bat") --stop 2>$null | Out-Null
    Get-ChildItem (Join-Path $env:USERPROFILE ".gradle\caches\modules-2") -Directory -Filter "metadata-*" -ErrorAction SilentlyContinue |
        Remove-Item -Recurse -Force -ErrorAction SilentlyContinue
    Write-Host "  OK: Cleared metadata-* directories"
}

Write-Host "[4/5] Checking Android SDK CLI (android.exe)..."
$AndroidCli = Join-Path $env:ANDROID_HOME "cmdline-tools\latest\bin\android.exe"
if (Test-Path $AndroidCli) {
    Write-Host "  OK: $AndroidCli (always use 'android.exe sdk install' instead of sdkmanager.bat on Windows)"
} else {
    $Failures.Add("Missing $AndroidCli. Avoid sdkmanager.bat on Windows because it splits semicolon package names.")
}

if ($CheckAvd) {
    Write-Host "[5/5] Checking connected ADB devices..."
    adb devices
} else {
    Write-Host "[5/5] Skipping ADB check (pass -CheckAvd to include)."
}

if ($Failures.Count -gt 0) {
    Write-Host "`nPREFLIGHT FAILED:" -ForegroundColor Red
    foreach ($f in $Failures) {
        Write-Host " - $f" -ForegroundColor Red
    }
    exit 1
}

Write-Host "`nPREFLIGHT PASSED." -ForegroundColor Green
