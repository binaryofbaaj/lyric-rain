# lyric-rain installer for Windows 10 and 11. In PowerShell:
#   irm https://raw.githubusercontent.com/binaryofbaaj/lyric-rain/main/install.ps1 | iex
# It downloads the latest release into %LOCALAPPDATA%\Programs\lyric-rain and adds it to your PATH.
& {
    $ErrorActionPreference = 'Stop'
    $ProgressPreference = 'SilentlyContinue'
    $app = 'lyric-rain'
    $repo = if ($env:LYRIC_RAIN_REPO) { $env:LYRIC_RAIN_REPO } else { "binaryofbaaj/$app" }
    $dest = Join-Path $env:LOCALAPPDATA "Programs\$app"
    function Say($text) { Write-Host "$app " -ForegroundColor Magenta -NoNewline; Write-Host $text }

    $tmp = Join-Path ([IO.Path]::GetTempPath()) ([Guid]::NewGuid())
    New-Item -ItemType Directory $tmp | Out-Null
    try {
        [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
        Invoke-WebRequest "https://github.com/$repo/releases/latest/download/$app-windows-x64.zip" -OutFile "$tmp\$app.zip" -UseBasicParsing
        Expand-Archive "$tmp\$app.zip" $tmp -Force
        if (-not (Test-Path "$tmp\$app\bin\$app.exe")) { throw "The download didn't contain $app.exe." }
        if (Test-Path $dest) { Remove-Item -Recurse -Force $dest }
        New-Item -ItemType Directory -Force (Split-Path $dest) | Out-Null
        Move-Item "$tmp\$app" $dest
    } finally {
        Remove-Item -Recurse -Force $tmp -ErrorAction SilentlyContinue
    }
    Say "Installed to $dest"

    $bin = Join-Path $dest 'bin'
    $userPath = [Environment]::GetEnvironmentVariable('Path', 'User')
    if (-not $userPath) { $userPath = '' }
    if (($userPath -split ';') -notcontains $bin) {
        [Environment]::SetEnvironmentVariable('Path', (($userPath.TrimEnd(';') + ";$bin").TrimStart(';')), 'User')
        $env:Path = "$env:Path;$bin"
        Say "Added it to your PATH. Open a new terminal, then run: $app"
    } else {
        Say "Run: $app"
    }
}
