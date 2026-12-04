---
name: sovereign-shorts
description: Zero-Dependency Pure Zig + Gooey(WebGPU/DX11) + BiRefNet-512 + Depth(DAv2) + EG2 + kit-1202 + FFmpeg 세로 쇼츠 자동 제작·편집 스킬. 팀원이 어떤 AI 에이전트(Claude Code, Gemini CLI, Codex, Antigravity, Cursor)에서든 원본 영상 경로(MP4/MOV)만 입력하면 전사, 화자별 자막, 인물소개 핸드오프, 3줄 오프닝 포스터, 로고 크롭, 실제 스캔 QR 엔드카드, 3D/타임라인 웹·앱 스튜디오까지 원클릭으로 완성한다.
---

# Sovereign Shorts Skill (`sovereign-shorts`)

Python / Node / Zig 설치 **0%** — 프리빌드 Pure Zig + GPU(DX11/WebGPU/NVENC) + BiRefNet-512(칼누끼) + Depth Anything v2(뎁스맵) + EG2(로컬 512d 시맨틱 임베딩) + `kit-1202`(한국어 STT/화자분리) 일체형 영상 스킬.

## AI 에이전트 실행 규약 (팀원이 영상을 넣었을 때)

사용자가 영상 파일 경로(예: `D:\raw\clip.mp4`)와 선택 옵션(로고 PNG, QR URL, 팀명, 제목)을 주면 **설명을 길게 하지 말고 즉시 아래 순서대로 실행**한다.

### 1. 최초 1회 설치 확인
`bin\motion_ui.exe` 또는 `models\birefnet512\model_fp16.onnx`가 없으면 먼저 설치기를 실행한다:
```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\install.ps1
```

### 2. 원클릭 쇼츠 제작 실행 (`make_shorts.ps1`)
```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\make_shorts.ps1 `
  -Video "<원본_영상_경로>" `
  -Logo "<로고_PNG_경로(선택)>" `
  -QrUrl "<아웃트로_QR_URL(선택)>" `
  -Team "<팀명_또는_브랜드명>" `
  -Out "out\final_shorts.mp4" `
  -OpenStudio
```
- `make_shorts.ps1`가 자동으로 수행하는 작업:
  1. 로고 PNG가 주어지면 `tools\crop_logo.ps1`로 불필요한 투명 여백을 정밀 크롭하고, 어두운 영상 배경용 순백+컬러악센트 버전(`assets\brand_logo_white.png`)을 자동 생성한다.
  2. `-QrUrl`이 주어지면 `tools\make_qr.ps1`로 실제 스캔 가능한 QR PNG(`assets\outro_qr.png`)를 생성한다.
  3. `ffmpeg`로 16kHz mono WAV를 추출하고 `kit-1202\subs.cmd`로 한국어 전사 + 화자 분리를 실행한다.
  4. 전사 결과(TSV)를 바탕으로 `out\active.comp.json`을 생성한다(오프닝 3줄 포스터, 2.95s 본편 탑바 + 로고 페이드인, 인물소개 `bio` 자막 위치 병기→상승 핸드오프, 화자별 자막 색상 분리, 마지막 검은 엔드카드 + QR).
  5. `bin\motion_ui.exe`로 `1080×1920 30fps h264_nvenc` 최종 MP4를 굽는다.
  6. `-OpenStudio`가 켜져 있으면 `space.bat`으로 **Sovereign Space (Pure Zig 서버 + WebGPU 3D/2D 타임라인 편집기)**를 연다.

### 3. AI의 자막·타이포 폴리싱 (필수!)
**전사 TSV 원문을 그대로 최종 영상에 굽지 않는다.** AI(Claude/Gemini/Codex/Antigravity)는 `out\active.comp.json`을 열어:
- 조사·어미(예: `"수 있게"`, `"게"`, `"을"`)로 시작하는 어색한 끊김을 자연스러운 한국어 어절·의미 단위로 교정한다.
- 화자별 색상(메인 화자 순백/라임, 질문자 웜골드)과 인물소개(`bio` 핸드오프)를 확인한 뒤 1장 프리뷰 눈 검수 후 최종 재굽기한다:
```powershell
# 1장 60ms 눈 검수
.\bin\motion_ui.exe out\active.comp.json out\check_195.png --bg "<원본_영상>" --logo assets\brand_logo_white.png --logo-y 76 --logo-h 76 --logo-align center --qr assets\outro_qr.png 195

# 풀 MP4 재굽기
.\bin\motion_ui.exe out\active.comp.json out\final_shorts.mp4 --bg "<원본_영상>" --logo assets\brand_logo_white.png --logo-y 76 --logo-h 76 --logo-align center --qr assets\outro_qr.png
```

### 4. RGB 3D 모션캡처 (`rgb_mocap.exe`, RTMW3D-X 133관절 · DirectML GPU 45fps)
원본 RGB 영상에서 전신 3D 관절 `(x, y, z, score)` JSON 및 네온 스켈레톤 프리뷰 영상을 추출한다:
```powershell
.\bin\rgb_mocap.exe "<원본_영상>" out\mocap_3d.json --preview out\mocap_preview.mp4 --max-sec 10
```

### 5. 웹 & 네이티브 앱 스튜디오 실행
- 웹 스튜디오 (WebGPU 3D 캔버스 + 60fps DAW 타임라인 + 자막 편집기 + MP4 드래그&드롭): `.\space.bat web` → `http://127.0.0.1:8765/`
- 네이티브 Windows DX11 앱: `.\space.bat app`
- 동시 실행: `.\space.bat all`
