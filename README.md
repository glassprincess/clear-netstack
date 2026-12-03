# Clear-NetStack

Жёсткий сброс сети Windows через PowerShell: кэши DNS/ARP/NetBIOS, прокси, Winsock, TCP/IP, DNS-серверы и DHCP-аренда. Права администратора запрашиваются автоматически через UAC.

## Запуск одной командой

```powershell
irm https://raw.githubusercontent.com/glassprincess/clear-netstack/main/Clear-NetStack.ps1 | iex
```

Вставьте в PowerShell, нажмите Enter и подтвердите UAC. Дальше скрипт выполнится с правами администратора (при необходимости — в новом окне).

### Предпросмотр без изменений

```powershell
& ([scriptblock]::Create((irm https://raw.githubusercontent.com/glassprincess/clear-netstack/main/Clear-NetStack.ps1))) -WhatIf
```

## Запуск в один клик

Скачайте репозиторий и запустите `Start.cmd` двойным кликом. UAC откроется сам. Флаги можно передать так: `Start.cmd -WhatIf`.

Скрипт хранится в UTF-8 без BOM — иначе `irm | iex` спотыкается на BOM в начале строки. Поэтому локально запускайте его через `Start.cmd`, а не двойным кликом по `.ps1` в Windows PowerShell 5.1.

## Что делает

1. Сохраняет снимок конфигурации: `ipconfig /all`, маршруты, `netsh int ip show config`, WinHTTP proxy.
2. Чистит кэши DNS, ARP и NetBIOS, перезапускает службу `Dnscache`.
3. Сбрасывает прокси WinHTTP и WinINET, экспортирует ветку реестра.
4. Переводит DNS-серверы адаптеров на автоматические (DHCP).
5. Сбрасывает Winsock и стек IPv4/IPv6.
6. Пересоздаёт IP-аренду: `release`, `renew`, `registerdns`.
7. По флагам — firewall и `hosts`.

## Флаги

| Флаг | Действие |
|---|---|
| `-ResetFirewall` | Сброс Windows Firewall к заводским правилам + экспорт `.wfw` |
| `-ResetHosts` | Стандартный `hosts` + бэкап `.bak` |
| `-Restart` | Перезагрузка после сброса стека |
| `-AllowRdpDisconnect` | Разрешить release/renew в RDP-сессии |
| `-WhatIf` | Показать план без выполнения |

Флаги работают при запуске через `Start.cmd`:

```powershell
Start.cmd -WhatIf
```

## Логи и бэкапы

`%ProgramData%\NetReset\`

- `netreset-<время>.log` — полный лог;
- `backup-<время>\net-config.txt` — снимок сети до изменений;
- `backup-<время>\internet-settings.reg` — прокси;
- `backup-<время>\firewall.wfw` — при `-ResetFirewall`;
- `backup-<время>\hosts.bak` — при `-ResetHosts`.

Восстановление firewall: `netsh advfirewall import <backup>\firewall.wfw`.

## Важно

- После сброса Winsock/TCP-IP нужна перезагрузка.
- `netsh int ip reset` может обнулить статический IP, DNS и маршруты. Снимок конфигурации — для ручного восстановления, не автоматический откат.
- В RDP-сессии release/renew по умолчанию пропускается, чтобы не оборвать подключение.
- DNS сбрасывается на всех адаптерах, включая VPN/Hyper-V/WSL.
- Не трогает Wi-Fi-профили и пароли, кэш браузеров, VPN-профили и учётные данные.
- `irm | iex` всегда запускает код из ветки `main`. Доверяйте только этому репозиторию.
