# tools/audit_subs.ps1 — 전사·자막 자동 교정 및 하드 검수 게이트
param(
    [Parameter(Mandatory=$true)][string]$TsvPath,
    [Parameter(Mandatory=$true)][string]$OutJsonPath,
    [string]$ReportPath = "",
    [string]$Context = "베가베리 러닝팀 러닝 트레이닝 쇼츠",
    [ValidateSet("auto","claude","gemini","none")][string]$AiCli = "auto",
    [string]$PreAuditedJson = "",
    [switch]$AllowWarnings
)

$ErrorActionPreference = "Stop"
$utf8NoBom = New-Object System.Text.UTF8Encoding($false)
[Console]::InputEncoding = $utf8NoBom
[Console]::OutputEncoding = $utf8NoBom
$OutputEncoding = $utf8NoBom

if (-not (Test-Path $TsvPath)) { throw "TSV not found: $TsvPath" }
if (-not $ReportPath) {
    $outDir = Split-Path -Parent $OutJsonPath
    if (-not $outDir) { $outDir = "." }
    $ReportPath = Join-Path $outDir "audit_report.json"
}

# 1. TSV 파싱
$rawItems = New-Object System.Collections.ArrayList
$tsvLines = [System.IO.File]::ReadAllLines($TsvPath, [System.Text.Encoding]::UTF8) | Select-Object -Skip 1
foreach ($ln in $tsvLines) {
    if (-not $ln.Trim()) { continue }
    $cols = $ln -split "`t"
    if ($cols.Count -lt 4) { continue }
    $st = 0.0; $ed = 0.0
    if (-not [double]::TryParse($cols[0], [System.Globalization.NumberStyles]::Float, [System.Globalization.CultureInfo]::InvariantCulture, [ref]$st)) { continue }
    if (-not [double]::TryParse($cols[1], [System.Globalization.NumberStyles]::Float, [System.Globalization.CultureInfo]::InvariantCulture, [ref]$ed)) { continue }
    $txt = $cols[3].Trim()
    if (-not $txt) { continue }
    [void]$rawItems.Add([ordered]@{
        start   = [math]::Round($st, 2)
        end     = [math]::Round($ed, 2)
        speaker = $cols[2].Trim()
        text    = $txt
    })
}

if ($rawItems.Count -eq 0) {
    throw "No subtitle rows parsed from TSV: $TsvPath"
}

# 2. AI CLI 문맥·오타·어절 끊김 교정 (또는 PreAuditedJson 로드)
$aiUsed = $false
$aiCliUsed = "none"
$aiError = ""
$workingItems = New-Object System.Collections.ArrayList

function Invoke-AiAudit {
    param([string]$CliName, [string]$PromptText)
    $prevEap = $ErrorActionPreference
    $ErrorActionPreference = "Continue"
    $id = [guid]::NewGuid().ToString("N")
    $tmpIn  = Join-Path $env:TEMP ("audit_in_"  + $id + ".txt")
    $tmpOut = Join-Path $env:TEMP ("audit_out_" + $id + ".txt")
    $tmpErr = Join-Path $env:TEMP ("audit_err_" + $id + ".txt")
    try {
        [System.IO.File]::WriteAllText($tmpIn, $PromptText, $utf8NoBom)
        if ($CliName -eq "claude") {
            & cmd.exe /c "claude -p --output-format text < `"$tmpIn`" > `"$tmpOut`" 2> `"$tmpErr`""
            $outText = if (Test-Path $tmpOut) { [System.IO.File]::ReadAllText($tmpOut, [System.Text.Encoding]::UTF8) } else { "" }
            if ($LASTEXITCODE -ne 0 -or -not $outText.Trim() -or ($outText -match 'Credit balance')) {
                $savedKey = $env:ANTHROPIC_API_KEY
                try {
                    $env:ANTHROPIC_API_KEY = ""
                    & cmd.exe /c "claude -p --output-format text < `"$tmpIn`" > `"$tmpOut`" 2> `"$tmpErr`""
                    $outText = if (Test-Path $tmpOut) { [System.IO.File]::ReadAllText($tmpOut, [System.Text.Encoding]::UTF8) } else { "" }
                } finally {
                    $env:ANTHROPIC_API_KEY = $savedKey
                }
            }
            if ($LASTEXITCODE -ne 0) { return $null }
            return $outText
        } elseif ($CliName -eq "gemini") {
            & cmd.exe /c "gemini -p `"지시사항대로 순수 JSON 배열만 출력하라.`" < `"$tmpIn`" > `"$tmpOut`" 2> `"$tmpErr`""
            if ($LASTEXITCODE -ne 0) { return $null }
            return $(if (Test-Path $tmpOut) { [System.IO.File]::ReadAllText($tmpOut, [System.Text.Encoding]::UTF8) } else { "" })
        }
        return $null
    } finally {
        $ErrorActionPreference = $prevEap
        Remove-Item -Force $tmpIn, $tmpOut, $tmpErr -ErrorAction SilentlyContinue
    }
}

function Extract-JsonArray {
    param([string]$Text)
    if (-not $Text) { return $null }
    $clean = $Text -replace '```json', '' -replace '```', ''
    $first = $clean.IndexOf('[')
    $last  = $clean.LastIndexOf(']')
    if ($first -lt 0 -or $last -le $first) { return $null }
    $jsonSlice = $clean.Substring($first, $last - $first + 1)
    return ($jsonSlice | ConvertFrom-Json)
}

if ($PreAuditedJson -and (Test-Path $PreAuditedJson)) {
    $parsed = ([System.IO.File]::ReadAllText($PreAuditedJson, [System.Text.Encoding]::UTF8)) | ConvertFrom-Json
    foreach ($it in $parsed) {
        $l1 = if ($it.line1) { ([string]$it.line1).Trim() } else { "" }
        $l2 = if ($it.line2) { ([string]$it.line2).Trim() } else { "" }
        if (-not $l1 -and $l2) { $l1 = $l2; $l2 = "" }
        if (-not $l1) { continue }
        [void]$workingItems.Add([ordered]@{
            start   = [math]::Round([double]$it.start, 2)
            end     = [math]::Round([double]$it.end, 2)
            speaker = if ($it.speaker) { [string]$it.speaker } else { "화자0" }
            line1   = $l1
            line2   = $l2
            note    = if ($it.note) { [string]$it.note } else { "pre-audited" }
        })
    }
    if ($workingItems.Count -gt 0) {
        $aiUsed = $true
        $aiCliUsed = "pre-audited"
    }
} elseif ($AiCli -ne "none") {
    $candidates = @()
    if ($AiCli -eq "auto") {
        if (Get-Command claude -ErrorAction SilentlyContinue) { $candidates += "claude" }
        if (Get-Command gemini -ErrorAction SilentlyContinue) { $candidates += "gemini" }
    } else {
        if (Get-Command $AiCli -ErrorAction SilentlyContinue) { $candidates += $AiCli }
    }

    $rawJson = $rawItems | ConvertTo-Json -Depth 4 -Compress
    $prompt = @"
너는 한국어 쇼츠 영상 자막 전문 검수자다.
도메인 컨텍스트: $Context

아래 STT 전사 JSON 배열을 검수하고 완벽하게 교정해라.
[필수 규칙]
1. STT 음차 오인식 교정: 고유명사(베가베리 러닝팀 등), 러닝 용어, 문맥상 깨진 한국어를 자연스럽고 정확하게 교정하라.
   예시: 베러소운동/갤런스/베런스 -> 밸런스 운동, 한 바위만 -> 한 발만, 다기 때문에 -> 닿기 때문에, 지질을 -> 지지를, 지지 않는 -> 지지하는, 재거운가 -> 즐거운가, 전천히 -> 천천히.
2. 자막 끊김(Segmentation) 재정렬:
   - 조사(은/는/이/가/을/를/의/에/에서/으로/로/도/만/와/과/랑), 어미(게/고/서/면/는데/지만/니까/도록/하며), 의존명사(수/것/거/때/줄/분)로 시작하는 자막이나 2번째 줄이 절대 없도록 앞/뒤 세그먼트와 자연스럽게 병합·재분할하라.
   - 앞 문장의 끝 어절(예: "했었고요", "많은데요")이 다음 자막 맨 앞에 붙었거나, 다음 문장의 첫 어절(예: "한", "오늘도")이 이전 자막 맨 뒤에 잘려 붙은 경우 반드시 올바른 문장 경계로 옮겨라.
   - 단독 1글자 의미 없는 노이즈(예: "이")는 삭제하라.
3. 각 자막은 1줄 최대 13자, 최대 2줄(line1, line2)로 의미 단위(어절) 기준으로 나누어라. 짧으면 line2는 빈 문자열("")로 둬라.
4. 타임스탬프(start, end)는 원본 발화 구간을 유지하되 단조 증가(end - start >= 0.4, 인접 자막 겹침 금지)를 보장하라.
5. 출력은 설명이나 마크다운 없이 반드시 순수 JSON 배열만 출력하라.
형식: [{"start":0.0,"end":2.1,"speaker":"화자1","line1":"첫째줄","line2":"둘째줄","note":"수정사유"}]

[원본 STT JSON]
$rawJson
"@

    foreach ($cli in $candidates) {
        try {
            Write-Host "[audit] Running AI subtitle audit via $cli..." -ForegroundColor Cyan
            $resp = Invoke-AiAudit -CliName $cli -PromptText $prompt
            $parsed = Extract-JsonArray -Text $resp
            if ($parsed -and $parsed.Count -gt 0) {
                foreach ($it in $parsed) {
                    $l1 = if ($it.line1) { ([string]$it.line1).Trim() } else { "" }
                    $l2 = if ($it.line2) { ([string]$it.line2).Trim() } else { "" }
                    if (-not $l1 -and $l2) { $l1 = $l2; $l2 = "" }
                    if (-not $l1) { continue }
                    [void]$workingItems.Add([ordered]@{
                        start   = [math]::Round([double]$it.start, 2)
                        end     = [math]::Round([double]$it.end, 2)
                        speaker = if ($it.speaker) { [string]$it.speaker } else { "화자0" }
                        line1   = $l1
                        line2   = $l2
                        note    = if ($it.note) { [string]$it.note } else { "" }
                    })
                }
                if ($workingItems.Count -gt 0) {
                    $aiUsed = $true
                    $aiCliUsed = $cli
                    break
                }
            } else {
                $aiError = "$cli returned non-JSON or empty array"
            }
        } catch {
            $aiError = "$cli failed: $($_.Exception.Message)"
        }
    }
}

# AI 미사용 또는 실패 시 원본 TSV를 2줄 분할로 로드
if (-not $aiUsed) {
    foreach ($r in $rawItems) {
        $t = $r.text
        $l1 = $t; $l2 = ""
        if ($t.Length -gt 13) {
            $mid = [int]($t.Length / 2)
            $sp = $t.IndexOf(" ", $mid)
            if ($sp -lt 0) { $sp = $t.LastIndexOf(" ", $mid) }
            if ($sp -gt 2 -and $sp -lt $t.Length - 2) {
                $l1 = $t.Substring(0, $sp).Trim()
                $l2 = $t.Substring($sp + 1).Trim()
            }
        }
        [void]$workingItems.Add([ordered]@{
            start   = $r.start
            end     = $r.end
            speaker = $r.speaker
            line1   = $l1
            line2   = $l2
            note    = ""
        })
    }
}

# 3. 결정론적 하드 검수 & 자동 보정 게이트
$badStartRegex = '^(은|는|이|가|을|를|의|에|에서|으로|로|도|만|와|과|게|고|서|면|는데|지만|니까|요|다|니다|수|것|거|때|줄)(\s|$)'
$ruleFixes = New-Object System.Collections.ArrayList
$warnings = New-Object System.Collections.ArrayList
$criticalErrors = New-Object System.Collections.ArrayList

if ($AiCli -ne "none" -and -not $PreAuditedJson -and -not $aiUsed) {
    [void]$criticalErrors.Add("AI subtitle audit failed: $aiError")
}

function Split-SmartTwoLines {
    param([string]$FullText, [string]$BadRegex)
    $words = ($FullText -split '\s+') | Where-Object { $_ -ne "" }
    if ($words.Count -le 1) { return @($FullText.Trim(), "") }
    if ($FullText.Length -le 13) { return @($FullText.Trim(), "") }

    $bestScore = 999999
    $bestL1 = $FullText.Trim()
    $bestL2 = ""
    for ($i = 1; $i -lt $words.Count; $i++) {
        $c1 = ($words[0..($i-1)] -join " ").Trim()
        $c2 = ($words[$i..($words.Count-1)] -join " ").Trim()
        if ($c2 -match $BadRegex) { continue }
        $score = [math]::Abs($c1.Length - $c2.Length)
        if ($c1.Length -gt 15) { $score += ($c1.Length - 15) * 10 }
        if ($c2.Length -gt 15) { $score += ($c2.Length - 15) * 10 }
        if ($score -lt $bestScore) {
            $bestScore = $score
            $bestL1 = $c1
            $bestL2 = $c2
        }
    }
    return @($bestL1, $bestL2)
}

$finalItems = New-Object System.Collections.ArrayList
for ($idx = 0; $idx -lt $workingItems.Count; $idx++) {
    $cur = $workingItems[$idx]
    $l1 = ([string]$cur.line1).Trim()
    $l2 = ([string]$cur.line2).Trim()

    # 빈 문자열 또는 단독 1글자 노이즈 제거
    $stripped = ($l1 + $l2) -replace '[\s\p{P}\p{S}]', ''
    if ($stripped.Length -le 1) {
        [void]$ruleFixes.Add("[$idx] Removed empty/1-char noise subtitle: '$l1 $l2'")
        continue
    }

    # line2가 조사/어미로 시작하거나 15자 초과 시 스마트 재분할
    if (($l2 -and ($l2 -match $badStartRegex)) -or ($l1.Length -gt 15) -or ($l2.Length -gt 15)) {
        $merged = if ($l2) { "$l1 $l2" } else { $l1 }
        $spRes = Split-SmartTwoLines -FullText $merged -BadRegex $badStartRegex
        if ($spRes[0] -ne $l1 -or $spRes[1] -ne $l2) {
            [void]$ruleFixes.Add("[$idx] Re-split '$l1 / $l2' -> '$($spRes[0]) / $($spRes[1])'")
            $l1 = $spRes[0]
            $l2 = $spRes[1]
        }
    }

    # line1이 조사/어미로 시작하는 경우 직전 자막과 간격 <= 0.6s면 첫 어절을 직전 자막 끝으로 이동 시도
    if ($l1 -match $badStartRegex) {
        $fixedLead = $false
        if ($finalItems.Count -gt 0) {
            $prev = $finalItems[$finalItems.Count - 1]
            $gap = [double]$cur.start - [double]$prev.end
            $words = ($l1 -split '\s+') | Where-Object { $_ -ne "" }
            if ($gap -le 0.6 -and $words.Count -ge 2) {
                $firstWord = $words[0]
                $restL1 = ($words[1..($words.Count-1)] -join " ").Trim()
                $prevMerged = if ($prev.line2) { "$($prev.line1) $($prev.line2) $firstWord" } else { "$($prev.line1) $firstWord" }
                $prevSp = Split-SmartTwoLines -FullText $prevMerged -BadRegex $badStartRegex
                $prev.line1 = $prevSp[0]
                $prev.line2 = $prevSp[1]
                $l1 = $restL1
                [void]$ruleFixes.Add("[$idx] Moved leading particle '$firstWord' to prev subtitle")
                $fixedLead = $true
            }
        }
        if (-not $fixedLead -and ($l1 -match $badStartRegex)) {
            [void]$warnings.Add("[$idx] Line1 starts with particle/ending: '$l1'")
        }
    }

    if ($l2 -and ($l2 -match $badStartRegex)) {
        [void]$criticalErrors.Add("[$idx] Line2 starts with forbidden particle/ending: '$l2'")
    }
    if ($l1.Length -gt 18 -or $l2.Length -gt 18) {
        [void]$warnings.Add("[$idx] Line length > 18 chars: '$l1' / '$l2'")
    }

    $st = [double]$cur.start
    $ed = [double]$cur.end
    if (($ed - $st) -lt 0.4) {
        $ed = [math]::Round($st + 0.4, 2)
        [void]$ruleFixes.Add("[$idx] Extended duration to 0.4s")
    }
    if ($finalItems.Count -gt 0) {
        $prev = $finalItems[$finalItems.Count - 1]
        if ([double]$prev.end -gt $st) {
            $prev.end = [math]::Round([math]::Max([double]$prev.start + 0.35, $st - 0.02), 2)
            [void]$ruleFixes.Add("[$idx] Clamped prev.end to prevent overlap")
        }
    }

    [void]$finalItems.Add([ordered]@{
        start   = [math]::Round($st, 2)
        end     = [math]::Round($ed, 2)
        speaker = $cur.speaker
        line1   = $l1
        line2   = $l2
        note    = $cur.note
    })
}

# 4. 결과 및 리포트 저장
$outDir2 = Split-Path -Parent $OutJsonPath
if ($outDir2 -and -not (Test-Path $outDir2)) { New-Item -ItemType Directory -Force -Path $outDir2 | Out-Null }
[System.IO.File]::WriteAllText($OutJsonPath, ($finalItems | ConvertTo-Json -Depth 5), $utf8NoBom)

$diffs = New-Object System.Collections.ArrayList
$maxN = [math]::Max($rawItems.Count, $finalItems.Count)
for ($i = 0; $i -lt $maxN; $i++) {
    $b = if ($i -lt $rawItems.Count) { "$($rawItems[$i].start)-$($rawItems[$i].end): $($rawItems[$i].text)" } else { "" }
    $a = if ($i -lt $finalItems.Count) {
        $joined = if ($finalItems[$i].line2) { "$($finalItems[$i].line1) / $($finalItems[$i].line2)" } else { $finalItems[$i].line1 }
        "$($finalItems[$i].start)-$($finalItems[$i].end): $joined"
    } else { "" }
    if ($b -ne $a) {
        [void]$diffs.Add([ordered]@{ index = $i; before = $b; after = $a })
    }
}

$report = [ordered]@{
    tsv_path        = $TsvPath
    out_json_path   = $OutJsonPath
    context         = $Context
    ai_used         = $aiUsed
    ai_cli          = $aiCliUsed
    ai_error        = $aiError
    raw_count       = $rawItems.Count
    final_count     = $finalItems.Count
    rule_fix_count  = $ruleFixes.Count
    warning_count   = $warnings.Count
    critical_errors = $criticalErrors
    warnings        = $warnings
    rule_fixes      = $ruleFixes
    diffs           = $diffs
}
[System.IO.File]::WriteAllText($ReportPath, ($report | ConvertTo-Json -Depth 6), $utf8NoBom)

Write-Host "[audit] raw=$($rawItems.Count) final=$($finalItems.Count) ai=$aiUsed($aiCliUsed) rule_fixes=$($ruleFixes.Count) warnings=$($warnings.Count) critical=$($criticalErrors.Count)" -ForegroundColor Green

if ($criticalErrors.Count -gt 0 -and -not $AllowWarnings) {
    Write-Error "Subtitle audit gate FAILED with $($criticalErrors.Count) critical error(s). See $ReportPath"
    exit 1
}
exit 0
