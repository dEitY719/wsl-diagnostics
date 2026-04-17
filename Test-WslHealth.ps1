<#
.SYNOPSIS
    WSL2 환경 상태를 진단하는 스크립트. 변경 작업 없음 (read-only).

.DESCRIPTION
    WSL2가 정상 동작하는 데 필요한 Windows 기능, 서비스, 네트워크 객체,
    가상 어댑터, 가상화 설정 상태를 종합 점검합니다.
    문제가 발견되면 원인 분류와 추천 조치를 제시합니다.

.EXAMPLE
    .\Test-WslHealth.ps1

.EXAMPLE
    .\Test-WslHealth.ps1 -Verbose

.NOTES
    작성일  : 2026-04-17
    요구사항 : 관리자 권한 PowerShell
    안전성   : 읽기 전용, 시스템 변경 없음
#>

[CmdletBinding()]
param()

# ============================================================
# 관리자 권한 확인
# ============================================================
$isAdmin = ([Security.Principal.WindowsPrincipal] `
    [Security.Principal.WindowsIdentity]::GetCurrent() `
    ).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)

if (-not $isAdmin) {
    Write-Host "[ERROR] 관리자 권한 PowerShell에서 실행해야 합니다." -ForegroundColor Red
    exit 1
}

# ============================================================
# 상태 수집 (각 섹션은 독립적)
# ============================================================
$issues = [System.Collections.Generic.List[string]]::new()

function Write-Section {
    param([string]$Title)
    Write-Host "`n$('=' * 60)" -ForegroundColor DarkGray
    Write-Host " $Title" -ForegroundColor Cyan
    Write-Host "$('=' * 60)" -ForegroundColor DarkGray
}

function Write-Pass { param([string]$Message) Write-Host "  [OK]   $Message" -ForegroundColor Green }
function Write-Warn { param([string]$Message) Write-Host "  [WARN] $Message" -ForegroundColor Yellow }
function Write-Fail { param([string]$Message) Write-Host "  [FAIL] $Message" -ForegroundColor Red }

# ----- 1. WSL 버전 -----
Write-Section "1. WSL 버전"
try {
    $wslVersion = wsl --version 2>&1 | Out-String
    Write-Host $wslVersion.Trim()
}
catch {
    Write-Fail "wsl 명령 실행 실패. WSL이 설치되어 있지 않을 수 있음."
    $issues.Add("WSL 미설치 또는 PATH 누락")
}

# ----- 2. Windows 기능 (가장 중요!) -----
Write-Section "2. Windows 기능 상태 (WSL2 핵심 의존성)"
$requiredFeatures = @(
    "VirtualMachinePlatform",
    "HypervisorPlatform",
    "Microsoft-Hyper-V-All",
    "Microsoft-Windows-Subsystem-Linux"
)

$features = Get-WindowsOptionalFeature -Online |
    Where-Object { $_.FeatureName -in $requiredFeatures } |
    Select-Object FeatureName, State

$features | Format-Table -AutoSize | Out-String | Write-Host

foreach ($f in $features) {
    if ($f.State -ne "Enabled") {
        if ($f.FeatureName -in @("VirtualMachinePlatform", "HypervisorPlatform")) {
            Write-Fail "$($f.FeatureName) 가 비활성화됨 -> WSL2 NAT 생성 실패의 주요 원인"
            $issues.Add("필수 기능 비활성: $($f.FeatureName)")
        }
        elseif ($f.FeatureName -eq "Microsoft-Windows-Subsystem-Linux") {
            Write-Fail "WSL 기능 자체가 꺼져있음"
            $issues.Add("WSL 기능 비활성")
        }
        else {
            Write-Warn "$($f.FeatureName) 비활성화 (Hyper-V GUI 관련, WSL2만 쓴다면 필수 아님)"
        }
    }
    else {
        Write-Pass "$($f.FeatureName) 활성화됨"
    }
}

# ----- 3. Hypervisor 실행 설정 (BCD) -----
Write-Section "3. Hypervisor 시작 설정 (BCD)"
$bcdOutput = bcdedit /enum | Select-String "hypervisorlaunchtype" | Out-String
Write-Host $bcdOutput.Trim()

if ($bcdOutput -match "Off") {
    Write-Fail "hypervisorlaunchtype=Off 상태. BlueStacks 등 앱플레이어가 Hyper-V를 끈 것으로 의심됨"
    $issues.Add("Hypervisor 비활성화 (bcdedit)")
}
elseif ($bcdOutput -match "Auto") {
    Write-Pass "Hypervisor 정상 (Auto)"
}

# ----- 4. 핵심 서비스 상태 -----
Write-Section "4. WSL/Hyper-V 핵심 서비스"
$services = Get-Service -Name "WslService", "hns", "vmcompute", "vmms", "hvservice", "hvhost" `
    -ErrorAction SilentlyContinue |
    Select-Object Name, Status, StartType

$services | Format-Table -AutoSize | Out-String | Write-Host

$criticalSvc = @("WslService", "hns", "vmcompute")
foreach ($svcName in $criticalSvc) {
    $svc = $services | Where-Object Name -EQ $svcName
    if ($null -eq $svc) {
        Write-Fail "$svcName 서비스 없음"
        $issues.Add("핵심 서비스 누락: $svcName")
    }
    elseif ($svc.Status -ne "Running") {
        Write-Warn "$svcName 상태: $($svc.Status) (필요 시 자동 시작됨)"
    }
    else {
        Write-Pass "$svcName Running"
    }
}

# ----- 5. HNS 네트워크 -----
Write-Section "5. HNS 네트워크 객체"
$hnsNets = Get-HnsNetwork -ErrorAction SilentlyContinue |
    Select-Object Name, Type, @{N="Id"; E={$_.Id}}

if ($null -eq $hnsNets) {
    Write-Fail "HNS 네트워크 조회 실패 또는 비어있음"
    $issues.Add("HNS 네트워크 없음")
}
else {
    $hnsNets | Format-Table -AutoSize | Out-String | Write-Host

    $wslNet = $hnsNets | Where-Object { $_.Name -match "WSL" }
    if ($null -eq $wslNet) {
        Write-Fail "WSL 네트워크 객체 없음 -> NAT 생성 실패 상태"
        $issues.Add("WSL HNS 네트워크 미생성")
    }
    else {
        Write-Pass "WSL 네트워크 객체 존재: $($wslNet.Name)"
    }
}

# ----- 6. 가상 어댑터 -----
Write-Section "6. vEthernet (WSL) 가상 어댑터"
$wslAdapter = Get-NetAdapter -IncludeHidden -ErrorAction SilentlyContinue |
    Where-Object { $_.Name -like "*WSL*" } |
    Select-Object Name, Status, InterfaceDescription

if ($null -eq $wslAdapter) {
    Write-Fail "vEthernet (WSL ...) 어댑터 없음"
    $issues.Add("WSL 가상 어댑터 없음")
}
else {
    $wslAdapter | Format-Table -AutoSize | Out-String | Write-Host
    Write-Pass "WSL 가상 어댑터 존재"
}

# ----- 7. NAT 규칙 -----
Write-Section "7. NAT 규칙"
$nats = Get-NetNat -ErrorAction SilentlyContinue
if ($null -eq $nats -or $nats.Count -eq 0) {
    Write-Warn "NetNat 규칙 없음 (HNS가 자체 관리하므로 꼭 있어야 하는 건 아님)"
}
else {
    $nats | Select-Object Name, InternalIPInterfaceAddressPrefix |
        Format-Table -AutoSize | Out-String | Write-Host
    Write-Pass "NAT 규칙 존재"
}

# ----- 8. .wslconfig 파일 -----
Write-Section "8. .wslconfig 파일"
$wslConfigPath = "$env:USERPROFILE\.wslconfig"
if (Test-Path $wslConfigPath) {
    Write-Host "  경로: $wslConfigPath" -ForegroundColor DarkGray
    Write-Host "  --- 내용 ---" -ForegroundColor DarkGray
    Get-Content $wslConfigPath | ForEach-Object { Write-Host "  $_" -ForegroundColor Gray }
    Write-Host "  ------------" -ForegroundColor DarkGray
}
else {
    Write-Host "  .wslconfig 파일 없음 (기본 설정 사용 중)" -ForegroundColor DarkGray
}

# ----- 9. 가상화 충돌 앱 탐지 -----
Write-Section "9. 가상화 충돌 가능 앱 잔재"
$conflictApps = @(
    @{Name="BlueStacks"; RegPaths=@("HKLM:\SOFTWARE\BlueStacks*", "HKLM:\SOFTWARE\BlueStacksInstaller", "HKLM:\SOFTWARE\WOW6432Node\BlueStacks*")},
    @{Name="NoxPlayer"; RegPaths=@("HKLM:\SOFTWARE\Nox", "HKLM:\SOFTWARE\WOW6432Node\Nox")},
    @{Name="LDPlayer"; RegPaths=@("HKLM:\SOFTWARE\leidian*", "HKLM:\SOFTWARE\WOW6432Node\leidian*")},
    @{Name="MuMu"; RegPaths=@("HKLM:\SOFTWARE\MuMu*", "HKLM:\SOFTWARE\WOW6432Node\MuMu*")},
    @{Name="VMware"; RegPaths=@("HKLM:\SOFTWARE\VMware, Inc.\VMware Workstation")},
    @{Name="VirtualBox"; RegPaths=@("HKLM:\SOFTWARE\Oracle\VirtualBox")}
)

$foundConflicts = $false
foreach ($app in $conflictApps) {
    foreach ($path in $app.RegPaths) {
        if (Test-Path $path -ErrorAction SilentlyContinue) {
            Write-Warn "$($app.Name) 잔재 발견: $path"
            $foundConflicts = $true
            $issues.Add("가상화 충돌 앱 잔재: $($app.Name)")
        }
    }
}
if (-not $foundConflicts) {
    Write-Pass "알려진 가상화 충돌 앱 잔재 없음"
}

# ============================================================
# 요약
# ============================================================
Write-Section "진단 요약"
if ($issues.Count -eq 0) {
    Write-Host "`n  ✅ 모든 항목 정상. WSL2가 건강한 상태입니다.`n" -ForegroundColor Green
}
else {
    Write-Host "`n  ⚠️  발견된 문제 $($issues.Count)건:`n" -ForegroundColor Yellow
    foreach ($i in $issues) {
        Write-Host "    - $i" -ForegroundColor Yellow
    }

    Write-Host "`n  추천 조치:" -ForegroundColor Cyan
    if ($issues -match "필수 기능 비활성|Hypervisor 비활성화|WSL HNS 네트워크 미생성|WSL 가상 어댑터 없음") {
        Write-Host "    -> Repair-WslNetwork.ps1 실행 후 완전 재부팅 (shutdown /r /t 0 /f)" -ForegroundColor Cyan
    }
    if ($issues -match "가상화 충돌 앱 잔재") {
        Write-Host "    -> 해당 앱 완전 제거 후 Repair-WslNetwork.ps1 실행" -ForegroundColor Cyan
    }
    Write-Host ""
}
