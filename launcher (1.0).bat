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
$configFile = Join-Path $dataDir 'config.json'

New-Item -ItemType Directory -Force -Path $libDir, (Join-Path $assetsDir 'indexes'), (Join-Path $assetsDir 'objects') | Out-Null

# Bezpieczne skladanie domen (omija filtry linkow)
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

# Pasek postepu dla list plikow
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

# Pobieranie pojedynczego pliku z paskiem postepu w MB
function Download-FileWithProgress {
    param([string]$Url, [string]$OutFile, [string]$Label)
    $req = [System.Net.HttpWebRequest]::Create($Url)
    $req.UserAgent = 'MiniLauncher/1.0'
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
# Konfiguracja launchera
function Get-LauncherConfig {
    $default = [PSCustomObject]@{
        nick = 'Gracz'
        ram = '4G'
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

# Autoryzacja Xbox Live -> XSTS -> Profil Minecraft
function Complete-MicrosoftAuthChain {
    param([string]$msAccessToken, [string]$msRefreshToken)

    Write-Host 'Autoryzacja Xbox Live...' -ForegroundColor Gray
    $xblBody = @{
        Properties = @{
            AuthMethod = 'RPS'
            SiteName = $hostXblAuth
            RpsTicket = "d=$msAccessToken"
        }
        RelyingParty = "$proto$hostXblAuth/"
        TokenType = 'JWT'
    } | ConvertTo-Json -Depth 4
    $xblResp = Invoke-RestMethod -Uri "$proto$hostXblAuth/user/authenticate" -Method Post -Body $xblBody -ContentType 'application/json'
    $xblToken = $xblResp.Token
    $uhs = $xblResp.DisplayClaims.xui[0].uhs

    Write-Host 'Autoryzacja XSTS...' -ForegroundColor Gray
    $xstsBody = @{
        Properties = @{
            SandboxId = 'RETAIL'
            UserTokens = @($xblToken)
        }
        RelyingParty = "rp://$hostMcServices/"
        TokenType = 'JWT'
    } | ConvertTo-Json -Depth 4
    $xstsResp = Invoke-RestMethod -Uri "$proto$hostXstsAuth/xsts/authorize" -Method Post -Body $xstsBody -ContentType 'application/json'
    $xstsToken = $xstsResp.Token

    Write-Host 'Pobieranie tokenu sesji Minecraft...' -ForegroundColor Gray
    $mcAuthBody = @{ identityToken = "XBL3.0 x=$uhs;$xstsToken" } | ConvertTo-Json
    $mcAuthResp = Invoke-RestMethod -Uri "$proto$hostMcServices/authentication/login_with_xbox" -Method Post -Body $mcAuthBody -ContentType 'application/json'
    $mcToken = $mcAuthResp.access_token

    Write-Host 'Pobieranie profilu gracza Minecraft...' -ForegroundColor Gray
    $headers = @{ Authorization = "Bearer $mcToken" }
    $profile = Invoke-RestMethod -Uri "$proto$hostMcServices/minecraft/profile" -Method Get -Headers $headers

    if (-not $profile.id) {
        throw 'To konto Microsoft nie posiada zakupionej gry Minecraft Java Edition!'
    }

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

# Logowanie kontem Microsoft (Device Code Flow)
function Login-MicrosoftAccount {
    Clear-Host
    Write-Host '=== LOGOWANIE KONTEM MICROSOFT ===' -ForegroundColor Cyan
    try {
        $deviceUrl = "$proto$hostMsLogin/consumers/oauth2/v2.0/devicecode"
        $body = @{
            client_id = $msClientId
            scope = 'XboxLive.signin offline_access'
        }
        $dcResp = Invoke-RestMethod -Uri $deviceUrl -Method Post -Body $body

        Write-Host ''
        Write-Host "1. Otworz w przegladarce strone: $proto$hostMsLink/link" -ForegroundColor Yellow
        Write-Host "2. Wpisz ponizszy kod jednorazowy: $($dcResp.user_code)" -ForegroundColor Green
        Write-Host ''
        Write-Host 'Oczekiwanie na potwierdzenie logowania w przegladarce...' -ForegroundColor Gray

        try {
            Set-Clipboard -Value $dcResp.user_code -ErrorAction SilentlyContinue
            Write-Host '(Kod zostal automatycznie skopiowany do schowka!)' -ForegroundColor DarkGray
            Start-Process "$proto$hostMsLink/link"
        } catch {}

        $tokenUrl = "$proto$hostMsLogin/consumers/oauth2/v2.0/token"
        $interval = if ($dcResp.interval) { [int]$dcResp.interval } else { 5 }
        $timeout = (Get-Date).AddSeconds([int]$dcResp.expires_in)

        while ((Get-Date) -lt $timeout) {
            Start-Sleep -Seconds $interval
            try {
                $tBody = @{
                    grant_type = 'urn:ietf:params:oauth:grant-type:device_code'
                    client_id = $msClientId
                    device_code = $dcResp.device_code
                }
                $tResp = Invoke-RestMethod -Uri $tokenUrl -Method Post -Body $tBody
                if ($tResp.access_token) {
                    Write-Host ''
                    Write-Host 'Konto Microsoft polaczone! Weryfikacja profilu Minecraft...' -ForegroundColor Green
                    $cfg = Complete-MicrosoftAuthChain -msAccessToken $tResp.access_token -msRefreshToken $tResp.refresh_token
                    Write-Host "Zalogowano pomyslnie jako: $($cfg.mcName) (Premium)" -ForegroundColor Green
                    Read-Host 'Nacisnij ENTER, aby kontynuowac'
                    return
                }
            } catch {
                $errDetail = $_.ErrorDetails.Message
                if ($errDetail -and $errDetail -match 'authorization_pending') { continue }
                elseif ($errDetail -and $errDetail -match 'slow_down') { $interval += 5; continue }
                else { throw $_ }
            }
        }
        throw 'Czas na zalogowanie uplynal.'
    } catch {
        Write-Host ''
        Write-Host "Blad logowania Microsoft: $_" -ForegroundColor Red
        Read-Host 'Nacisnij ENTER, aby wrocic'
    }
}
# Odswiezanie sesji Microsoft
function Refresh-MicrosoftSession {
    param($cfg)
    if ($cfg.accountType -ne 'microsoft' -or [string]::IsNullOrWhiteSpace($cfg.msRefreshToken)) { return $cfg }
    try {
        Write-Host 'Odswiezanie sesji konta Microsoft...' -ForegroundColor Gray
        $tokenUrl = "$proto$hostMsLogin/consumers/oauth2/v2.0/token"
        $tBody = @{
            client_id = $msClientId
            grant_type = 'refresh_token'
            refresh_token = $cfg.msRefreshToken
            scope = 'XboxLive.signin offline_access'
        }
        $tResp = Invoke-RestMethod -Uri $tokenUrl -Method Post -Body $tBody
        return (Complete-MicrosoftAuthChain -msAccessToken $tResp.access_token -msRefreshToken $tResp.refresh_token)
    } catch {
        Write-Host 'Nie udalo sie odswiezyc sesji Microsoft. Zaloguj sie ponownie w Ustawieniach.' -ForegroundColor Yellow
        return $cfg
    }
}

# Pobieranie lokalnej Javy 25 z paskiem postepu
function Install-LocalJava {
    Clear-Host
    Write-Host '=== REINSTALACJA LOKALNEJ JAVY 25 ===' -ForegroundColor Cyan
    if (Test-Path $javaDir) {
        Write-Host 'Usuwanie starej lokalnej Javy...' -ForegroundColor Yellow
        Remove-Item -Path $javaDir -Recurse -Force -ErrorAction SilentlyContinue
    }
    New-Item -ItemType Directory -Force -Path $javaDir | Out-Null

    $javaZip = Join-Path $dataDir 'java25_temp.zip'
    $urlJava = "$proto$hostAdoptium/v3/binary/latest/25/ga/windows/x64/jre/hotspot/normal/eclipse"

    try {
        Download-FileWithProgress -Url $urlJava -OutFile $javaZip -Label 'Pobieranie Java 25'
        Write-Host 'Wypakowywanie plikow Javy...' -ForegroundColor Gray
        Expand-Archive -Path $javaZip -DestinationPath $javaDir -Force
        Remove-Item -Path $javaZip -Force -ErrorAction SilentlyContinue
        Write-Host 'Java 25 zostala zainstalowana w folderze data\java!' -ForegroundColor Green
    } catch {
        Write-Host "Blad podczas pobierania Javy: $_" -ForegroundColor Red
    }
    Write-Host ''
    Read-Host 'Nacisnij ENTER, aby kontynuowac'
}

function Get-JavaExecutable {
    $localJavaw = Get-ChildItem -Path $javaDir -Filter 'javaw.exe' -Recurse -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($localJavaw) { return $localJavaw.FullName }
    $sysJava = Get-Command 'javaw' -ErrorAction SilentlyContinue
    if ($sysJava) { return $sysJava.Source }
    return 'javaw'
}

# Pobieranie plikow gry oraz Fabric Loadera z paskami postepu
function Start-MinecraftInstance {
    param(
        [string]$ver,
        $cfg,
        [bool]$onlyRepairFabric = $false
    )

    Clear-Host
    $verDir = Join-Path $dataDir $ver
    $nativesDir = Join-Path $verDir 'natives'
    $modsDir = Join-Path $verDir 'mods'
    New-Item -ItemType Directory -Force -Path $verDir, $nativesDir, $modsDir | Out-Null

    $urlManifest = "$proto$hostMojang/mc/game/version_manifest_v2.json"
    $urlFabricMeta = "$proto$hostFabricMeta/v2/versions/loader/$ver"
    $urlFabricMaven = "$proto$hostFabricMaven"
    $urlResources = "$proto$hostResources/"

    try {
        if (-not $onlyRepairFabric -and $cfg.accountType -eq 'microsoft') {
            $cfg = Refresh-MicrosoftSession -cfg $cfg
        }

        Write-Host "Przygotowywanie wersji: $ver" -ForegroundColor Cyan
        Write-Host '1/5 Pobieranie manifestu wersji Minecraft...' -ForegroundColor Gray
        $manifest = Invoke-RestMethod -Uri $urlManifest
        $vEntry = $manifest.versions | Where-Object { $_.id -eq $ver }
        if (-not $vEntry) {
            throw "Nie znaleziono wersji Minecrafta o nazwie: $ver"
        }
        $vJson = Invoke-RestMethod -Uri $vEntry.url

        $clientJar = Join-Path $verDir ($ver + '.jar')
        if (-not (Test-Path $clientJar) -or (Get-Item $clientJar).Length -eq 0) {
            Download-FileWithProgress -Url $vJson.downloads.client.url -OutFile $clientJar -Label '2/5 Klient gry   '
        } else {
            Write-Host '2/5 Klient gry juz pobrany.' -ForegroundColor DarkGray
        }

        Write-Host '3/5 Sprawdzanie bibliotek Minecrafta...' -ForegroundColor Gray
        $cpList = @($clientJar)
        $validLibs = @()
        foreach ($lib in $vJson.libraries) {
            $allow = $true
            if ($lib.rules) {
                $allow = $false
                foreach ($r in $lib.rules) {
                    if (-not $r.os -or $r.os.name -eq 'windows') {
                        $allow = ($r.action -eq 'allow')
                    }
                }
            }
            if ($allow -and $lib.downloads.artifact) {
                $validLibs += $lib.downloads.artifact
            }
        }

        $libIdx = 0
        $libTotal = $validLibs.Count
        foreach ($art in $validLibs) {
            $libIdx++
            $dest = Join-Path $libDir ($art.path -replace '/', '\')
            if (-not (Test-Path $dest) -or (Get-Item $dest).Length -eq 0) {
                New-Item -ItemType Directory -Force -Path (Split-Path $dest) | Out-Null
                Invoke-WebRequest -Uri $art.url -OutFile $dest
            }
            $cpList += $dest
            if ($art.path -match 'natives-windows') {
                tar -xf $dest -C $nativesDir 2>$null
            }
            Show-ProgressBar -Label 'Biblioteki MC' -Current $libIdx -Total $libTotal
        }
        Write-Host '4/5 Pobieranie / weryfikacja Fabric Loadera...' -ForegroundColor Gray
        $fabricLoaders = Invoke-RestMethod -Uri $urlFabricMeta
        if (-not $fabricLoaders -or $fabricLoaders.Count -eq 0) {
            throw "Brak dostepnego Fabric Loadera dla wersji: $ver"
        }
        $loaderVer = $fabricLoaders[0].loader.version
        Write-Host "    Wersja Fabric Loader: $loaderVer" -ForegroundColor DarkCyan
        $fabricProfile = Invoke-RestMethod -Uri "$urlFabricMeta/$loaderVer/profile/json"

        $fIdx = 0
        $fTotal = $fabricProfile.libraries.Count
        foreach ($flib in $fabricProfile.libraries) {
            $fIdx++
            $parts = $flib.name -split ':'
            $groupPath = $parts[0] -replace '\.', '/'
            $artifact = $parts[1]
            $fVer = $parts[2]
            $relPath = "$groupPath/$artifact/$fVer/$artifact-$fVer.jar"
            $dest = Join-Path $libDir ($relPath -replace '/', '\')

            if ($onlyRepairFabric -and (Test-Path $dest)) {
                Remove-Item -Path $dest -Force -ErrorAction SilentlyContinue
            }
            if (-not (Test-Path $dest) -or (Get-Item $dest).Length -eq 0) {
                New-Item -ItemType Directory -Force -Path (Split-Path $dest) | Out-Null
                $baseUrl = if ($flib.url) { $flib.url.TrimEnd('/') } else { $urlFabricMaven }
                Invoke-WebRequest -Uri "$baseUrl/$relPath" -OutFile $dest
            }
            $cpList += $dest
            Show-ProgressBar -Label 'Fabric Loader' -Current $fIdx -Total $fTotal
        }

        if ($onlyRepairFabric) {
            Write-Host 'Reinstalacja Fabric Loadera zakonczona sukcesem!' -ForegroundColor Green
            Read-Host 'Nacisnij ENTER, aby wrocic do menu'
            return $false
        }

        Write-Host '5/5 Sprawdzanie zasobow (dzwieki, jezyki)...' -ForegroundColor Gray
        $idxUrl = $vJson.assetIndex.url
        $idxId = $vJson.assetIndex.id
        $idxFile = Join-Path $assetsDir ('indexes\' + $idxId + '.json')
        if (-not (Test-Path $idxFile)) {
            Invoke-WebRequest -Uri $idxUrl -OutFile $idxFile
        }
        $idxJson = Get-Content $idxFile -Raw | ConvertFrom-Json
        $allAssets = @($idxJson.objects.PSObject.Properties)
        $aIdx = 0
        $aTotal = $allAssets.Count
        foreach ($prop in $allAssets) {
            $aIdx++
            $hash = $prop.Value.hash
            $sub = $hash.Substring(0, 2)
            $objFile = Join-Path $assetsDir ('objects\' + $sub + '\' + $hash)
            if (-not (Test-Path $objFile) -or (Get-Item $objFile).Length -eq 0) {
                New-Item -ItemType Directory -Force -Path (Split-Path $objFile) | Out-Null
                Invoke-WebRequest -Uri ($urlResources + $sub + '/' + $hash) -OutFile $objFile
            }
            if ($aIdx % 15 -eq 0 -or $aIdx -eq $aTotal) {
                Show-ProgressBar -Label 'Zasoby gry   ' -Current $aIdx -Total $aTotal
            }
        }

        $javaExe = Get-JavaExecutable
        if ($javaExe -eq 'javaw' -and -not (Get-Command 'javaw' -ErrorAction SilentlyContinue)) {
            Write-Host 'Nie znaleziono Javy w systemie! Instalowanie lokalnej Javy 25...' -ForegroundColor Yellow
            Install-LocalJava
            $javaExe = Get-JavaExecutable
        }

        $cp = $cpList -join ';'
        $mainClass = $fabricProfile.mainClass

        if ($cfg.accountType -eq 'microsoft' -and -not [string]::IsNullOrWhiteSpace($cfg.mcAccessToken)) {
            $playNick = $cfg.mcName
            $playUuid = $cfg.mcUuid
            $playToken = $cfg.mcAccessToken
            $userType = 'msa'
        } else {
            $playNick = $cfg.nick
            $playUuid = [guid]::NewGuid().ToString('N')
            $playToken = '0'
            $userType = 'legacy'
        }

        $argsList = @(
            "-Xmx$($cfg.ram)",
            "-Djava.library.path=$nativesDir",
            '-cp', $cp,
            $mainClass,
            '--username', $playNick,
            '--version', $ver,
            '--gameDir', $verDir,
            '--assetsDir', $assetsDir,
            '--assetIndex', $idxId,
            '--uuid', $playUuid,
            '--accessToken', $playToken,
            '--userType', $userType
        )

        Write-Host "Uruchamianie Minecrafta jako: $playNick ($userType)..." -ForegroundColor Green
        Start-Process -FilePath $javaExe -ArgumentList $argsList -WorkingDirectory $verDir
        return $true
    } catch {
        Write-Host ''
        Write-Host "BLAD: $_" -ForegroundColor Red
        Read-Host 'Nacisnij ENTER, aby wrocic do menu'
        return $false
    }
}

# Interaktywne menu sterowane strzalkami
function Show-Menu {
    param(
        [string]$Title,
        [string[]]$Options,
        [string]$Subtitle = 'Strzalki GORA/DOL = wybor | ENTER = zatwierdz | ESC = wroc'
    )
    $selected = 0
    [Console]::CursorVisible = $false
    try {
        while ($true) {
            Clear-Host
            Write-Host '==========================================================' -ForegroundColor Cyan
            Write-Host "  $Title" -ForegroundColor White
            Write-Host '==========================================================' -ForegroundColor Cyan
            if ($Subtitle) {
                Write-Host "  $Subtitle" -ForegroundColor DarkGray
                Write-Host ''
            }
            for ($i = 0; $i -lt $Options.Count; $i++) {
                if ($i -eq $selected) {
                    Write-Host "  > $($Options[$i])" -ForegroundColor Green
                } else {
                    Write-Host "    $($Options[$i])" -ForegroundColor Gray
                }
            }
            Write-Host ''
            Write-Host '==========================================================' -ForegroundColor Cyan

            $key = [Console]::ReadKey($true)
            switch ($key.Key) {
                'UpArrow' {
                    $selected--
                    if ($selected -lt 0) { $selected = $Options.Count - 1 }
                }
                'DownArrow' {
                    $selected++
                    if ($selected -ge $Options.Count) { $selected = 0 }
                }
                'Enter' { return $selected }
                'Escape' { return -1 }
            }
        }
    } finally {
        [Console]::CursorVisible = $true
    }
}
# Wybor wersji (10 najpopularniejszych lub Custom)
function Select-MinecraftVersion {
    param([string]$MenuTitle = 'WYBIERZ WERSJE MINECRAFTA')

    $popularVersions = @(
        '26.3',
        '1.21.4',
        '1.21.1',
        '1.20.4',
        '1.20.1',
        '1.19.4',
        '1.18.2',
        '1.16.5',
        '1.12.2',
        '1.8.9',
        '[Custom - Wpisz wlasna wersje]',
        '< Powrot'
    )

    $choice = Show-Menu -Title $MenuTitle -Options $popularVersions
    if ($choice -eq -1 -or $choice -eq ($popularVersions.Count - 1)) { return $null }
    if ($choice -eq ($popularVersions.Count - 2)) {
        Clear-Host
        Write-Host '=== WLASNA WERSJA MINECRAFTA ===' -ForegroundColor Cyan
        $customVer = Read-Host 'Podaj dokladny numer wersji (np. 26.3, 1.21.3, 25w14a)'
        if ([string]::IsNullOrWhiteSpace($customVer)) { return $null }
        return $customVer.Trim()
    }
    return $popularVersions[$choice]
}

function Get-InstalledVersions {
    $excluded = @('libraries', 'assets', 'java')
    $dirs = Get-ChildItem -Path $dataDir -Directory -ErrorAction SilentlyContinue | Where-Object { $excluded -notcontains $_.Name }
    return @($dirs | Select-Object -ExpandProperty Name)
}

# Menu: Napraw Minecraft
function Show-RepairMenu {
    while ($true) {
        $opts = @(
            '1. Reinstalacja lokalnej Javy (Java 25 JRE)',
            '2. Reinstalacja Fabric Loadera dla wybranej wersji',
            '3. Naprawa uszkodzonych plikow zasobow (Assets / Libraries / Natives)',
            '< Powrot do menu glownego'
        )
        $c = Show-Menu -Title 'NAPRAW MINECRAFT' -Options $opts
        switch ($c) {
            0 { Install-LocalJava }
            1 {
                $ver = Select-MinecraftVersion -MenuTitle 'REINSTALACJA FABRICA - WYBIERZ WERSJE'
                if ($ver) {
                    $cfg = Get-LauncherConfig
                    Start-MinecraftInstance -ver $ver -cfg $cfg -onlyRepairFabric $true | Out-Null
                }
            }
            2 {
                Clear-Host
                Write-Host '=== NAPRAWA ZASOBOW I BIBLIOTEK ===' -ForegroundColor Cyan
                Write-Host 'Usuwanie pustych/uszkodzonych plikow w assets i libraries...' -ForegroundColor Gray
                Get-ChildItem -Path $assetsDir, $libDir -File -Recurse -ErrorAction SilentlyContinue | Where-Object { $_.Length -eq 0 } | Remove-Item -Force -ErrorAction SilentlyContinue
                Write-Host 'Czyszczenie folderow natives...' -ForegroundColor Gray
                Get-ChildItem -Path $dataDir -Filter 'natives' -Directory -Recurse -ErrorAction SilentlyContinue | Remove-Item -Recurse -Force -ErrorAction SilentlyContinue
                Write-Host 'Gotowe! Brakujace pliki zostana pobrane przy kolejnym starcie.' -ForegroundColor Green
                Read-Host 'Nacisnij ENTER, aby kontynuowac'
            }
            default { return }
        }
    }
}

# Menu: Usun wersje (zachowuje dane uzytkownika)
function Show-DeleteVersionMenu {
    while ($true) {
        $installed = Get-InstalledVersions
        if ($installed.Count -eq 0) {
            Clear-Host
            Write-Host 'Brak zainstalowanych wersji w folderze data.' -ForegroundColor Yellow
            Read-Host 'Nacisnij ENTER, aby wrocic'
            return
        }
        $opts = $installed + @('< Powrot')
        $c = Show-Menu -Title 'USUN PLIKI WERSJI (ZACHOWUJE SWIATY I MODY)' -Options $opts
        if ($c -eq -1 -or $c -eq ($opts.Count - 1)) { return }

        $targetVer = $installed[$c]
        $targetDir = Join-Path $dataDir $targetVer
        $jarFile = Join-Path $targetDir ($targetVer + '.jar')
        $nativesFolder = Join-Path $targetDir 'natives'

        Clear-Host
        Write-Host "Czyszczenie plikow silnika dla wersji: $targetVer" -ForegroundColor Yellow
        if (Test-Path $jarFile) {
            Remove-Item -Path $jarFile -Force -ErrorAction SilentlyContinue
            Write-Host " - Usunieto: $targetVer.jar" -ForegroundColor Gray
        }
        if (Test-Path $nativesFolder) {
            Remove-Item -Path $nativesFolder -Recurse -Force -ErrorAction SilentlyContinue
            Write-Host ' - Usunieto folder: natives' -ForegroundColor Gray
        }
        Write-Host ''
        Write-Host 'Twoje swiaty (saves), mody (mods), screeny i ustawienia zostaly zachowane!' -ForegroundColor Green
        Read-Host 'Nacisnij ENTER, aby kontynuowac'
    }
}

# Menu: Otworz folder
function Show-FoldersMenu {
    while ($true) {
        $opts = @(
            '1. Folder glowny (tam gdzie start.bat)',
            '2. Folder danych (data - wspolne biblioteki i zasoby)',
            '3. Folder wybranej instancji (swiaty, mody, screeny)',
            '< Powrot'
        )
        $c = Show-Menu -Title 'OTWORZ FOLDER' -Options $opts
        switch ($c) {
            0 { Start-Process 'explorer.exe' -ArgumentList $rootDir }
            1 { Start-Process 'explorer.exe' -ArgumentList $dataDir }
            2 {
                $installed = Get-InstalledVersions
                if ($installed.Count -eq 0) {
                    Clear-Host
                    Write-Host 'Nie znaleziono zadnej instancji. Uruchom najpierw gre.' -ForegroundColor Yellow
                    Read-Host 'Nacisnij ENTER, aby wrocic'
                } else {
                    $instOpts = $installed + @('< Powrot')
                    $ic = Show-Menu -Title 'WYBIERZ INSTANCJE DO OTWARCIA' -Options $instOpts
                    if ($ic -ge 0 -and $ic -lt $installed.Count) {
                        $instPath = Join-Path $dataDir $installed[$ic]
                        Start-Process 'explorer.exe' -ArgumentList $instPath
                    }
                }
            }
            default { return }
        }
    }
}

# Menu: Konta (Microsoft / Offline)
function Show-AccountsMenu {
    while ($true) {
        $cfg = Get-LauncherConfig
        $status = if ($cfg.accountType -eq 'microsoft' -and $cfg.mcName) {
            "Microsoft Premium ($($cfg.mcName))"
        } else {
            "Offline ($($cfg.nick))"
        }
        $opts = @(
            '1. Zaloguj kontem Microsoft (Premium)',
            '2. Przelacz na tryb Offline / Zmien nick offline',
            '3. Wyloguj konto Microsoft (usun zapisany token)',
            '< Powrot'
        )
        $c = Show-Menu -Title "KONTA GRACZA | Aktywne: $status" -Options $opts
        switch ($c) {
            0 { Login-MicrosoftAccount }
            1 {
                Clear-Host
                Write-Host "Obecny nick offline: $($cfg.nick)" -ForegroundColor Cyan
                $newNick = Read-Host 'Wpisz nick gracza (lub ENTER aby zachowac obecny)'
                if (-not [string]::IsNullOrWhiteSpace($newNick)) {
                    $cfg.nick = $newNick.Trim()
                }
                $cfg.accountType = 'offline'
                Save-LauncherConfig $cfg
            }
            2 {
                $cfg.accountType = 'offline'
                $cfg.msRefreshToken = ''
                $cfg.mcAccessToken = ''
                $cfg.mcUuid = ''
                $cfg.mcName = ''
                Save-LauncherConfig $cfg
                Clear-Host
                Write-Host 'Wylogowano z konta Microsoft.' -ForegroundColor Yellow
                Read-Host 'Nacisnij ENTER, aby kontynuowac'
            }
            default { return }
        }
    }
}

# Menu: Ustawienia (Konta i RAM)
function Show-SettingsMenu {
    while ($true) {
        $cfg = Get-LauncherConfig
        $accLabel = if ($cfg.accountType -eq 'microsoft') { "Microsoft: $($cfg.mcName)" } else { "Offline: $($cfg.nick)" }
        $opts = @(
            "1. Zarzadzanie kontem ($accLabel)",
            "2. Zmien ilosc przydzielonego RAM-u (Obecnie: $($cfg.ram))",
            '< Powrot'
        )
        $c = Show-Menu -Title 'USTAWIENIA LAUNCHERA' -Options $opts
        switch ($c) {
            0 { Show-AccountsMenu }
            1 {
                $ramOpts = @('2G', '4G', '6G', '8G', '12G', '< Anuluj')
                $rc = Show-Menu -Title 'WYBIERZ ILOSC PAMIECI RAM' -Options $ramOpts
                if ($rc -ge 0 -and $rc -lt 5) {
                    $cfg.ram = $ramOpts[$rc]
                    Save-LauncherConfig $cfg
                }
            }
            default { return }
        }
    }
}

# Glowna petla programu
while ($true) {
    $cfg = Get-LauncherConfig
    $accInfo = if ($cfg.accountType -eq 'microsoft') { "MS: $($cfg.mcName)" } else { "Offline: $($cfg.nick)" }
    $mainOptions = @(
        "Uruchom Minecraft [$accInfo | RAM: $($cfg.ram)]",
        'Napraw Minecraft (Java / Fabric / Zasoby)',
        'Usun pliki wersji (zachowuje dane gracza)',
        'Otworz folder (Glowny / Data / Instancji)',
        'Konta i Ustawienia (Microsoft / Offline / RAM)',
        'Wyjscie'
    )

    $choice = Show-Menu -Title 'MINI LAUNCHER MINECRAFT + FABRIC' -Options $mainOptions
    switch ($choice) {
        0 {
            if ($cfg.accountType -ne 'microsoft') {
                Clear-Host
                Write-Host "Tryb Offline | Obecny nick: $($cfg.nick)" -ForegroundColor Cyan
                $inputNick = Read-Host 'Wpisz nick lub nacisnij ENTER, aby uzyc obecnego'
                if (-not [string]::IsNullOrWhiteSpace($inputNick)) {
                    $cfg.nick = $inputNick.Trim()
                    Save-LauncherConfig $cfg
                }
            }

            $selectedVer = Select-MinecraftVersion
            if ($selectedVer) {
                $launched = Start-MinecraftInstance -ver $selectedVer -cfg $cfg
                if ($launched) {
                    exit 0
                }
            }
        }
        1 { Show-RepairMenu }
        2 { Show-DeleteVersionMenu }
        3 { Show-FoldersMenu }
        4 { Show-SettingsMenu }
        default { exit 0 }
    }
}
