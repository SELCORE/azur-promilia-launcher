# 엔진 설명서: 기본과 저사양

기본 엔진과 저사양 엔진이 무엇으로 이루어져 있고, 어디를 고치면 무엇이 바뀌는지 적은 문서예요. 엔진을 직접 고쳐 보거나 새 엔진을 만들려는 사람이 읽는 글이에요. 쓰는 사람용 설명은 [settings.md](settings.md)의 "엔진 고르기"에 있어요.

숫자는 모두 직접 잰 값이고, 어디서 쟀는지(시험 프로그램인지 실제 게임인지)를 함께 적었어요. 못 잰 것은 못 쟀다고 적었어요.

## 1. 엔진이 무엇인가요

게임은 Windows 프로그램이라서 맥에서는 두 가지를 거쳐 돌아요.

| 층 | 하는 일 | 소스 | 우리가 고친 곳 |
|---|---|---|---|
| Wine | Windows API를 macOS로 옮겨요 (x86_64, Rosetta 2 위에서 돌아요) | CodeWeavers CrossOver 26.3.0 | `runtime/patches/apply.py` (1~16번) |
| DXMT | Direct3D 11을 Metal로 옮겨요 | DXMT 0.80 | `runtime/patches/dxmt-apply.py` (1~12번) |

이 둘을 묶은 압축 파일이 **런타임**이에요 (`azur-runtime-cx26.3.0-dxmt0.80-p16.tar.xz`, 약 296MB). `runtime/build-runtime.sh`가 만들어요.

**엔진**은 "런타임 + 켜 둔 기능"이에요. 엔진마다 런타임을 따로 두지 않아요.

- **기본 엔진** = 런타임 그대로예요.
- **저사양 엔진** = 기본 런타임 위에 **꾸러미**(`azur-engine-overlay-p15-lite.tar.xz`, 약 9.6MB)를 덧씌운 거예요.

꾸러미에는 기본 런타임과 다른 파일만 들어 있어요. 저사양 꾸러미(p15-lite)는 파일 4개예요.

| 꾸러미 안의 파일 | 무엇인가요 |
|---|---|
| `wine/share/wine/azur-engine.env` | 켤 기능을 적은 기본값 파일 (2절) |
| `wine/lib/wine/x86_64-windows/d3d11.dll` | DXMT 11번, 12번 패치가 든 것 |
| `wine/lib/wine/x86_64-unix/winemetal.so` | DXMT 11번 패치가 든 것 |
| `wine/SOURCES.txt` | 리비전과 소스 출처 |

DXMT 파일 두 개가 든 까닭은 기본 런타임의 DXMT 파일이 DXMT 10번 패치까지만 넣고 빌드한 것이라서예요. 기본 런타임을 12번까지 넣어 다시 빌드하면 저사양 꾸러미는 기본값 파일만 든 2KB짜리가 돼요.

기본 런타임 p16은 p13r2에서 32비트 `ntdll.dll` 하나만 바꾼 거예요 (Wine 16번). 그래서 p13r2에 맞춰 만든 꾸러미(p15-lite, p13r2-test, DXMT 개발판 p15)를 그대로 써요. 꾸러미에 32비트 `ntdll.dll`이 없어서 겹치지 않아요.

### 기본값 파일이 읽히는 방식

Wine 12번 패치(`engine-defaults`)가 하는 일이에요.

- Wine 프로세스는 시작할 때마다 `<런타임>/share/wine/azur-engine.env`가 있으면 읽어요.
- `이름=값` 줄마다 그 환경 변수를 넣어요. **이미 값이 있는 변수는 건드리지 않아요.**
- `#`으로 시작하는 줄은 건너뛰어요.
- `AZUR_NO_ENGINE_DEFAULTS=1`이면 파일을 아예 읽지 않아요.

그래서 값이 정해지는 순서는 이래요. 앞쪽이 이겨요.

1. 사용자가 터미널에서 직접 준 환경 변수
2. 런처(`azurctl.sh`의 `wine_launch`)가 넘기는 값 (굳어서 자동으로 껐을 때, 안전하게 켜기)
3. 엔진의 기본값 파일
4. 아무것도 없으면 꺼짐 (원래 Wine, 원래 DXMT 그대로)

## 2. 기본 엔진

기본 런타임 p16 그대로예요. 기본값 파일이 없어요.

### Wine 패치 (`runtime/patches/apply.py`)

| 번호 | 이름 | 하는 일 | 스위치 | 기본 엔진에서 |
|---|---|---|---|---|
| 1 | ascii-keymap | 한글 입력기일 때도 단축키가 영문 자판으로 보이게 해요 | `WINE_MAC_NATIVE_KEYMAP=1`이면 옛 동작 | 켜짐 |
| 2 | no-layout-switch | 게임이 맥의 입력 소스를 바꾸지 못하게 해요 | `WINE_MAC_ALLOW_LAYOUT_SWITCH=1`이면 옛 동작 | 켜짐 |
| 3 | ime-fallback | IME를 끈 게임 창에서도 한글이 조합돼요 | `WINE_MAC_IME_FALLBACK=0/1` | 런처가 게임에만 켜요 |
| 4, 5 | game-mode, app-bundle | macOS 게임 모드를 받게 프로그램을 작은 앱 번들로 실행해요 | `AZUR_NO_APP_BUNDLE=1`이면 끔 | 켜짐 (설정 game_mode) |
| 6 | fd-poll-guard | wineserver가 죽어서 게임이 굳던 문제를 막아요 | 없음 | 늘 켜짐 |
| 8 | audio-follow-default | 맥의 출력 장치를 바꾸면 소리가 따라가요 | `WINE_COREAUDIO_FOLLOW_DEFAULT=0`이면 끔 | 켜짐 |
| 9 | semaphore-reuse | 게임이 만들고 바로 닫는 세마포어를 다시 써요 | `WINE_AZUR_SEMAPHORE_REUSE=0/1` | 런처가 켜요 (설정 sem_reuse) |
| 10 | virtual-lock-bounce | 장치를 읽는 동안 메모리 잠금을 쥐지 않아요 | `WINE_AZUR_VIRTUAL_BOUNCE=1` | 꺼짐 |
| 11 | hid-rate-limit | 컨트롤러 보고서를 초당 N번까지만 넘겨요 | `WINE_AZUR_HID_MAX_HZ=N` (10~1000) | 꺼짐 |
| 12 | engine-defaults | 기본값 파일을 읽어요 | `AZUR_NO_ENGINE_DEFAULTS=1`이면 안 읽음 | 파일이 없음 |
| 13 | syscall-stats | Wine이 쓰는 시간을 게임을 멈추지 않고 세요 | `WINE_AZUR_STATS=<폴더>` | 꺼짐 |
| 14 | vprot-range-fast | 메모리 장부를 한꺼번에 고쳐요 | `WINE_AZUR_VPROT_FAST=1` | 꺼짐 (설정 vprot_fast, 실험) |
| 15 | qpc-user | QueryPerformanceCounter를 시스템 콜 없이 계산해요 | `WINE_AZUR_QPC_USER=1` | 꺼짐 (시험 엔진이 켜요) |
| 16 | cef-args | 넥슨 플러그 4.1.0.77이 런처가 준 실행 옵션을 다시 읽게 해요 (검은 화면 고침, 32비트 넥슨 플러그에만) | `WINE_AZUR_CEF_ARGS=0`이면 끔 | 켜짐 |

7번은 넣었다가 뺀 패치라 번호만 남아 있어요.

### DXMT 패치 (`runtime/patches/dxmt-apply.py`)

| 번호 | 이름 | 하는 일 | 스위치 | 기본 엔진에서 |
|---|---|---|---|---|
| 1~3 | gs/ts-marshal, skip-empty-draws | GPU가 수십 초 멈춰 화면 전체가 굳던 문제를 고쳐요 | 없음 | 늘 켜짐 |
| 4 | 빌드 고침 | Xcode 27, GCC 16에서 빌드되게 해요 | 없음 | 해당 없음 |
| 5 | auto-hdr | SDR 게임을 HDR 화면에 맞게 넓혀요 | `DXMT_AUTO_HDR=1` 등 | 꺼짐 (설정 hdr) |
| 6 | min-frame-latency | 프레임 지연을 N 이상으로 둬요 | `DXMT_MIN_FRAME_LATENCY=N` | 꺼짐 |
| 7 | display-desc-cache | 화면 색 정보를 잠깐 기억해요 | `DXMT_DISPLAY_DESC_CACHE_MS=N` | 꺼짐 |
| 8 | dxgi-output-count | DXGI 출력 개수를 기록에 남겨요 | `DXMT_PACING_LOG=1` | 꺼짐 (프레임 기록을 켜면 켜짐) |
| 9 | log-flush | 오류 줄을 바로 디스크에 써요 | 없음 | 늘 켜짐 |
| 10 | staging-cap | 텍스처 업로드를 N MB씩 나눠 GPU로 보내요 | `DXMT_STAGING_CAP_MB=N` | 꺼짐 |
| 11 | hidden-fps | 창이 안 보일 때 프레임을 낮춰요 | `DXMT_HIDDEN_FPS=N` | **코드가 없어요** |
| 12 | init-guard | 빠진 초기화를 다시 해요 | `DXMT_INIT_GUARD=1` | **코드가 없어요** |

11번과 12번은 기본 런타임 p16의 DXMT 파일(p13r2와 같아요)에 들어 있지 않아요. 기본 엔진에서 그 환경 변수를 줘도 아무 일도 안 생겨요.

### 런처가 기본 엔진에 넘기는 것

`azurctl.sh`의 `wine_launch`가 넥슨 플러그를 켤 때 환경을 정하고, 그 환경이 NGM을 거쳐 게임까지 이어져요.

- 늘 넘기는 것: `WINEMSYNC=1`, `WINEESYNC=1`, `DXMT_LOG_PATH`, `DXMT_LOG_LEVEL=error`, `DXMT_CONFIG`
- 설정에 따라: AVX2(`ROSETTA_ADVERTISE_AVX=1`), 세마포어 재사용, 메모리 장부 빠르게, 코어 수 제한(`WINENCPU`), HDR, 업스케일, 프레임 상한(`d3d11.preferredMaxFrameRate`), HTTP 프록시
- **안전하게 켜기**(`play --safe`)는 실험 설정을 그 판만 빼고 엔진도 기본으로 바꿔서 켜요.

## 3. 저사양 엔진

코어나 메모리가 적은 맥을 생각하고 만든 엔진이에요. 게임 자체가 아니라 **Wine과 DXMT가 쓰는 몫**을 줄여요. 게임 쪽이 병목인 장면에서는 FPS가 오르지 않아요.

### 기본값 파일의 스위치

`runtime/build-runtime.sh`의 `write_engine_defaults`에서 `lite)` 블록이 이 파일을 써요.

| 스위치 | 값 | 하는 일 | 패치 |
|---|---|---|---|
| `WINE_AZUR_HID_MAX_HZ` | 60 | 컨트롤러 보고서를 초당 60번까지만 게임에 넘겨요 | Wine 11 |
| `WINE_AZUR_VIRTUAL_BOUNCE` | 1 | 장치를 읽을 때 메모리 잠금을 쥔 채 기다리지 않아요 | Wine 10 |
| `DXMT_DISPLAY_DESC_CACHE_MS` | 2000 | 화면 색 정보를 2초 동안 기억해요 | DXMT 7 |
| `DXMT_STAGING_CAP_MB` | 16 | 텍스처 업로드를 16MB마다 GPU로 보내요 | DXMT 10 |
| `DXMT_HIDDEN_FPS` | 15 | 창이 안 보이면 1초 뒤 30 FPS, 1분 뒤 15 FPS로 낮춰요 | DXMT 11 |
| `DXMT_INIT_GUARD` | 1 | 건너뛰던 초기화를 두 번까지 다시 하고 실패한 업로드를 기록해요 | DXMT 12 |

### 런처가 저사양 엔진에만 더 하는 일

기본값 파일에 없고 `azurctl.sh`에 있는 것들이에요.

| 하는 일 | 어디 | 내용 |
|---|---|---|
| 컨트롤러 주사율 맞추기 | `hid_hz_once` | `WINE_AZUR_HID_MAX_HZ`를 화면 주사율로 넘겨요 (최소 60). 직접 준 값이 있으면 그대로 둬요 |
| 프레임 상한 | `wine_launch` | FPS 고정이나 배터리 60 제한이 없으면 화면 주사율을 상한으로 넣어요 |
| 권하기 | `engine_recommended` | 고성능 코어가 4개 이하이거나 메모리가 8GB 이하면 저사양을 권해요. 알아서 바꾸지는 않아요 |
| 굳으면 끄기 | `stall_tick` 쪽 (4절) | 스위치 세 개를 다음 실행부터 꺼요 |
| 안 보일 때 감시 | `DXMT_HIDDEN_BEAT` | 프레임을 낮춘 동안 DXMT가 1초마다 파일을 건드려서, 감시가 굳은 게임과 구별해요 |

### 스위치마다 잰 것

| 스위치 | 어디서 쟀나요 | 결과 |
|---|---|---|
| 컨트롤러 제한 + 장치 읽기 + 색 정보 캐시 | **실제 게임**, M5 Pro, DualSense, 같은 자리 3분씩 (기본 → 저사양 → 기본) | FPS 중간값 같음 (75.4 / 75.5). CPU는 게임·wineserver·winedevice 합쳐 코어의 약 16% 줄었어요. 컨트롤러를 안 쓰면 차이가 없어요 |
| `WINE_AZUR_VIRTUAL_BOUNCE` | 시험 프로그램, 그리고 M2 Air 실제 게임 | 메인 스레드가 잠금을 기다린 시간 0.21~0.39% → 0.012%. 60 FPS 프레임에서 많아야 0.06ms라 FPS로는 안 보여요 |
| `DXMT_DISPLAY_DESC_CACHE_MS` | 시험 프로그램, 그리고 실제 게임 10분 | 새 출력 하나에 0.9ms → 0.2ms. 실제 게임은 10분에 많아야 26번이라 20ms도 안 아껴요 |
| `DXMT_STAGING_CAP_MB=16` | 시험 프로그램 (BC7 2048×2048 64장, 341MB를 한 프레임에) | 그래픽 메모리 최대 695 → 439MB, 다 쓴 뒤에도 남는 업로드 메모리 353 → 97MB |
| `DXMT_HIDDEN_FPS=15` | 시험 창 (60Hz, 상한 60, 프레임당 일 3ms) | 가려진 창이 120 FPS·코어의 45% → 첫 1분 30 FPS·15%, 그 뒤 15 FPS·8%. 보이는 창은 그대로 |
| `DXMT_INIT_GUARD=1` | 시험 프로그램 (BC7 256×256 3,000장을 한 프레임에) | 되읽은 387,000줄 가운데 틀린 줄 5 → 0. 만드는 시간은 끔 269~349ms(중간값 310), 켬 282~386ms(중간값 304.5)로 잡음 안 |

아직 못 잰 것:

- 코어나 메모리가 적은 맥에서 FPS나 로딩 시간이 달라지는지
- `DXMT_HIDDEN_FPS`와 `DXMT_INIT_GUARD`가 실제 게임에서 어떻게 도는지
- 실제 맥에서 Metal이 업로드 메모리를 거절하는 일이 있는지

자세한 숫자와 재는 조건은 두 패치 스크립트의 머리말(docstring)에 번호별로 있어요. 거기가 원본이에요.

### `DXMT_INIT_GUARD`가 남기는 기록

`<런처 데이터>/logs/AzurPromilia_d3d11.log`에 이런 줄이 남아요. 켜 뒀을 때만 나와요.

| 줄 | 뜻 |
|---|---|
| `azur init-guard: initialization repeated after a forced flush (<까닭>, N so far)` | 건너뛸 뻔한 초기화를 다시 했어요 |
| `azur init-guard: initialization dropped after two more passes (<까닭>, N so far)` | 두 번 더 해도 안 돼서 빠졌어요 |
| `azur init-guard: upload <번호> failed (N so far): <Metal의 오류>` | GPU에서 업로드가 실패했어요 |
| `azur init-guard: upload <번호> not finished after 2 s` | 보낸 업로드가 2초 안에 안 끝났어요 |

`<까닭>`은 `command heap full`, `zero buffer grew to N KB`, `no upload block of N KB`, `no zero buffer of N KB` 가운데 하나예요. 같은 줄이 쏟아지지 않게 1, 2, 4, 8번째처럼 2의 거듭제곱 번째에만 남겨요.

## 4. 굳으면 알아서 끄기

실험 스위치는 켠 채 게임이 굳으면 런처의 감시가 다음 실행부터 꺼요. 원인이 다른 데 있어도 안전한 쪽으로 가요.

| 스위치 | 끈 기록 파일 (런처 데이터 폴더) | 그 뒤 런처가 넘기는 값 |
|---|---|---|
| `DXMT_STAGING_CAP_MB` | `.staging-cap-auto-off` | `DXMT_STAGING_CAP_MB=0` |
| `DXMT_HIDDEN_FPS` | `.hidden-fps-auto-off` | `DXMT_HIDDEN_FPS=0` |
| `DXMT_INIT_GUARD` | `.init-guard-auto-off` | `DXMT_INIT_GUARD=0` |

- 다시 켜려면 저사양 엔진을 다시 고르면 돼요 (`./azurctl.sh engine lite`가 세 파일을 지워요).
- 진단 파일(`hang-*.txt`)과 **문제 보고**의 `설정:` 줄에 `staging_cap=`, `hidden_fps=`, `init_guard=`로 지금 상태가 나와요. 값은 `auto-off`(굳어서 끔), 직접 준 값, `engine`(엔진 기본값) 가운데 하나예요.
- 안전하게 켠 판에서는 세 스위치 모두 0으로 넘겨요.

## 5. 고쳐 보기

쉬운 것부터 적었어요. 앞 단계에서 효과가 보일 때만 다음 단계로 가세요.

### 5.1 값만 바꿔 보기 (빌드 없음)

직접 준 환경 변수가 기본값 파일을 이겨요. 터미널에서 값을 주고 켜면 돼요.

```bash
DXMT_STAGING_CAP_MB=32 ./azurctl.sh play
```

```bash
DXMT_HIDDEN_FPS=0 DXMT_INIT_GUARD=0 ./azurctl.sh play
```

- 값은 넥슨 플러그를 켤 때 정해져요. 넥슨 플러그가 이미 켜져 있으면 끄고 다시 켜세요.
- 런처는 일부 명령을 launchd 작업으로 따로 띄워요 (`run_detached`). 그때는 목록에 있는 변수만 넘어가요. 새 변수를 만들었으면 그 목록에 이름을 넣어야 해요.
- 기본 엔진에서 `DXMT_HIDDEN_FPS`, `DXMT_INIT_GUARD`는 듣지 않아요 (코드가 없어요). `DXMT_STAGING_CAP_MB`, `WINE_AZUR_HID_MAX_HZ`, `WINE_AZUR_VIRTUAL_BOUNCE`, `DXMT_DISPLAY_DESC_CACHE_MS`는 기본 엔진에서도 들어요.
- 기본값 파일을 통째로 무시하려면 `AZUR_NO_ENGINE_DEFAULTS=1`을 주세요. 저사양 엔진의 DXMT 파일은 그대로 두고 파일의 스위치만 다 끈 상태가 돼요. 런처가 따로 넣는 컨트롤러 주사율과 프레임 상한은 그대로 남아요.

### 5.2 기본값을 바꾼 꾸러미 만들기

`runtime/build-runtime.sh`의 `write_engine_defaults`에서 `lite)` 블록의 값을 고친 뒤 꾸러미를 다시 묶어요. DXMT 파일을 그대로 쓰면 DXMT를 다시 빌드할 필요가 없지만, `dxmt-install` 폴더에 빌드한 파일이 있어야 해요 (5.4).

```bash
WORK="$HOME/azur-runtime-build" VARIANT=lite runtime/build-runtime.sh overlay <기본 런타임 tar.xz> dxmt/x86_64-unix/winemetal.so dxmt/x86_64-windows/d3d11.dll
```

결과는 `$WORK/out/azur-engine-overlay-<PATCH_REV>-lite.tar.xz`와 `.sha256`이에요. 그다음에 할 일이에요.

1. `azurctl.sh`의 `ENGINE_LITE_REV`, `ENGINE_LITE_SHA256`, `ENGINE_LITE_BYTES`를 새 꾸러미에 맞춰요. 다시 묶으면 파일 시각 때문에 체크섬이 늘 달라져요.
2. 꾸러미를 `<런처 데이터>/engine-packages/`에 넣어요. 체크섬이 맞으면 런처가 받지 않고 그걸 써요. 올리기 전에 써 볼 때 이렇게 해요.
3. `./azurctl.sh engine default` 다음에 `./azurctl.sh engine lite`로 다시 깔아요.

`PATCH_REV`는 꾸러미 이름에 들어가요 (기본값 `p15`면 `p15-lite`). 이미 올라간 이름과 같은 이름으로 다른 파일을 올리지 마세요. 옛 런처가 그 이름을 받아서 체크섬이 안 맞게 돼요. 내보낼 꾸러미는 `PATCH_REV=p16`처럼 새 이름으로 묶으세요.

### 5.3 새 스위치(패치) 넣기

패치 스크립트는 소스의 문자열을 찾아 바꾸는 파이썬이에요. `patch(파일, 이름, 옛 글, 새 글, 개수)`가 기본이고, 이미 바뀌어 있으면 "already applied"라고 하고 넘어가요. 찾는 글이 정해진 개수만큼 없으면 멈춰요.

새 스위치는 아래를 다 갖춰야 해요. 하나라도 빠지면 문제가 생겼을 때 끄거나 알아볼 길이 없어요.

| 할 일 | 어디 |
|---|---|
| 환경 변수로 켜고 끄기. 한 번만 읽고, 없거나 0이면 **원본과 똑같이** 돌기 | 패치 본문 |
| 머리말에 번호를 붙여 적기: 무엇을 왜, 스위치 이름, 잰 숫자와 조건, 못 잰 것 | 패치 스크립트 docstring |
| 엔진 기본값 파일에 한 줄 (설명 주석과 함께) | `build-runtime.sh`의 `write_engine_defaults` |
| 굳으면 끄는 기록 파일과 끄는 코드 | `azurctl.sh`의 `*_AUTO_OFF`, `stall_tick` 쪽 블록 |
| 껐을 때와 안전하게 켤 때 0 넘기기. 직접 준 값이 이기게 | `azurctl.sh`의 `wine_launch` |
| 진단의 `설정:` 줄 두 곳에 상태 넣기 | `azurctl.sh` (`*_state` 함수) |
| 따로 띄우는 작업에 넘길 변수 목록 | `azurctl.sh`의 `run_detached` |
| 엔진을 다시 고르면 끈 기록 지우기 | `azurctl.sh`의 `engine_apply` |
| 테스트 | `tests/azurctl.bats` |
| 사용자용 설명 | `docs/settings.md`, `app/Launcher.swift`의 엔진 탭 글 |
| 리비전 올리기 | `build-runtime.sh`의 `PATCH_REV`, `azurctl.sh`의 `ENGINE_LITE_*` |

패치를 넣은 뒤 꼭 확인할 것이에요.

- 깨끗한 소스에 스크립트를 두 번 돌려요. 두 번째는 전부 "already applied"여야 해요.
- 스위치를 끈 채로 원본과 같은 결과가 나오는지 봐요.
- 0.80용 패치(`dxmt-apply.py`)를 고쳤으면 개발판용(`dxmt-main-apply.py`)에도 옮겨야 하는지 봐요. 개발판 스크립트는 `dxmt-apply.py`를 불러 쓰면서 안 맞는 조각만 옮겨 붙여요.

### 5.4 DXMT 빌드하기

```bash
WORK="$HOME/azur-runtime-build" DXMT_WINE=<풀어 둔 런타임의 wine 폴더> runtime/build-runtime.sh dxmt
```

- 필요한 것: Metal 도구가 든 Xcode(`xcodebuild -downloadComponent MetalToolchain`), cmake, ninja, meson, mingw-w64.
- 처음에는 LLVM 15.0.7을 x86_64로 빌드해요. 오래 걸리고 몇 GB를 써요. 한 번 해 두면 다시 안 해요.
- `DXMT_WINE`은 Wine 헤더와 가져오기 라이브러리가 든 폴더예요. Wine을 직접 빌드하지 않았으면 받은 런타임을 풀어서 그 `wine` 폴더를 주면 돼요.
- `WORK` 경로에 빈칸이 있으면 안 돼요.
- 결과는 `$WORK/dxmt-install/x86_64-windows/*.dll`과 `x86_64-unix/winemetal.so`예요.

Wine 쪽(`apply.py`)을 고쳤을 때는 `fetch`, `configure` 다음에 `repack-files <런타임> dlls/<폴더>/<파일>`로 그 모듈만 빌드해 넣을 수 있어요. 사용법은 `build-runtime.sh` 맨 위에 있어요.

### 5.5 새 엔진 종류 만들기

저사양과 다른 기본값 묶음을 새 이름으로 두고 싶을 때 고칠 곳이에요.

| 어디 | 무엇 |
|---|---|
| `build-runtime.sh` | `VARIANT` 검사(`case "$VARIANT"`)에 이름 넣기, `write_engine_defaults`에 블록 넣기 |
| `azurctl.sh` | `ENGINE_NAMES`, `ENGINE_<이름>_REV/SHA256/BYTES`, `engine_spec`의 `case`, `cmd_set`의 `engine)` 검사 |
| `app/Launcher.swift` | `engineTitle`, 엔진 탭의 설명 글 |
| `tests/azurctl.bats` | 깔고 지우는 테스트 |
| `docs/settings.md`, `docs/commands.md` | 설명 |

꾸러미는 `ENGINE_BASE`에 적힌 기본 런타임에 맞춰 만든 것이어야 해요. `RUNTIME_NAME`을 올리면 꾸러미도 새로 만들거나 체크섬을 비워야 해요 (비우면 그 엔진은 고를 수 없어요). 테스트가 이걸 검사해요.

## 6. 시험하고 재는 법

### 진짜 런처를 건드리지 않고 시험하기

`AZUR_HOME`을 주면 런처 데이터 폴더가 그쪽으로 바뀌어요. 런타임, 프리픽스, 설정, 기록이 모두 그 안에 생겨요.

```bash
AZUR_HOME="$HOME/azur-test-home" ./azurctl.sh install-runtime --from <런타임 tar.xz>
```

```bash
AZUR_HOME="$HOME/azur-test-home" ./azurctl.sh engine lite
```

- 진짜 게임이 켜져 있을 때는 시험용 Wine을 돌리지 마세요. 서로 영향을 줘요.
- 풀어 둔 Wine의 경로가 아주 길면(약 250자) Wine이 바탕 화면 창을 못 만들어요. 짧은 경로를 쓰세요.

### 재는 원칙

- **고치기 전에 먼저 재요.** 병목이 어디인지(게임 메인 스레드인지 GPU인지) 모르고 고치면 효과가 안 나와요.
- **같은 조건으로 켬과 끔을 번갈아 재요.** 순서도 바꿔요 (끔-켬, 켬-끔-끔-켬). 시험 프로그램도 실행할 때마다 ±12%쯤 흔들렸어요.
- **중간값과 범위를 함께 적어요.** 차이가 범위 안이면 "효과 없음"이라고 적어요.
- 아낄 시간이 프레임 예산(60 FPS면 16.7ms)의 5%가 안 되면 FPS로는 안 보여요. 미리 그렇게 말해 두세요.
- 실제 게임의 FPS는 실행할 때마다 2%쯤 달라요. 그보다 작은 차이는 A/B로 못 가려요.

### 실행 중인 게임을 볼 때

- 게임 프로세스에 macOS의 `sample`을 쓰지 마세요. 스레드가 180개쯤이라 몇 초씩 멈춰요.
- 대신 `WINE_AZUR_STATS=<폴더>`(Wine 13번)로 시스템 콜 횟수와 시간을 보거나, 프레임 기록(`./azurctl.sh frames on`)을 써요.
- 프로세스 명령줄에는 로그인 토큰이 들어 있어요. `ps`로 볼 때는 `ps -axo pid=,comm=`처럼 이름만 보세요.

### 시험 프로그램

패치마다 그 경로만 타는 작은 Windows 프로그램(mingw-w64로 빌드한 D3D11 exe)을 만들어 쟀어요. 저장소에는 들어 있지 않아요. 만들 때 참고할 구성이에요.

| 무엇을 볼 때 | 프로그램이 하는 일 |
|---|---|
| 업로드 메모리 (10번) | 텍스처 N장을 한 프레임에 만들고 Metal 메모리(`currentAllocatedSize`)의 최대와 풀어 준 뒤 값을 봐요 |
| 빠진 초기화 (12번) | 줄마다 다른 무늬로 채운 텍스처를 만들고, 되읽어서 틀린 줄을 세요 |
| 안 보일 때 프레임 (11번) | 프레임마다 정해진 일을 하는 창을 띄우고, 가리거나 내린 채 10초마다 FPS와 CPU를 봐요 |

Metal이 메모리를 거절하는 상황은 실제로 만들기 어려워서, 시험용으로 할당 함수가 정해진 번째에 실패하게 만든 DXMT를 따로 빌드해 썼어요. 그 빌드는 꾸러미에 넣지 않았어요.

## 7. 문제가 생겼을 때 볼 곳

| 볼 곳 | 무엇이 있나요 |
|---|---|
| **문제 보고**, `hang-*.txt`의 `설정:` 줄 | 깔린 엔진, 스위치 상태, 안전하게 켰는지 |
| `logs/AzurPromilia_d3d11.log` | DXMT의 오류 줄, `azur init-guard:` 줄, `azur hidden-fps:` 줄 |
| `logs/stalls.log` | 굳어서 무엇을 껐는지 |
| `<런타임>/.azur-engine` | 첫 줄이 "엔진 이름 꾸러미 리비전", 다음 줄부터 그 엔진이 깐 파일 목록. 이 파일이 없으면 기본 엔진이에요 |
| `<런타임>/share/wine/azur-engine.env` | 지금 깔린 엔진의 기본값 |

엔진 때문인지 가리려면 **안전하게 켜기**로 한 번 켜 보세요. 그 판은 기본 엔진에 실험 설정 없이 돌아요.

## 8. 꾸러미를 내보내는 순서

1. 패치와 런처 쪽 변경을 커밋해요. `PATCH_REV`와 `ENGINE_LITE_*`가 새 꾸러미와 맞아야 해요.
2. 꾸러미를 묶어요 (5.2). 직접 빌드한 파일에는 빌드한 폴더 경로가 남는데, `build-runtime.sh`가 묶기 전에 홈 폴더 이름을 다른 이름으로 바꿔요. 올리기 전에 `xz -dc <tar.xz> | LC_ALL=C grep -a -c -i "$(id -un)"`가 0인지 한 번 더 보세요.
3. 꾸러미와 `.sha256`을 엔진 릴리스([runtime-cx26.3.0-dxmt0.80-p13r2-engines](https://github.com/SELCORE/azur-promilia-launcher/releases/tag/runtime-cx26.3.0-dxmt0.80-p13r2-engines))에 **더해** 올려요. 옛 꾸러미는 지우지 마세요. 옛 런처가 아직 받아요.
4. 공개 주소에서 다시 받아 크기와 sha256이 `azurctl.sh`의 값과 같은지 확인해요.
5. 런처 버전을 올려 릴리스해요. 새 런처를 받은 사람부터 새 꾸러미를 받아요.

점검 명령은 [development.md](development.md)의 "테스트"에 있어요. 패치 스크립트는 `python3 -m py_compile runtime/patches/*.py`도 돌리세요.
