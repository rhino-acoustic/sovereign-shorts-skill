# install.ps1 — Zero-Dependency 1-Click Installer for Sovereign Shorts Skill (Windows)
# Downloads prebuilt Zig binaries, ONNX Runtime, BiRefNet-512, Depth Anything v2 (dav2s), EG2, RTMW3D, kit-1202,
# and registers the skill globally for Claude Code, Antigravity, Codex, Gemini CLI, and Cursor.
$ErrorActionPreference = "Stop"
$utf8NoBom = New-Object System.Text.UTF8Encoding($false)
[Console]::InputEncoding = $utf8NoBom
[Console]::OutputEncoding = $utf8NoBom
$OutputEncoding = $utf8NoBom

$Root = Split-Path -Parent $MyInvocation.MyCommand.Path
$Repo = "rhino-acoustic/sovereign-shorts-skill"
$Tag  = "v1.0.0"

Write-Host "============================================================" -ForegroundColor Cyan
Write-Host " Sovereign Shorts Skill Installer ($Tag) — Zero Dependency" -ForegroundColor Cyan
Write-Host "============================================================" -ForegroundColor Cyan

New-Item -ItemType Directory -Force -Path (Join-Path $Root "bin") | Out-Null
New-Item -ItemType Directory -Force -Path (Join-Path $Root "web_studio") | Out-Null
New-Item -ItemType Directory -Force -Path (Join-Path $Root "models\ort") | Out-Null
New-Item -ItemType Directory -Force -Path (Join-Path $Root "models\birefnet512") | Out-Null
New-Item -ItemType Directory -Force -Path (Join-Path $Root "models\dav2s") | Out-Null
New-Item -ItemType Directory -Force -Path (Join-Path $Root "models\eg2") | Out-Null
New-Item -ItemType Directory -Force -Path (Join-Path $Root "models\rtmw3d") | Out-Null
New-Item -ItemType Directory -Force -Path (Join-Path $Root "out") | Out-Null

$TmpDir = Join-Path $Root ".dl_tmp"
New-Item -ItemType Directory -Force -Path $TmpDir | Out-Null

function Get-ReleaseAsset($AssetName, $DestPath) {
    if (Test-Path $DestPath) {
        Write-Host "[skip] Already exists: $DestPath" -ForegroundColor DarkGray
        return
    }
    Write-Host "[download] $AssetName -> $DestPath" -ForegroundColor Yellow
    $url = "https://github.com/$Repo/releases/download/$Tag/$AssetName"
    $downloaded = $false
    if (Get-Command curl.exe -ErrorAction SilentlyContinue) {
        & curl.exe -L --fail --progress-bar -o $DestPath $url
        if ($LASTEXITCODE -eq 0 -and (Test-Path $DestPath)) { $downloaded = $true }
    }
    if (-not $downloaded) {
        try {
            Invoke-WebRequest -Uri $url -OutFile $DestPath -UseBasicParsing
            if (Test-Path $DestPath) { $downloaded = $true }
        } catch {
            Write-Warning "HTTPS download failed, trying gh CLI fallback..."
        }
    }
    if (-not $downloaded -and (Get-Command gh -ErrorAction SilentlyContinue)) {
        gh release download $Tag --repo $Repo --pattern $AssetName --dir $TmpDir --clobber
        if ($LASTEXITCODE -eq 0 -and (Test-Path (Join-Path $TmpDir $AssetName))) {
            Move-Item -Force (Join-Path $TmpDir $AssetName) $DestPath
            $downloaded = $true
        }
    }
    if (-not $downloaded) {
        throw "Failed to download release asset: $AssetName ($url)"
    }
}

# 1. Prebuilt Win64 Binaries + WebGPU Studio + ORT DLL + Font
$binZip = Join-Path $TmpDir "sovereign-bin-win64.zip"
if (-not (Test-Path (Join-Path $Root "bin\motion_ui.exe"))) {
    Get-ReleaseAsset "sovereign-bin-win64.zip" $binZip
    Expand-Archive -Path $binZip -DestinationPath $Root -Force
}

# 2. BiRefNet-512 Matte Model (451 MB)
Get-ReleaseAsset "model-birefnet512.onnx" (Join-Path $Root "models\birefnet512\model_fp16.onnx")

# 3. Depth Anything v2 Small Depth Map Model (47 MB)
Get-ReleaseAsset "model-depth-dav2s.onnx" (Join-Path $Root "models\dav2s\model_fp16.onnx")

# 4. EG2 Local 512d Semantic Embedding Model (63 MB)
$eg2Zip = Join-Path $TmpDir "model-eg2-bundle.zip"
if (-not (Test-Path (Join-Path $Root "models\eg2\eg2_embed512_int2.bin"))) {
    Get-ReleaseAsset "model-eg2-bundle.zip" $eg2Zip
    Expand-Archive -Path $eg2Zip -DestinationPath (Join-Path $Root "models\eg2") -Force
}

# 5. RTMW3D-X FP16 Monocular RGB 3D Mocap Model (178 MB, 133-Keypoint SimCC)
Get-ReleaseAsset "model-rtmw3d-fp16.onnx" (Join-Path $Root "models\rtmw3d\rtmw3d-x-fp16w.onnx")

# 6. kit-1202 Korean STT + Diarization (U2++ 2nd-pass reranker + 120Hz HPF + AGC3200)
$kitDir = Join-Path $Root "kit-1202"
$expectedKitSha = "3c092f512e9ea0d7b4301c9ed23aa3eb3b4b92070d409d4f68677cfff2f8b77f"
if (-not (Test-Path (Join-Path $kitDir "subs.cmd"))) {
    Write-Host "[kit-1202] Cloning STT bundle..." -ForegroundColor Yellow
    git clone https://github.com/rhino-acoustic/kit-1202 $kitDir
} else {
    Write-Host "[kit-1202] Updating STT bundle..." -ForegroundColor Yellow
    git -C $kitDir pull --ff-only
}
$kitZip = Join-Path $kitDir "b13_1202.zip"
$u2Bin  = Join-Path $kitDir "kit\model\10th\u2.bin"
$needRefresh = $false
if (-not (Test-Path $u2Bin)) { $needRefresh = $true }
if (Test-Path $kitZip) {
    $curSha = (Get-FileHash $kitZip -Algorithm SHA256).Hash.ToLower()
    if ($curSha -ne $expectedKitSha) { $needRefresh = $true }
}
if ($needRefresh) {
    Write-Host "[kit-1202] Refreshing stale kit package to U2++ release..." -ForegroundColor Yellow
    Remove-Item -Force -ErrorAction SilentlyContinue $kitZip
    Remove-Item -Recurse -Force -ErrorAction SilentlyContinue (Join-Path $kitDir "kit")
}
if (Test-Path (Join-Path $kitDir "setup.ps1")) {
    Push-Location $kitDir
    try {
        & powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $kitDir "setup.ps1")
    } finally {
        Pop-Location
    }
}

# 7. Check & Install FFmpeg + Refresh PATH in current session
if (-not (Get-Command ffmpeg -ErrorAction SilentlyContinue)) {
    Write-Host "[ffmpeg] Installing FFmpeg via winget..." -ForegroundColor Yellow
    if (Get-Command winget -ErrorAction SilentlyContinue) {
        winget install -e --id Gyan.FFmpeg --accept-source-agreements --accept-package-agreements
        $machinePath = [System.Environment]::GetEnvironmentVariable("Path", "Machine")
        $userPath    = [System.Environment]::GetEnvironmentVariable("Path", "User")
        $env:Path    = "$machinePath;$userPath"
    } else {
        Write-Warning "FFmpeg not found. Please install FFmpeg and add to PATH."
    }
}

# 8. Register global AI Agent Skill for Claude Code, Antigravity, Codex, Gemini CLI
$skillSrc = Join-Path $Root "SKILL.md"
$targets = @(
    (Join-Path $env:USERPROFILE ".claude\skills\sovereign-shorts"),
    (Join-Path $env:USERPROFILE ".agents\skills\sovereign-shorts"),
    (Join-Path $env:USERPROFILE ".codex\skills\sovereign-shorts"),
    (Join-Path $env:USERPROFILE ".gemini\skills\sovereign-shorts")
)
foreach ($t in $targets) {
    New-Item -ItemType Directory -Force -Path $t | Out-Null
    Copy-Item -Force $skillSrc (Join-Path $t "SKILL.md")
}

Remove-Item -Recurse -Force $TmpDir -ErrorAction SilentlyContinue
Write-Host ""
Write-Host "[OK] Sovereign Shorts Skill 설치 완료!" -ForegroundColor Green
Write-Host " - 쇼츠 제작: .\make_shorts.ps1 -Video <영상.mp4> -OpenStudio"
Write-Host " - 웹 스튜디오: .\space.bat web"
Write-Host " - 네이티브 앱: .\space.bat app"
