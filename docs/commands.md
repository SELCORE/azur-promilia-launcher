# 터미널 명령어

| 명령어 | 하는 일 |
|---|---|
| `./azurctl.sh setup` | 모두 준비해요. 옵션: `--runtime-from <tar.xz>`, `--webview2-from <폴더>`, `--import-crossover <보틀>`, `--auto-sources`(CrossOver 보틀에 있는 WebView2와 게임을 직접 찾아 써요. 런처가 쓰는 옵션이에요) |
| `./azurctl.sh detect-sources` | CrossOver 보틀에서 재사용할 수 있는 WebView2와 게임을 찾아 setup 옵션 모양으로 보여 줘요 |
| `./azurctl.sh plug` | 넥슨 플러그를 켜요 |
| `./azurctl.sh stop` | 이 런처의 Wine 프로세스를 모두 종료해요 |
| `./azurctl.sh status` | 설치 상태를 보여줘요 |
| `./azurctl.sh import-crossover [보틀]` | CrossOver 보틀에 받아 둔 게임을 APFS 복제로 가져와요 |
| `./azurctl.sh game-direct` | 넥슨 플러그 없이 게임 실행 파일만 켜 봐요 (그래픽·보안 모듈 확인용) |
| `./azurctl.sh download-status` | 게임 다운로드 상태 (받는 중, 멈춤, 끝남) |
| `./azurctl.sh report` | 문제 보고 내용을 출력해요 (토큰, 이메일, 사용자 이름은 가려요. 최근 14일의 WindowServer 강제 종료·커널 패닉·GPU 복구도 한 줄씩, 맨 끝에 사양 요약 한 줄을 넣어요) |
| `./azurctl.sh play [--safe]` | 넥슨 플러그를 켜고 로그인되면 바로 게임을 실행해요. `--safe`는 실험 설정(AVX2, 세마포어 재사용, CPU 코어 수 제한, HDR, 업스케일)을 이번 한 번만 빼고, 엔진도 그 판만 기본 엔진으로 바꿔서 넥슨 플러그부터 새로 켜요 (런처의 **안전하게 켜기**). 기본 엔진의 파일을 꺼낼 런타임 압축을 받아 두지 않았으면 엔진은 그대로 두고 실행 기록에 `[안전하게 켬·엔진 그대로]`로 남겨요 |
| `./azurctl.sh verify-runtime` / `repair-runtime` | 런타임 파일 검사 / 다르거나 없는 파일만 고치기 |
| `./azurctl.sh engine [default\|lite\|test\|dxmt\|d3dmetal]` | 엔진 보기 / 바꾸기 (기본 / 저사양 / 시험 / DXMT 개발판). 꾸러미를 `engine-packages` 폴더에 직접 넣어 두면 받지 않고 그걸 써요. `engine test`는 굳거나 충돌해서 꺼 둔 시험 엔진의 실험도 다시 켜요 |
| `./azurctl.sh gptk-import [dmg]` | 직접 받은 Apple GPTK(Evaluation environment for Windows games)로 D3DMetal 엔진 꾸러미를 만들어요. 그 뒤 `engine d3dmetal`로 골라요 |
| `./azurctl.sh check-files` | 런타임, 넥슨 플러그, 게임 파일 검사 (설정의 **게임 파일 검사**) |
| `./azurctl.sh recommend [--apply]` | 이 맥에 맞는 권장 설정 보기 / 바꾸기 |
| `./azurctl.sh wine-terminal` | Wine 환경이 잡힌 터미널을 열어요 |
| `./azurctl.sh move-home <폴더>` / `--internal` | 설치 위치를 다른 디스크로 옮기기 / 내장 디스크로 되돌리기 |
| `./azurctl.sh self-update --app <런처 .app>` | GitHub 릴리스의 새 런처로 바꿔요 (런처의 **업데이트** 버튼이 써요). 바꾸기 전 런처는 zip으로 한 벌 남겨요 |
| `./azurctl.sh self-rollback --app <런처 .app>` / `--check` | 업데이트하기 전 런처로 되돌려요 / 되돌릴 수 있는 버전 보기 (설정의 **v… 으로 되돌리기**) |
| `./azurctl.sh cleanup` / `--apply [항목...]` | 지워도 되는 것 보기 / 지우기: 옛 런타임 압축(`runtime`), 지금 런타임에 맞지 않는 엔진 꾸러미(`engines`), 7일 지난 진단·프레임 기록(`logs`), 지금 엔진이 안 쓰는 옛 DXMT 셰이더 캐시(`shaders`), 예전 런처의 임시 폴더(`leftovers`). 설정의 **저장 공간 정리** |
| `./azurctl.sh live` | 지금 상태 한 줄 (넥슨 플러그, 게임, 게임 CPU·메모리, 배터리) |
| `./azurctl.sh playtime` | 게임을 켜 둔 시간 한 줄 (전체, 오늘, 최근 7일, 판 수) |
| `./azurctl.sh versions` | 넥슨·게임 구성 요소(게임, 게임 엔진, NGM, 넥슨 플러그, 보안 모듈)의 지금 버전, 바뀐 기록, 최근 실행 결과 (잘 끝남, 충돌, 금방 꺼짐, 굳음, 안 켜짐) |
| `./azurctl.sh force-quit` | 진단을 남기고 게임과 Wine을 꺼요 (런처의 **강제 종료**, ⌃⌥⌘G) |
| `./azurctl.sh crash-seen` | 충돌 진단을 보낼지 묻는 표시를 지워요 (런처가 물어본 뒤에 써요) |
| `./azurctl.sh frames` / `on` / `off` / `list` / `<파일>` | 프레임 기록: 가장 최근 요약 보기, 켜기·끄기(넥슨 플러그를 새로 켤 때부터), 남은 기록 목록, 그 기록 보기(`.txt`) 또는 다시 분석(`.hud.gz`, `nexonplug.log`) |
| `./azurctl.sh open-url <ngm://... \| nexonplug://...>` | 브라우저 로그인 결과 링크를 넥슨 플러그에 넘겨요. 보통은 런처 앱이 Safari에서 받아 알아서 불러요 |
| `./azurctl.sh uninstall --keep-game` / `--all` | 런처를 지워요. `--keep-game`은 받은 게임을 남겨서 다시 준비할 때 그대로 써요 |
