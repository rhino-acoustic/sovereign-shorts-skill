# make_shorts.ps1 — 1-Command Sovereign Shorts Pipeline (Zero-Dependency)
param(
    [Parameter(Mandatory=$true)][string]$Video,
    [string]$Logo = "",
    [string]$QrUrl = "https://www.taling.me/search?keyword=%EB%B2%A0%EA%B0%80%EB%B2%A0%EB%A6%AC",
    [string]$Team = "베가베리 러닝팀",
    [string]$Title1 = "겨울철",
    [string]$Title2 = "보강",
    [string]$Title3 = "종결!",
    [string]$TopSub = "",
    [string]$TopTitle = "러닝 보강운동 종결",
    [string]$Context = "",
    [ValidateSet("auto","claude","gemini","none")][string]$AiCli = "auto",
    [string]$Out = "out\final_shorts.mp4",
    [switch]$SkipAudit,
    [switch]$OpenStudio
)
$ErrorActionPreference = "Stop"
$utf8NoBom = New-Object System.Text.UTF8Encoding($false)
[Console]::InputEncoding = $utf8NoBom
[Console]::OutputEncoding = $utf8NoBom
$OutputEncoding = $utf8NoBom

$Root = Split-Path -Parent $MyInvocation.MyCommand.Path
Set-Location $Root

if (-not (Test-Path $Video)) { throw "Video not found: $Video" }

# Resolve motion_ui.exe & kit-1202 (local skill folder first, then shared E:\interactions_models fallback)
$motionBin = Join-Path $Root "bin\motion_ui.exe"
$renderWorkDir = $Root
if (-not (Test-Path $motionBin)) {
    $fallbackBin = "E:\interactions_models\out_bin\bin\motion_ui.exe"
    if (Test-Path $fallbackBin) {
        $motionBin = $fallbackBin
        if (-not (Test-Path (Join-Path $Root "models")) -and (Test-Path "c:\Users\BASEMENT_ADMIN\sovereign_studio\workspaces\interactions\models")) {
            $renderWorkDir = "c:\Users\BASEMENT_ADMIN\sovereign_studio\workspaces\interactions"
        }
    } else {
        throw "bin\motion_ui.exe missing. Run .\install.ps1 first."
    }
}

$kitSubsCmd = Join-Path $Root "kit-1202\subs.cmd"
if (-not (Test-Path $kitSubsCmd)) {
    if ($env:KIT1202_DIR -and (Test-Path (Join-Path $env:KIT1202_DIR "subs.cmd"))) {
        $kitSubsCmd = Join-Path $env:KIT1202_DIR "subs.cmd"
    } elseif (Test-Path "E:\interactions_models\kit-1202\subs.cmd") {
        $kitSubsCmd = "E:\interactions_models\kit-1202\subs.cmd"
    } else {
        $kitSubsCmd = ""
    }
}

New-Item -ItemType Directory -Force -Path (Join-Path $Root "out") | Out-Null
New-Item -ItemType Directory -Force -Path (Join-Path $Root "assets") | Out-Null

# 1. Logo crop & white conversion
$logoArg = @()
if ($Logo -and (Test-Path $Logo)) {
    $origLogo = Join-Path $Root "assets\brand_logo_orig.png"
    $whiteLogo = Join-Path $Root "assets\brand_logo_white.png"
    & powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $Root "tools\crop_logo.ps1") -InputPng $Logo -OutOrig $origLogo -OutWhite $whiteLogo
    $logoArg = @("--logo", $whiteLogo, "--logo-y", "76", "--logo-h", "76", "--logo-align", "center")
} elseif (Test-Path (Join-Path $Root "assets\vegabery_run_logo_white.png")) {
    $logoArg = @("--logo", (Join-Path $Root "assets\vegabery_run_logo_white.png"), "--logo-y", "76", "--logo-h", "76", "--logo-align", "center")
}

# 2. QR PNG generation
$qrArg = @()
if ($QrUrl) {
    $qrOut = Join-Path $Root "assets\outro_qr.png"
    & powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $Root "tools\make_qr.ps1") -Url $QrUrl -OutPng $qrOut
    if (Test-Path $qrOut) { $qrArg = @("--qr", $qrOut) }
}

# 3. Extract 16kHz WAV & Run kit-1202 STT
$wav = Join-Path $Root "out\audio_16k.wav"
$tsv = Join-Path $Root "out\audio_16k.subs.tsv"
& ffmpeg -y -v error -i $Video -vn -ac 1 -ar 16000 $wav
if ($kitSubsCmd) {
    Write-Host "[stt] $kitSubsCmd $wav" -ForegroundColor Cyan
    & cmd.exe /c "`"$kitSubsCmd`" `"$wav`""
}

# 4. Subtitle Audit & Correction Gate (AI CLI + Deterministic Hard Gate)
$auditedJson = Join-Path $Root "out\subs_audited.json"
$auditReport = Join-Path $Root "out\audit_report.json"
if (-not $Context) { $Context = "$Team $TopTitle" }

if ((Test-Path $tsv) -and (-not $SkipAudit)) {
    Write-Host "[audit] Running mandatory subtitle audit gate..." -ForegroundColor Cyan
    & powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $Root "tools\audit_subs.ps1") `
        -TsvPath $tsv -OutJsonPath $auditedJson -ReportPath $auditReport -Context $Context -AiCli $AiCli
    if ($LASTEXITCODE -ne 0) {
        throw "Subtitle audit gate failed. Inspect $auditReport"
    }
}

# 5. Probe duration
$durStr = (& ffprobe -v error -show_entries format=duration -of default=noprint_wrappers=1:nokey=1 $Video).Trim()
$dur = [math]::Max(5.0, [math]::Round([double]$durStr, 2))
$topDur = [math]::Max(2.0, [math]::Round($dur - 4.8 - 2.95, 2))
$ctaStart = [math]::Max(3.5, [math]::Round($dur - 4.8, 2))
if (-not $TopSub) { $TopSub = "$Team · 트레이닝" }

# 6. Build comp.json
$clips = New-Object System.Collections.ArrayList
[void]$clips.Add([ordered]@{
    kind="topbar"; start=2.95; duration=$topDur; enter_sec=0.55; exit_sec=0.5; ease="cubic_out";
    y=198; align="center"; sub=$TopSub; text=$TopTitle; size=84; sub_size=46;
    fg=@(0.985,0.975,0.955,1); accent=@(0.88,0.98,0.68,1)
})

if ((Test-Path $auditedJson) -and (-not $SkipAudit)) {
    $subList = (Get-Content -Raw -Encoding UTF8 $auditedJson) | ConvertFrom-Json
    foreach ($s in $subList) {
        $st = [double]$s.start
        $ed = [double]$s.end
        $l1 = if ($s.line1) { ([string]$s.line1).Trim() } else { "" }
        $l2 = if ($s.line2) { ([string]$s.line2).Trim() } else { "" }
        if (-not $l1) { continue }
        $isRep = ([string]$s.speaker) -match "화자1"
        $subObj = [ordered]@{
            kind="subtitle"; start=[math]::Round($st,2); duration=[math]::Max(0.4,[math]::Round($ed-$st-0.04,2));
            enter_sec=0.16; ease="cubic_out"; slide_y=8; y=1120; size=60; text=$l1;
            fg=if($isRep){@(1,0.88,0.42,1)}else{@(1,1,1,1)};
            accent=if($isRep){@(1,0.76,0.28,1)}else{@(0.88,0.98,0.68,1)}
        }
        if ($l2) { $subObj["hl"] = $l2 }
        [void]$clips.Add($subObj)
    }
} elseif (Test-Path $tsv) {
    $lines = Get-Content $tsv -Encoding UTF8 | Select-Object -Skip 1
    foreach ($ln in $lines) {
        $cols = $ln -split "`t"
        if ($cols.Count -lt 4) { continue }
        $st = 0.0; $ed = 0.0
        if (-not [double]::TryParse($cols[0], [ref]$st)) { continue }
        if (-not [double]::TryParse($cols[1], [ref]$ed)) { continue }
        $txt = $cols[3].Trim()
        if (-not $txt) { continue }
        $isRep = $cols[2] -match "화자1"
        $l1 = $txt; $l2 = ""
        if ($txt.Length -gt 13) {
            $mid = [int]($txt.Length / 2)
            $sp = $txt.IndexOf(" ", $mid)
            if ($sp -lt 0) { $sp = $txt.LastIndexOf(" ", $mid) }
            if ($sp -gt 2 -and $sp -lt $txt.Length - 2) {
                $l1 = $txt.Substring(0, $sp).Trim()
                $l2 = $txt.Substring($sp + 1).Trim()
            }
        }
        $subObj = [ordered]@{
            kind="subtitle"; start=[math]::Round($st,2); duration=[math]::Max(0.4,[math]::Round($ed-$st-0.04,2));
            enter_sec=0.16; ease="cubic_out"; slide_y=8; y=1120; size=60; text=$l1;
            fg=if($isRep){@(1,0.88,0.42,1)}else{@(1,1,1,1)};
            accent=if($isRep){@(1,0.76,0.28,1)}else{@(0.88,0.98,0.68,1)}
        }
        if ($l2) { $subObj["hl"] = $l2 }
        [void]$clips.Add($subObj)
    }
}

[void]$clips.Add([ordered]@{
    kind="cta"; start=$ctaStart; duration=4.8; enter_sec=0.45; exit_sec=0.25; ease="cubic_out";
    slide_y=16; y=395; align="center"; text="부상 없이"; hl="건강하게 달리는 법";
    sub="프로필 링크를 확인해 주세요"; size=104; sub_size=50;
    fg=@(1,1,1,1); accent=@(0.88,0.98,0.68,1)
})

$comp = [ordered]@{
    width=1080; height=1920; fps=30; duration=$dur;
    shadow_px=20; shadow_alpha=0.64; grain=0; depth_fx=1;
    bg_line1=$Title1; bg_line2=$Title2; bg_line3=$Title3; bg_size=190; brand=$Team;
    clips=$clips
}
$compPath = Join-Path $Root "out\active.comp.json"
$jsonText = $comp | ConvertTo-Json -Depth 6
[System.IO.File]::WriteAllText($compPath, $jsonText, $utf8NoBom)

# 7. Render MP4 via motion_ui.exe (DX11 + BiRefNet-512 + NVENC)
$outAbs = if ([System.IO.Path]::IsPathRooted($Out)) { $Out } else { Join-Path $Root $Out }
$outParent = Split-Path -Parent $outAbs
if ($outParent -and -not (Test-Path $outParent)) { New-Item -ItemType Directory -Force -Path $outParent | Out-Null }

$argsList = @($compPath, $outAbs, "--bg", $Video) + $logoArg + $qrArg
Write-Host "[render] $motionBin $($argsList -join ' ')" -ForegroundColor Cyan
Push-Location $renderWorkDir
try {
    & $motionBin @argsList
    if ($LASTEXITCODE -ne 0) { throw "motion_ui.exe failed with exit code $LASTEXITCODE" }
} finally {
    Pop-Location
}

if (Test-Path $outAbs) {
    $webTarget = Join-Path $Root "web_studio\img9913_final.mp4"
    if (Test-Path (Split-Path -Parent $webTarget)) {
        Copy-Item -Force $outAbs $webTarget -ErrorAction SilentlyContinue
    }
    Write-Host "[OK] 완성 영상: $outAbs" -ForegroundColor Green
}
if ($OpenStudio) {
    & cmd.exe /c (Join-Path $Root "space.bat") web
}
