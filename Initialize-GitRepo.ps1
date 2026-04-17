<#
.SYNOPSIS
    wsl-diagnostics 프로젝트의 Git 저장소를 초기화하는 스크립트.

.DESCRIPTION
    두 가지 시나리오를 지원합니다:
      - Scenario A: GitHub에서 이미 빈 repo를 만든 경우 (URL 입력)
      - Scenario B: 로컬만 초기화하고 나중에 원격 연결

.EXAMPLE
    # 대화형 실행 (권장)
    .\Initialize-GitRepo.ps1

.EXAMPLE
    # GitHub URL을 파라미터로 전달
    .\Initialize-GitRepo.ps1 -RemoteUrl "https://github.com/myname/wsl-diagnostics.git"

.NOTES
    이 스크립트는 wsl-diagnostics 프로젝트 폴더 안에서 실행해야 합니다.
    Git이 설치되어 있어야 합니다.
#>

[CmdletBinding()]
param(
    [string]$RemoteUrl = "",
    [string]$UserName = "",
    [string]$UserEmail = ""
)

# ============================================================
# 유틸리티
# ============================================================
function Write-Step { param([string]$M) Write-Host "`n==> $M" -ForegroundColor Cyan }
function Write-Info { param([string]$M) Write-Host "    $M" -ForegroundColor Gray }
function Write-Ok   { param([string]$M) Write-Host "    [OK] $M" -ForegroundColor Green }
function Write-Warn { param([string]$M) Write-Host "    [WARN] $M" -ForegroundColor Yellow }
function Write-Err  { param([string]$M) Write-Host "    [ERROR] $M" -ForegroundColor Red }

# ============================================================
# 사전 점검
# ============================================================
Write-Step "사전 점검"

# Git 설치 여부
$gitVersion = git --version 2>&1
if ($LASTEXITCODE -ne 0) {
    Write-Err "Git이 설치되어 있지 않습니다. https://git-scm.com 에서 설치 후 다시 실행하세요."
    exit 1
}
Write-Ok "$gitVersion"

# 현재 폴더에 필수 파일이 있는지 확인
$requiredFiles = @("Test-WslHealth.ps1", "Repair-WslNetwork.ps1", "README.md", "LICENSE", ".gitignore")
$missing = @()
foreach ($f in $requiredFiles) {
    if (-not (Test-Path $f)) { $missing += $f }
}
if ($missing.Count -gt 0) {
    Write-Err "현재 폴더에 필수 파일 누락: $($missing -join ', ')"
    Write-Info "wsl-diagnostics 프로젝트 폴더에서 실행 중인지 확인하세요."
    exit 1
}
Write-Ok "모든 필수 파일 존재"

# 이미 git 저장소인지 확인
if (Test-Path ".git") {
    Write-Warn "이미 git 저장소입니다. 초기화를 건너뜁니다."
    Write-Info "원격 연결만 변경하고 싶다면: git remote set-url origin <URL>"
    exit 0
}

# ============================================================
# Git 사용자 정보 (전역 설정이 없으면 물어봄)
# ============================================================
Write-Step "Git 사용자 정보 확인"

$globalName  = git config --global user.name
$globalEmail = git config --global user.email

if ([string]::IsNullOrWhiteSpace($globalName) -or [string]::IsNullOrWhiteSpace($globalEmail)) {
    Write-Warn "전역 Git 사용자 정보가 설정되지 않았습니다."

    if ([string]::IsNullOrWhiteSpace($UserName)) {
        $UserName = Read-Host "    Git 사용자 이름 (예: honggildong)"
    }
    if ([string]::IsNullOrWhiteSpace($UserEmail)) {
        $UserEmail = Read-Host "    Git 이메일 (GitHub 계정 이메일 권장)"
    }

    # 이 저장소에만 설정할지, 전역으로 설정할지 선택
    Write-Host "    이 정보를 어디에 저장하시겠습니까?" -ForegroundColor Yellow
    Write-Host "      1) 이 저장소에만 (--local)" -ForegroundColor Gray
    Write-Host "      2) 전역으로 (--global, 이후 모든 repo 기본값)" -ForegroundColor Gray
    $scope = Read-Host "    선택 (1/2, 기본 1)"
    if ($scope -eq "2") {
        git config --global user.name $UserName
        git config --global user.email $UserEmail
        Write-Ok "전역 설정 완료: $UserName <$UserEmail>"
    } else {
        # 일단 init 후에 local 설정 (아래)
        $script:PendingLocalName  = $UserName
        $script:PendingLocalEmail = $UserEmail
    }
}
else {
    Write-Ok "이미 설정됨: $globalName <$globalEmail>"
}

# ============================================================
# Remote URL 결정
# ============================================================
Write-Step "원격 저장소 설정"

if ([string]::IsNullOrWhiteSpace($RemoteUrl)) {
    Write-Host "    GitHub에 이미 빈 저장소를 만드셨나요?" -ForegroundColor Yellow
    Write-Host "      1) 네. URL 입력할게요 (예: https://github.com/myname/wsl-diagnostics.git)" -ForegroundColor Gray
    Write-Host "      2) 아니요. 로컬만 초기화하고 나중에 연결할게요" -ForegroundColor Gray
    $choice = Read-Host "    선택 (1/2)"

    if ($choice -eq "1") {
        $RemoteUrl = Read-Host "    GitHub Repo URL"
    }
}

# ============================================================
# Git 저장소 초기화
# ============================================================
Write-Step "Git 저장소 초기화"

# 기본 브랜치 main
git init -b main | Out-Null
Write-Ok "git init 완료 (기본 브랜치: main)"

# pending local config 적용
if ($script:PendingLocalName) {
    git config user.name  $script:PendingLocalName
    git config user.email $script:PendingLocalEmail
    Write-Ok "로컬 설정: $($script:PendingLocalName) <$($script:PendingLocalEmail)>"
}

# 첫 커밋
Write-Step "초기 커밋"
git add .
git commit -m "Initial commit: WSL2 diagnostics and repair toolkit" | Out-Null
if ($LASTEXITCODE -eq 0) {
    Write-Ok "초기 커밋 완료"
} else {
    Write-Err "커밋 실패. 'git status'로 확인하세요."
    exit 1
}

# ============================================================
# 원격 연결 및 푸시
# ============================================================
if (-not [string]::IsNullOrWhiteSpace($RemoteUrl)) {
    Write-Step "원격 저장소 연결 및 푸시"

    git remote add origin $RemoteUrl
    Write-Ok "origin 추가: $RemoteUrl"

    Write-Info "푸시를 시도합니다..."
    git push -u origin main 2>&1 | ForEach-Object { Write-Info $_ }

    if ($LASTEXITCODE -eq 0) {
        Write-Ok "푸시 완료. GitHub에서 확인하세요."
    } else {
        Write-Warn "푸시 실패. 아래 원인 중 하나일 가능성이 높습니다:"
        Write-Info "  - GitHub 인증 정보 문제 (Personal Access Token 필요)"
        Write-Info "  - 원격 저장소가 이미 커밋을 갖고 있음 (README 등 초기화 옵션)"
        Write-Info "  - 네트워크 문제"
        Write-Info ""
        Write-Info "해결 후 수동으로 다시 시도:"
        Write-Info "  git push -u origin main"
    }
}
else {
    Write-Step "로컬 초기화만 완료"
    Write-Info "나중에 GitHub repo를 만든 뒤:"
    Write-Info "  git remote add origin https://github.com/<your-username>/wsl-diagnostics.git"
    Write-Info "  git push -u origin main"
}

# ============================================================
# 요약
# ============================================================
Write-Host "`n$('=' * 60)" -ForegroundColor DarkGray
Write-Host " 완료" -ForegroundColor Green
Write-Host "$('=' * 60)" -ForegroundColor DarkGray

git log --oneline | Select-Object -First 3 | ForEach-Object {
    Write-Host "  $_" -ForegroundColor Gray
}

Write-Host "`n다음 단계:" -ForegroundColor Cyan
Write-Host "  git status                 # 현재 상태" -ForegroundColor Gray
Write-Host "  git log --oneline          # 커밋 히스토리" -ForegroundColor Gray
Write-Host "  git remote -v              # 원격 연결 확인" -ForegroundColor Gray
