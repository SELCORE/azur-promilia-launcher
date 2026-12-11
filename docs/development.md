# 직접 빌드하기와 테스트

## 직접 빌드하기

```bash
git clone https://github.com/SELCORE/azur-promilia-launcher.git
cd azur-promilia-launcher
./build-app.sh            # dist/Azur Promilia Launcher.app 이 만들어져요 (Xcode 명령줄 도구 필요)
                          # 넥슨 플러그 최소화 도우미(plugmin.exe)는 mingw-w64가 있을 때만 들어가요: brew install mingw-w64
open "dist/Azur Promilia Launcher.app"
```

## 테스트

커밋과 풀 리퀘스트마다 GitHub Actions(`.github/workflows/ci.yml`)가 셸 스크립트 검사(shellcheck), `azurctl.sh` 테스트(`tests/azurctl.bats`), 파이썬 문법 검사, 앱 빌드를 돌려요. 내 맥에서는:

```bash
brew install shellcheck bats-core
shellcheck -x -S warning azurctl.sh lib/*.sh build-app.sh make-dmg.sh runtime/build-runtime.sh
bats tests/
```

테스트는 네트워크, Wine, 게임 없이 임시 폴더(`AZUR_HOME`)에서만 돌아서 실제 런처 데이터를 건드리지 않아요.

`azurctl.sh`는 0.6.5.4부터 큰 부분을 `lib/`로 나눴어요: `engine.sh`(엔진), `frames.sh`(프레임 기록), `diagnostics.sh`(충돌·굳음 진단, 실행 기록), `watch.sh`(게임 감시), `update.sh`(런처 업데이트·되돌리기), `cleanup.sh`(저장 공간 정리). `azurctl.sh`가 원래 자리에서 차례대로 불러와서 동작 순서는 그대로예요. `build-app.sh`가 앱의 `Contents/Resources/lib`에 함께 넣어요. 폴더를 지울 때는 `rm -rf` 대신 `safe_rm`을 써요 (빈 경로, 상대 경로, 홈·Library 같은 큰 폴더, 홈·외장 디스크·임시 폴더 밖은 지우지 않고 멈춰요).

## 런타임 직접 빌드하기

기본 엔진과 저사양 엔진의 구성, 스위치, 고치는 법은 [engines.md](engines.md)에 따로 적어 뒀어요.

GitHub Actions의 **build-runtime** 워크플로를 실행하면 Wine + DXMT 런타임이 만들어져요. 맥에서 직접 빌드하려면 이렇게 하세요.

```bash
WORK="$HOME/azur-runtime-build" runtime/build-runtime.sh all    # 결과: $HOME/azur-runtime-build/out/azur-runtime-*.tar.xz
./azurctl.sh setup --runtime-from "$HOME"/azur-runtime-build/out/azur-runtime-*.tar.xz
```

- `WORK` 경로에 공백이 있으면 빌드가 실패해요 (`~/Library/Application Support` 같은 곳은 피하세요).
- 빌드에 쓰는 소스는 `build-runtime.sh`의 "Pinned sources"에 고정돼 있어요. 받은 파일(CrossOver 소스, DXMT 릴리스, gmp·nettle·gnutls·freetype)은 적어 둔 sha256과 같을 때만 풀고, git으로 받는 DXMT와 LLVM은 적어 둔 커밋일 때만 빌드해요. 다르면 멈추고, 받은 파일은 `.rejected`를 붙여 남겨요. 다른 버전으로 빌드하려면 배포처가 알린 값과 맞춰 본 뒤 그 표에 줄을 더하거나 `CX_SHA256`, `DXMT_SHA256`, `DXMT_COMMIT`으로 주세요. 워크플로의 actions도 태그가 아니라 커밋으로 고정돼 있어요 (올릴 때는 새 버전의 커밋을 확인해서 바꿔요). Homebrew로 까는 빌드 도구(bison, mingw-w64 등)와 Xcode는 고정돼 있지 않아요.
- 이미 준비가 끝난 런처에 시험용 빌드를 넣을 때는 `./azurctl.sh install-runtime --from <tar.xz>`를 쓰세요 (`setup --runtime-from`은 런타임이 없거나 옛것일 때만 써요). 공식 런타임과 다른 파일이면 받아 둔 공식 파일은 그대로 두고, **문제 보고**에 직접 넣은 파일이라고 나와요. 따로 받은 Wine Mono도 그대로 남아요. 공식 런타임으로 돌아가려면 `./azurctl.sh repair-runtime`을 돌리세요.
- 저사양·시험 엔진은 기본 런타임 위에 까는 꾸러미예요. 시험 엔진은 실행 파일이 기본과 같아서, 꾸러미에는 켜는 기능을 적은 `share/wine/azur-engine.env`와 `SOURCES.txt`만 들어요: `VARIANT=test runtime/build-runtime.sh overlay <기본 런타임 tar.xz>` (파일 경로를 더 주면 그 파일도 바꿔 넣어요). 저사양 엔진(p15-lite)은 기본 런타임(p13, p13r2, p16)에 없는 DXMT 11번과 12번 패치(안 보일 때 프레임 낮추기, 빠진 초기화 다시 하기)가 필요해서 DXMT 파일 두 개도 넣어요: `runtime/build-runtime.sh dxmt` 다음에 `VARIANT=lite runtime/build-runtime.sh overlay <기본 런타임 tar.xz> dxmt/x86_64-unix/winemetal.so dxmt/x86_64-windows/d3d11.dll`. 기본 런타임을 그 패치까지 넣어 다시 빌드하면 저사양 꾸러미도 다시 설정 파일만 들어요. 런처가 받는 꾸러미는 [runtime-cx26.3.0-dxmt0.80-p13r2-engines](https://github.com/SELCORE/azur-promilia-launcher/releases/tag/runtime-cx26.3.0-dxmt0.80-p13r2-engines) 릴리스에 있고, 다시 묶으면 파일 시각 때문에 체크섬이 달라지니 `azurctl.sh`의 `ENGINE_*_SHA256`도 함께 바꿔야 해요.
- 맥에서 직접 빌드한 파일에는 빌드한 폴더 경로가 남아요 (Wine 모듈의 디버그 정보, winemetal.so에 든 LLVM의 소스 경로, widl이 만든 헤더의 주석). 홈 폴더 아래에서 빌드하면 그 경로에 맥 계정 이름이 들어 있어요. 그래서 `build-runtime.sh`는 런타임이나 엔진 꾸러미를 묶기 직전에 `runtime/scrub-home.py --sign`으로 홈 폴더 이름을 같은 길이의 다른 이름(`/Users/azurbuilder/…`)으로 바꿔요. 길이가 같아서 다른 바이트는 그대로이고, 서명이 있던 파일(`lib/*.dylib`)은 다시 서명해요. 이름이 다른 모양으로 남아 있으면 묶지 않고 멈춰요. 압축에는 파일 소유자 이름과 macOS 메타데이터(`._` 파일, 확장 속성)도 넣지 않아요. 올리기 전에 한 번 더 보려면 `xz -dc <tar.xz> | LC_ALL=C grep -a -c -i "$(id -un)"`가 0이고 `tar -tvJf <tar.xz>`의 소유자 칸이 숫자인지 확인하세요. GitHub Actions의 빌드는 경로가 누구에게나 같은 `/Users/runner`라서 바꾸지 않아요 (`KEEP_BUILD_PATHS=1`).
- 이미 묶어 둔 런타임에서 그 경로와 소유자 이름만 빼려면 `PATCH_REV=<새 리비전> runtime/build-runtime.sh repack-clean <런타임 tar.xz>`를 쓰세요. 프로그램 파일은 바뀐 이름 글자 말고는 그대로예요. 리비전 이름과 체크섬이 달라지니 `azurctl.sh`의 `RUNTIME_*`와 `ENGINE_BASE`, 엔진 꾸러미도 함께 맞춰야 해요.
- 모듈 몇 개만 바꿀 때는 `WORK=<빌드 폴더> PATCH_REV=<새 리비전> runtime/build-runtime.sh repack-files <런타임 tar.xz> <파일>...`를 써요. `dlls/<폴더>/i386-windows/<파일>`은 32비트 쪽(`lib/wine/i386-windows`)으로 가요. p16은 이렇게 p13r2의 32비트 `ntdll.dll`만 바꿨어요 (Homebrew의 `i686-w64-mingw32-gcc` 16.2.0). 그 파일을 16번 없이 다시 빌드하면 p13r2에 든 것과 코드가 같았어요 (다른 바이트는 모두 재배치 주소였어요). 맥의 `make`는 파일 시각을 초 단위로 비교해요. 그래서 소스를 되돌렸다가 바로 다시 패치하면 새로 빌드하지 않을 수 있어요. 그럴 때는 `touch`를 한 뒤 빌드하고, 넣은 파일에 바라는 패치가 들었는지 확인하세요.
- DXMT 개발판 엔진은 DXMT의 개발 브랜치를 `runtime/patches/dxmt-main-apply.py`로 고쳐서 빌드한 것이에요 (0.80용 수정 가운데 개발 브랜치에 이미 들어간 것은 건너뛰고, 안 맞는 것은 옮겨 붙여요). 빌드 방법은 그 파일 머리말에 있어요. 이 꾸러미는 손으로 묶으니, 묶기 전에 `python3 -I runtime/scrub-home.py --sign <꾸러미에 넣을 폴더>`를 직접 돌리세요.
- 빌드한 Wine을 아주 긴 경로(약 250자)에 풀면 Wine이 바탕 화면 창을 만들지 못하고 explorer.exe를 계속 띄워요. 런처는 짧은 경로에 설치하니 상관없지만, 직접 시험할 때는 짧은 경로를 쓰세요.
