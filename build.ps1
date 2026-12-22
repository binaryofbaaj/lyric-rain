# Builds lyric-rain.exe on Windows. Needs Swift for Windows: https://www.swift.org/install/windows/
#   .\build.ps1            -> .build\lyric-rain.exe
#   .\build.ps1 -Package   -> dist\lyric-rain-windows-x64.zip (the program plus the Swift runtime it needs)
param([switch]$Package)
$ErrorActionPreference = 'Stop'
$app = 'lyric-rain'
Set-Location $PSScriptRoot

New-Item -ItemType Directory -Force .build | Out-Null
$sources = (Get-ChildItem Sources\*.swift).FullName
swiftc -O -parse-as-library -swift-version 5 -module-cache-path .build\module-cache @sources -o ".build\$app.exe"
if ($LASTEXITCODE -ne 0) { throw "Build failed." }
Write-Host "Built .build\$app.exe"
if (-not $Package) { exit 0 }

$bin = "dist\$app\bin"
Remove-Item -Recurse -Force dist -ErrorAction SilentlyContinue
New-Item -ItemType Directory -Force $bin | Out-Null
Copy-Item ".build\$app.exe" $bin

# The Swift runtime DLLs, so the program runs on PCs without Swift installed.
$core = where.exe swiftCore.dll 2>$null | Select-Object -First 1
if (-not $core) { throw "Couldn't find the Swift runtime (swiftCore.dll) on PATH." }
Get-ChildItem (Split-Path $core) -Filter *.dll |
    Where-Object { $_.Name -notmatch 'XCTest|Testing|lldb|sourcekit|IndexStore|libclang|Demangle|RemoteMirror' } |
    ForEach-Object { Copy-Item $_.FullName $bin }
# The Visual C++ runtime too, for PCs that have never installed it.
foreach ($dll in 'vcruntime140.dll', 'vcruntime140_1.dll', 'msvcp140.dll') {
    $path = Join-Path "$env:SystemRoot\System32" $dll
    if (Test-Path $path) { Copy-Item $path $bin }
}
Compress-Archive -Path "dist\$app" -DestinationPath "dist\$app-windows-x64.zip" -Force
Write-Host "Packaged dist\$app-windows-x64.zip"
