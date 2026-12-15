<# :
@echo off
chcp 65001 >nul
title Mini Launcher Minecraft + Fabric

set "ROOT=%~dp0"
if "%ROOT:~-1%"=="\" set "ROOT=%ROOT:~0,-1%"
set "MC_DATA=%ROOT%\data"
if not exist "%MC_DATA%" mkdir "%MC_DATA%"

powershell -NoProfile -ExecutionPolicy Bypass -Command "Invoke-Expression ([System.IO.File]::ReadAllText('%~f0'))"
pause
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
$backupDir = Join-Path $dataDir 'backups'
$sharedDir = Join-Path $dataDir 'shared'
$configFile = Join-Path $dataDir 'config.json'

New-Item -ItemType Directory -Force -Path $libDir, (Join-Path $assetsDir 'indexes'), (Join-Path $assetsDir 'objects'), $javaDir, $backupDir, $sharedDir | Out-Null

# Domeny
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
$hostModrinth = @('api', 'modrinth', 'com') -join '.'

$msClientId = '00000000402b5328'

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
    $req.UserAgent = 'MiniLauncher/2.0'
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
        jvmPreset = 'Standard' # Standard, Aikar, ZGC
        debugConsole = $false
        syncSharedFiles = $true
        accountType = 'offline'
        msRefreshToken = ''
        mcAccessToken = ''
        mcUuid = ''
        mcName = ''
        lastVersion = ''
        lastLoader = 'fabric'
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

    Write-Host 'Autoryzacja Xbox Live...' -ForegroundColor Gray
    $xblBody = @{
        Properties = @{ AuthMethod = 'RPS'; SiteName = $hostXblAuth; RpsTicket = "d=$msAccessToken" }
        RelyingParty = "$proto$hostXblAuth/"; TokenType = 'JWT'
    } | ConvertTo-Json -Depth 4
    $xblResp = Invoke-RestMethod -Uri "$proto$hostXblAuth/user/authenticate" -Method Post -Body $xblBody -ContentType 'application/json'
    $xblToken = $xblResp.Token
    $uhs = $xblResp.DisplayClaims.xui[0].uhs

    Write-Host 'Autoryzacja XSTS...' -ForegroundColor Gray
    $xstsBody = @{
        Properties = @{ SandboxId = 'RETAIL'; UserTokens = @($xblToken) }
        RelyingParty = "rp://$hostMcServices/"; TokenType = 'JWT'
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

        Write-Host ''
        Write-Host "1. Otworz w przegladarce strone: $proto$hostMsLink/link" -ForegroundColor Yellow
        Write-Host "2. Wpisz ponizszy kod jednorazowy: $($dcResp.user_code)" -ForegroundColor Green
        Write-Host ''
        Write-Host 'Oczekiwanie na potwierdzenie logowania w przegladarce...' -ForegroundColor Gray

        try {
            Set-Clipboard -Value $dcResp.user_code -ErrorAction SilentlyContinue
            Write-Host '(Kod skopiowano automatycznie do schowka!)' -ForegroundColor DarkGray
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
                    Write-Host "`nKonto Microsoft polaczone! Weryfikacja profilu Minecraft..." -ForegroundColor Green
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
        Write-Host "`nBlad logowania Microsoft: $_" -ForegroundColor Red
        Read-Host 'Nacisnij ENTER, aby wrocic'
    }
}

function Refresh-MicrosoftSession {
    param($cfg)
    if ($cfg.accountType -ne 'microsoft' -or [string]::IsNullOrWhiteSpace($cfg.msRefreshToken)) { return $cfg }
    try {
        Write-Host 'Odswiezanie sesji konta Microsoft...' -ForegroundColor Gray
        $tokenUrl = "$proto$hostMsLogin/consumers/oauth2/v2.0/token"
        $tBody = @{
            client_id = $msClientId; grant_type = 'refresh_token'
            refresh_token = $cfg.msRefreshToken; scope = 'XboxLive.signin offline_access'
        }
        $tResp = Invoke-RestMethod -Uri $tokenUrl -Method Post -Body $tBody
        return (Complete-MicrosoftAuthChain -msAccessToken $tResp.access_token -msRefreshToken $tResp.refresh_token)
    } catch {
        Write-Host 'Nie udalo sie odswiezyc sesji Microsoft. Zaloguj sie ponownie w Ustawieniach.' -ForegroundColor Yellow
        return $cfg
    }
}

# --- ZARZĄDZANIE JAVĄ (8 / 17 / 25) ---

function Install-LocalJavaVersion {
    param([int]$MajorVersion = 25)
    $targetJavaDir = Join-Path $javaDir "$MajorVersion"
    if (Test-Path $targetJavaDir) {
        Remove-Item -Path $targetJavaDir -Recurse -Force -ErrorAction SilentlyContinue
    }
    New-Item -ItemType Directory -Force -Path $targetJavaDir | Out-Null

    $javaZip = Join-Path $dataDir "java${MajorVersion}_temp.zip"
    $urlJava = "$proto$hostAdoptium/v3/binary/latest/$MajorVersion/ga/windows/x64/jre/hotspot/normal/eclipse"

    Write-Host "Pobieranie wymaganej wersji Java $MajorVersion..." -ForegroundColor Yellow
    Download-FileWithProgress -Url $urlJava -OutFile $javaZip -Label "Java $MajorVersion JRE"
    Write-Host "Wypakowywanie Java $MajorVersion..." -ForegroundColor Gray
    Expand-Archive -Path $javaZip -DestinationPath $targetJavaDir -Force
    Remove-Item -Path $javaZip -Force -ErrorAction SilentlyContinue
    Write-Host "Java $MajorVersion gotowa!" -ForegroundColor Green
}

function Get-JavaExecutable {
    param(
        [int]$RequiredMajor = 25,
        [bool]$UseConsole = $false
    )
    $exeName = if ($UseConsole) { 'java.exe' } else { 'javaw.exe' }
    
    # Mapowanie nietypowych wersji na wspierane wydania LTS Adoptium
    $adoptiumVer = switch ($RequiredMajor) {
        { $_ -le 8 } { 8 }
        { $_ -le 17 } { 17 }
        default { 25 }
    }

    $verJavaDir = Join-Path $javaDir "$adoptiumVer"
    $localJava = Get-ChildItem -Path $verJavaDir -Filter $exeName -Recurse -ErrorAction SilentlyContinue | Select-Object -First 1
    if (-not $localJava) {
        Install-LocalJavaVersion -MajorVersion $adoptiumVer
        $localJava = Get-ChildItem -Path $verJavaDir -Filter $exeName -Recurse -ErrorAction SilentlyContinue | Select-Object -First 1
    }
    if ($localJava) { return $localJava.FullName }
    return $exeName
}

# --- MENEDŻER MODÓW I MODRINTH API ---

function Install-ModFromModrinth {
    param(
        [string]$ProjectSlug,
        [string]$McVersion,
        [string]$ModsDir
    )
    $headers = @{ 'User-Agent' = 'MiniLauncher/2.0 (contact@local.dev)' }
    $apiUrl = "$proto$hostModrinth/v2/project/$ProjectSlug/version?loaders=[%22fabric%22]&game_versions=[%22$McVersion%22]"
    try {
        $versions = Invoke-RestMethod -Uri $apiUrl -Headers $headers
        if (-not $versions -or $versions.Count -eq 0) {
            Write-Host "  [!] Brak wersji moda '$ProjectSlug' dla MC $McVersion." -ForegroundColor Yellow
            return $false
        }
        $latest = $versions[0]
        $fileObj = $latest.files | Where-Object { $_.primary -eq $true } | Select-Object -First 1
        if (-not $fileObj) { $fileObj = $latest.files[0] }

        $destFile = Join-Path $ModsDir $fileObj.filename
        if (Test-Path $destFile) {
            Write-Host "  [OK] $($fileObj.filename) juz istnieje." -ForegroundColor DarkGray
            return $true
        }
        Write-Host "  [+] Pobieranie: $($fileObj.filename)..." -ForegroundColor Cyan
        Invoke-WebRequest -Uri $fileObj.url -OutFile $destFile -Headers $headers
        return $true
    } catch {
        Write-Host "  [X] Blad pobierania '$ProjectSlug': $_" -ForegroundColor Red
        return $false
    }
}

function Show-ModManagerMenu {
    $installed = Get-InstalledVersions
    if ($installed.Count -eq 0) {
        Clear-Host
        Write-Host 'Najpierw uruchom lub utworz przynajmniej jedna wersje gry.' -ForegroundColor Yellow
        Read-Host 'Nacisnij ENTER, aby wrocic'
        return
    }
    $vIdx = Show-Menu -Title 'MENEDZER MODOW - WYBIERZ INSTANCJE' -Options ($installed + @('< Powrot'))
    if ($vIdx -lt 0 -or $vIdx -ge $installed.Count) { return }

    $ver = $installed[$vIdx]
    $modsDir = Join-Path (Join-Path $dataDir $ver) 'mods'
    New-Item -ItemType Directory -Force -Path $modsDir | Out-Null

    while ($true) {
        $opts = @(
            '1. Zainstaluj Fabric API (wymagane przez wiekszosc modow)',
            '2. Zainstaluj Pakiet Optymalizacji FPS (Sodium, Lithium, FerriteCore, Iris)',
            '3. Wyszukaj i pobierz mod z Modrinth po nazwie',
            '4. Wlacz / Wylacz zainstalowane mody (.jar <-> .disabled)',
            '5. Otworz folder mods w Eksploratorze',
            '< Powrot'
        )
        $c = Show-Menu -Title "MENEDZER MODOW | Wersja: $ver" -Options $opts
        switch ($c) {
            0 {
                Clear-Host
                Write-Host "Instalowanie Fabric API dla MC $ver..." -ForegroundColor Cyan
                Install-ModFromModrinth -ProjectSlug 'fabric-api' -McVersion $ver -ModsDir $modsDir | Out-Null
                Read-Host 'Nacisnij ENTER, aby kontynuowac'
            }
            1 {
                Clear-Host
                Write-Host "Instalowanie pakietu optymalizacji FPS dla MC $ver..." -ForegroundColor Cyan
                $fpsMods = @('fabric-api', 'sodium', 'lithium', 'ferrite-core', 'iris')
                foreach ($m in $fpsMods) {
                    Install-ModFromModrinth -ProjectSlug $m -McVersion $ver -ModsDir $modsDir | Out-Null
                }
                Write-Host 'Zakonczono instalacje pakietu FPS!' -ForegroundColor Green
                Read-Host 'Nacisnij ENTER, aby kontynuowac'
            }
            2 {
                Clear-Host
                Write-Host "=== SZUKAJ MODA NA MODRINTH (MC $ver) ===" -ForegroundColor Cyan
                $query = Read-Host 'Wpisz nazwe moda (np. sodium, journeymap, jei)'
                if (-not [string]::IsNullOrWhiteSpace($query)) {
                    $headers = @{ 'User-Agent' = 'MiniLauncher/2.0' }
                    $searchUrl = "$proto$hostModrinth/v2/search?query=$([uri]::EscapeDataString($query))&facets=[[%22categories:fabric%22],[%22versions:$ver%22]]&limit=10"
                    try {
                        $res = Invoke-RestMethod -Uri $searchUrl -Headers $headers
                        if ($res.hits.Count -eq 0) {
                            Write-Host 'Nie znaleziono modow pasujacych do zapytania.' -ForegroundColor Yellow
                            Read-Host 'Nacisnij ENTER'
                        } else {
                            $hitOpts = @()
                            foreach ($h in $res.hits) {
                                $hitOpts += "$($h.title) ($($h.slug)) - $($h.downloads) pobran"
                            }
                            $hitOpts += '< Anuluj'
                            $hc = Show-Menu -Title "WYNIKI WYSZUKIWANIA: $query" -Options $hitOpts
                            if ($hc -ge 0 -and $hc -lt $res.hits.Count) {
                                $chosenSlug = $res.hits[$hc].slug
                                Clear-Host
                                Install-ModFromModrinth -ProjectSlug $chosenSlug -McVersion $ver -ModsDir $modsDir | Out-Null
                                Read-Host 'Nacisnij ENTER'
                            }
                        }
                    } catch {
                        Write-Host "Blad API Modrinth: $_" -ForegroundColor Red
                        Read-Host 'Nacisnij ENTER'
                    }
                }
            }
            3 {
                # Przełączanie stanu modów
                $sel = 0
                [Console]::CursorVisible = $false
                try {
                    while ($true) {
                        $modFiles = @(Get-ChildItem -Path $modsDir -File | Where-Object { $_.Name -match '\.jar(\.disabled)?$' })
                        Clear-Host
                        Write-Host "==========================================================" -ForegroundColor Cyan
                        Write-Host "  WLACZ / WYLACZ MODY ($ver)" -ForegroundColor White
                        Write-Host "==========================================================" -ForegroundColor Cyan
                        Write-Host "  SPACJA / ENTER = przelacz | ESC = wroc" -ForegroundColor DarkGray
                        Write-Host ''

                        if ($modFiles.Count -eq 0) {
                            Write-Host '  Brak plikow .jar w folderze mods.' -ForegroundColor Yellow
                            [Console]::ReadKey($true) | Out-Null
                            break
                        }

                        if ($sel -ge $modFiles.Count) { $sel = $modFiles.Count - 1 }
                        for ($i = 0; $i -lt $modFiles.Count; $i++) {
                            $f = $modFiles[$i]
                            $isDisabled = $f.Name.EndsWith('.disabled')
                            $statusTag = if ($isDisabled) { '[WYLACZONY]' } else { '[WLACZONY] ' }
                            $cleanName = $f.Name -replace '\.disabled$', ''
                            $prefix = if ($i -eq $sel) { '  > ' } else { '    ' }
                            $color = if ($i -eq $sel) { 'Cyan' } elseif ($isDisabled) { 'DarkGray' } else { 'Green' }
                            Write-Host "$prefix$statusTag $cleanName" -ForegroundColor $color
                        }

                        $k = [Console]::ReadKey($true)
                        if ($k.Key -eq 'UpArrow') {
                            $sel--; if ($sel -lt 0) { $sel = $modFiles.Count - 1 }
                        } elseif ($k.Key -eq 'DownArrow') {
                            $sel++; if ($sel -ge $modFiles.Count) { $sel = 0 }
                        } elseif ($k.Key -eq 'Spacebar' -or $k.Key -eq 'Enter') {
                            $target = $modFiles[$sel]
                            if ($target.Name.EndsWith('.disabled')) {
                                $newName = $target.Name -replace '\.disabled$', ''
                            } else {
                                $newName = $target.Name + '.disabled'
                            }
                            Rename-Item -Path $target.FullName -NewName $newName -Force
                        } elseif ($k.Key -eq 'Escape') {
                            break
                        }
                    }
                } finally {
                    [Console]::CursorVisible = $true
                }
            }
            4 { Start-Process 'explorer.exe' -ArgumentList $modsDir }
            default { return }
        }
    }
}

# --- SYNCHRONIZACJA WSPÓLNYCH PLIKÓW (SERVERS.DAT & OPTIONS.TXT) ---

function Sync-SharedInstanceFiles {
    param([string]$VerDir, [string]$Direction = 'ToInstance')
    $files = @('servers.dat', 'options.txt')
    foreach ($file in $files) {
        $sharedPath = Join-Path $sharedDir $file
        $instPath = Join-Path $VerDir $file
        if ($Direction -eq 'ToInstance') {
            if (Test-Path $sharedPath) {
                Copy-Item -Path $sharedPath -Destination $instPath -Force -ErrorAction SilentlyContinue
            }
        } elseif ($Direction -eq 'FromInstance') {
            if (Test-Path $instPath) {
                Copy-Item -Path $instPath -Destination $sharedPath -Force -ErrorAction SilentlyContinue
            }
        }
    }
}

# --- URUCHAMIANIE INSTANCJI (FABRIC / VANILLA + WIELOWĄTKOWOŚĆ) ---

function Start-MinecraftInstance {
    param(
        [string]$ver,
        [string]$loaderType = 'fabric', # 'fabric' lub 'vanilla'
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

        Write-Host "Przygotowywanie wersji: $ver [$($loaderType.ToUpper())]" -ForegroundColor Cyan
        Write-Host '1/5 Pobieranie manifestu wersji Minecraft...' -ForegroundColor Gray
        $manifest = Invoke-RestMethod -Uri $urlManifest
        $vEntry = $manifest.versions | Where-Object { $_.id -eq $ver }
        if (-not $vEntry) { throw "Nie znaleziono wersji Minecrafta o nazwie: $ver" }
        $vJson = Invoke-RestMethod -Uri $vEntry.url

        # Sprawdzenie wymaganej wersji Javy z pliku JSON
        $reqJavaMajor = if ($vJson.javaVersion.majorVersion) { [int]$vJson.javaVersion.majorVersion } else { 25 }
        Write-Host "    Wymagana wersja Javy: Java $reqJavaMajor" -ForegroundColor DarkCyan

        $clientJar = Join-Path $verDir ($ver + '.jar')
        if (-not (Test-FileSha1 -Path $clientJar -ExpectedHash $vJson.downloads.client.sha1)) {
            Download-FileWithProgress -Url $vJson.downloads.client.url -OutFile $clientJar -Label '2/5 Klient gry   '
        } else {
            Write-Host '2/5 Klient gry zweryfikowany (SHA-1 OK).' -ForegroundColor DarkGray
        }

        Write-Host '3/5 Sprawdzanie bibliotek Minecrafta (SHA-1)...' -ForegroundColor Gray
        $cpList = @($clientJar)
        $validLibs = @()
        foreach ($lib in $vJson.libraries) {
            $allow = $true
            if ($lib.rules) {
                $allow = $false
                foreach ($r in $lib.rules) {
                    if (-not $r.os -or $r.os.name -eq 'windows') { $allow = ($r.action -eq 'allow') }
                }
            }
            if ($allow -and $lib.downloads.artifact) { $validLibs += $lib.downloads.artifact }
        }

        $libIdx = 0
        $libTotal = $validLibs.Count
        foreach ($art in $validLibs) {
            $libIdx++
            $dest = Join-Path $libDir ($art.path -replace '/', '\')
            if (-not (Test-FileSha1 -Path $dest -ExpectedHash $art.sha1)) {
                New-Item -ItemType Directory -Force -Path (Split-Path $dest) | Out-Null
                Invoke-WebRequest -Uri $art.url -OutFile $dest
            }
            $cpList += $dest
            if ($art.path -match 'natives-windows') {
                tar -xf $dest -C $nativesDir 2>$null
            }
            Show-ProgressBar -Label 'Biblioteki MC' -Current $libIdx -Total $libTotal
        }

        # Krok 4: Fabric lub Vanilla
        $mainClass = $vJson.mainClass
        if ($loaderType -eq 'fabric' -or $onlyRepairFabric) {
            Write-Host '4/5 Pobieranie / weryfikacja Fabric Loadera...' -ForegroundColor Gray
            $fabricLoaders = Invoke-RestMethod -Uri $urlFabricMeta
            if (-not $fabricLoaders -or $fabricLoaders.Count -eq 0) {
                throw "Brak dostepnego Fabric Loadera dla wersji: $ver (sprobuj uruchomic jako Vanilla)"
            }
            $loaderVer = $fabricLoaders[0].loader.version
            Write-Host "    Wersja Fabric Loader: $loaderVer" -ForegroundColor DarkCyan
            $fabricProfile = Invoke-RestMethod -Uri "$urlFabricMeta/$loaderVer/profile/json"
            $mainClass = $fabricProfile.mainClass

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
                return
            }
        } else {
            Write-Host '4/5 Tryb Vanilla - pomijanie Fabric Loadera.' -ForegroundColor DarkGray
        }

        # Krok 5: Równoległe pobieranie zasobów (Assets) z weryfikacją SHA-1
        Write-Host '5/5 Sprawdzanie zasobow (wielowatkowe + SHA-1)...' -ForegroundColor Gray
        $idxUrl = $vJson.assetIndex.url
        $idxId = $vJson.assetIndex.id
        $idxFile = Join-Path $assetsDir ('indexes\' + $idxId + '.json')
        if (-not (Test-Path $idxFile)) {
            Invoke-WebRequest -Uri $idxUrl -OutFile $idxFile
        }
        $idxJson = Get-Content $idxFile -Raw | ConvertFrom-Json
        $allAssets = @($idxJson.objects.PSObject.Properties)

        # Filtrowanie brakujących lub uszkodzonych plików przed uruchomieniem wątków
        $missingAssets = @()
        foreach ($prop in $allAssets) {
            $hash = $prop.Value.hash
            $sub = $hash.Substring(0, 2)
            $objFile = Join-Path $assetsDir ('objects\' + $sub + '\' + $hash)
            if (-not (Test-FileSha1 -Path $objFile -ExpectedHash $hash)) {
                $missingAssets += [PSCustomObject]@{
                    Url = ($urlResources + $sub + '/' + $hash)
                    Dest = $objFile
                }
            }
        }

        if ($missingAssets.Count -gt 0) {
            Write-Host "    Do pobrania: $($missingAssets.Count) plikow zasobow..." -ForegroundColor Cyan
            $pool = [runspacefactory]::CreateRunspacePool(1, 8)
            $pool.Open()
            $jobs = @()
            $scriptBlock = {
                param($url, $dest)
                $dir = [System.IO.Path]::GetDirectoryName($dest)
                if (-not [System.IO.Directory]::Exists($dir)) {
                    [System.IO.Directory]::CreateDirectory($dir) | Out-Null
                }
                $wc = New-Object System.Net.WebClient
                $wc.DownloadFile($url, $dest)
                $wc.Dispose()
            }

            foreach ($item in $missingAssets) {
                $ps = [powershell]::Create().AddScript($scriptBlock).AddArgument($item.Url).AddArgument($item.Dest)
                $ps.RunspacePool = $pool
                $jobs += [PSCustomObject]@{ Pipe = $ps; Handle = $ps.BeginInvoke() }
            }

            $totalJobs = $jobs.Count
            while ($true) {
                $done = ($jobs | Where-Object { $_.Handle.IsCompleted }).Count
                Show-ProgressBar -Label 'Zasoby gry   ' -Current $done -Total $totalJobs
                if ($done -ge $totalJobs) { break }
                Start-Sleep -Milliseconds 150
            }

            foreach ($j in $jobs) {
                $j.Pipe.EndInvoke($j.Handle)
                $j.Pipe.Dispose()
            }
            $pool.Close()
            $pool.Dispose()
        } else {
            Write-Host '    Wszystkie zasoby sa aktualne (SHA-1 OK).' -ForegroundColor DarkGray
        }

        # Dobór Javy i budowa argumentów JVM
        $javaExe = Get-JavaExecutable -RequiredMajor $reqJavaMajor -UseConsole $cfg.debugConsole

        $jvmArgs = @("-Xmx$($cfg.ram)")
        if ($cfg.jvmPreset -eq 'Aikar') {
            $jvmArgs += @(
                '-XX:+UseG1GC', '-XX:+ParallelRefProcEnabled', '-XX:MaxGCPauseMillis=200',
                '-XX:+UnlockExperimentalVMOptions', '-XX:+DisableExplicitGC', '-XX:G1NewSizePercent=30',
                '-XX:G1MaxNewSizePercent=40', '-XX:G1HeapRegionSize=8M', '-XX:ReservePercent=20',
                '-XX:InitiatingHeapOccupancyPercent=15'
            )
        } elseif ($cfg.jvmPreset -eq 'ZGC' -and $reqJavaMajor -ge 21) {
            $jvmArgs += @('-XX:+UseZGC', '-XX:+ZGenerational')
        }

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

        # Zapis ostatnio granej wersji
        $cfg.lastVersion = $ver
        $cfg.lastLoader = $loaderType
        Save-LauncherConfig $cfg

        # Synchronizacja wspólnych plików PRZED startem
        if ($cfg.syncSharedFiles) {
            Sync-SharedInstanceFiles -VerDir $verDir -Direction 'ToInstance'
        }

        $cp = $cpList -join ';'
        $argsList = $jvmArgs + @(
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

        Write-Host ''
        Write-Host "Uruchamianie Minecrafta jako: $playNick ($userType) | Silnik: $($loaderType.ToUpper()) | RAM: $($cfg.ram) ($($cfg.jvmPreset))" -ForegroundColor Green
        Write-Host 'Okno launchera pozostaje otwarte. Czekam na zakonczenie gry...' -ForegroundColor Yellow

        if ($cfg.debugConsole) {
            Write-Host '--- KONSOLA DEBUGOWANIA GRY ---' -ForegroundColor DarkGray
            & $javaExe @argsList
            Write-Host '--- GRA ZAKONCZONA ---' -ForegroundColor DarkGray
        } else {
            $proc = Start-Process -FilePath $javaExe -ArgumentList $argsList -WorkingDirectory $verDir -PassThru
            $proc.WaitForExit()
        }

        # Synchronizacja wspólnych plików PO zamknięciu gry
        if ($cfg.syncSharedFiles) {
            Sync-SharedInstanceFiles -VerDir $verDir -Direction 'FromInstance'
        }

        Write-Host ''
        Write-Host 'Minecraft zostal zamkniety.' -ForegroundColor Cyan
        Read-Host 'Nacisnij ENTER, aby wrocic do menu launchera'
    } catch {
        Write-Host ''
        Write-Host "BLAD: $_" -ForegroundColor Red
        Read-Host 'Nacisnij ENTER, aby wrocic do menu'
    }
}

# --- INTERAKTYWNE MENU ---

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
                'UpArrow' { $selected--; if ($selected -lt 0) { $selected = $Options.Count - 1 } }
                'DownArrow' { $selected++; if ($selected -ge $Options.Count) { $selected = 0 } }
                'Enter' { return $selected }
                'Escape' { return -1 }
            }
        }
    } finally {
        [Console]::CursorVisible = $true
    }
}

function Select-MinecraftVersion {
    param([string]$MenuTitle = 'WYBIERZ WERSJE MINECRAFTA')
    $popularVersions = @(
        '1.21.4', '1.21.1', '1.20.4', '1.20.1', '1.19.4',
        '1.18.2', '1.16.5', '1.12.2', '1.8.9',
        '[Custom - Wpisz wlasna wersje / snapshot]',
        '< Powrot'
    )
    $choice = Show-Menu -Title $MenuTitle -Options $popularVersions
    if ($choice -eq -1 -or $choice -eq ($popularVersions.Count - 1)) { return $null }
    if ($choice -eq ($popularVersions.Count - 2)) {
        Clear-Host
        Write-Host '=== WLASNA WERSJA MINECRAFTA ===' -ForegroundColor Cyan
        $customVer = Read-Host 'Podaj dokladny numer wersji (np. 1.21.5, 25w14a)'
        if ([string]::IsNullOrWhiteSpace($customVer)) { return $null }
        return $customVer.Trim()
    }
    return $popularVersions[$choice]
}

function Select-LoaderType {
    param([string]$Version)
    $opts = @(
        "Uruchom z Fabric Loader (Mody)",
        "Uruchom czysta wersje (Vanilla)",
        "< Anuluj"
    )
    $c = Show-Menu -Title "WYBIERZ SILNIK DLA WERSJI $Version" -Options $opts
    switch ($c) {
        0 { return 'fabric' }
        1 { return 'vanilla' }
        default { return $null }
    }
}

function Get-InstalledVersions {
    $excluded = @('libraries', 'assets', 'java', 'backups', 'shared')
    $dirs = Get-ChildItem -Path $dataDir -Directory -ErrorAction SilentlyContinue | Where-Object { $excluded -notcontains $_.Name }
    return @($dirs | Select-Object -ExpandProperty Name)
}

# --- MENU NARZĘDZIOWE, BACKUPÓW I NAPRAWY ---

function Show-BackupMenu {
    $installed = Get-InstalledVersions
    if ($installed.Count -eq 0) {
        Clear-Host
        Write-Host 'Brak zainstalowanych wersji.' -ForegroundColor Yellow
        Read-Host 'Nacisnij ENTER'
        return
    }
    $c = Show-Menu -Title 'KOPIA ZAPASOWA SWIATOW (BACKUP)' -Options ($installed + @('Otworz folder backups', '< Powrot'))
    if ($c -lt 0 -or $c -eq ($installed.Count + 1)) { return }
    if ($c -eq $installed.Count) {
        Start-Process 'explorer.exe' -ArgumentList $backupDir
        return
    }

    $ver = $installed[$c]
    $savesPath = Join-Path (Join-Path $dataDir $ver) 'saves'
    Clear-Host
    if (-not (Test-Path $savesPath) -or (Get-ChildItem $savesPath).Count -eq 0) {
        Write-Host "Folder saves dla wersji $ver jest pusty!" -ForegroundColor Yellow
    } else {
        $dateStr = Get-Date -Format 'yyyy-MM-dd_HH-mm'
        $zipName = "backup_${ver}_${dateStr}.zip"
        $zipPath = Join-Path $backupDir $zipName
        Write-Host "Pakowanie swiatow wersji $ver do pliku $zipName..." -ForegroundColor Cyan
        Compress-Archive -Path "$savesPath\*" -DestinationPath $zipPath -Force
        Write-Host "Kopia zapasowa zapisana w: data\backups\$zipName" -ForegroundColor Green
    }
    Read-Host 'Nacisnij ENTER, aby kontynuowac'
}

function Show-RepairMenu {
    while ($true) {
        $opts = @(
            '1. Reinstalacja lokalnej Javy (Java 8 / 17 / 25)',
            '2. Reinstalacja Fabric Loadera dla wybranej wersji',
            '3. Naprawa uszkodzonych plikow zasobow (Assets / Libraries / Natives)',
            '< Powrot'
        )
        $c = Show-Menu -Title 'NAPRAW MINECRAFT' -Options $opts
        switch ($c) {
            0 {
                $jc = Show-Menu -Title 'WYBIERZ WERSJE JAVY DO REINSTALACJI' -Options @('Java 25 (MC 1.20.5+)', 'Java 17 (MC 1.17 - 1.20.4)', 'Java 8 (MC 1.16.5 i starsze)', '< Anuluj')
                Clear-Host
                if ($jc -eq 0) { Install-LocalJavaVersion -MajorVersion 25; Read-Host 'ENTER' }
                elseif ($jc -eq 1) { Install-LocalJavaVersion -MajorVersion 17; Read-Host 'ENTER' }
                elseif ($jc -eq 2) { Install-LocalJavaVersion -MajorVersion 8; Read-Host 'ENTER' }
            }
            1 {
                $ver = Select-MinecraftVersion -MenuTitle 'REINSTALACJA FABRICA - WYBIERZ WERSJE'
                if ($ver) {
                    $cfg = Get-LauncherConfig
                    Start-MinecraftInstance -ver $ver -cfg $cfg -onlyRepairFabric $true
                }
            }
            2 {
                Clear-Host
                Write-Host '=== NAPRAWA ZASOBOW I BIBLIOTEK ===' -ForegroundColor Cyan
                Get-ChildItem -Path $assetsDir, $libDir -File -Recurse -ErrorAction SilentlyContinue | Where-Object { $_.Length -eq 0 } | Remove-Item -Force -ErrorAction SilentlyContinue
                Get-ChildItem -Path $dataDir -Filter 'natives' -Directory -Recurse -ErrorAction SilentlyContinue | Remove-Item -Recurse -Force -ErrorAction SilentlyContinue
                Write-Host 'Gotowe! Brakujace/uszkodzone pliki zostana pobrane przy kolejnym starcie.' -ForegroundColor Green
                Read-Host 'Nacisnij ENTER, aby kontynuowac'
            }
            default { return }
        }
    }
}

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
        Remove-Item -Path (Join-Path $targetDir ($targetVer + '.jar')) -Force -ErrorAction SilentlyContinue
        Remove-Item -Path (Join-Path $targetDir 'natives') -Recurse -Force -ErrorAction SilentlyContinue

        Clear-Host
        Write-Host "Usunieto pliki silnika dla $targetVer. Swiaty i mody zostaly zachowane!" -ForegroundColor Green
        Read-Host 'Nacisnij ENTER, aby kontynuowac'
    }
}

function Show-FoldersMenu {
    while ($true) {
        $opts = @(
            '1. Folder glowny (tam gdzie launcher.bat)',
            '2. Folder danych (data)',
            '3. Folder wybranej instancji (swiaty, mody, screeny)',
            '< Powrot'
        )
        $c = Show-Menu -Title 'OTWORZ FOLDER' -Options $opts
        switch ($c) {
            0 { Start-Process 'explorer.exe' -ArgumentList $rootDir }
            1 { Start-Process 'explorer.exe' -ArgumentList $dataDir }
            2 {
                $installed = Get-InstalledVersions
                if ($installed.Count -gt 0) {
                    $ic = Show-Menu -Title 'WYBIERZ INSTANCJE' -Options ($installed + @('< Powrot'))
                    if ($ic -ge 0 -and $ic -lt $installed.Count) {
                        Start-Process 'explorer.exe' -ArgumentList (Join-Path $dataDir $installed[$ic])
                    }
                }
            }
            default { return }
        }
    }
}

function Show-AccountsMenu {
    while ($true) {
        $cfg = Get-LauncherConfig
        $status = if ($cfg.accountType -eq 'microsoft' -and $cfg.mcName) { "Microsoft Premium ($($cfg.mcName))" } else { "Offline ($($cfg.nick))" }
        $opts = @(
            '1. Zaloguj kontem Microsoft (Premium)',
            '2. Przelacz na tryb Offline / Zmien nick offline',
            '3. Wyloguj konto Microsoft',
            '< Powrot'
        )
        $c = Show-Menu -Title "KONTA GRACZA | Aktywne: $status" -Options $opts
        switch ($c) {
            0 { Login-MicrosoftAccount }
            1 {
                Clear-Host
                Write-Host "Obecny nick offline: $($cfg.nick)" -ForegroundColor Cyan
                $newNick = Read-Host 'Wpisz nick gracza (lub ENTER aby zachowac)'
                if (-not [string]::IsNullOrWhiteSpace($newNick)) { $cfg.nick = $newNick.Trim() }
                $cfg.accountType = 'offline'
                Save-LauncherConfig $cfg
            }
            2 {
                $cfg.accountType = 'offline'; $cfg.msRefreshToken = ''; $cfg.mcAccessToken = ''; $cfg.mcUuid = ''; $cfg.mcName = ''
                Save-LauncherConfig $cfg
                Clear-Host
                Write-Host 'Wylogowano z konta Microsoft.' -ForegroundColor Yellow
                Read-Host 'Nacisnij ENTER'
            }
            default { return }
        }
    }
}

function Show-SettingsMenu {
    while ($true) {
        $cfg = Get-LauncherConfig
        $accLabel = if ($cfg.accountType -eq 'microsoft') { "MS: $($cfg.mcName)" } else { "Offline: $($cfg.nick)" }
        $dbgLabel = if ($cfg.debugConsole) { 'WLACZONA (java.exe)' } else { 'WYLACZONA (javaw.exe)' }
        $syncLabel = if ($cfg.syncSharedFiles) { 'WLACZONA' } else { 'WYLACZONA' }

        $opts = @(
            "1. Zarzadzanie kontem ($accLabel)",
            "2. Ilosc przydzielonego RAM-u (Obecnie: $($cfg.ram))",
            "3. Preset flag optymalizacyjnych JVM (Obecnie: $($cfg.jvmPreset))",
            "4. Konsola debugowania / Logi na zywo: $dbgLabel",
            "5. Wspolne serwery i ustawienia miedzy wersjami: $syncLabel",
            '< Powrot'
        )
        $c = Show-Menu -Title 'USTAWIENIA LAUNCHERA' -Options $opts
        switch ($c) {
            0 { Show-AccountsMenu }
            1 {
                $ramOpts = @('2G', '4G', '6G', '8G', '12G', '16G', '< Anuluj')
                $rc = Show-Menu -Title 'WYBIERZ ILOSC PAMIECI RAM' -Options $ramOpts
                if ($rc -ge 0 -and $rc -lt 6) { $cfg.ram = $ramOpts[$rc]; Save-LauncherConfig $cfg }
            }
            2 {
                $jvmOpts = @(
                    'Standard (Domyslne ustawienia Javy)',
                    'Aikar (G1GC - redukcja scinek przy chunkach)',
                    'ZGC (Generational ZGC - dla Javy 21+ / MC 1.20.5+)',
                    '< Anuluj'
                )
                $jc = Show-Menu -Title 'WYBIERZ PRESET FLAG JVM' -Options $jvmOpts
                if ($jc -eq 0) { $cfg.jvmPreset = 'Standard'; Save-LauncherConfig $cfg }
                elseif ($jc -eq 1) { $cfg.jvmPreset = 'Aikar'; Save-LauncherConfig $cfg }
                elseif ($jc -eq 2) { $cfg.jvmPreset = 'ZGC'; Save-LauncherConfig $cfg }
            }
            3 {
                $cfg.debugConsole = -not $cfg.debugConsole
                Save-LauncherConfig $cfg
            }
            4 {
                $cfg.syncSharedFiles = -not $cfg.syncSharedFiles
                Save-LauncherConfig $cfg
            }
            default { return }
        }
    }
}

# --- GŁÓWNA PĘTLA PROGRAMU ---

while ($true) {
    $cfg = Get-LauncherConfig
    $accInfo = if ($cfg.accountType -eq 'microsoft') { "MS: $($cfg.mcName)" } else { "Offline: $($cfg.nick)" }
    $hasQuickStart = -not [string]::IsNullOrWhiteSpace($cfg.lastVersion)

    $mainOptions = @()
    if ($hasQuickStart) {
        $mainOptions += "Graj dalej [$($cfg.lastVersion) | $($cfg.lastLoader.ToUpper())] ($accInfo)"
    }
    $mainOptions += @(
        "Wybierz wersje i uruchom [$accInfo | RAM: $($cfg.ram)]",
        'Menedzer modow (Modrinth API / Pakiet FPS / Wlacz-Wylacz)',
        'Kopia zapasowa swiatow (Backup .zip)',
        'Napraw Minecraft (Java 8/17/25 / Fabric / Zasoby)',
        'Usun pliki wersji (zachowuje swiaty i mody)',
        'Otworz folder (Glowny / Data / Instancji)',
        'Konta i Ustawienia (Microsoft / RAM / Flagi JVM / Logi)',
        'Wyjscie'
    )

    $choice = Show-Menu -Title 'MINI LAUNCHER MINECRAFT + FABRIC' -Options $mainOptions

    # Przesunięcie indeksów, jeśli widoczna jest opcja "Graj dalej"
    $offset = if ($hasQuickStart) { 1 } else { 0 }

    if ($hasQuickStart -and $choice -eq 0) {
        Start-MinecraftInstance -ver $cfg.lastVersion -loaderType $cfg.lastLoader -cfg $cfg
    }
    elseif ($choice -eq (0 + $offset)) {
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
            $loader = Select-LoaderType -Version $selectedVer
            if ($loader) {
                Start-MinecraftInstance -ver $selectedVer -loaderType $loader -cfg $cfg
            }
        }
    }
    elseif ($choice -eq (1 + $offset)) { Show-ModManagerMenu }
    elseif ($choice -eq (2 + $offset)) { Show-BackupMenu }
    elseif ($choice -eq (3 + $offset)) { Show-RepairMenu }
    elseif ($choice -eq (4 + $offset)) { Show-DeleteVersionMenu }
    elseif ($choice -eq (5 + $offset)) { Show-FoldersMenu }
    elseif ($choice -eq (6 + $offset)) { Show-SettingsMenu }
    else { exit 0 }
}