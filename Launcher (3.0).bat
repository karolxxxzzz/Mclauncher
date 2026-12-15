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
$instancesDir = Join-Path $dataDir 'instances'
$libDir = Join-Path $dataDir 'libraries'
$assetsDir = Join-Path $dataDir 'assets'
$javaDir = Join-Path $dataDir 'java'
$sharedDir = Join-Path $dataDir 'shared'
$configFile = Join-Path $dataDir 'config.json'

New-Item -ItemType Directory -Force -Path $instancesDir, $libDir, (Join-Path $assetsDir 'indexes'), (Join-Path $assetsDir 'objects'), $javaDir, $sharedDir | Out-Null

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

if (-not $global:ActiveMinecraftProcesses) {
    $global:ActiveMinecraftProcesses = [System.Collections.Generic.List[PSCustomObject]]::New()
}

# --- NARZĘDZIA UI I POBIERANIA ---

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
    $req.UserAgent = 'MiniLauncher/4.0'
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

# --- KONFIGURACJA ---

function Get-LauncherConfig {
    $default = [PSCustomObject]@{
        nick = 'Gracz'
        ram = '4G'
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

# --- KONTA MICROSOFT ---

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
        throw 'Czas minal.'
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

# --- JAVA ---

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
    param([string]$InstDir, [string]$Direction = 'ToInstance')
    foreach ($file in @('servers.dat', 'options.txt')) {
        $sharedPath = Join-Path $sharedDir $file
        $instPath = Join-Path $InstDir $file
        if ($Direction -eq 'ToInstance' -and (Test-Path $sharedPath)) {
            Copy-Item -Path $sharedPath -Destination $instPath -Force -ErrorAction SilentlyContinue
        } elseif ($Direction -eq 'FromInstance' -and (Test-Path $instPath)) {
            Copy-Item -Path $instPath -Destination $sharedPath -Force -ErrorAction SilentlyContinue
        }
    }
}

# --- INSTANCJE: POBIERANIE / INSTALACJA / URUCHAMIANIE ---

function Get-CreatedInstances {
    $list = @()
    $dirs = Get-ChildItem -Path $instancesDir -Directory -ErrorAction SilentlyContinue
    foreach ($d in $dirs) {
        $metaFile = Join-Path $d.FullName 'instance.json'
        if (Test-Path $metaFile) {
            try {
                $meta = Get-Content $metaFile -Raw | ConvertFrom-Json
                $list += [PSCustomObject]@{
                    Name = $meta.name
                    Version = $meta.version
                    Loader = $meta.loader
                    Dir = $d.FullName
                }
            } catch {}
        }
    }
    return $list
}

function Prepare-Or-LaunchInstance {
    param(
        [string]$InstanceName,
        [string]$McVersion,
        [string]$LoaderType = 'fabric',
        [bool]$LaunchAfterInstall = $true
    )

    Clear-Host
    $cfg = Get-LauncherConfig
    $safeFolderName = ($InstanceName -replace '[\\/:*?"<>|]', '_').Trim()
    if ([string]::IsNullOrWhiteSpace($safeFolderName)) { $safeFolderName = "MC_$McVersion" }

    $instDir = Join-Path $instancesDir $safeFolderName
    $nativesDir = Join-Path $instDir 'natives'
    $modsDir = Join-Path $instDir 'mods'
    New-Item -ItemType Directory -Force -Path $instDir, $nativesDir, $modsDir | Out-Null

    # Zapis metadanych instancji
    $metaObj = [PSCustomObject]@{
        name = $InstanceName
        version = $McVersion
        loader = $LoaderType
    }
    $metaObj | ConvertTo-Json | Set-Content -Path (Join-Path $instDir 'instance.json') -Encoding UTF8

    if ($LaunchAfterInstall -and $cfg.accountType -eq 'microsoft') {
        $cfg = Refresh-MicrosoftSession -cfg $cfg
    }

    Write-Host "Przygotowywanie instancji: $InstanceName ($McVersion | $($LoaderType.ToUpper()))..." -ForegroundColor Cyan
    $manifest = Invoke-RestMethod -Uri "$proto$hostMojang/mc/game/version_manifest_v2.json"
    $vEntry = $manifest.versions | Where-Object { $_.id -eq $McVersion }
    if (-not $vEntry) { throw "Nie znaleziono wersji Minecrafta: $McVersion" }
    $vJson = Invoke-RestMethod -Uri $vEntry.url

    $reqJavaMajor = if ($vJson.javaVersion.majorVersion) { [int]$vJson.javaVersion.majorVersion } else { 25 }

    $clientJar = Join-Path $instDir ($McVersion + '.jar')
    if (-not (Test-FileSha1 -Path $clientJar -ExpectedHash $vJson.downloads.client.sha1)) {
        Download-FileWithProgress -Url $vJson.downloads.client.url -OutFile $clientJar -Label '1/4 Klient gry   '
    } else {
        Write-Host '1/4 Klient gry gotowy.' -ForegroundColor DarkGray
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
        Show-ProgressBar -Label '2/4 Biblioteki MC' -Current $libIdx -Total $validLibs.Count
    }

    $mainClass = $vJson.mainClass
    if ($LoaderType -eq 'fabric') {
        $fabricLoaders = Invoke-RestMethod -Uri "$proto$hostFabricMeta/v2/versions/loader/$McVersion"
        if (-not $fabricLoaders -or $fabricLoaders.Count -eq 0) { throw "Brak Fabric dla wersji $McVersion" }
        $loaderVer = $fabricLoaders[0].loader.version
        $fabricProfile = Invoke-RestMethod -Uri "$proto$hostFabricMeta/v2/versions/loader/$McVersion/$loaderVer/profile/json"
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
            Show-ProgressBar -Label '3/4 Fabric Loader' -Current $fIdx -Total $fabricProfile.libraries.Count
        }
    } else {
        Write-Host '3/4 Silnik Vanilla (bez Fabric).' -ForegroundColor DarkGray
    }

    # Zasoby (wielowątkowo)
    $idxFile = Join-Path $assetsDir ('indexes\' + $vJson.assetIndex.id + '.json')
    if (-not (Test-Path $idxFile)) {
        New-Item -ItemType Directory -Force -Path (Split-Path $idxFile) | Out-Null
        Invoke-WebRequest -Uri $vJson.assetIndex.url -OutFile $idxFile
    }
    $idxJson = Get-Content $idxFile -Raw | ConvertFrom-Json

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
        Write-Host "4/4 Pobieranie zasobow ($($missingAssets.Count))..." -ForegroundColor Cyan
        $pool = [runspacefactory]::CreateRunspacePool(1, 8); $pool.Open()
        $jobs = @()
        $sb = { param($u, $d) $dir = [System.IO.Path]::GetDirectoryName($d); if (-not [System.IO.Directory]::Exists($dir)) { [System.IO.Directory]::CreateDirectory($dir) | Out-Null }; $wc = New-Object System.Net.WebClient; $wc.DownloadFile($u, $d); $wc.Dispose() }
        foreach ($item in $missingAssets) {
            $ps = [powershell]::Create().AddScript($sb).AddArgument($item.Url).AddArgument($item.Dest)
            $ps.RunspacePool = $pool
            $jobs += [PSCustomObject]@{ Pipe = $ps; Handle = $ps.BeginInvoke() }
        }
        while (($jobs | Where-Object { $_.Handle.IsCompleted }).Count -lt $jobs.Count) { Start-Sleep -Milliseconds 150 }
        foreach ($j in $jobs) { $j.Pipe.EndInvoke($j.Handle); $j.Pipe.Dispose() }
        $pool.Close(); $pool.Dispose()
    } else {
        Write-Host '4/4 Zasoby zweryfikowane.' -ForegroundColor DarkGray
    }

    # Upewniamy się, że wymagana Java istnieje lokalnie
    $javaExe = Get-JavaExecutable -RequiredMajor $reqJavaMajor -UseConsole $cfg.debugConsole

    if (-not $LaunchAfterInstall) {
        Write-Host "`nInstancja '$InstanceName' zostala zainstalowana i dodana do tabeli!" -ForegroundColor Green
        Start-Sleep -Seconds 1
        return
    }

    if ($cfg.accountType -eq 'microsoft' -and -not [string]::IsNullOrWhiteSpace($cfg.mcAccessToken)) {
        $playNick = $cfg.mcName; $playUuid = $cfg.mcUuid; $playToken = $cfg.mcAccessToken; $userType = 'msa'
    } else {
        $playNick = $cfg.nick; $playUuid = [guid]::NewGuid().ToString('N'); $playToken = '0'; $userType = 'legacy'
    }

    if ($cfg.syncSharedFiles) { Sync-SharedInstanceFiles -InstDir $instDir -Direction 'ToInstance' }

    $cp = $cpList -join ';'
    $argsList = @(
        "-Xmx$($cfg.ram)",
        "-Djava.library.path=$nativesDir", '-cp', $cp, $mainClass,
        '--username', $playNick, '--version', $McVersion, '--gameDir', $instDir,
        '--assetsDir', $assetsDir, '--assetIndex', $vJson.assetIndex.id,
        '--uuid', $playUuid, '--accessToken', $playToken, '--userType', $userType
    )

    Write-Host "Uruchamianie '$InstanceName'..." -ForegroundColor Green
    $proc = Start-Process -FilePath $javaExe -ArgumentList $argsList -WorkingDirectory $instDir -PassThru

    $global:ActiveMinecraftProcesses.Add([PSCustomObject]@{
        Pid = $proc.Id
        Name = $InstanceName
        Version = "$McVersion ($LoaderType)"
        RawVersion = $McVersion
        Loader = $LoaderType
        Process = $proc
    })
}

# --- PROSTE MENU POBOCZNE (W/S/Strzałki) ---

function Show-SimpleMenu {
    param([string]$Title, [string[]]$Options)
    $selected = 0
    [Console]::CursorVisible = $false
    try {
        while ($true) {
            Clear-Host
            Write-Host '====================================================================' -ForegroundColor Cyan
            Write-Host "  $Title" -ForegroundColor White
            Write-Host '====================================================================' -ForegroundColor Cyan
            Write-Host '  Sterowanie: W/S lub Strzalki GORA/DOL | ENTER = zatwierdz | ESC = wroc' -ForegroundColor DarkGray
            Write-Host ''
            for ($i = 0; $i -lt $Options.Count; $i++) {
                if ($i -eq $selected) { Write-Host "  > $($Options[$i])" -ForegroundColor Green }
                else { Write-Host "    $($Options[$i])" -ForegroundColor Gray }
            }
            Write-Host '====================================================================' -ForegroundColor Cyan

            $key = [Console]::ReadKey($true)
            switch ($key.Key) {
                'UpArrow'   { $selected--; if ($selected -lt 0) { $selected = $Options.Count - 1 } }
                'W'         { $selected--; if ($selected -lt 0) { $selected = $Options.Count - 1 } }
                'DownArrow' { $selected++; if ($selected -ge $Options.Count) { $selected = 0 } }
                'S'         { $selected++; if ($selected -ge $Options.Count) { $selected = 0 } }
                'Enter'     { return $selected }
                'Escape'    { return -1 }
            }
        }
    } finally { [Console]::CursorVisible = $true }
}

function Select-MinecraftVersion {
    $popular = @('1.21.4', '1.21.1', '1.20.4', '1.20.1', '1.18.2', '1.16.5', '1.12.2', '[Wpisz wlasna wersje]', '< Powrot')
    $c = Show-SimpleMenu -Title 'WYBIERZ WERSJE MINECRAFTA' -Options $popular
    if ($c -eq -1 -or $c -eq ($popular.Count - 1)) { return $null }
    if ($c -eq ($popular.Count - 2)) {
        Clear-Host
        return (Read-Host 'Podaj dokladny numer wersji (np. 1.21.3)').Trim()
    }
    return $popular[$c]
}

# --- DODAWANIE MODÓW (DRAG & DROP) ---

function Install-ModByDragAndDrop {
    $instances = Get-CreatedInstances
    if ($instances.Count -eq 0) {
        Clear-Host; Write-Host 'Najpierw zainstaluj przynajmniej jedna instancje gry!' -ForegroundColor Yellow; Read-Host 'ENTER'; return
    }
    $opts = @()
    foreach ($inst in $instances) { $opts += "$($inst.Name) [$($inst.Version) | $($inst.Loader)]" }
    $opts += '< Powrot'

    $idx = Show-SimpleMenu -Title 'DODAJ MODY - WYBIERZ INSTANCJE' -Options $opts
    if ($idx -lt 0 -or $idx -ge $instances.Count) { return }

    $targetInst = $instances[$idx]
    $modsDir = Join-Path $targetInst.Dir 'mods'
    New-Item -ItemType Directory -Force -Path $modsDir | Out-Null

    Clear-Host
    Write-Host "=== DODAWANIE MODOW DO: $($targetInst.Name) ($($targetInst.Version)) ===" -ForegroundColor Cyan
    Write-Host 'Przeciagnij plik .jar moda (np. fabric-api.jar) tutaj i nacisnij ENTER.' -ForegroundColor Yellow
    Write-Host 'Wpisz "esc" i nacisnij ENTER, aby wrocic.' -ForegroundColor DarkGray
    Write-Host ''

    while ($true) {
        Write-Host -NoNewline 'Plik .jar > ' -ForegroundColor Green
        $raw = Read-Host
        if ([string]::IsNullOrWhiteSpace($raw)) { continue }
        $clean = $raw.Trim().Trim('"').Trim("'")
        if ($clean -ieq 'esc') { break }

        if (Test-Path $clean) {
            $item = Get-Item $clean
            if ($item.Extension -eq '.jar') {
                Copy-Item -Path $item.FullName -Destination $modsDir -Force
                Write-Host " [OK] Dodano mod: $($item.Name)" -ForegroundColor Green
            } else {
                Write-Host ' [BLAD] Plik musi miec rozszerzenie .jar!' -ForegroundColor Red
            }
        } else {
            Write-Host ' [BLAD] Nie znaleziono pliku!' -ForegroundColor Red
        }
    }
}

# --- GŁÓWNA PĘTLA INTERFEJSU 2D (MENU + 2 TABELE) ---

$cursorRow = 0
$cursorCol = 0

while ($true) {
    $cfg = Get-LauncherConfig
    $accInfo = if ($cfg.accountType -eq 'microsoft') { "MS: $($cfg.mcName)" } else { "Offline: $($cfg.nick)" }

    # Czyszczenie zakończonych procesów z listy aktywnych
    for ($i = $global:ActiveMinecraftProcesses.Count - 1; $i -ge 0; $i--) {
        if ($global:ActiveMinecraftProcesses[$i].Process.HasExited) {
            $global:ActiveMinecraftProcesses.RemoveAt($i)
        }
    }

    $createdInstances = @(Get-CreatedInstances)
    $runningProcesses = @($global:ActiveMinecraftProcesses)

    $menuItems = @(
        "1. Zainstaluj gre (Utworz nowa instancje)",
        "2. Dodaj mody (Przeciagnij plik .jar / Fabric API)",
        "3. Konta i Ustawienia [$accInfo | RAM: $($cfg.ram)]",
        "4. Kill Switch (Zamknij launcher i wszystkie gry)"
    )

    # Całkowita liczba wierszy nawigacji:
    # 0..3 -> Menu główne
    # 4..(4 + createdInstances.Count - 1) -> Tabela zainstalowanych instancji
    # reszta -> Tabela uruchomionych instancji
    $totalRows = $menuItems.Count + $createdInstances.Count + $runningProcesses.Count
    if ($cursorRow -ge $totalRows) { $cursorRow = $totalRows - 1 }
    if ($cursorRow -lt 0) { $cursorRow = 0 }

    [Console]::CursorVisible = $false
    Clear-Host

    Write-Host '==============================================================================' -ForegroundColor Cyan
    Write-Host '  MINI LAUNCHER MINECRAFT + FABRIC' -ForegroundColor White
    Write-Host '  Sterowanie: W/A/S/D lub Strzalki (Gora/Dol/Lewo/Prawo) | ENTER = Wybierz' -ForegroundColor DarkGray
    Write-Host '==============================================================================' -ForegroundColor Cyan

    # SEKCJA 1: MENU GŁÓWNE
    for ($r = 0; $r -lt $menuItems.Count; $r++) {
        if ($cursorRow -eq $r) {
            Write-Host "  > $($menuItems[$r])" -ForegroundColor Green
        } else {
            Write-Host "    $($menuItems[$r])" -ForegroundColor Gray
        }
    }

    Write-Host ''
    Write-Host '------------------------------------------------------------------------------' -ForegroundColor Cyan
    Write-Host '  ZAINSTALOWANE INSTANCJE' -ForegroundColor Yellow
    Write-Host '  NAZWA                | WERSJA           | AKCJA' -ForegroundColor DarkGray
    Write-Host '  ----------------------------------------------------------------------------' -ForegroundColor DarkGray

    # SEKCJA 2: TABELA ZAINSTALOWANYCH INSTANCJI
    if ($createdInstances.Count -eq 0) {
        Write-Host '  (Brak instancji - wybierz "1. Zainstaluj gre", aby utworzyc)' -ForegroundColor DarkGray
    } else {
        for ($i = 0; $i -lt $createdInstances.Count; $i++) {
            $rowIdx = $menuItems.Count + $i
            $inst = $createdInstances[$i]
            $isSelected = ($cursorRow -eq $rowIdx)

            $nameCol = $inst.Name.PadRight(20).Substring(0, 20)
            $verCol = "$($inst.Version) ($($inst.Loader))".PadRight(16).Substring(0, 16)
            $prefix = if ($isSelected) { '> ' } else { '  ' }
            $btn = if ($isSelected) { '[ URUCHOM ]' } else { '  URUCHOM  ' }
            $color = if ($isSelected) { 'Green' } else { 'Gray' }

            Write-Host "$prefix$nameCol | $verCol | $btn" -ForegroundColor $color
        }
    }

    Write-Host ''
    Write-Host '------------------------------------------------------------------------------' -ForegroundColor Cyan
    Write-Host '  URUCHOMIONE INSTANCJE (WIELE NARAZ)' -ForegroundColor Yellow
    Write-Host '  NAZWA                | WERSJA           | STEROWANIE PROCESEM' -ForegroundColor DarkGray
    Write-Host '  ----------------------------------------------------------------------------' -ForegroundColor DarkGray

    # SEKCJA 3: TABELA URUCHOMIONYCH INSTANCJI (3 PRZYCISKI W WIERSZU)
    if ($runningProcesses.Count -eq 0) {
        Write-Host '  (Brak uruchomionych gier)' -ForegroundColor DarkGray
    } else {
        for ($j = 0; $j -lt $runningProcesses.Count; $j++) {
            $rowIdx = $menuItems.Count + $createdInstances.Count + $j
            $procObj = $runningProcesses[$j]
            $isSelected = ($cursorRow -eq $rowIdx)

            $nameCol = $procObj.Name.PadRight(20).Substring(0, 20)
            $verCol = $procObj.Version.PadRight(16).Substring(0, 16)
            $prefix = if ($isSelected) { '> ' } else { '  ' }

            Write-Host -NoNewline "$prefix$nameCol | $verCol | " -ForegroundColor $(if ($isSelected) { 'White' } else { 'Gray' })

            $actions = @('ZABIJ', 'RESTARTUJ', 'ZAMKNIJ')
            for ($col = 0; $col -lt $actions.Count; $col++) {
                if ($isSelected -and $cursorCol -eq $col) {
                    Write-Host -NoNewline "[$($actions[$col])] " -ForegroundColor Cyan
                } else {
                    Write-Host -NoNewline " $($actions[$col])  " -ForegroundColor DarkGray
                }
            }
            Write-Host ''
        }
    }
    Write-Host '==============================================================================' -ForegroundColor Cyan

    # ODCZYT KLAWISZY (W/A/S/D + STRZAŁKI + ENTER)
    $key = [Console]::ReadKey($true)
    $k = $key.Key

    if ($k -eq 'UpArrow' -or $k -eq 'W') {
        $cursorRow--
        if ($cursorRow -lt 0) { $cursorRow = $totalRows - 1 }
        $cursorCol = 0
    }
    elseif ($k -eq 'DownArrow' -or $k -eq 'S') {
        $cursorRow++
        if ($cursorRow -ge $totalRows) { $cursorRow = 0 }
        $cursorCol = 0
    }
    elseif ($k -eq 'LeftArrow' -or $k -eq 'A') {
        if ($cursorRow -ge ($menuItems.Count + $createdInstances.Count)) {
            $cursorCol--
            if ($cursorCol -lt 0) { $cursorCol = 2 }
        }
    }
    elseif ($k -eq 'RightArrow' -or $k -eq 'D') {
        if ($cursorRow -ge ($menuItems.Count + $createdInstances.Count)) {
            $cursorCol++
            if ($cursorCol -gt 2) { $cursorCol = 0 }
        }
    }
    elseif ($k -eq 'Enter') {
        [Console]::CursorVisible = $true

        # AKCJA Z MENU GŁÓWNEGO (0..3)
        if ($cursorRow -lt $menuItems.Count) {
            switch ($cursorRow) {
                0 {
                    # 1. Zainstaluj grę
                    $ver = Select-MinecraftVersion
                    if ($ver) {
                        $lc = Show-SimpleMenu -Title "WYBIERZ SILNIK DLA $ver" -Options @('Fabric (Mody)', 'Vanilla (Czysta wersja)', '< Anuluj')
                        if ($lc -eq 0 -or $lc -eq 1) {
                            $loaderName = if ($lc -eq 0) { 'fabric' } else { 'vanilla' }
                            Clear-Host
                            $instName = Read-Host "Podaj nazwe dla tej instancji (np. Moj Survival $ver)"
                            if ([string]::IsNullOrWhiteSpace($instName)) { $instName = "$ver-$loaderName" }

                            $mc = Show-SimpleMenu -Title 'CO ZROBIC PO INSTALACJI?' -Options @('Tylko zainstaluj (dodaj do tabeli)', 'Zainstaluj i od razu uruchom', '< Anuluj')
                            if ($mc -eq 0 -or $mc -eq 1) {
                                if ($mc -eq 1 -and $cfg.accountType -ne 'microsoft') {
                                    Clear-Host
                                    $nickIn = Read-Host "Podaj nick gracza (obecny: $($cfg.nick))"
                                    if (-not [string]::IsNullOrWhiteSpace($nickIn)) { $cfg.nick = $nickIn.Trim(); Save-LauncherConfig $cfg }
                                }
                                try {
                                    Prepare-Or-LaunchInstance -InstanceName $instName.Trim() -McVersion $ver -LoaderType $loaderName -LaunchAfterInstall ($mc -eq 1)
                                } catch {
                                    Write-Host "`nBLAD: $_" -ForegroundColor Red; Read-Host 'ENTER'
                                }
                            }
                        }
                    }
                }
                1 { Install-ModByDragAndDrop }
                2 {
                    while ($true) {
                        $sc = Show-SimpleMenu -Title 'KONTA I USTAWIENIA' -Options @('Zaloguj Microsoft (Premium)', 'Zmien nick Offline', 'Zmien ilosc RAM', '< Powrot')
                        if ($sc -eq 0) { Login-MicrosoftAccount }
                        elseif ($sc -eq 1) {
                            Clear-Host
                            $n = Read-Host "Nowy nick (obecny: $($cfg.nick))"
                            if (-not [string]::IsNullOrWhiteSpace($n)) { $cfg.nick = $n.Trim(); $cfg.accountType = 'offline'; Save-LauncherConfig $cfg }
                        }
                        elseif ($sc -eq 2) {
                            $r = Show-SimpleMenu -Title 'WYBIERZ RAM' -Options @('2G', '4G', '6G', '8G', '12G', '< Anuluj')
                            if ($r -ge 0 -and $r -lt 5) { $cfg.ram = @('2G','4G','6G','8G','12G')[$r]; Save-LauncherConfig $cfg }
                        } else { break }
                    }
                }
                3 {
                    # Kill Switch
                    foreach ($p in $global:ActiveMinecraftProcesses) {
                        try { Stop-Process -Id $p.Pid -Force -ErrorAction SilentlyContinue } catch {}
                    }
                    exit 0
                }
            }
        }
        # AKCJA Z TABELI ZAINSTALOWANYCH INSTANCJI
        elseif ($cursorRow -lt ($menuItems.Count + $createdInstances.Count)) {
            $instIdx = $cursorRow - $menuItems.Count
            $chosenInst = $createdInstances[$instIdx]

            if ($cfg.accountType -ne 'microsoft') {
                Clear-Host
                $nickIn = Read-Host "Podaj nick gracza (obecny: $($cfg.nick) | ENTER = bez zmian)"
                if (-not [string]::IsNullOrWhiteSpace($nickIn)) { $cfg.nick = $nickIn.Trim(); Save-LauncherConfig $cfg }
            }

            try {
                Prepare-Or-LaunchInstance -InstanceName $chosenInst.Name -McVersion $chosenInst.Version -LoaderType $chosenInst.Loader -LaunchAfterInstall $true
            } catch {
                Write-Host "`nBLAD URUCHAMIANIA: $_" -ForegroundColor Red; Read-Host 'ENTER'
            }
        }
        # AKCJA Z TABELI URUCHOMIONYCH INSTANCJI (ZABIJ / RESTARTUJ / ZAMKNIJ)
        else {
            $procIdx = $cursorRow - ($menuItems.Count + $createdInstances.Count)
            $targetProc = $runningProcesses[$procIdx]

            if ($cursorCol -eq 0) {
                # ZABIJ (Force kill)
                try { Stop-Process -Id $targetProc.Pid -Force -ErrorAction SilentlyContinue } catch {}
            }
            elseif ($cursorCol -eq 1) {
                # RESTARTUJ
                $rName = $targetProc.Name
                $rVer = $targetProc.RawVersion
                $rLoader = $targetProc.Loader
                try { Stop-Process -Id $targetProc.Pid -Force -ErrorAction SilentlyContinue } catch {}
                Start-Sleep -Milliseconds 400
                try {
                    Prepare-Or-LaunchInstance -InstanceName $rName -McVersion $rVer -LoaderType $rLoader -LaunchAfterInstall $true
                } catch {}
            }
            elseif ($cursorCol -eq 2) {
                # ZAMKNIJ (Normalne zamknięcie okna X)
                try { $targetProc.Process.CloseMainWindow() | Out-Null } catch {}
            }
        }
    }
}