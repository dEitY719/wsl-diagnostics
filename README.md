# wsl-diagnostics

회사/학교 관리 PC 환경에서 발생하는 WSL2 네트워킹 문제를 진단하고 복구하는 PowerShell 스크립트 모음.

## 배경

BlueStacks, NoxPlayer 같은 안드로이드 앱플레이어는 설치 시 `VirtualMachinePlatform`을 비활성화하는데, 이후 앱을 제거해도 원상 복구되지 않습니다. 이 상태에서는 WSL2가 다음과 같은 연쇄 증상을 보입니다:

- `wsl: 네트워크(networkingMode Nat)를 구성하지 못했습니다. networkingMode VirtioProxy(으)로 대체합니다.`
- `vEthernet (WSL ...)` 어댑터 사라짐
- VSCode Remote-WSL 연결 시 `1006 fetch error`
- `Get-HnsNetwork`에 WSL 항목 없음

이 프로젝트는 해당 증상을 **자동으로 진단**하고, 필요 시 **일괄 복구**하는 스크립트를 제공합니다.

## 구성

| 파일 | 용도 | 안전성 |
|------|------|--------|
| `Test-WslHealth.ps1` | 9개 항목 상태 진단 | 읽기 전용 |
| `Repair-WslNetwork.ps1` | 네트워크 복구 (5단계) | 시스템 변경 (확인 프롬프트 포함) |

## 요구사항

- Windows 10 (빌드 19041 이상) 또는 Windows 11
- WSL2 설치됨
- 관리자 권한 PowerShell

## 설치

### 방법 1: Git clone

```powershell
cd "$env:USERPROFILE\Tools"
git clone https://github.com/<your-username>/wsl-diagnostics.git
cd wsl-diagnostics
```

### 방법 2: ZIP 다운로드

GitHub 저장소 페이지에서 `Code → Download ZIP` 받은 후 `$env:USERPROFILE\Tools\wsl-diagnostics\` 에 압축 해제.

## 첫 실행 시 PowerShell 실행 정책 설정

회사 관리 PC는 기본적으로 `.ps1` 실행이 제한됩니다. 사용자 범위만 허용하는 게 가장 안전합니다:

```powershell
Set-ExecutionPolicy -ExecutionPolicy RemoteSigned -Scope CurrentUser
```

GPO가 실행 정책을 강제한다면 우회 실행:

```powershell
powershell -ExecutionPolicy Bypass -File .\Test-WslHealth.ps1
```

## 사용법

### 진단

```powershell
cd "$env:USERPROFILE\Tools\wsl-diagnostics"
.\Test-WslHealth.ps1
```

**관리자 PowerShell**에서 실행. 시스템 변경 없이 읽기만 하므로 언제든 안전합니다.

### 복구

```powershell
.\Repair-WslNetwork.ps1
```

확인 프롬프트에 `y` 입력 후 진행. 완료되면 **반드시 완전 재부팅**:

```powershell
shutdown /r /t 0 /f
```

> Windows 빠른 시작(Fast Startup) 때문에 일반 "종료 후 부팅"은 효과가 없을 수 있습니다.

#### 옵션

| 옵션 | 용도 |
|------|------|
| `-SkipConfirmation` | 확인 프롬프트 생략 |
| `-AutoReboot` | 완료 후 10초 카운트다운 후 자동 재부팅 |

```powershell
.\Repair-WslNetwork.ps1 -SkipConfirmation -AutoReboot
```

### 검증

재부팅 후:

```powershell
.\Test-WslHealth.ps1   # 모든 항목 정상인지 확인
wsl                    # 경고 없이 접속되어야 정상
```

## Repair 스크립트가 하는 일

1. WSL 종료 및 관련 서비스(`WslService`, `hns`, `vmcompute`) 중지
2. `VirtualMachinePlatform`, `HypervisorPlatform` Windows 기능 재활성화
3. `bcdedit`의 `hypervisorlaunchtype`이 `Off`면 `Auto`로 복구
4. 알려진 가상화 충돌 앱(BlueStacks 등) 레지스트리 잔재 제거
5. HNS 네트워크 데이터 백업 후 초기화 (재부팅 시 WSL이 새 NAT 생성)

모든 변경은 `logs/repair_<timestamp>.log`에 기록됩니다.

## 실행 시점 가이드

**Test-WslHealth.ps1**
- WSL 실행 시 네트워크 경고 발생
- VSCode Remote-WSL 연결 실패 (1006 에러 등)
- Windows 기능 업데이트 직후
- 가상화 관련 앱 설치/제거 직후
- `wsl` 접속이 느리거나 인터넷이 안 될 때

**Repair-WslNetwork.ps1**
- `Test-WslHealth.ps1`이 관련 문제를 보고한 경우
- 다른 해결책으로 효과가 없을 때

## 트러블슈팅

### "이 시스템에서 스크립트를 실행할 수 없으므로..."
실행 정책 문제. 위의 "첫 실행 시 PowerShell 실행 정책 설정" 참고.

### "DISM.exe 실행 실패" (Repair 중)
Windows Update 진행 중이거나 시스템 무결성 문제. 다음 실행 후 재시도:

```powershell
sfc /scannow
dism /online /cleanup-image /restorehealth
```

### 복구 후에도 WSL 경고 지속
1. **완전 재부팅** 했는지 재확인 (`shutdown /r /t 0 /f` 또는 Shift+재시작)
2. BIOS/UEFI에서 가상화(VT-x, AMD-V) 활성화 확인
3. 백신/EDR이 차단 가능성 → IT팀 문의

### GPO로 Windows 기능 변경이 막힌 경우
회사 도메인 PC에서 발생 가능. IT팀에 `VirtualMachinePlatform` 활성화 필요성 공유 필요.

## 로그 정리

30일 이상 된 로그 삭제:

```powershell
Get-ChildItem ".\logs\" -Filter "*.log" |
    Where-Object { $_.LastWriteTime -lt (Get-Date).AddDays(-30) } |
    Remove-Item -Force
```

## 로드맵

- [ ] Pester 기반 유닛 테스트
- [ ] Docker Desktop 충돌 시나리오 복구 모듈
- [ ] Hyper-V Manager에서 수동 제거된 WSL 스위치 복구
- [ ] `Install-Module` 가능한 PowerShell 모듈 패키징
- [ ] 다국어 메시지 지원 (현재 한국어 혼용)

## 라이선스

MIT License. 자세한 내용은 [LICENSE](./LICENSE) 참고.

## 변경 이력

### 0.1.0 (2026-04-17)
- 초기 릴리스
- BlueStacks 설치로 `VirtualMachinePlatform`이 비활성화되고 제거 후에도 복구되지 않는 케이스 대응
- `Test-WslHealth.ps1`: 9개 항목 진단 + 자동 요약
- `Repair-WslNetwork.ps1`: 5단계 자동 복구 + 로그 자동 저장
