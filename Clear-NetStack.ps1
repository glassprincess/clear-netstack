#Requires -Version 5.1
<#
.SYNOPSIS
    Жёсткая очистка сетевых настроек Windows.

.DESCRIPTION
    Сбрасывает кэши DNS, ARP и NetBIOS, прокси WinHTTP/WinINET, Winsock,
    стек IPv4/IPv6, возвращает DNS-серверы адаптеров на DHCP и пересоздаёт
    IP-аренду. Сам запрашивает права администратора через UAC; после сброса
    стека нужна перезагрузка.

    ВНИМАНИЕ: сброс TCP/IP может обнулить статические IP, DNS и маршруты.
    Перед изменениями скрипт сохраняет снимок конфигурации в бэкап.

    Создаёт:
      %ProgramData%\NetReset\netreset-<время>.log   — полный лог
      %ProgramData%\NetReset\backup-<время>\        — снимок конфигурации и бэкапы

    Параметры:
      -ResetFirewall       сбросить Windows Firewall к заводским правилам (с экспортом .wfw)
      -ResetHosts          вернуть файл hosts к стандартному виду (с копией .bak)
      -Restart             перезагрузить ПК сразу после очистки
      -AllowRdpDisconnect  разрешить release/renew внутри RDP-сессии
      -WhatIf              показать план без выполнения

.EXAMPLE
    irm https://raw.githubusercontent.com/glassprincess/clear-netstack/main/Clear-NetStack.ps1 | iex

.EXAMPLE
    powershell -ExecutionPolicy Bypass -File .\Clear-NetStack.ps1 -WhatIf

.EXAMPLE
    powershell -ExecutionPolicy Bypass -File .\Clear-NetStack.ps1

.EXAMPLE
    powershell -ExecutionPolicy Bypass -File .\Clear-NetStack.ps1 -ResetFirewall -ResetHosts -Restart
#>
param(
    [switch]$ResetFirewall,
    [switch]$ResetHosts,
    [switch]$Restart,
    [switch]$AllowRdpDisconnect,
    [switch]$WhatIf
)

$rawUrl = 'https://raw.githubusercontent.com/glassprincess/clear-netstack/main/Clear-NetStack.ps1'
$principal = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    $extra = @()
    if ($ResetFirewall) { $extra += '-ResetFirewall' }
    if ($ResetHosts) { $extra += '-ResetHosts' }
    if ($Restart) { $extra += '-Restart' }
    if ($AllowRdpDisconnect) { $extra += '-AllowRdpDisconnect' }
    if ($WhatIf) { $extra += '-WhatIf' }

    if ($PSCommandPath) {
        $argLine = '-NoExit -NoProfile -ExecutionPolicy Bypass -File "{0}"' -f $PSCommandPath
        if ($extra) { $argLine += ' ' + ($extra -join ' ') }
    }
    else {
        $command = "& ([scriptblock]::Create((irm '{0}')))" -f $rawUrl
        if ($extra) { $command += ' ' + ($extra -join ' ') }
        $argLine = '-NoExit -NoProfile -ExecutionPolicy Bypass -Command "{0}"' -f $command
    }

    Write-Host 'Требуются права администратора. Запрашиваю UAC...' -ForegroundColor Yellow
    try {
        Start-Process -FilePath 'powershell.exe' -Verb RunAs -ArgumentList $argLine -ErrorAction Stop
    }
    catch {
        Write-Warning "Повысить права не удалось: $($_.Exception.Message)"
    }
    return
}

$ErrorActionPreference = 'Continue'
$script:NeedsReboot = $false

$stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$rootDir = Join-Path $env:ProgramData 'NetReset'
$backupDir = Join-Path $rootDir "backup-$stamp"
$logPath = Join-Path $rootDir "netreset-$stamp.log"
New-Item -Path $rootDir -ItemType Directory -Force -WhatIf:$false | Out-Null
Start-Transcript -Path $logPath -WhatIf:$false | Out-Null
Write-Warning 'Жёсткий сброс сети: статические IP/DNS/маршруты могут быть потеряны. Снимок конфигурации будет сохранён в бэкап.'

function New-BackupDir {
    New-Item -Path $backupDir -ItemType Directory -Force | Out-Null
}

function Invoke-Cmd {
    param(
        [Parameter(Mandatory)][string]$Exe,
        [Parameter(Mandatory)][string[]]$CmdArgs
    )
    Write-Host ("    > {0} {1}" -f $Exe, ($CmdArgs -join ' ')) -ForegroundColor DarkGray
    $output = & $Exe @CmdArgs 2>&1
    foreach ($line in $output) { Write-Host "      $line" }
    if ($LASTEXITCODE -ne 0) {
        Write-Warning ("{0} {1}: код {2}" -f $Exe, ($CmdArgs -join ' '), $LASTEXITCODE)
    }
}

function Invoke-Step {
    param(
        [Parameter(Mandatory)][string]$Title,
        [Parameter(Mandatory)][scriptblock]$Body
    )
    if ($WhatIf) {
        Write-Host ''
        Write-Host "==> [WHATIF] $Title" -ForegroundColor Yellow
        return
    }
    Write-Host ''
    Write-Host "==> $Title" -ForegroundColor Cyan
    try { & $Body } catch { Write-Warning ("{0}: {1}" -f $Title, $_.Exception.Message) }
}

Invoke-Step 'Снимок текущей сетевой конфигурации' {
    New-BackupDir
    $configDump = Join-Path $backupDir 'net-config.txt'
    ipconfig /all | Out-File -FilePath $configDump -Encoding Unicode
    route print | Out-File -FilePath $configDump -Append -Encoding Unicode
    netsh int ip show config | Out-File -FilePath $configDump -Append -Encoding Unicode
    netsh winhttp show proxy | Out-File -FilePath $configDump -Append -Encoding Unicode
}

Invoke-Step 'Кэши DNS, ARP и NetBIOS' {
    Invoke-Cmd -Exe 'ipconfig' -CmdArgs '/flushdns'
    Invoke-Cmd -Exe 'netsh' -CmdArgs 'interface', 'ip', 'delete', 'arpcache'
    Invoke-Cmd -Exe 'nbtstat' -CmdArgs '-R'
    Restart-Service -Name Dnscache -Force -ErrorAction Stop
}

Invoke-Step 'Прокси WinHTTP и WinINET' {
    New-BackupDir
    Invoke-Cmd -Exe 'netsh' -CmdArgs 'winhttp', 'reset', 'proxy'
    $regBackup = Join-Path $backupDir 'internet-settings.reg'
    Invoke-Cmd -Exe 'reg' -CmdArgs 'export', 'HKCU\Software\Microsoft\Windows\CurrentVersion\Internet Settings', $regBackup, '/y'
    $inet = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings'
    Set-ItemProperty -Path $inet -Name ProxyEnable -Value 0 -Type DWord
    foreach ($name in 'ProxyServer', 'ProxyOverride', 'AutoConfigURL', 'AutoDetect') {
        Remove-ItemProperty -Path $inet -Name $name -ErrorAction SilentlyContinue
    }
    Remove-Item -Path (Join-Path $inet 'Connections') -Recurse -Force -ErrorAction SilentlyContinue
}

Invoke-Step 'DNS-серверы адаптеров на автоматические (DHCP)' {
    $current = @(Get-DnsClientServerAddress | Where-Object { $_.ServerAddresses.Count -gt 0 })
    foreach ($entry in $current) {
        Write-Host ("    {0} [{1}]: {2}" -f $entry.InterfaceAlias, $entry.AddressFamily, ($entry.ServerAddresses -join ', '))
    }
    foreach ($index in ($current.InterfaceIndex | Sort-Object -Unique)) {
        try {
            Set-DnsClientServerAddress -InterfaceIndex $index -ResetServerAddresses -ErrorAction Stop
        }
        catch {
            Write-Warning ("Не удалось сбросить DNS для интерфейса {0}: {1}" -f $index, $_.Exception.Message)
        }
    }
}

Invoke-Step 'Сброс Winsock и стека TCP/IP (нужна перезагрузка)' {
    New-BackupDir
    Invoke-Cmd -Exe 'netsh' -CmdArgs 'winsock', 'reset'
    Invoke-Cmd -Exe 'netsh' -CmdArgs 'int', 'ip', 'reset', (Join-Path $backupDir 'ip-reset.log')
    Invoke-Cmd -Exe 'netsh' -CmdArgs 'int', 'ipv6', 'reset'
    $script:NeedsReboot = $true
}

Invoke-Step 'Пересоздание IP-аренды (DHCP)' {
    if ($env:SESSIONNAME -like 'RDP*' -and -not $AllowRdpDisconnect) {
        Write-Warning 'Сессия RDP: release/renew пропущен, иначе подключение оборвётся. Запустите локально или добавьте -AllowRdpDisconnect.'
        return
    }
    $dhcp = @(Get-NetIPInterface -Dhcp Enabled -ErrorAction SilentlyContinue |
        Where-Object { $_.ConnectionState -eq 'Connected' })
    if ($dhcp.Count -eq 0) {
        Write-Host '    Подключённых DHCP-интерфейсов нет — release/renew пропущен.'
    }
    else {
        Invoke-Cmd -Exe 'ipconfig' -CmdArgs '/release'
        Start-Sleep -Seconds 2
        Invoke-Cmd -Exe 'ipconfig' -CmdArgs '/renew'
    }
    Invoke-Cmd -Exe 'ipconfig' -CmdArgs '/registerdns'
}

if ($ResetFirewall) {
    Invoke-Step 'Сброс Windows Firewall (с бэкапом)' {
        New-BackupDir
        $fwBackup = Join-Path $backupDir 'firewall.wfw'
        Invoke-Cmd -Exe 'netsh' -CmdArgs 'advfirewall', 'export', $fwBackup
        if (-not (Test-Path $fwBackup) -or (Get-Item $fwBackup).Length -eq 0) {
            Write-Warning 'Экспорт правил firewall не удался — сброс firewall пропущен.'
            return
        }
        Invoke-Cmd -Exe 'netsh' -CmdArgs 'advfirewall', 'reset'
    }
}

if ($ResetHosts) {
    Invoke-Step 'Восстановление файла hosts (с бэкапом)' {
        New-BackupDir
        $hostsPath = Join-Path $env:SystemRoot 'System32\drivers\etc\hosts'
        Copy-Item -Path $hostsPath -Destination (Join-Path $backupDir 'hosts.bak') -Force
        $hostsDefault = @'
# Standard Windows hosts file, restored by Clear-NetStack.ps1
127.0.0.1 localhost
::1 localhost
'@
        Set-Content -Path $hostsPath -Value $hostsDefault -Encoding Ascii
    }
}

Stop-Transcript | Out-Null
Write-Host ''
Write-Host "Лог: $logPath" -ForegroundColor Green
if (Test-Path $backupDir) {
    Write-Host "Бэкапы: $backupDir" -ForegroundColor Green
}

if ($script:NeedsReboot) {
    if ($Restart) {
        Write-Host 'Перезагрузка...' -ForegroundColor Yellow
        Restart-Computer -Force
    }
    else {
        Write-Warning 'Сброс Winsock/TCP-IP вступит в силу после перезагрузки.'
    }
}
