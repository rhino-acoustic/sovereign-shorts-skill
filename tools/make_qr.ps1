# tools/make_qr.ps1 — Generate Scannable QR PNG from URL (Zero-Dependency)
param(
    [Parameter(Mandatory=$true)][string]$Url,
    [string]$OutPng = "assets\outro_qr.png"
)
$ErrorActionPreference = "Stop"
$enc = [System.Uri]::EscapeDataString($Url)
$api = "https://api.qrserver.com/v1/create-qr-code/?size=400x400&margin=0&ecc=M&data=$enc"
Invoke-WebRequest -Uri $api -OutFile $OutPng -UseBasicParsing
Write-Host "[make_qr] OK -> $OutPng"
