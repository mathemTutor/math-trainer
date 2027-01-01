param(
  [int]$Port = 8000
)

$ErrorActionPreference = "Stop"
$root = [System.IO.Path]::GetFullPath($PSScriptRoot).TrimEnd('\') + '\'

$mime = @{
  ".html" = "text/html; charset=utf-8"
  ".htm"  = "text/html; charset=utf-8"
  ".css"  = "text/css; charset=utf-8"
  ".js"   = "application/javascript; charset=utf-8"
  ".json" = "application/json; charset=utf-8"
  ".svg"  = "image/svg+xml"
  ".png"  = "image/png"
  ".jpg"  = "image/jpeg"
  ".jpeg" = "image/jpeg"
  ".gif"  = "image/gif"
  ".ico"  = "image/x-icon"
  ".webp" = "image/webp"
  ".woff" = "font/woff"
  ".woff2" = "font/woff2"
  ".ttf"  = "font/ttf"
  ".otf"  = "font/otf"
  ".txt"  = "text/plain; charset=utf-8"
  ".md"   = "text/plain; charset=utf-8"
  ".map"  = "application/json; charset=utf-8"
}

function Send-Response {
  param($Stream, [int]$Status, [string]$StatusText, [string]$ContentType, [byte[]]$Body, [bool]$HeadOnly = $false)
  $body = if ($null -eq $Body) { [byte[]]@() } else { $Body }
  $sb = New-Object System.Text.StringBuilder
  [void]$sb.Append("HTTP/1.1 $Status $StatusText`r`n")
  [void]$sb.Append("Content-Type: $ContentType`r`n")
  [void]$sb.Append("Content-Length: $($body.Length)`r`n")
  [void]$sb.Append("Cache-Control: no-cache`r`n")
  [void]$sb.Append("Connection: close`r`n")
  [void]$sb.Append("`r`n")
  $head = [System.Text.Encoding]::ASCII.GetBytes($sb.ToString())
  $Stream.Write($head, 0, $head.Length)
  if (-not $HeadOnly -and $body.Length -gt 0) {
    $Stream.Write($body, 0, $body.Length)
  }
}

function Get-LocalAddresses {
  $list = @()
  try {
    $list = [System.Net.NetworkInformation.NetworkInterface]::GetAllNetworkInterfaces() |
      Where-Object { $_.OperationalStatus -eq 'Up' -and $_.NetworkInterfaceType -ne 'Loopback' } |
      ForEach-Object { $_.GetIPProperties().UnicastAddresses } |
      Where-Object { $_.Address.AddressFamily -eq 'InterNetwork' } |
      ForEach-Object { $_.Address.IPAddressToString } |
      Where-Object { $_ -notlike '169.254.*' } |
      Select-Object -Unique
  } catch { }
  return $list
}

$listener = New-Object System.Net.Sockets.TcpListener([System.Net.IPAddress]::Any, $Port)
try {
  $listener.Start()
} catch {
  Write-Host "Не удалось занять порт $Port. Возможно, он уже используется." -ForegroundColor Red
  Write-Host "Запустите иначе: powershell -ExecutionPolicy Bypass -File serve.ps1 -Port 8080"
  exit 1
}

Write-Host ""
Write-Host "Сервер запущен. Папка: $root" -ForegroundColor Green
Write-Host "На этом компьютере:  http://localhost:$Port/"
foreach ($ip in Get-LocalAddresses) {
  Write-Host "В локальной сети:    http://${ip}:$Port/"
}
Write-Host ""
Write-Host "Не закрывайте это окно, пока пользуетесь сайтом. Остановить сервер: Ctrl+C." -ForegroundColor Yellow
Write-Host ""

try {
  while ($true) {
    $client = $listener.AcceptTcpClient()
    try {
      $client.ReceiveTimeout = 5000
      $client.SendTimeout = 5000
      $stream = $client.GetStream()
      $reader = New-Object System.IO.StreamReader($stream, [System.Text.Encoding]::ASCII, $false, 8192, $true)
      $requestLine = $reader.ReadLine()
      if ([string]::IsNullOrWhiteSpace($requestLine)) { continue }
      # Дочитываем заголовки до пустой строки
      while ($true) {
        $line = $reader.ReadLine()
        if ($null -eq $line -or $line -eq "") { break }
      }

      $parts = $requestLine.Split(' ')
      if ($parts.Length -lt 2) { continue }
      $method = $parts[0].ToUpperInvariant()
      $rawPath = $parts[1]

      if ($method -ne "GET" -and $method -ne "HEAD") {
        Send-Response $stream 405 "Method Not Allowed" "text/plain; charset=utf-8" ([System.Text.Encoding]::UTF8.GetBytes("Method Not Allowed"))
        continue
      }

      $path = $rawPath
      $q = $path.IndexOf('?')
      if ($q -ge 0) { $path = $path.Substring(0, $q) }
      $h = $path.IndexOf('#')
      if ($h -ge 0) { $path = $path.Substring(0, $h) }
      $path = [System.Uri]::UnescapeDataString($path)
      $path = $path.Replace('/', '\').TrimStart('\')

      $full = [System.IO.Path]::GetFullPath((Join-Path $root $path))
      if (-not $full.StartsWith($root, [System.StringComparison]::OrdinalIgnoreCase)) {
        Send-Response $stream 403 "Forbidden" "text/plain; charset=utf-8" ([System.Text.Encoding]::UTF8.GetBytes("Forbidden"))
        continue
      }

      if (Test-Path -LiteralPath $full -PathType Container) {
        $full = Join-Path $full "index.html"
      }

      if (-not (Test-Path -LiteralPath $full -PathType Leaf)) {
        $msg = [System.Text.Encoding]::UTF8.GetBytes("404 Not Found")
        Send-Response $stream 404 "Not Found" "text/plain; charset=utf-8" $msg ($method -eq "HEAD")
        continue
      }

      $ext = [System.IO.Path]::GetExtension($full).ToLowerInvariant()
      $type = if ($mime.ContainsKey($ext)) { $mime[$ext] } else { "application/octet-stream" }
      $bytes = [System.IO.File]::ReadAllBytes($full)
      Send-Response $stream 200 "OK" $type $bytes ($method -eq "HEAD")
    } catch {
      # Игнорируем обрыв соединения отдельным клиентом
    } finally {
      try { $client.Close() } catch { }
    }
  }
} finally {
  $listener.Stop()
}
