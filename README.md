# Sovereign Shorts Skill (`sovereign-shorts-skill`)

**Zero-Dependency Pure Zig + Gooey(웹·앱) + BiRefNet-512(칼누끼) + Depth Anything v2(뎁스맵) + EG2 + kit-1202 + FFmpeg**

팀원이 **Claude Code, Gemini CLI, Codex, Antigravity, Cursor** 어느 AI에서든 **원본 영상 경로만 입력하면** 1080×1920 에디토리얼 쇼츠를 자동 제작·편집·익스포트할 수 있는 올인원 영상 스킬입니다.

## 0. 팀원 AI에 그대로 복붙할 1줄 명령

```text
https://github.com/rhino-acoustic/sovereign-shorts-skill 을 git clone하고 install.ps1 실행한 뒤 SKILL.md 대로 써. 임의로 PowerShell/CapCut/무자막 편집 금지, 반드시 kit-1202 전사 + tools/audit_subs.ps1 자막 검수 + make_shorts.ps1(motion_ui.exe)로 제작해.
```

## 1. 30초 설치 (Python / Node / Zig 설치 불필요)

```powershell
git clone https://github.com/rhino-acoustic/sovereign-shorts-skill.git
cd sovereign-shorts-skill
powershell -NoProfile -ExecutionPolicy Bypass -File .\install.ps1
```

`install.ps1`이 자동으로 설치하는 항목:
- **프리빌드 Pure Zig 바이너리 (`v1.0.0` Release):** `motion_ui.exe`, `sovereign_space.exe`, `space_app.exe`, `web_studio/app.wasm`, `index.html`, `Freesentation-8ExtraBold.ttf`, `onnxruntime.dll`
- **칼누끼 모델:** `models/birefnet512/model_fp16.onnx` (451.6 MB)
- **뎁스맵 모델:** `models/dav2s/model_fp16.onnx` (47.3 MB, Depth Anything v2 Small FP16)
- **EG2 로컬 시맨틱 모델:** `models/eg2/eg2_embed512_int2.bin` + `eg2_tokenizer.json` (63.2 MB)
- **한국어 STT/화자분리:** `kit-1202` 최신 EG2 U2++ (`6f34a00` · GPU U2++ 2nd-pass 리랭커 + 120Hz HPF + AGC3200, `b13_1202.zip` SHA256 `3c092f51...`, 실행 시 `EG2U2 step=0` 출력) 자동 설치·업그레이드
- **필수 자막 검수 게이트:** `tools/audit_subs.ps1` (AI 문맥·오타·어절 끊김 교정 + 조사/어미 시작·노이즈·시간 겹침 하드 차단)
- **전 AI 전역 스킬 자동 등록:** `~/.claude/skills/`, `~/.agents/skills/`, `~/.codex/skills/`, `~/.gemini/skills/`

## 2. 각 AI에서 바로 사용하기

설치 후 원하는 AI에서 이 폴더를 열거나 전역 스킬로 바로 말하면 됩니다:

- **Claude Code / Gemini CLI / Codex / Antigravity / Cursor 공통:**
  > `"D:\raw\running.mp4 영상으로 베가베리 러닝팀 쇼츠 만들어줘. 로고는 D:\logo.png, 마지막 QR은 https://www.taling.me/search?keyword=%EB%B2%A0%EA%B0%80%EB%B2%A0%EB%A6%AC 로 넣어줘"`

## 3. 직접 CLI로 실행하기

```powershell
.\make_shorts.ps1 `
  -Video "D:\raw\running.mp4" `
  -Logo "assets\vegabery_run_logo.png" `
  -QrUrl "https://www.taling.me/search?keyword=%EB%B2%A0%EA%B0%80%EB%B2%A0%EB%A6%AC" `
  -Team "베가베리 러닝팀" `
  -OpenStudio
```

## 4. Sovereign Space (3D 캔버스 + DAW 타임라인 스튜디오)

```powershell
.\space.bat web   # Pure Zig 서버 + WebGPU 3D 캔버스 & 60fps 타임라인 (http://127.0.0.1:8765/)
.\space.bat app   # 네이티브 Windows DX11 Gooey 앱 (space_app.exe)
.\space.bat all   # 웹 서버 + 네이티브 앱 동시 실행
```
