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
shellcheck -S warning azurctl.sh build-app.sh make-dmg.sh runtime/build-runtime.sh
bats tests/
```

테스트는 네트워크, Wine, 게임 없이 임시 폴더(`AZUR_HOME`)에서만 돌아서 실제 런처 데이터를 건드리지 않아요.

## 런타임 직접 빌드하기

GitHub Actions의 **build-runtime** 워크플로를 실행하면 Wine + DXMT 런타임이 만들어져요. 맥에서 직접 빌드하려면 이렇게 하세요.

```bash
WORK="$HOME/azur-runtime-build" runtime/build-runtime.sh all    # 결과: $HOME/azur-runtime-build/out/azur-runtime-*.tar.xz
./azurctl.sh setup --runtime-from "$HOME"/azur-runtime-build/out/azur-runtime-*.tar.xz
```

- `WORK` 경로에 공백이 있으면 빌드가 실패해요 (`~/Library/Application Support` 같은 곳은 피하세요).
- 이미 준비가 끝난 런처에 시험용 빌드를 넣을 때는 `./azurctl.sh install-runtime --from <tar.xz>`를 쓰세요 (`setup --runtime-from`은 런타임이 없거나 옛것일 때만 써요). 공식 런타임과 다른 파일이면 받아 둔 공식 파일은 그대로 두고, **문제 보고**에 직접 넣은 파일이라고 나와요. 따로 받은 Wine Mono도 그대로 남아요. 공식 런타임으로 돌아가려면 `./azurctl.sh repair-runtime`을 돌리세요.
- 저사양·시험 엔진은 기본 런타임 위에 까는 꾸러미예요. 시험 엔진은 실행 파일이 기본과 같아서, 꾸러미에는 켜는 기능을 적은 `share/wine/azur-engine.env`와 `SOURCES.txt`만 들어요: `VARIANT=test runtime/build-runtime.sh overlay <기본 런타임 tar.xz>` (파일 경로를 더 주면 그 파일도 바꿔 넣어요). 저사양 엔진(p14-lite)은 기본 런타임 p13에 없는 DXMT 11번 패치(안 보일 때 프레임 낮추기)가 필요해서 DXMT 파일 두 개도 넣어요: `runtime/build-runtime.sh dxmt` 다음에 `VARIANT=lite runtime/build-runtime.sh overlay <기본 런타임 tar.xz> dxmt/x86_64-unix/winemetal.so dxmt/x86_64-windows/d3d11.dll`. 맥에서 직접 빌드한 파일에는 빌드한 폴더 경로가 남으니(winemetal.so에 든 LLVM의 소스 경로 등), 묶기 전에 `python3 -I runtime/scrub-home.py "$WORK/dxmt-install/x86_64-unix/winemetal.so"`로 바꿔요 (홈 폴더 경로를 같은 길이의 다른 경로로 바꿔서 다른 바이트는 그대로예요). 꾸러미에는 파일 소유자 이름과 macOS 확장 속성을 넣지 않아요. 기본 런타임을 그 패치까지 넣어 다시 빌드하면 저사양 꾸러미도 다시 설정 파일만 들어요. 런처가 받는 꾸러미는 [runtime-cx26.3.0-dxmt0.80-p13-engines](https://github.com/SELCORE/azur-promilia-launcher/releases/tag/runtime-cx26.3.0-dxmt0.80-p13-engines) 릴리스에 있고, 다시 묶으면 파일 시각 때문에 체크섬이 달라지니 `azurctl.sh`의 `ENGINE_*_SHA256`도 함께 바꿔야 해요.
- DXMT 개발판 엔진은 DXMT의 개발 브랜치를 `runtime/patches/dxmt-main-apply.py`로 고쳐서 빌드한 것이에요 (0.80용 수정 가운데 개발 브랜치에 이미 들어간 것은 건너뛰고, 안 맞는 것은 옮겨 붙여요). 빌드 방법은 그 파일 머리말에 있어요.
- 빌드한 Wine을 아주 긴 경로(약 250자)에 풀면 Wine이 바탕 화면 창을 만들지 못하고 explorer.exe를 계속 띄워요. 런처는 짧은 경로에 설치하니 상관없지만, 직접 시험할 때는 짧은 경로를 쓰세요.
