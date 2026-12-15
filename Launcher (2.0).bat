<# :
@echo off
chcp 65001 >nul
title Mini Launcher Minecraft + Fabric

set "ROOT=%~dp0"
if "%ROOT:~-1%"=="\" set "ROOT=%ROOT:~0,-1%"
set "MC_DATA=%ROOT%\data"
if not exist "%MC_DATA%" mkdir "%MC_DATA%"

powershell -NoProfile -ExecutionPolicy Bypass -Command "Invoke-Expression ([System.IO.File]::ReadAllText('%~f0'))"
exit
#>

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8

$rootDir = $env:ROOT
$dataDir = $env:MC_DATA
$libDir = Join-Path $dataDir 'libraries'
$assetsDir = Join-Path $dataDir 'assets'
$javaDir = Join-Path $dataDir 'java'
$sharedDir = Join-Path $dataDir 'shared'
$configFile = Join-Path $dataDir 'config.json'

New-Item -ItemType Directory -Force -Path $libDir, (Join-Path $assetsDir 'indexes'), (Join-Path $assetsDir 'objects'), $javaDir, $sharedDir | Out-Null

$proto = 'https://'
$hostMojang = @('piston-meta', 'mojang', 'com') -join '.'
$hostFabricMeta = @('meta', 'fabricmc', 'net') -join '.'
$hostFabricMaven = @('maven', 'fabricmc', 'net') -join '.'
$hostResources = @('resources', 'download', 'minecraft', 'net') -join '.'
$hostAdoptium = @('api', 'adoptium', 'net') -join '.'
$hostMsLogin = @('login', 'microsoftonline', 'com') -join '.'
$hostMsLink = @('microsoft', 'com') -join '.'
$hostXblAuth = @('user', 'auth', 'xboxlive', 'com') -join '.'
$hostXstsAuth = @('xsts', 'auth', 'xboxlive', 'com') -join '.'
$hostMcServices = @('api', 'minecraftservices', 'com') -join '.'

$msClientId = '00000000402b5328'

# Globalna lista aktywnych procesów gier
if (-not $global:ActiveMinecraftProcesses) {
    $global:ActiveMinecraftProcesses = [System.Collections.Generic.List[PSCustomObject]]::New()
}

function Show-ProgressBar {
    param([string]$Label, [int]$Current, [int]$Total)
    if ($Total -le 0) { $Total = 1 }
    $pct = [math]::Floor(($Current / $Total) * 100)
    if ($pct -gt 100) { $pct = 100 }
    $barWidth = 25
    $filled = [math]::Floor(($pct / 100) * $barWidth)
    $bar = ('█' * $filled) + ('░' * ($barWidth - $filled))
    Write-Host -NoNewline ("`r  $Label [$bar] $pct% ($Current/$Total)   ") -ForegroundColor Cyan
    if ($Current -ge $Total) { Write-Host '' }
}

function Download-FileWithProgress {
    param([string]$Url, [string]$OutFile, [string]$Label)
    $req = [System.Net.HttpWebRequest]::Create($Url)
    $req.UserAgent = 'MiniLauncher/3.0'
    $resp = $req.GetResponse()
    $totalBytes = $resp.ContentLength
    $inStream = $resp.GetResponseStream()
    $outStream = [System.IO.File]::Create($OutFile)
    try {
        $buffer = New-Object byte[] 65536
        $downloaded = 0
        $lastPct = -1
        while (($read = $inStream.Read($buffer, 0, $buffer.Length)) -gt 0) {
            $outStream.Write($buffer, 0, $read)
            $downloaded += $read
            if ($totalBytes -gt 0) {
                $pct = [math]::Floor(($downloaded / $totalBytes) * 100)
                if ($pct -ne $lastPct) {
                    $mbDone = [math]::Round($downloaded / 1MB, 1)
                    $mbTotal = [math]::Round($totalBytes / 1MB, 1)
                    $barWidth = 25
                    $filled = [math]::Floor(($pct / 100) * $barWidth)
                    $bar = ('█' * $filled) + ('░' * ($barWidth - $filled))
                    Write-Host -NoNewline ("`r  $Label [$bar] $pct% ($mbDone / $mbTotal MB)   ") -ForegroundColor Cyan
                    $lastPct = $pct
                }
            }
        }
        Write-Host ''
    } finally {
        $outStream.Close()
        $inStream.Close()
        $resp.Close()
    }
}

function Test-FileSha1 {
    param([string]$Path, [string]$ExpectedHash)
    if (-not (Test-Path $Path)) { return $false }
    if ((Get-Item $Path).Length -eq 0) { return $false }
    if ([string]::IsNullOrWhiteSpace($ExpectedHash)) { return $true }
    $actual = (Get-FileHash -Path $Path -Algorithm SHA1).Hash.ToLower()
    return ($actual -eq $ExpectedHash.ToLower())
}

function Get-LauncherConfig {
    $default = [PSCustomObject]@{
        nick = 'Gracz'
        ram = '4G'
        jvmPreset = 'Standard'
        debugConsole = $false
        syncSharedFiles = $true
        accountType = 'offline'
        msRefreshToken = ''
        mcAccessToken = ''
        mcUuid = ''
        mcName = ''
    }
    if (Test-Path $configFile) {
        try {
            $loaded = Get-Content $configFile -Raw | ConvertFrom-Json
            foreach ($prop in $default.PSObject.Properties) {
                if (-not ($loaded.PSObject.Properties.Name -contains $prop.Name)) {
                    $loaded | Add-Member -NotePropertyName $prop.Name -NotePropertyValue $prop.Value
                }
            }
            return $loaded
        } catch {}
    }
    return $default
}

function Save-LauncherConfig($cfg) {
    $cfg | ConvertTo-Json -Depth 5 | Set-Content -Path $configFile -Encoding UTF8
}

function Complete-MicrosoftAuthChain {
    param([string]$msAccessToken, [string]$msRefreshToken)
    $xblBody = @{
        Properties = @{ AuthMethod = 'RPS'; SiteName = $hostXblAuth; RpsTicket = "d=$msAccessToken" }
        RelyingParty = "$proto$hostXblAuth/"; TokenType = 'JWT'
    } | ConvertTo-Json -Depth 4
    $xblResp = Invoke-RestMethod -Uri "$proto$hostXblAuth/user/authenticate" -Method Post -Body $xblBody -ContentType 'application/json'
    $xblToken = $xblResp.Token
    $uhs = $xblResp.DisplayClaims.xui[0].uhs

    $xstsBody = @{
        Properties = @{ SandboxId = 'RETAIL'; UserTokens = @($xblToken) }
        RelyingParty = "rp://$hostMcServices/"; TokenType = 'JWT'
    } | ConvertTo-Json -Depth 4
    $xstsResp = Invoke-RestMethod -Uri "$proto$hostXstsAuth/xsts/authorize" -Method Post -Body $xstsBody -ContentType 'application/json'
    $xstsToken = $xstsResp.Token

    $mcAuthBody = @{ identityToken = "XBL3.0 x=$uhs;$xstsToken" } | ConvertTo-Json
    $mcAuthResp = Invoke-RestMethod -Uri "$proto$hostMcServices/authentication/login_with_xbox" -Method Post -Body $mcAuthBody -ContentType 'application/json'
    $mcToken = $mcAuthResp.access_token

    $headers = @{ Authorization = "Bearer $mcToken" }
    $profile = Invoke-RestMethod -Uri "$proto$hostMcServices/minecraft/profile" -Method Get -Headers $headers

    if (-not $profile.id) { throw 'To konto Microsoft nie posiada zakupionej gry Minecraft Java Edition!' }

    $cfg = Get-LauncherConfig
    $cfg.accountType = 'microsoft'
    $cfg.msRefreshToken = $msRefreshToken
    $cfg.mcAccessToken = $mcToken
    $cfg.mcUuid = $profile.id
    $cfg.mcName = $profile.name
    $cfg.nick = $profile.name
    Save-LauncherConfig $cfg
    return $cfg
}

function Login-MicrosoftAccount {
    Clear-Host
    Write-Host '=== LOGOWANIE KONTEM MICROSOFT ===' -ForegroundColor Cyan
    try {
        $deviceUrl = "$proto$hostMsLogin/consumers/oauth2/v2.0/devicecode"
        $body = @{ client_id = $msClientId; scope = 'XboxLive.signin offline_access' }
        $dcResp = Invoke-RestMethod -Uri $deviceUrl -Method Post -Body $body

        Write-Host "`n1. Otworz w przegladarce: $proto$hostMsLink/link" -ForegroundColor Yellow
        Write-Host "2. Wpisz kod: $($dcResp.user_code)" -ForegroundColor Green
        try { Set-Clipboard -Value $dcResp.user_code -ErrorAction SilentlyContinue; Start-Process "$proto$hostMsLink/link" } catch {}

        $tokenUrl = "$proto$hostMsLogin/consumers/oauth2/v2.0/token"
        $interval = if ($dcResp.interval) { [int]$dcResp.interval } else { 5 }
        $timeout = (Get-Date).AddSeconds([int]$dcResp.expires_in)

        while ((Get-Date) -lt $timeout) {
            Start-Sleep -Seconds $interval
            try {
                $tBody = @{ grant_type = 'urn:ietf:params:oauth:grant-type:device_code'; client_id = $msClientId; device_code = $dcResp.device_code }
                $tResp = Invoke-RestMethod -Uri $tokenUrl -Method Post -Body $tBody
                if ($tResp.access_token) {
                    $cfg = Complete-MicrosoftAuthChain -msAccessToken $tResp.access_token -msRefreshToken $tResp.refresh_token
                    Write-Host "`nZalogowano jako: $($cfg.mcName)" -ForegroundColor Green
                    Read-Host 'Nacisnij ENTER'
                    return
                }
            } catch {
                if ($_.ErrorDetails.Message -match 'authorization_pending') { continue }
                elseif ($_.ErrorDetails.Message -match 'slow_down') { $interval += 5; continue }
                else { throw $_ }
            }
        }
        throw 'Czas minął.'
    } catch {
        Write-Host "`nBlad: $_" -ForegroundColor Red
        Read-Host 'Nacisnij ENTER'
    }
}

function Refresh-MicrosoftSession {
    param($cfg)
    if ($cfg.accountType -ne 'microsoft' -or [string]::IsNullOrWhiteSpace($cfg.msRefreshToken)) { return $cfg }
    try {
        $tokenUrl = "$proto$hostMsLogin/consumers/oauth2/v2.0/token"
        $tBody = @{ client_id = $msClientId; grant_type = 'refresh_token'; refresh_token = $cfg.msRefreshToken; scope = 'XboxLive.signin offline_access' }
        $tResp = Invoke-RestMethod -Uri $tokenUrl -Method Post -Body $tBody
        return (Complete-MicrosoftAuthChain -msAccessToken $tResp.access_token -msRefreshToken $tResp.refresh_token)
    } catch { return $cfg }
}

function Install-LocalJavaVersion {
    param([int]$MajorVersion = 25)
    $targetJavaDir = Join-Path $javaDir "$MajorVersion"
    if (Test-Path $targetJavaDir) { Remove-Item -Path $targetJavaDir -Recurse -Force -ErrorAction SilentlyContinue }
    New-Item -ItemType Directory -Force -Path $targetJavaDir | Out-Null
    $javaZip = Join-Path $dataDir "java${MajorVersion}_temp.zip"
    Download-FileWithProgress -Url "$proto$hostAdoptium/v3/binary/latest/$MajorVersion/ga/windows/x64/jre/hotspot/normal/eclipse" -OutFile $javaZip -Label "Java $MajorVersion JRE"
    Expand-Archive -Path $javaZip -DestinationPath $targetJavaDir -Force
    Remove-Item -Path $javaZip -Force -ErrorAction SilentlyContinue
}

function Get-JavaExecutable {
    param([int]$RequiredMajor = 25, [bool]$UseConsole = $false)
    $exeName = if ($UseConsole) { 'java.exe' } else { 'javaw.exe' }
    $adoptiumVer = switch ($RequiredMajor) { { $_ -le 8 } { 8 } { $_ -le 17 } { 17 } default { 25 } }
    $verJavaDir = Join-Path $javaDir "$adoptiumVer"
    $localJava = Get-ChildItem -Path $verJavaDir -Filter $exeName -Recurse -ErrorAction SilentlyContinue | Select-Object -First 1
    if (-not $localJava) {
        Install-LocalJavaVersion -MajorVersion $adoptiumVer
        $localJava = Get-ChildItem -Path $verJavaDir -Filter $exeName -Recurse -ErrorAction SilentlyContinue | Select-Object -First 1
    }
    if ($localJava) { return $localJava.FullName }
    return $exeName
}

function Sync-SharedInstanceFiles {
    param([string]$VerDir, [string]$Direction = 'ToInstance')
    foreach ($file in @('servers.dat', 'options.txt')) {
        $sharedPath = Join-Path $sharedDir $file
        $instPath = Join-Path $VerDir $file
        if ($Direction -eq 'ToInstance' -and (Test-Path $sharedPath)) {
            Copy-Item -Path $sharedPath -Destination $instPath -Force -ErrorAction SilentlyContinue
        } elseif ($Direction -eq 'FromInstance' -and (Test-Path $instPath)) {
            Copy-Item -Path $instPath -Destination $sharedPath -Force -ErrorAction SilentlyContinue
        }
    }
}

function Start-MinecraftInstance {
    param([string]$ver, [string]$loaderType = 'fabric', $cfg)

    Clear-Host
    $verDir = Join-Path $dataDir $ver
    $nativesDir = Join-Path $verDir 'natives'
    $modsDir = Join-Path $verDir 'mods'
    New-Item -ItemType Directory -Force -Path $verDir, $nativesDir, $modsDir | Out-Null

    if ($cfg.accountType -eq 'microsoft') { $cfg = Refresh-MicrosoftSession -cfg $cfg }

    Write-Host "Przygotowywanie wersji: $ver [$($loaderType.ToUpper())]..." -ForegroundColor Cyan
    $manifest = Invoke-RestMethod -Uri "$proto$hostMojang/mc/game/version_manifest_v2.json"
    $vEntry = $manifest.versions | Where-Object { $_.id -eq $ver }
    if (-not $vEntry) { throw "Nie znaleziono wersji: $ver" }
    $vJson = Invoke-RestMethod -Uri $vEntry.url

    $reqJavaMajor = if ($vJson.javaVersion.majorVersion) { [int]$vJson.javaVersion.majorVersion } else { 25 }

    $clientJar = Join-Path $verDir ($ver + '.jar')
    if (-not (Test-FileSha1 -Path $clientJar -ExpectedHash $vJson.downloads.client.sha1)) {
        Download-FileWithProgress -Url $vJson.downloads.client.url -OutFile $clientJar -Label 'Pobieranie klienta gry'
    }

    $cpList = @($clientJar)
    $validLibs = @()
    foreach ($lib in $vJson.libraries) {
        $allow = $true
        if ($lib.rules) {
            $allow = $false
            foreach ($r in $lib.rules) { if (-not $r.os -or $r.os.name -eq 'windows') { $allow = ($r.action -eq 'allow') } }
        }
        if ($allow -and $lib.downloads.artifact) { $validLibs += $lib.downloads.artifact }
    }

    $libIdx = 0
    foreach ($art in $validLibs) {
        $libIdx++
        $dest = Join-Path $libDir ($art.path -replace '/', '\')
        if (-not (Test-FileSha1 -Path $dest -ExpectedHash $art.sha1)) {
            New-Item -ItemType Directory -Force -Path (Split-Path $dest) | Out-Null
            Invoke-WebRequest -Uri $art.url -OutFile $dest
        }
        $cpList += $dest
        if ($art.path -match 'natives-windows') { tar -xf $dest -C $nativesDir 2>$null }
        Show-ProgressBar -Label 'Biblioteki MC' -Current $libIdx -Total $validLibs.Count
    }

    $mainClass = $vJson.mainClass
    if ($loaderType -eq 'fabric') {
        $fabricLoaders = Invoke-RestMethod -Uri "$proto$hostFabricMeta/v2/versions/loader/$ver"
        if (-not $fabricLoaders -or $fabricLoaders.Count -eq 0) { throw "Brak Fabric dla $ver" }
        $loaderVer = $fabricLoaders[0].loader.version
        $fabricProfile = Invoke-RestMethod -Uri "$proto$hostFabricMeta/v2/versions/loader/$ver/$loaderVer/profile/json"
        $mainClass = $fabricProfile.mainClass

        $fIdx = 0
        foreach ($flib in $fabricProfile.libraries) {
            $fIdx++
            $parts = $flib.name -split ':'
            $relPath = "$($parts[0] -replace '\.', '/')/$($parts[1])/$($parts[2])/$($parts[1])-$($parts[2]).jar"
            $dest = Join-Path $libDir ($relPath -replace '/', '\')
            if (-not (Test-Path $dest) -or (Get-Item $dest).Length -eq 0) {
                New-Item -ItemType Directory -Force -Path (Split-Path $dest) | Out-Null
                $baseUrl = if ($flib.url) { $flib.url.TrimEnd('/') } else { "$proto$hostFabricMaven" }
                Invoke-WebRequest -Uri "$baseUrl/$relPath" -OutFile $dest
            }
            $cpList += $dest
            Show-ProgressBar -Label 'Fabric Loader' -Current $fIdx -Total $fabricProfile.libraries.Count
        }
    }

    # Zasoby
    $idxJson = Get-Content (Join-Path $assetsDir ('indexes\' + $vJson.assetIndex.id + '.json')) -Raw -ErrorAction SilentlyContinue | ConvertFrom-Json
    if (-not $idxJson) {
        $idxFile = Join-Path $assetsDir ('indexes\' + $vJson.assetIndex.id + '.json')
        New-Item -ItemType Directory -Force -Path (Split-Path $idxFile) | Out-Null
        Invoke-WebRequest -Uri $vJson.assetIndex.url -OutFile $idxFile
        $idxJson = Get-Content $idxFile -Raw | ConvertFrom-Json
    }

    $missingAssets = @()
    foreach ($prop in $idxJson.objects.PSObject.Properties) {
        $hash = $prop.Value.hash
        $sub = $hash.Substring(0, 2)
        $objFile = Join-Path $assetsDir ('objects\' + $sub + '\' + $hash)
        if (-not (Test-FileSha1 -Path $objFile -ExpectedHash $hash)) {
            $missingAssets += [PSCustomObject]@{ Url = "$proto$hostResources/$sub/$hash"; Dest = $objFile }
        }
    }

    if ($missingAssets.Count -gt 0) {
        Write-Host "Pobieranie zasobow ($($missingAssets.Count))..." -ForegroundColor Cyan
        $pool = [runspacefactory]::CreateRunspacePool(1, 8); $pool.Open()
        $jobs = @()
        $sb = { param($u, $d) $dir = [System.IO.Path]::GetDirectoryName($d); if (-not [System.IO.Directory]::Exists($dir)) { [System.IO.Directory]::CreateDirectory($d) | Out-Null }; $wc = New-Object System.Net.WebClient; $wc.DownloadFile($u, $d); $wc.Dispose() }
        foreach ($item in $missingAssets) {
            $ps = [powershell]::Create().AddScript($sb).AddArgument($item.Url).AddArgument($item.Dest)
            $ps.RunspacePool = $pool
            $jobs += [PSCustomObject]@{ Pipe = $ps; Handle = $ps.BeginInvoke() }
        }
        while (($jobs | Where-Object { $_.Handle.IsCompleted }).Count -lt $jobs.Count) { Start-Sleep -Milliseconds 200 }
        foreach ($j in $jobs) { $j.Pipe.EndInvoke($j.Handle); $j.Pipe.Dispose() }
        $pool.Close(); $pool.Dispose()
    }

    $javaExe = Get-JavaExecutable -RequiredMajor $reqJavaMajor -UseConsole $cfg.debugConsole
    $jvmArgs = @("-Xmx$($cfg.ram)")

    if ($cfg.accountType -eq 'microsoft' -and -not [string]::IsNullOrWhiteSpace($cfg.mcAccessToken)) {
        $playNick = $cfg.mcName; $playUuid = $cfg.mcUuid; $playToken = $cfg.mcAccessToken; $userType = 'msa'
    } else {
        $playNick = $cfg.nick; $playUuid = [guid]::NewGuid().ToString('N'); $playToken = '0'; $userType = 'legacy'
    }

    if ($cfg.syncSharedFiles) { Sync-SharedInstanceFiles -VerDir $verDir -Direction 'ToInstance' }

    $cp = $cpList -join ';'
    $argsList = $jvmArgs + @(
        "-Djava.library.path=$nativesDir", '-cp', $cp, $mainClass,
        '--username', $playNick, '--version', $ver, '--gameDir', $verDir,
        '--assetsDir', $assetsDir, '--assetIndex', $vJson.assetIndex.id,
        '--uuid', $playUuid, '--accessToken', $playToken, '--userType', $userType
    )

    Write-Host "Uruchamianie $ver..." -ForegroundColor Green
    $proc = Start-Process -FilePath $javaExe -ArgumentList $argsList -WorkingDirectory $verDir -PassThru

    # Rejestracja aktywnego procesu
    $global:ActiveMinecraftProcesses.Add([PSCustomObject]@{
        Id = $proc.Id
        Version = "$ver ($loaderType)"
        Process = $proc
    })

    if ($cfg.syncSharedFiles) { Sync-SharedInstanceFiles -VerDir $verDir -Direction 'FromInstance' }
}

function Show-Menu {
    param([string]$Title, [string[]]$Options, [string]$Subtitle = '')
    $selected = 0
    [Console]::CursorVisible = $false
    try {
        while ($true) {
            Clear-Host
            Write-Host '==========================================================' -ForegroundColor Cyan
            Write-Host "  $Title" -ForegroundColor White
            Write-Host '==========================================================' -ForegroundColor Cyan
            if ($Subtitle) { Write-Host "  $Subtitle" -ForegroundColor DarkGray; Write-Host '' }

            # Wyświetlanie tabeli uruchomionych procesów w menu głównym
            if ($Title -like '*MENU GŁÓWNE*') {
                # Czyszczenie martwych procesów z listy
                for ($i = $global:ActiveMinecraftProcesses.Count - 1; $i -ge 0; $i--) {
                    if ($global:ActiveMinecraftProcesses[$i].Process.HasExited) {
                        $global:ActiveMinecraftProcesses.RemoveAt($i)
                    }
                }

                if ($global:ActiveMinecraftProcesses.Count -gt 0) {
                    Write-Host '  AKTYWNE INSTANCJE GRY:' -ForegroundColor Yellow
                    Write-Host '  WER. / SILNIK       | PID   | STAN' -ForegroundColor DarkGray
                    Write-Host '  --------------------------------------------------------' -ForegroundColor DarkGray
                    foreach ($inst in $global:ActiveMinecraftProcesses) {
                        Write-Host "  $($inst.Version.PadRight(18)) | $($inst.Id.ToString().PadRight(5)) | Uruchomiona" -ForegroundColor Green
                    }
                    Write-Host '----------------------------------------------------------' -ForegroundColor Cyan
                }
            }

            for ($i = 0; $i -lt $Options.Count; $i++) {
                if ($i -eq $selected) { Write-Host "  > $($Options[$i])" -ForegroundColor Green }
                else { Write-Host "    $($Options[$i])" -ForegroundColor Gray }
            }
            Write-Host '==========================================================' -ForegroundColor Cyan

            $key = [Console]::ReadKey($true)
            switch ($key.Key) {
                'UpArrow' { $selected--; if ($selected -lt 0) { $selected = $Options.Count - 1 } }
                'DownArrow' { $selected++; if ($selected -ge $Options.Count) { $selected = 0 } }
                'Enter' { return $selected }
                'Escape' { return -1 }
            }
        }
    } finally { [Console]::CursorVisible = $true }
}

function Select-MinecraftVersion {
    param([string]$MenuTitle = 'WYBIERZ WERSJE MINECRAFTA')
    $popular = @('1.21.4', '1.21.1', '1.20.4', '1.20.1', '1.18.2', '1.16.5', '1.12.2', '[Wpisz własną wersję]', '< Powrót')
    $c = Show-Menu -Title $MenuTitle -Options $popular
    if ($c -eq -1 -or $c -eq ($popular.Count - 1)) { return $null }
    if ($c -eq ($popular.Count - 2)) {
        Clear-Host
        return (Read-Host 'Podaj wersję (np. 1.21.3)').Trim()
    }
    return $popular[$c]
}

function Get-InstalledVersions {
    $exc = @('libraries', 'assets', 'java', 'shared')
    $dirs = Get-ChildItem -Path $dataDir -Directory -ErrorAction SilentlyContinue | Where-Object { $exc -notcontains $_.Name }
    return @($dirs | Select-Object -ExpandProperty Name)
}

# Moduł przeciągania plików .jar modów
function Install-ModByDragAndDrop {
    $installed = Get-InstalledVersions
    if ($installed.Count -eq 0) {
        Clear-Host; Write-Host 'Brak zainstalowanych wersji w data.' -ForegroundColor Yellow; Read-Host 'ENTER'; return
    }
    $vIdx = Show-Menu -Title 'DODAJ MODA - WYBIERZ WERSJĘ' -Options ($installed + @('< Powrót'))
    if ($vIdx -lt 0 -or $vIdx -ge $installed.Count) { return }
    $ver = $installed[$vIdx]
    $modsDir = Join-Path (Join-Path $dataDir $ver) 'mods'
    New-Item -ItemType Directory -Force -Path $modsDir | Out-Null

    Clear-Host
    Write-Host "=== DODAWANIE MODÓW DO WERSJI $ver ===" -ForegroundColor Cyan
    Write-Host "Przeciągnij plik .jar moda (lub fabric-api.jar) do tego okna i naciśnij ENTER." -ForegroundColor Yellow
    Write-Host "Naciśnij ESC, aby wrócić." -ForegroundColor DarkGray
    Write-Host ''

    while ($true) {
        Write-Host -NoNewline "Ścieżka pliku .jar > " -ForegroundColor Green
        $inputPath = Read-Host
        if ([string]::IsNullOrWhiteSpace($inputPath)) { continue }
        
        # Czyszczenie cudzysłowów po przeciągnięciu pliku do konsoli
        $cleanPath = $inputPath.Trim().Trim('"').Trim("'")

        if ($cleanPath -eq 'esc' -or $cleanPath -eq 'ESC') { break }

        if (Test-Path $cleanPath) {
            $item = Get-Item $cleanPath
            if ($item.Extension -eq '.jar') {
                Copy-Item -Path $item.FullName -Destination $modsDir -Force
                Write-Host " [SUKCES] Dodano mod: $($item.Name) do wersji $ver!" -ForegroundColor Green
            } else {
                Write-Host " [BŁĄD] To nie jest plik z rozszerzeniem .jar!" -ForegroundColor Red
            }
        } else {
            Write-Host " [BŁĄD] Podany plik nie istnieje!" -ForegroundColor Red
        }
        Write-Host ''
    }
}

function Show-ProcessManagerMenu {
    if ($global:ActiveMinecraftProcesses.Count -eq 0) {
        Clear-Host; Write-Host 'Brak uruchomionych instancji gry.' -ForegroundColor Yellow; Read-Host 'ENTER'; return
    }
    $opts = @()
    foreach ($p in $global:ActiveMinecraftProcesses) {
        $opts += "Wersja: $($p.Version) (PID: $($p.Id))"
    }
    $opts += '< Powrót'

    $c = Show-Menu -Title 'ZARZĄDZAJ URUCHOMIONYMI GRAMI' -Options $opts
    if ($c -lt 0 -or $c -ge $global:ActiveMinecraftProcesses.Count) { return }

    $target = $global:ActiveMinecraftProcesses[$c]
    $action = Show-Menu -Title "WYBIERZ AKCJĘ DLA PID $($target.Id)" -Options @('Zamknij normalnie (X)', 'Zabij proces (Taskkill /F /IM)', '< Anuluj')
    if ($action -eq 0) {
        try { $target.Process.CloseMainWindow() | Out-Null } catch {}
    } elseif ($action -eq 1) {
        try { Stop-Process -Id $target.Id -Force -ErrorAction SilentlyContinue } catch {}
    }
}

# GŁÓWNA PĘTLA PROGRAMU
while ($true) {
    $cfg = Get-LauncherConfig
    $accInfo = if ($cfg.accountType -eq 'microsoft') { "MS: $($cfg.mcName)" } else { "Offline: $($cfg.nick)" }

    $mainOptions = @(
        "Uruchom grę [$accInfo | RAM: $($cfg.ram)]",
        'Dodaj mody (Przeciągnij plik .jar / Fabric API)',
        'Zarządzaj uruchomionymi grami (Zamknij / Zabij)',
        'Konta i Ustawienia',
        'Kill Switch (Zamknij launcher i wszystkie gry)'
    )

    $choice = Show-Menu -Title 'MINI LAUNCHER MINECRAFT + FABRIC - MENU GŁÓWNE' -Options $mainOptions

    switch ($choice) {
        0 {
            if ($cfg.accountType -notmatch 'microsoft') {
                Clear-Host
                $inputNick = Read-Host "Podaj nick (obecny: $($cfg.nick))"
                if (-not [string]::IsNullOrWhiteSpace($inputNick)) { $cfg.nick = $inputNick.Trim(); Save-LauncherConfig $cfg }
            }
            $ver = Select-MinecraftVersion
            if ($ver) {
                $loaderOpts = @('Fabric (Mody)', 'Vanilla (Czysta wersja)', '< Anuluj')
                $lc = Show-Menu -Title "WYBIERZ SILNIK DLA $ver" -Options $loaderOpts
                if ($lc -eq 0 -or $lc -eq 1) {
                    $modeOpts = @('Tylko zainstaluj pliki', 'Zainstaluj i uruchom grę', '< Anuluj')
                    $mc = Show-Menu -Title 'TRYB URUCHOMIENIA' -Options $modeOpts
                    if ($mc -eq 1) {
                        $loaderName = if ($lc -eq 0) { 'fabric' } else { 'vanilla' }
                        Start-MinecraftInstance -ver $ver -loaderType $loaderName -cfg $cfg
                    }
                }
            }
        }
        1 { Install-ModByDragAndDrop }
        2 { Show-ProcessManagerMenu }
        3 {
            while ($true) {
                $sc = Show-Menu -Title 'USTAWIENIA' -Options @('Zaloguj Microsoft', 'Zmień RAM', '< Powrót')
                if ($sc -eq 0) { Login-MicrosoftAccount }
                elseif ($sc -eq 1) {
                    $r = Show-Menu -Title 'WYBIERZ RAM' -Options @('2G', '4G', '6G', '8G', '12G', '< Anuluj')
                    if ($r -ge 0 -and $r -lt 5) { $cfg.ram = @('2G','4G','6G','8G','12G')[$r]; Save-LauncherConfig $cfg }
                } else { break }
            }
        }
        4 {
            # Kill Switch - natychmiastowe zamknięcie wszystkiego
            foreach ($p in $global:ActiveMinecraftProcesses) {
                try { Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue } catch {}
            }
            exit 0
        }
        default { exit 0 }
    }
}