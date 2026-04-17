<#
.SYNOPSIS
    WSL2 네트워킹 문제를 복구하는 스크립트.

.DESCRIPTION
    다음 작업을 수행합니다:
      1. VirtualMachinePlatform / HypervisorPlatform 재활성화
      2. HNS 데이터 백업 후 초기화 (재시작 시 WSL이 NAT 재생성)
      3. BlueStacks 등 알려진 가상화 충돌 앱의 레지스트리 잔재 제거
      4. Hypervisor 시작 설정 복구 (필요 시)

    실행 전 사용자 확인 프롬프트가 있으며, 모든 변경은 로그로 남습니다.
    실행 후 반드시 완전 재부팅(shutdown /r /t 0 /f)이 필요합니다.

.PARAMETER SkipConfirmation
    확인 프롬프트 없이 바로 실행. 자동화 용도.

.PARAMETER AutoReboot
    완료 후 자동으로 재부팅 (10초 카운트다운).

.EXAMPLE
    .\Repair-WslNetwork.ps1

.EXAMPLE
    .\Repair-WslNetwork.ps1 -SkipConfirmation -AutoReboot

.NOTES
    작성일     : 2026-04-17
    요구사항   : 관리자 권한 PowerShell
    주의사항   : 실행 전 모든 작업 저장 필요. 재부팅 필수.
    로그 위치  : $env:USERPROFILE\Tools\wsl-diagnostics\logs\
#>

[CmdletBinding()]
param(
    [switch]$SkipConfirmation,
    [switch]$AutoReboot
)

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
# 로그 디렉토리
# ============================================================
$logDir = "$env:USERPROFILE\Tools\wsl-diagnostics\logs"
if (-not (Test-Path $logDir)) {
    New-Item -Path $logDir -ItemType Directory -Force | Out-Null
}
$logFile = Join-Path $logDir "repair_$(Get-Date -Format 'yyyyMMdd_HHmmss').log"
Start-Transcript -Path $logFile | Out-Null

# ============================================================
# 실행 전 경고 및 확인
# ============================================================
Write-Host "`n$('=' * 60)" -ForegroundColor DarkGray
Write-Host " WSL2 네트워크 복구 스크립트" -ForegroundColor Cyan
Write-Host "$('=' * 60)" -ForegroundColor DarkGray

Write-Host "`n[경고] 이 스크립트는 다음 시스템 설정을 변경합니다:" -ForegroundColor Yellow
Write-Host "  1. Windows 기능 재활성화 (VirtualMachinePlatform, HypervisorPlatform)"
Write-Host "  2. HNS 네트워크 데이터 초기화 (백업 자동 생성)"
Write-Host "  3. BlueStacks/NoxPlayer 등 레지스트리 잔재 제거"
Write-Host "  4. 완료 후 재부팅 필요"
Write-Host "`n  로그 파일: $logFile" -ForegroundColor DarkGray

if (-not $SkipConfirmation) {
    Write-Host "`n계속하시겠습니까? (y/N): " -ForegroundColor Yellow -NoNewline
    $confirm = Read-Host
    if ($confirm -ne 'y' -and $confirm -ne 'Y') {
        Write-Host "취소됨." -ForegroundColor DarkGray
        Stop-Transcript | Out-Null
        exit 0
    }
}

# ============================================================
# Step 1: WSL 종료 및 서비스 중지
# ============================================================
Write-Host "`n[1/5] WSL 종료 및 관련 서비스 중지..." -ForegroundColor Cyan
wsl --shutdown 2>&1 | Out-Null
Start-Sleep -Seconds 2

$servicesToStop = @("WslService", "hns", "vmcompute")
foreach ($svc in $servicesToStop) {
    try {
        Stop-Service -Name $svc -Force -ErrorAction Stop
        Write-Host "  [OK] $svc 중지됨" -ForegroundColor Green
    }
    catch {
        Write-Host "  [SKIP] $svc (이미 중지 상태 또는 없음)" -ForegroundColor DarkGray
    }
}

# ============================================================
# Step 2: Windows 기능 재활성화
# ============================================================
Write-Host "`n[2/5] VirtualMachinePlatform / HypervisorPlatform 재활성화..." -ForegroundColor Cyan
$featuresToEnable = @("VirtualMachinePlatform", "HypervisorPlatform")

foreach ($feature in $featuresToEnable) {
    $current = Get-WindowsOptionalFeature -Online -FeatureName $feature -ErrorAction SilentlyContinue
    if ($null -eq $current) {
        Write-Host "  [SKIP] $feature (이 Windows 에디션에서 지원 안 됨)" -ForegroundColor DarkGray
        continue
    }
    if ($current.State -eq "Enabled") {
        Write-Host "  [OK] $feature 이미 활성화됨" -ForegroundColor Green
    }
    else {
        Write-Host "  [...] $feature 활성화 중 (시간 걸릴 수 있음)..." -ForegroundColor Yellow
        $result = Enable-WindowsOptionalFeature -Online -FeatureName $feature -All -NoRestart -ErrorAction SilentlyContinue
        if ($result.RestartNeeded) {
            Write-Host "  [OK] $feature 활성화됨 (재부팅 필요)" -ForegroundColor Green
        }
        else {
            Write-Host "  [OK] $feature 활성화됨" -ForegroundColor Green
        }
    }
}

# ============================================================
# Step 3: Hypervisor 시작 설정 복구 (Off인 경우만)
# ============================================================
Write-Host "`n[3/5] Hypervisor 시작 설정 점검..." -ForegroundColor Cyan
$bcdOutput = bcdedit /enum | Select-String "hypervisorlaunchtype" | Out-String
if ($bcdOutput -match "Off") {
    Write-Host "  [FIX] hypervisorlaunchtype=Off -> Auto로 변경" -ForegroundColor Yellow
    bcdedit /set hypervisorlaunchtype auto | Out-Null
}
else {
    Write-Host "  [OK] Hypervisor 정상 (변경 불필요)" -ForegroundColor Green
}

# ============================================================
# Step 4: 가상화 충돌 앱 레지스트리 잔재 제거
# ============================================================
Write-Host "`n[4/5] 가상화 충돌 앱 레지스트리 잔재 제거..." -ForegroundColor Cyan
$regPathsToRemove = @(
    "HKLM:\SOFTWARE\BlueStacksInstaller",
    "HKLM:\SOFTWARE\BlueStacks",
    "HKLM:\SOFTWARE\BlueStacks_nxt",
    "HKLM:\SOFTWARE\WOW6432Node\BlueStacks",
    "HKLM:\SOFTWARE\WOW6432Node\BlueStacksInstaller"
)

$removedCount = 0
foreach ($path in $regPathsToRemove) {
    if (Test-Path $path -ErrorAction SilentlyContinue) {
        try {
            Remove-Item -Path $path -Recurse -Force -ErrorAction Stop
            Write-Host "  [OK] 제거: $path" -ForegroundColor Green
            $removedCount++
        }
        catch {
            Write-Host "  [FAIL] 제거 실패: $path ($($_.Exception.Message))" -ForegroundColor Red
        }
    }
}
if ($removedCount -eq 0) {
    Write-Host "  [OK] 제거할 잔재 없음" -ForegroundColor Green
}

# ============================================================
# Step 5: HNS 데이터 초기화 (백업 후)
# ============================================================
Write-Host "`n[5/5] HNS 네트워크 데이터 초기화..." -ForegroundColor Cyan
$hnsPath = "$env:ProgramData\Microsoft\Windows\HNS"
$timestamp = Get-Date -Format 'yyyyMMdd_HHmmss'

$hnsFiles = Get-ChildItem "$hnsPath\HNS.data*" -ErrorAction SilentlyContinue
if ($hnsFiles.Count -eq 0) {
    Write-Host "  [OK] HNS 데이터 파일 없음 (정리 불필요)" -ForegroundColor Green
}
else {
    foreach ($file in $hnsFiles) {
        $backupPath = "$($file.FullName).bak_$timestamp"
        try {
            Copy-Item $file.FullName $backupPath -ErrorAction Stop
            Remove-Item $file.FullName -Force -ErrorAction Stop
            Write-Host "  [OK] $($file.Name) -> 백업: $(Split-Path $backupPath -Leaf)" -ForegroundColor Green
        }
        catch {
            Write-Host "  [FAIL] $($file.Name) 처리 실패: $($_.Exception.Message)" -ForegroundColor Red
        }
    }
}

# ============================================================
# 완료
# ============================================================
Write-Host "`n$('=' * 60)" -ForegroundColor DarkGray
Write-Host " 복구 완료" -ForegroundColor Green
Write-Host "$('=' * 60)" -ForegroundColor DarkGray

Write-Host "`n⚠️  반드시 완전 재부팅이 필요합니다." -ForegroundColor Yellow
Write-Host "    Windows 빠른 시작(Fast Startup) 때문에 일반 '종료'는 효과가 없습니다." -ForegroundColor Yellow
Write-Host "    아래 명령을 사용하거나, Shift+클릭으로 '다시 시작'을 누르세요:" -ForegroundColor Yellow
Write-Host "`n    shutdown /r /t 0 /f" -ForegroundColor Green

Write-Host "`n재부팅 후 검증:" -ForegroundColor Cyan
Write-Host "    .\Test-WslHealth.ps1" -ForegroundColor Green
Write-Host "    wsl" -ForegroundColor Green

Write-Host "`n로그: $logFile" -ForegroundColor DarkGray
Stop-Transcript | Out-Null

# ============================================================
# 자동 재부팅 (옵션)
# ============================================================
if ($AutoReboot) {
    Write-Host "`n10초 후 자동 재부팅됩니다. 취소: Ctrl+C" -ForegroundColor Yellow
    for ($i = 10; $i -gt 0; $i--) {
        Write-Host "  $i..." -NoNewline -ForegroundColor Yellow
        Start-Sleep -Seconds 1
    }
    Write-Host ""
    shutdown /r /t 0 /f
}
