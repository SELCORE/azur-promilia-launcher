# 아주르 프로밀리아 런처 (맥용, 비공식)

CrossOver 없이 무료 Wine과 DXMT로 넥슨 플러그와 아주르 프로밀리아(한국 PC판)를 Apple Silicon 맥에서 돌리는 런처예요.

> **비공식 실험 프로젝트예요.** 넥슨, 만쥬, CodeWeavers와 관련이 없어요.
> 넥슨은 macOS와 Wine을 지원하지 않아요. 계정 제재 등의 위험은 본인 책임이에요.
> 넥슨 파일은 이 저장소에 없어요. 실행할 때 넥슨 공식 서버에서 받아요.

https://youtu.be/msRSRG-WunI

## 사양

| 항목 | 조건 |
|---|---|
| 칩 | Apple Silicon (M1 이상). 인텔 맥은 안 돼요 |
| macOS | 14 Sonoma 이상 |
| 저장 공간 | 여유 약 110GB (외장 SSD로 옮길 수 있어요) |
| 메모리 | 16GB 권장. 8GB는 끊김이 심할 수 있어요 |

| 맥 | 필드 | 전투 |
|---|---|---|
| M2 MacBook Air 16GB (실측) | 21~30 FPS | 10~21 FPS |
| M5 Pro (실측) | 61~74 FPS | 30~45 FPS |
| M5 Pro, DXMT 개발판 엔진 (실측) | 69 FPS 안팎 | 51~57 FPS |

M1, M2 같은 기본 칩은 플레이는 되지만 전투가 15 FPS 안팎이에요. 자세한 수치와 칩별 권장 설정은 [사양과 성능](docs/performance.md)에 있어요.

## 설치

1. [Releases](https://github.com/SELCORE/azur-promilia-launcher/releases)에서 `Azur-Promilia-Launcher.dmg`를 받아 열어요.
2. `Azur Promilia Launcher`를 **응용 프로그램** 폴더로 끌어다 놓아요.
3. 응용 프로그램 폴더에서 열어요. 처음에는 Apple 인증이 없어서 막혀요. **시스템 설정 > 개인정보 보호 및 보안** 맨 아래 **그래도 열기**를 한 번 눌러 주세요.
4. **준비 시작**을 누르면 Wine, WebView2, 넥슨 플러그를 받아요 (5~10분).
5. 넥슨 플러그에서 로그인하고 게임을 설치해요. 그다음부터는 런처의 **게임시작**만 누르면 돼요.

CrossOver에 받아 둔 게임이 있으면 다시 받지 않고 가져와요. 자세한 과정, 업데이트, 지우는 방법은 [쓰는 법](docs/usage.md)에 있어요.

## 기능

- **게임시작 한 번**으로 넥슨 플러그 로그인부터 게임 실행까지
- **권장 설정 적용**: 맥 등급에 맞춰 FPS 고정, Retina, HDR을 정해 줘요
- **그래픽**: Retina, HDR(베타), MetalFX 업스케일(베타), Metal HUD, 프레임 기록
- **엔진 고르기**: 기본 / 저사양 / 시험 / DXMT 개발판 / D3DMetal(직접 받은 Apple GPTK)
- **한글**: 게임 안 글꼴과 채팅 한글 입력
- **파일 검사와 복구**, 외장 SSD로 설치 위치 옮기기, 런처 자동 업데이트
- **굳음·충돌 대처**: 굳으면 끌지 묻고 자동으로 끄기, 충돌 위치 기록과 진단 보내기, 연달아 꺼지면 원인 짚기와 안전하게 켜기
- **HTTP 프록시**: 게임 통신만 프록시로 보내기 (런처 자체는 그대로)
- 게임 CPU·메모리·발열 표시, 플레이 시간 기록, 스크린샷(⌘⇧9), 굳은 게임 끄기(⌃⌥⌘G)

업스케일과 DXMT 개발판은 M5 Pro 실제 게임에서 확인했어요. D3DMetal은 시험 창에서만 확인했어요. 설정 하나하나의 설명은 [설정](docs/settings.md)에 있어요.

## 문제가 생기면

1. 먼저 [알려진 문제](docs/known-issues.md)를 봐 주세요.
2. 없으면 런처의 **문제 보고**를 눌러요. 상태와 로그가 클립보드에 복사되고 이슈 양식이 열려요. 로그인 토큰, 이메일, 사용자 이름은 자동으로 가려져요.
3. 붙여 넣고(⌘V) 증상을 적어 [이슈](https://github.com/SELCORE/azur-promilia-launcher/issues)로 올려 주세요.

## 베타 테스터 모집

새 버전은 정식 배포 전에 베타 테스터분들께 먼저 드려요. 참여하려면 디스코드 `irxxoa`로 macOS 버전과 맥 기종을 적어 DM 주세요.

## 더 보기

| 문서 | 내용 |
|---|---|
| [사양과 성능](docs/performance.md) | 실측 FPS, 칩 등급별 권장 설정 |
| [쓰는 법](docs/usage.md) | 처음 실행, 폴더 구조, 업데이트, 제거 |
| [설정](docs/settings.md) | 설정 설명, 설치 위치 옮기기, 빠른 작업 |
| [터미널 명령어](docs/commands.md) | `azurctl.sh` 명령어 |
| [알려진 문제](docs/known-issues.md) | 증상별 원인과 해결 |
| [지금 상태](docs/status.md) | 되는 것과 확인한 환경 |
| [빌드와 테스트](docs/development.md) | 앱과 런타임 직접 빌드 |

## 출처와 라이선스

- **Wine:** CodeWeavers가 공개한 [CrossOver 26.3 소스](https://media.codeweavers.com/pub/crossover/source/crossover-sources-26.3.0.tar.gz)에 패치([`runtime/patches/apply.py`](runtime/patches/apply.py))를 넣어 직접 빌드해요 (LGPL).
- **DXMT:** [3Shain/dxmt v0.80](https://github.com/3Shain/dxmt/tree/v0.80)에 GPU 멈춤 수정([`runtime/patches/dxmt-apply.py`](runtime/patches/dxmt-apply.py))을 넣어 빌드해요 (LGPL).
- **라이브러리:** GMP, Nettle, GnuTLS, FreeType. 정확한 출처는 런타임 안의 `SOURCES.txt`에 있어요.
- **이 저장소:** 스크립트는 MIT 라이선스예요. 넥슨, 넥슨 플러그, 아주르 프로밀리아는 각 권리자의 상표이자 저작물이에요.
