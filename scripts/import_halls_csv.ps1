<#
.SYNOPSIS
공공데이터포털(data.go.kr) '보건복지부_전국 장례식장 현황' CSV 파일을
API 키 없이 별길상조 정적 JSON(assets/json/capital-halls.json)으로 병합 변환합니다.

.EXAMPLE
powershell -ExecutionPolicy Bypass -File scripts\import_halls_csv.ps1 -CsvPath "C:\Downloads\전국장례식장현황.csv"
#>
param(
    [Parameter(Mandatory = $true)]
    [string]$CsvPath
)

$ErrorActionPreference = 'Stop'

if (-not (Test-Path $CsvPath)) {
    throw "CSV 파일을 찾을 수 없습니다: $CsvPath"
}

$rootDir = Split-Path -Parent $PSScriptRoot
$jsonPath = Join-Path $rootDir 'assets\json\capital-halls.json'

function Normalize-Name([string]$name) {
    return (($name -replace '[\s\(\)\[\]\-·]', '').ToLower())
}

function Detect-Type([string]$name, [string]$pubFlag) {
    if ($name -match '대학|세브란스|삼성서울|서울아산|성모병원|길병원') { return '대학병원' }
    if ($pubFlag -match '공설' -or $name -match '의료원|보라매|보훈|일산병원|시립|공설') { return '공공·시립' }
    return '전문·병원'
}

function Pick-Field($row, [string[]]$candidates) {
    foreach ($c in $candidates) {
        foreach ($prop in $row.PSObject.Properties) {
            if ($prop.Name -like "*$c*" -and -not [string]::IsNullOrWhiteSpace([string]$prop.Value)) {
                return ([string]$prop.Value).Trim()
            }
        }
    }
    return ''
}

# UTF-8 / CP949 자동 판별 읽기
$rawBytes = [System.IO.File]::ReadAllBytes((Resolve-Path $CsvPath))
try {
    $utf8Strict = New-Object System.Text.UTF8Encoding($false, $true)
    $csvText = $utf8Strict.GetString($rawBytes)
} catch {
    $cp949 = [System.Text.Encoding]::GetEncoding(949)
    $csvText = $cp949.GetString($rawBytes)
}
$rows = $csvText | ConvertFrom-Csv

$existing = [System.IO.File]::ReadAllText($jsonPath, [System.Text.Encoding]::UTF8) | ConvertFrom-Json
$curated = New-Object System.Collections.ArrayList
$seen = @{}

foreach ($h in $existing.halls) {
    if ($h.featured) {
        [void]$curated.Add($h)
        $seen[(Normalize-Name $h.name)] = $h
    }
}

$added = 0
$idx = 0
foreach ($row in $rows) {
    $idx++
    $sido = Pick-Field $row @('시도', '광역')
    $region = $null
    if ($sido -like '서울*') { $region = '서울' }
    elseif ($sido -like '경기*') { $region = '경기' }
    elseif ($sido -like '인천*') { $region = '인천' }
    if (-not $region) { continue }

    $name = Pick-Field $row @('시설명', '장례식장명', '업체명')
    if (-not $name) { continue }

    $district = Pick-Field $row @('시군구', '구군')
    $address = Pick-Field $row @('도로명주소', '소재지도로명주소', '주소')
    $phone = Pick-Field $row @('전화번호', '연락처')
    $binsoCnt = Pick-Field $row @('빈소수', '빈소')
    $pubFlag = Pick-Field $row @('공사설', '구분')
    $parking = Pick-Field $row @('주차대수', '주차')

    $norm = Normalize-Name $name
    if ($seen.ContainsKey($norm)) {
        if ($phone -and -not $seen[$norm].phone) {
            $seen[$norm] | Add-Member -NotePropertyName phone -NotePropertyValue $phone -Force
        }
        continue
    }

    $hallType = Detect-Type $name $pubFlag
    $defaultPrice = if ($hallType -eq '공공·시립') {
        '공공 장례식장 평균 25만 ~ 90만 원대 (e하늘 상세 확인)'
    } elseif ($hallType -eq '대학병원') {
        '대학병원 평균 45만 ~ 200만 원대 (e하늘 상세 확인)'
    } else {
        '전문 장례식장 평균 30만 ~ 120만 원대 (e하늘 상세 확인)'
    }

    $entry = [ordered]@{
        id             = "csv-$region-$idx"
        name           = $name
        region         = $region
        district       = if ($district) { $district } else { $region }
        type           = $hallType
        address        = $address
        phone          = $phone
        binsoCount     = if ($binsoCnt -match '^\d+$') { "${binsoCnt}실" } elseif ($binsoCnt) { $binsoCnt } else { '시설 문의' }
        roomPriceRange = $defaultPrice
        anchisilPrice  = '1일 약 7만 ~ 12만 원 선 (e하늘 상세 확인)'
        noBinsoNote    = if ($parking) { "주차 ${parking}대 · 무빈소 가능 여부 사전 확인 권장" } else { '무빈소·가족장 가능 여부 사전 확인 권장' }
        highlight      = "$region $district 소재 $hallType 장례식장 (공공데이터 등록 시설)"
        featured       = $false
    }
    [void]$curated.Add([pscustomobject]$entry)
    $seen[$norm] = $entry
    $added++
}

$outputObj = [ordered]@{
    updatedAt  = (Get-Date).ToString('yyyy-MM-dd')
    source     = $existing.source
    ehaneulUrl = $existing.ehaneulUrl
    totalCount = $curated.Count
    halls      = $curated
}

$jsonOut = ($outputObj | ConvertTo-Json -Depth 6) + "`n"
[System.IO.File]::WriteAllText($jsonPath, $jsonOut, (New-Object System.Text.UTF8Encoding($false)))
Write-Output "완료: 수도권 장례식장 총 $($curated.Count)곳 저장 (CSV 신규 병합 ${added}곳) -> $jsonPath"
