# Install VHSify on Windows with one command, from PowerShell:
#
#   irm https://evilchuck666.github.io/VHSify/install.ps1 | iex
#
# Downloads the latest release's Windows package, checks it against SHA256SUMS.txt and
# installs vhsify.ps1 in %LOCALAPPDATA%\Programs\VHSify. It adds:
#   - a vhsify command (bin\vhsify.cmd, on your user PATH) that runs the script
#     without changing PowerShell's execution policy;
#   - VHSify shortcuts in the Start menu and on the desktop, which open PowerShell,
#     ask for a video (drag it onto the window) and stay open afterwards. A video
#     dropped on the desktop shortcut is processed straight away.
# VHSify needs FFmpeg and SoX; this tells you how to install them if they are missing.
# Run it again to update. Works in Windows PowerShell 5.1 and PowerShell 7.
# GNU/Linux and macOS use install.sh instead.
#
# This file must stay ASCII: Windows PowerShell decodes downloaded scripts without
# knowing their encoding.

function Install-VHSify {
    # Errors end this function with a message; 'exit' would close the console that
    # ran 'irm ... | iex'.
    $ErrorActionPreference = 'Stop'
    # The progress bar makes Invoke-WebRequest many times slower in PowerShell 5.1.
    $ProgressPreference = 'SilentlyContinue'
    [Net.ServicePointManager]::SecurityProtocol =
        [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12

    $repo = 'Evilchuck666/VHSify'
    $download = "https://github.com/$repo/releases/latest/download"
    $raw = "https://raw.githubusercontent.com/$repo"
    $package = 'VHSify-windows.zip'
    $installDir = Join-Path $env:LOCALAPPDATA 'Programs\VHSify'
    $binDir = Join-Path $installDir 'bin'
    $script = Join-Path $installDir 'vhsify.ps1'
    $icon = Join-Path $installDir 'vhsify.ico'

    $work = Join-Path ([IO.Path]::GetTempPath()) ('vhsify-' + [Guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $work | Out-Null
    try {
        Write-Host "==> Downloading $package"
        $zip = Join-Path $work $package
        $sums = Join-Path $work 'SHA256SUMS.txt'
        Invoke-WebRequest -UseBasicParsing -Uri "$download/$package" -OutFile $zip
        Invoke-WebRequest -UseBasicParsing -Uri "$download/SHA256SUMS.txt" -OutFile $sums

        $expected = $null
        foreach ($line in Get-Content $sums) {
            $fields = $line -split '\s+'
            if ($fields.Count -ge 2 -and $fields[1] -eq $package) { $expected = $fields[0] }
        }
        if (-not $expected) { throw "SHA256SUMS.txt has no checksum for $package." }
        $actual = (Get-FileHash -Algorithm SHA256 -Path $zip).Hash
        if ($actual -ne $expected) { throw "Checksum mismatch for $package; try again." }

        $extracted = Join-Path $work 'extracted'
        Expand-Archive -Path $zip -DestinationPath $extracted
        $packageDir = Join-Path $extracted 'VHSify-windows'
        $newScript = Join-Path $packageDir 'vhsify.ps1'
        if (-not (Test-Path $newScript)) { throw "$package does not contain vhsify.ps1." }

        # The version the script declares, for the messages and the icon's tag.
        $version = $null
        $match = Select-String -Path $newScript -Pattern '^\$script:VhsifyVersion = "([^"]+)"' |
            Select-Object -First 1
        if ($match) { $version = $match.Matches[0].Groups[1].Value }

        Write-Host "==> Installing $script"
        New-Item -ItemType Directory -Force -Path $installDir, $binDir | Out-Null
        foreach ($name in @('vhsify.ps1', 'README.md', 'TECHNICAL_GUIDE.md', 'LICENSE')) {
            # Packages before 1.1.1 have no TECHNICAL_GUIDE.md.
            $file = Join-Path $packageDir $name
            if (Test-Path $file) { Copy-Item -Path $file -Destination $installDir -Force }
        }
        Unblock-File -Path $script

        # PowerShell 7 if it is installed, as the README recommends; otherwise the
        # Windows PowerShell that every Windows has.
        $pwsh = Get-Command pwsh.exe -ErrorAction SilentlyContinue
        if ($pwsh) {
            $shellExe = $pwsh.Source
        } else {
            $shellExe = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
        }

        # bin holds only vhsify.cmd: with vhsify.ps1 on PATH, PowerShell would pick the
        # .ps1 for 'vhsify' and refuse it under the default execution policy.
        $cmd = Join-Path $binDir 'vhsify.cmd'
        $cmdLines = @(
            '@echo off',
            'rem Runs VHSify without changing PowerShell''s execution policy.',
            'setlocal',
            'set "VHSIFY_SHELL=powershell.exe"',
            'where pwsh.exe >nul 2>nul && set "VHSIFY_SHELL=pwsh.exe"',
            '"%VHSIFY_SHELL%" -NoProfile -ExecutionPolicy Bypass -File "%~dp0..\vhsify.ps1" %*',
            'exit /b %ERRORLEVEL%'
        )
        [IO.File]::WriteAllLines($cmd, $cmdLines, [Text.Encoding]::ASCII)

        $userPath = [Environment]::GetEnvironmentVariable('Path', 'User')
        $entries = @()
        if ($userPath) { $entries = $userPath -split ';' | Where-Object { $_ } }
        if ($entries -notcontains $binDir) {
            [Environment]::SetEnvironmentVariable('Path', (($entries + $binDir) -join ';'), 'User')
            Write-Host "==> Added $binDir to your PATH"
        }
        if (($env:Path -split ';') -notcontains $binDir) { $env:Path = "$env:Path;$binDir" }

        # The icon from packaging/icons at the release's tag, or from main when that tag
        # predates it.
        $iconLocation = "$shellExe,0"
        $sources = @()
        if ($version) { $sources += "$raw/v$version/packaging/icons/vhsify.ico" }
        $sources += "$raw/main/packaging/icons/vhsify.ico"
        foreach ($source in $sources) {
            try {
                Invoke-WebRequest -UseBasicParsing -Uri $source -OutFile $icon
                $iconLocation = "$icon,0"
                break
            } catch {
                Write-Verbose "Could not download $source : $_"
            }
        }
        if ($iconLocation -ne "$icon,0") {
            Write-Warning "Could not download VHSify's icon; the shortcuts will use PowerShell's."
        }

        $shell = New-Object -ComObject WScript.Shell
        $shortcuts = @(
            (Join-Path ([Environment]::GetFolderPath('Programs')) 'VHSify.lnk'),
            (Join-Path ([Environment]::GetFolderPath('Desktop')) 'VHSify.lnk')
        )
        foreach ($path in $shortcuts) {
            $shortcut = $shell.CreateShortcut($path)
            $shortcut.TargetPath = $shellExe
            $shortcut.Arguments = "-NoExit -NoProfile -ExecutionPolicy Bypass -File `"$script`""
            $shortcut.WorkingDirectory = [Environment]::GetFolderPath('MyVideos')
            $shortcut.IconLocation = $iconLocation
            $shortcut.Description = 'Give a video a worn-out VHS look with FFmpeg and SoX'
            $shortcut.Save()
        }
    } finally {
        Remove-Item -Recurse -Force -Path $work -ErrorAction SilentlyContinue
    }

    $missing = @('ffmpeg', 'ffprobe', 'sox') |
        Where-Object { -not (Get-Command $_ -ErrorAction SilentlyContinue) }
    if ($missing) {
        Write-Warning "VHSify needs FFmpeg and SoX, and these are missing: $($missing -join ', ')"
        Write-Warning 'Install them with: winget install Gyan.FFmpeg ChrisBagwell.SoX'
        Write-Warning 'Then open a new PowerShell window, so that it sees them.'
    }

    if ($version) { Write-Host "==> Installed VHSify $version." } else { Write-Host '==> Installed VHSify.' }
    Write-Host '==> Open VHSify from the Start menu or the desktop (or drop a video on the desktop'
    Write-Host '    shortcut), or run vhsify in a new terminal.'
    Write-Host '==> To uninstall, delete these and remove the bin folder from your user PATH:'
    Write-Host "      $installDir"
    foreach ($path in $shortcuts) { Write-Host "      $path" }
}

try {
    Install-VHSify
} catch {
    Write-Host "error: $($_.Exception.Message)" -ForegroundColor Red
}
