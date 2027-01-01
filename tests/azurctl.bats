#!/usr/bin/env bats
# azurctl.sh 테스트. 네트워크, Wine, 게임 없이 임시 폴더에서만 돌아요.
#   bats tests/        (brew install bats-core)
# 실제 런처 데이터는 건드리지 않게 AZUR_HOME을 늘 임시 폴더로 둬요.
# macOS의 bash 3.2에서는 `[[ ]]`가 거짓이어도 테스트가 멈추지 않아요(마지막 줄일 때만 잡혀요).
# 그래서 `[[ … ]]` 검사에는 늘 `|| false`를 붙여요.

setup() {
  AZ="${AZ_UNDER_TEST:-$BATS_TEST_DIRNAME/../azurctl.sh}"
  TMP="$(mktemp -d)"
  export AZUR_HOME="$TMP/Azur Promilia Launcher"
  export AZUR_NO_DETACH=1
  export AZUR_DISPLAY_HZ=0   # 화면 주사율은 모르는 것으로 (테스트하는 맥의 화면에 따라 결과가 달라지지 않게)
  export AZUR_DISPLAY_SCALE=0   # 화면 배율도 모르는 것으로
  export AZUR_GAMEPOLICYCTL="$TMP/no-gamepolicyctl"   # 진짜 맥의 게임 모드 정책은 절대 건드리지 않아요
  export AZUR_SYSREPORT_DIR="$TMP/no-sysreports"   # 테스트하는 맥의 진짜 시스템 보고서는 읽지 않아요
  mkdir -p "$AZUR_HOME"
}

teardown() {
  rm -rf "$TMP"
}

# azurctl.sh의 함수를 불러와 하나 실행해요: lib <함수> [인자...]
lib() {
  AZ="$AZ" bash -c 'AZUR_LIB_ONLY=1 source "$AZ"; "$@"' _ "$@"
}

# 가짜 Wine(실행 파일만 있으면 되는 명령용)과 빈 프리픽스
fake_wine() {
  mkdir -p "$AZUR_HOME/wine/bin" "$AZUR_HOME/prefix/drive_c/windows"
  printf '#!/bin/sh\nexit 0\n' > "$AZUR_HOME/wine/bin/wine"
  chmod +x "$AZUR_HOME/wine/bin/wine"
}

# 가짜 런타임 압축: fake_runtime_tar <만들 파일> [표식]  (wine/bin/wine과 winemetal.so만 들어 있어요)
fake_runtime_tar() {
  local d="$TMP/rt-src.$RANDOM"
  mkdir -p "$d/wine/bin" "$d/wine/lib/wine/x86_64-unix"
  printf '#!/bin/sh\necho wine-fake\n' > "$d/wine/bin/wine"
  chmod +x "$d/wine/bin/wine"
  echo "${2:-metal}" > "$d/wine/lib/wine/x86_64-unix/winemetal.so"
  tar -cJf "$1" -C "$d" wine
}

# 가짜 엔진 꾸러미를 받아 둔 자리에 놓아요: fake_overlay <lite|test> <winemetal.so에 넣을 글자>
fake_overlay() {
  local d="$TMP/ov-src-$1"
  mkdir -p "$d/wine/lib/wine/x86_64-unix" "$d/wine/share/wine" "$AZUR_HOME/cache"
  echo "$2" > "$d/wine/lib/wine/x86_64-unix/winemetal.so"
  echo "ENGINE=$1" > "$d/wine/share/wine/azur-engine.env"
  tar -cJf "$(E="$1" lib eval 'engine_spec "$E"; echo "$E_FILE"')" -C "$d" wine
}

# 가짜 런타임을 공식 런타임인 것처럼 깔고(받아 둔 파일도 생겨요), 가짜 저사양 엔진 꾸러미를 받아 둔 자리에 놓아요.
fake_engine_home() {
  fake_runtime_tar "$TMP/rt.tar.xz"
  AZ="$AZ" F="$TMP/rt.tar.xz" bash -c 'AZUR_LIB_ONLY=1 source "$AZ"
    RUNTIME_SHA256="$(sha_of "$F")"; cmd_install_runtime --from "$F"' >/dev/null
  fake_overlay lite "lite-metal"
}

# 가짜 런타임과 가짜 꾸러미의 체크섬을 넣고 azurctl.sh 함수를 실행해요: az_fake <함수> [인자...]
# 꾸러미를 받는 주소는 없는 파일로 돌려서, 받아 둔 것이 없으면 받기에 실패해요 (네트워크를 쓰지 않아요).
az_fake() {
  AZ="$AZ" RT="$TMP/rt.tar.xz" bash -c 'AZUR_LIB_ONLY=1 source "$AZ"
    RUNTIME_SHA256="$(sha_of "$RT")"
    f="$APP_HOME/cache/azur-engine-overlay-$ENGINE_LITE_REV.tar.xz"; [ -f "$f" ] && ENGINE_LITE_SHA256="$(sha_of "$f")"
    f="$APP_HOME/cache/azur-engine-overlay-$ENGINE_TEST_REV.tar.xz"; [ -f "$f" ] && ENGINE_TEST_SHA256="$(sha_of "$f")"
    for f in "$APP_HOME/cache/azur-engine-overlay-$ENGINE_DXMT_REV.tar.xz" "$ENGINE_LOCAL_DIR/azur-engine-overlay-$ENGINE_DXMT_REV.tar.xz"; do
      [ -f "$f" ] && ENGINE_DXMT_SHA256="$(sha_of "$f")"
    done
    ENGINE_DXMT_URL_BASE="$ENGINE_URL_BASE"
    ENGINE_URL_BASE="file://$AZUR_HOME/no-such-folder"
    "$@"' _ "$@"
}

# 이 맥에서 다른 Wine(CrossOver 등)으로 같은 게임이 떠 있어도 테스트가 흔들리지 않게, 아무것도 못 찾는 pgrep을 써요.
no_pgrep() {
  mkdir -p "$TMP/bin"
  printf '#!/bin/sh\nexit 1\n' > "$TMP/bin/pgrep"
  chmod +x "$TMP/bin/pgrep"
  PATH="$TMP/bin:$PATH"
}

# 가짜 게임 폴더 (파일 검사에 필요한 것만)
fake_game() {
  local g="$AZUR_HOME/prefix/drive_c/Nexon/AzurPromilia"
  mkdir -p "$g/AzurPromilia_Data/il2cpp_data" "$g/PersistentDataPath/Log" "$g/AzurPromilia_Data/.res"
  for f in AzurPromilia.exe GameAssembly.dll UnityPlayer.dll baselib.dll AzurPromilia_Data/globalgamemanagers obd-manifest-2887; do
    echo "data $f" > "$g/$f"
  done
  echo "log" > "$g/PersistentDataPath/Log/a.log"
  echo "res" > "$g/AzurPromilia_Data/.res/x.r"
}

# ---- 버전 비교 ----

@test "version_newer: 네 자리 버전과 자릿수 비교" {
  run lib version_newer 0.5.3.1 0.5.3;   [ "$status" -eq 0 ]
  run lib version_newer 0.5.3 0.5.3.1;   [ "$status" -ne 0 ]
  run lib version_newer 0.5.10 0.5.9;    [ "$status" -eq 0 ]
  run lib version_newer 0.5.3.4 0.5.3.4; [ "$status" -ne 0 ]
}

# ---- 처음 설치: 다운로드 상태 (0.5.3.1까지 조용히 실패하던 버그) ----

@test "download-status: 게임 폴더가 아직 없어도 끝까지 돌고 state=none" {
  fake_wine
  no_pgrep
  run "$AZ" download-status
  [ "$status" -eq 0 ]
  [[ "$output" == *"state=none"* ]] || false
}

@test "download-status: 게임이 있으면 installed" {
  fake_wine; fake_game
  no_pgrep
  run "$AZ" download-status
  [ "$status" -eq 0 ]
  [[ "$output" == *"state=installed"* ]] || false
}

# ---- 공백이 든 경로 (CrossOver 보틀이 있는 맥에서 준비가 실패하던 버그) ----

@test "detect-sources: 출력을 셸이 읽어도 공백 경로가 쪼개지지 않아요 (사람이 복사해 쓰는 용도)" {
  export HOME="$TMP/home"
  local wv="$HOME/Library/Application Support/CrossOver/Bottles/Azur Promilia/drive_c/Program Files (x86)/Microsoft/EdgeWebView"
  mkdir -p "$wv/Application"
  run bash -c 'eval "set -- $("$0" detect-sources)"; printf "%s\n" "$#" "$1" "$2"' "$AZ"
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "2" ]
  [ "${lines[1]}" = "--webview2-from" ]
  [ "${lines[2]}" = "$wv" ]
}

# ---- 준비 화면의 받을 목록 ----

# 런처의 준비 화면은 `setup --auto-sources`를 써요. 찾은 경로를 셸 글로 다시 읽지 않아서(eval 없음)
# 경로에 공백, 괄호, 따옴표, $( )가 있어도 글자 그대로 넘어가요.
# setup_stubbed <setup 인자...>: 무거운 단계를 빈 함수로 바꾸고, WebView2 설치와 게임 가져오기가 받은 인자를 적어요.
setup_stubbed() {
  AZ="$AZ" bash -c 'AZUR_LIB_ONLY=1 source "$AZ"
    prefetch_start() { :; }; runtime_current() { return 0; }; wserver() { :; }; cmd_init_prefix() { :; }
    mono_current() { return 0; }; webview2_version() { :; }; cmd_install_plug() { :; }; ngm_present() { return 0; }
    cmd_configure() { :; }; cmd_install_fonts() { :; }; restore_kept_game() { :; }; say() { :; }
    cmd_install_webview2() { printf "WV2 %s|%s|%s\n" "$#" "${1:-}" "${2:-}"; }
    cmd_import_crossover() { printf "IMPORT %s|%s\n" "$#" "${1:-}"; }
    cmd_setup "$@"' _ "$@"
}

@test "setup --auto-sources: CrossOver 보틀의 WebView2와 게임을 직접 찾아 쓰고, 경로를 셸 글로 읽지 않아요" {
  export HOME="$TMP/ho'me \$(touch \"$TMP/pwned\") \"q\""
  local c="$HOME/Library/Application Support/CrossOver/Bottles/Azur Promilia/drive_c"
  local wv="$c/Program Files (x86)/Microsoft/EdgeWebView"
  mkdir -p "$wv/Application" "$c/Nexon/AzurPromilia"
  : > "$c/Nexon/AzurPromilia/AzurPromilia.exe"
  run setup_stubbed --auto-sources
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "WV2 2|--from|$wv" ]
  [ "${lines[1]}" = "IMPORT 1|Azur Promilia" ]
  [ ! -e "$TMP/pwned" ]
  # 직접 준 옵션이 찾은 것보다 먼저예요
  run setup_stubbed --auto-sources --webview2-from "/x y/EdgeWebView"
  [ "${lines[0]}" = "WV2 2|--from|/x y/EdgeWebView" ]
  [ "${lines[1]}" = "IMPORT 1|Azur Promilia" ]
  # 옵션이 없으면 찾지 않아요 (전과 같아요)
  run setup_stubbed
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "WV2 0||" ]
  [ "${#lines[@]}" = 1 ]
  # 보틀이 없으면 --auto-sources도 받아서 준비해요
  export HOME="$TMP/empty-home"; mkdir -p "$HOME"
  run setup_stubbed --auto-sources
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "WV2 0||" ]
  [ "${#lines[@]}" = 1 ]
}

@test "setup-plan: 빈 폴더면 처음 준비이고 다 받아야 해요" {
  export HOME="$TMP/home"; mkdir -p "$HOME"
  run "$AZ" setup-plan
  [ "$status" -eq 0 ]
  [[ "$output" == *"fresh=1"* ]] || false
  [[ "$output" == *"runtime"* ]] || false
  [[ "$output" == *"plug"* ]] || false
  [[ "$output" == *"ngm"* ]] || false
}

# setup의 미리 받기를 끝까지 돌려요. curl은 가짜라서 받으려던 주소만 적어요(네트워크 없음). Wine Mono는 깔린 것으로 봐요.
prefetch_now() {
  CURL_LOG="$TMP/curl.log" AZ="$AZ" bash -c 'AZUR_LIB_ONLY=1 source "$AZ"
    curl() { local a out="" prev=""; for a in "$@"; do [ "$prev" = -o ] && out="$a"; prev="$a"; done; echo "$prev" >> "$CURL_LOG"; : > "$out"; }
    mono_current() { return 0; }
    prefetch_start; pid="$(cat "$PREFETCH_DIR/.pid")"
    while kill -0 "$pid" 2>/dev/null; do sleep 0.1; done'
}

@test "setup 미리 받기: 이미 깔린 넥슨 플러그와 NGM은 받지 않고, 없어진 것만 받아요" {
  local c="$AZUR_HOME/prefix/drive_c" f
  mkdir -p "$c/Nexon/NexonPlug" "$c/ProgramData/Nexon/NGM"
  echo x > "$c/Nexon/NexonPlug/NexonPlug.exe"
  for f in NGM.exe NGM64.exe SIG.exe; do echo x > "$c/ProgramData/Nexon/NGM/$f"; done
  prefetch_now
  [ ! -s "$TMP/curl.log" ]
  # 플러그가 없어지고 NGM 파일이 하나라도 빠지면, 설치 단계가 다시 까는 것(플러그 1개, NGM 3개)만 받아요
  rm "$c/Nexon/NexonPlug/NexonPlug.exe" "$c/ProgramData/Nexon/NGM/SIG.exe"
  prefetch_now
  grep -q '/NexonPlug/Install/' "$TMP/curl.log"
  [ "$(grep -c '/NGM/Bin/' "$TMP/curl.log")" -eq 3 ]
  [ "$(grep -c . "$TMP/curl.log")" -eq 4 ]
}

# ---- 설치 위치 옮기기 ----

@test "move-home: 다른 폴더로 옮기고 링크를 남기고, 되돌릴 수 있어요" {
  mkdir -p "$AZUR_HOME/prefix/dosdevices" "$AZUR_HOME/prefix/drive_c"
  echo "fps=45" > "$AZUR_HOME/settings.conf"
  echo "game" > "$AZUR_HOME/prefix/drive_c/file.txt"
  ln -s ../drive_c "$AZUR_HOME/prefix/dosdevices/c:"
  mkdir -p "$TMP/other"
  run "$AZ" move-home "$TMP/other"
  [ "$status" -eq 0 ]
  [ -L "$AZUR_HOME" ]
  [ -f "$TMP/other/Azur Promilia Launcher/settings.conf" ]
  [ "$(readlink "$TMP/other/Azur Promilia Launcher/prefix/dosdevices/c:")" = "../drive_c" ]
  [ "$(cat "$AZUR_HOME/prefix/drive_c/file.txt")" = "game" ]

  run "$AZ" move-home --internal
  [ "$status" -eq 0 ]
  [ -d "$AZUR_HOME" ] && [ ! -L "$AZUR_HOME" ]
  [ ! -e "$TMP/other/Azur Promilia Launcher" ]
  [ "$(cat "$AZUR_HOME/settings.conf")" = "fps=45" ]
}

@test "move-home: 데이터 폴더 안이나 이미 있는 자리로는 옮기지 않아요" {
  mkdir -p "$AZUR_HOME/sub" "$TMP/taken/Azur Promilia Launcher"
  run "$AZ" move-home "$AZUR_HOME/sub"
  [ "$status" -ne 0 ]
  run "$AZ" move-home "$TMP/taken"
  [ "$status" -ne 0 ]
  [ -d "$AZUR_HOME" ] && [ ! -L "$AZUR_HOME" ]
}

@test "home-info: 드라이브가 빠진 링크를 알아봐요" {
  mv "$AZUR_HOME" "$TMP/gone"
  ln -s "$TMP/gone-missing/Azur Promilia Launcher" "$AZUR_HOME"
  run "$AZ" home-info
  [[ "$output" == *"missing=1"* ]] || false
  run "$AZ" status-code
  [ "$output" = "nodrive" ]
  run "$AZ" settings
  [ "$status" -ne 0 ]
}

# ---- 게임 파일 검사 ----

@test "check-files: 기준과 같으면 ok, 크기가 바뀌거나 없어지면 bad" {
  fake_wine; fake_game
  lib game_baseline
  run "$AZ" check-files
  [ "$status" -eq 0 ]
  [[ "$output" == *"result=ok"* ]] || false

  echo "changed and longer" > "$AZUR_HOME/prefix/drive_c/Nexon/AzurPromilia/UnityPlayer.dll"
  run "$AZ" check-files
  [[ "$output" == *"크기 다름: UnityPlayer.dll"* ]] || false
  [[ "$output" == *"result=bad"* ]] || false
}

@test "check-files: 게임이 스스로 바꾸는 리소스와 기록은 비교하지 않아요" {
  fake_wine; fake_game
  lib game_baseline
  echo "new log line" >> "$AZUR_HOME/prefix/drive_c/Nexon/AzurPromilia/PersistentDataPath/Log/a.log"
  echo "patched resource" > "$AZUR_HOME/prefix/drive_c/Nexon/AzurPromilia/AzurPromilia_Data/.res/x.r"
  run "$AZ" check-files
  [[ "$output" == *"result=ok"* ]] || false
}

# ---- 권장 설정 (칩 등급) ----

recommend_as() { # <모델> <칩> <고성능 코어 수> [메모리 GB, 기본 16] [실행할 명령, 기본 cmd_recommend]
  MO="$1" CH="$2" PC="$3" MEM="$(( ${4:-16} * 1073741824 ))" FN="${5:-cmd_recommend}" AZ="$AZ" bash -c 'AZUR_LIB_ONLY=1 source "$AZ"
    mac_model_name() { echo "$MO"; }; mac_chip_name() { echo "$CH"; }
    sysctl() { case "$*" in *memsize*) echo "$MEM" ;; *) echo "$PC" ;; esac; }
    $FN'
}

@test "recommend: Air는 30 FPS 고정, 4코어는 40, Pro는 제한 없음" {
  run recommend_as "MacBook Air" "Apple M2" 4
  [[ "$output" == *"tier=팬 없음"* ]] || false
  [[ "$output" == *"fps=30"* ]] || false
  run recommend_as "Mac mini" "Apple M2" 4
  [[ "$output" == *"fps=40"* ]] || false
  run recommend_as "MacBook Pro" "Apple M4 Pro" 10
  [[ "$output" != *"custom_fps=1"* ]] || false
}

@test "recommend: 직접 정한 120 FPS는 Pro 맥에서 건드리지 않아요" {
  "$AZ" set custom_fps 1; "$AZ" set fps 120
  run recommend_as "MacBook Pro" "Apple M5 Pro" 5
  [[ "$output" != *"custom_fps=0"* ]] || false
}

# ---- 업데이트 마지막 단계 (0.5.3까지 "지금 런처를 옮기지 못했어요") ----

make_app() { # <앱 경로> <버전>
  mkdir -p "$1/Contents"
  echo "$2" > "$1/Contents/version"
}

@test "update finisher: 앱 폴더 안에서 이름만 바꿔 갈아 끼우고 찌꺼기를 남기지 않아요" {
  local dir="$TMP/upd" apps="$TMP/Applications"
  mkdir -p "$dir/new" "$apps"
  make_app "$apps/Azur Promilia Launcher.app" old
  make_app "$dir/new/Azur Promilia Launcher.app" new
  lib write_update_finisher "$dir"
  run bash "$dir/finish.sh" "$dir" "$apps/Azur Promilia Launcher.app" 9.9 "" 0
  [ "$status" -eq 0 ]
  [ "$(cat "$dir/result")" = "ok 9.9" ]
  [ "$(cat "$apps/Azur Promilia Launcher.app/Contents/version")" = "new" ]
  [ -z "$(ls -A "$apps" | grep -v '^Azur Promilia Launcher.app$')" ]
}

@test "update finisher: 새 앱이 없으면 원래 앱을 그대로 두고 이유를 남겨요" {
  local dir="$TMP/upd" apps="$TMP/Applications"
  mkdir -p "$dir" "$apps"
  make_app "$apps/Azur Promilia Launcher.app" old
  lib write_update_finisher "$dir"
  run bash "$dir/finish.sh" "$dir" "$apps/Azur Promilia Launcher.app" 9.9 "" 0
  [[ "$(cat "$dir/result")" == fail* ]] || false
  [ "$(cat "$apps/Azur Promilia Launcher.app/Contents/version")" = "old" ]
}

# ---- 설정 값 검사 ----

@test "set: 잘못된 값은 거절하고 저장하지 않아요" {
  run "$AZ" set fps 10
  [ "$status" -ne 0 ]
  run "$AZ" set retina 2
  [ "$status" -ne 0 ]
  run "$AZ" set fps 90
  [ "$status" -eq 0 ]
  [ "$("$AZ" get fps)" = "90" ]
}

# ---- 게임에 알릴 CPU 코어 수 (WINENCPU) ----

# 환경 변수를 파일에 적고 끝나는 가짜 Wine
env_wine() {
  mkdir -p "$AZUR_HOME/wine/bin" "$AZUR_HOME/prefix/drive_c/windows" "$AZUR_HOME/logs"
  printf '#!/bin/sh\nenv > "%s/wine-env.txt"\n' "$AZUR_HOME" > "$AZUR_HOME/wine/bin/wine"
  chmod +x "$AZUR_HOME/wine/bin/wine"
}

launch_env() { # 가짜 Wine을 한 번 띄우고 받은 환경을 출력해요
  rm -f "$AZUR_HOME/wine-env.txt"
  lib wine_launch "$AZUR_HOME/logs/t.log" 'C:\x.exe'
  for _ in 1 2 3 4 5 6 7 8 9 10; do [ -s "$AZUR_HOME/wine-env.txt" ] && break; sleep 0.2; done
  cat "$AZUR_HOME/wine-env.txt"
}

@test "cpu_limit: 0이면 WINENCPU를 넘기지 않고, 값을 정하면 넘겨요" {
  env_wine
  unset WINENCPU
  run launch_env
  [[ "$output" != *"WINENCPU="* ]] || false
  "$AZ" set cpu_limit 4
  run launch_env
  [[ "$output" == *"WINENCPU=4"* ]] || false
}

@test "http_proxy: 켜고 주소가 있을 때만 프록시 환경을 넘겨요" {
  env_wine
  unset http_proxy https_proxy HTTP_PROXY HTTPS_PROXY no_proxy NO_PROXY
  run launch_env
  [[ "$output" != *"http_proxy="* ]] || false
  # 켜기만 하고 주소가 없으면 넘기지 않아요
  "$AZ" set http_proxy 1
  run launch_env
  [[ "$output" != *"http_proxy="* ]] || false
  # http://와 끝의 /는 떼고 저장해요
  "$AZ" set http_proxy_host http://127.0.0.1:8080/
  [ "$("$AZ" get http_proxy_host)" = "127.0.0.1:8080" ]
  run launch_env
  [[ "$output" == *"http_proxy=http://127.0.0.1:8080"* ]] || false
  [[ "$output" == *"https_proxy=http://127.0.0.1:8080"* ]] || false
  [[ "$output" == *"HTTPS_PROXY=http://127.0.0.1:8080"* ]] || false
  # 끄면 주소가 남아 있어도 넘기지 않아요
  "$AZ" set http_proxy 0
  run launch_env
  [[ "$output" != *"http_proxy="* ]] || false
  # 주소는 비울 수 있어요
  "$AZ" set http_proxy_host ""
  [ -z "$("$AZ" get http_proxy_host)" ]
}

@test "http_proxy: 이상한 주소는 거절해요" {
  run "$AZ" set http_proxy_host 127.0.0.1
  [ "$status" -ne 0 ]
  run "$AZ" set http_proxy_host "127.0.0.1:99999"
  [ "$status" -ne 0 ]
  run "$AZ" set http_proxy_host "a b:80"
  [ "$status" -ne 0 ]
  run "$AZ" set http_proxy 2
  [ "$status" -ne 0 ]
  run "$AZ" set fps ""
  [ "$status" -ne 0 ]
  run "$AZ" set http_proxy_host proxy.local:3128
  [ "$status" -eq 0 ]
}

@test "cpu_limit: 1이나 글자는 거절해요" {
  run "$AZ" set cpu_limit 1
  [ "$status" -ne 0 ]
  run "$AZ" set cpu_limit many
  [ "$status" -ne 0 ]
  run "$AZ" set cpu_limit 0
  [ "$status" -eq 0 ]
}

# ---- 모두 지우기: 셰이더 캐시 ----

@test "uninstall --all: 아주르 셰이더 캐시만 지우고 다른 게임 캐시는 남겨요" {
  export AZUR_USER_CACHE_DIR="$TMP/C/"
  mkdir -p "$TMP/C/dxmt/AzurPromilia.exe/com.apple.metal" "$TMP/C/dxmt/NexonPlug.exe" "$TMP/C/dxmt/GenshinImpact.exe"
  echo x > "$TMP/C/dxmt/AzurPromilia.exe/shaders_320.db"
  echo y > "$TMP/C/dxmt/GenshinImpact.exe/shaders_320.db"
  run "$AZ" uninstall --all
  [ "$status" -eq 0 ]
  [ ! -e "$AZUR_HOME" ]
  [ ! -e "$TMP/C/dxmt/AzurPromilia.exe" ]
  [ ! -e "$TMP/C/dxmt/NexonPlug.exe" ]
  [ -f "$TMP/C/dxmt/GenshinImpact.exe/shaders_320.db" ]
}

@test "uninstall --keep-game: 셰이더 캐시는 남겨요" {
  export AZUR_USER_CACHE_DIR="$TMP/C/"
  mkdir -p "$TMP/C/dxmt/AzurPromilia.exe"
  run "$AZ" uninstall --keep-game
  [ "$status" -eq 0 ]
  [ -d "$TMP/C/dxmt/AzurPromilia.exe" ]
}

@test "install-runtime --from: 시험용 파일은 받아 둔 공식 파일을 건드리지 않고, 고치기 전까지 검사를 통과해요" {
  local name; name="$(lib eval 'echo "$RUNTIME_NAME"')"
  mkdir -p "$AZUR_HOME/cache"
  echo "official" > "$AZUR_HOME/cache/$name.tar.xz"
  fake_runtime_tar "$TMP/test-build.tar.xz"
  run "$AZ" install-runtime --from "$TMP/test-build.tar.xz"
  [ "$status" -eq 0 ]
  [[ "$output" == *"공식 런타임과 다른 파일"* ]] || false
  [ "$(cat "$AZUR_HOME/cache/$name.tar.xz")" = "official" ]
  [ "$(ls "$AZUR_HOME/cache" | wc -l | tr -d ' ')" = 1 ]
  [ "$(cat "$AZUR_HOME/wine/.azur-runtime")" = "$name" ]
  [[ "$(cat "$AZUR_HOME/wine/.azur-runtime-custom")" == *" test-build.tar.xz" ]] || false
  run "$AZ" verify-runtime
  [ "${lines[${#lines[@]}-1]}" = "result=ok" ]
}

@test "install-runtime --from: 공식 파일과 같으면 받아 둔 파일로 남겨요" {
  fake_runtime_tar "$TMP/rt.tar.xz"
  mkdir -p "$AZUR_HOME/cache"
  echo "old" > "$AZUR_HOME/cache/azur-runtime-old.tar.xz"
  run env AZ="$AZ" F="$TMP/rt.tar.xz" bash -c 'AZUR_LIB_ONLY=1 source "$AZ"
    RUNTIME_SHA256="$(sha_of "$F")"; cmd_install_runtime --from "$F"; echo "name=$RUNTIME_NAME"'
  [ "$status" -eq 0 ]
  local name="${lines[${#lines[@]}-1]#name=}"
  cmp "$TMP/rt.tar.xz" "$AZUR_HOME/cache/$name.tar.xz"
  [ ! -e "$AZUR_HOME/cache/azur-runtime-old.tar.xz" ]
  [ ! -e "$AZUR_HOME/wine/.azur-runtime-custom" ]
}

@test "install-runtime: 런타임을 바꿔도 따로 받은 Wine Mono는 남아요" {
  fake_wine
  local mono; mono="$(lib mono_dir)"
  mkdir -p "$mono/lib"
  echo "mono" > "$mono/lib/keep.dll"
  echo "stale" > "$AZUR_HOME/wine/old-file"
  fake_runtime_tar "$TMP/rt.tar.xz"
  run "$AZ" install-runtime --from "$TMP/rt.tar.xz"
  [ "$status" -eq 0 ]
  [ "$(cat "$mono/lib/keep.dll")" = "mono" ]
  [ ! -e "$AZUR_HOME/wine/old-file" ]
  [ "$("$AZUR_HOME/wine/bin/wine")" = "wine-fake" ]
  [ -z "$(find "$AZUR_HOME" -maxdepth 1 -name '.mono-keep-*')" ]
  run "$AZ" verify-runtime
  [ "${lines[${#lines[@]}-1]}" = "result=ok" ]
}

@test "install-runtime --from: 없는 파일이면 지금 런타임을 그대로 둬요" {
  fake_wine
  run "$AZ" install-runtime --from "$TMP/nope.tar.xz"
  [ "$status" -ne 0 ]
  [[ "$output" == *"런타임 파일이 없어요"* ]] || false
  [ -x "$AZUR_HOME/wine/bin/wine" ]
}

@test "engine: 기본값은 기본 엔진이고, 잘못된 이름은 거절해요" {
  run "$AZ" engine
  [ "$status" -eq 0 ]
  [[ "$output" == "want=default installed=default available=1 "* ]] || false
  run "$AZ" set engine turbo
  [ "$status" -ne 0 ]
  [ "$("$AZ" get engine)" = "default" ]
}

@test "engine: 런타임 이름과 엔진 꾸러미의 기본 런타임이 맞아요 (런타임을 올리면 꾸러미도 새로 만들거나 비워야 해요)" {
  run lib eval '[ -z "$ENGINE_LITE_SHA256$ENGINE_TEST_SHA256" ] || [ "$ENGINE_BASE" = "$RUNTIME_NAME" ]'
  [ "$status" -eq 0 ]
  [ "$(lib engine_available)" = "lite test dxmt" ]
}

@test "engine lite: 기본 엔진 파일을 지우고 저사양을 깔아도 런타임 검사를 통과하고, default로 원래대로 돌아와요" {
  fake_engine_home
  local w="$AZUR_HOME/wine" so="lib/wine/x86_64-unix/winemetal.so"
  cp "$w/.azur-manifest" "$TMP/manifest.before"
  # 굳어서 꺼 둔 기록은 저사양 엔진을 새로 깔면 지워져요 (다시 켜져요)
  touch "$AZUR_HOME/.staging-cap-auto-off" "$AZUR_HOME/.hidden-fps-auto-off" "$AZUR_HOME/.init-guard-auto-off"
  run az_fake cmd_engine lite
  [ "$status" -eq 0 ]
  [[ "$output" == *"저사양 엔진"*"파일 2개"* ]] || false
  [ ! -e "$AZUR_HOME/.staging-cap-auto-off" ]
  [ ! -e "$AZUR_HOME/.hidden-fps-auto-off" ]
  [ ! -e "$AZUR_HOME/.init-guard-auto-off" ]
  [ "$(cat "$w/$so")" = "lite-metal" ]
  [ -f "$w/share/wine/azur-engine.env" ]
  [ "$("$AZ" get engine)" = "lite" ]
  # 표식: 첫 줄은 엔진, 다음은 깐 파일 (R = 기본 엔진 파일을 지우고 깐 것, A = 새로 생긴 것)
  [ "$(sed -n 2p "$w/.azur-engine")" = "R $so" ]
  [ "$(sed -n 3p "$w/.azur-engine")" = "A share/wine/azur-engine.env" ]
  # 쓰는 엔진의 꾸러미는 고치기에 쓰려고 남겨 둬요
  [ -f "$AZUR_HOME/cache/azur-engine-overlay-$(lib eval 'echo "$ENGINE_LITE_REV"').tar.xz" ]
  run az_fake cmd_engine
  [[ "$output" == "want=lite installed=lite "* ]] || false
  run "$AZ" verify-runtime
  [ "${lines[${#lines[@]}-1]}" = "result=ok" ]
  # 저사양 엔진에서도 다른 파일이 깨지면 잡아내요
  cp "$w/bin/wine" "$TMP/wine.keep"; echo "# broken" >> "$w/bin/wine"
  run "$AZ" verify-runtime
  [ "${lines[${#lines[@]}-1]}" = "result=bad 1" ]
  cp "$TMP/wine.keep" "$w/bin/wine"

  run az_fake cmd_engine default
  [ "$status" -eq 0 ]
  [ "$(cat "$w/$so")" = "metal" ]
  [ ! -e "$w/share/wine/azur-engine.env" ]
  [[ "$output" == *"저사양"*"엔진을 지우고 기본 엔진을 깔았어요 (파일 2개)"* ]] || false
  [ ! -e "$w/.azur-engine" ]
  cmp "$w/.azur-manifest" "$TMP/manifest.before"
  # 전에 쓰던 엔진은 남기지 않아요: 따로 둔 사본도, 받아 둔 저사양 꾸러미도 없어요
  [ -z "$(find "$AZUR_HOME" -name '*engine-base*' -o -name 'azur-engine-overlay-*')" ]
  [ "$("$AZ" get engine)" = "default" ]
  [ -z "$(find "$w" -name '*.azur-new')" ]
}

@test "engine default: 표식에 파일 목록이 없으면 공식 런타임 전체와 맞춰서 되돌려요" {
  fake_engine_home
  local w="$AZUR_HOME/wine" so="lib/wine/x86_64-unix/winemetal.so"
  az_fake cmd_engine lite
  echo "lite $(lib eval 'echo "$ENGINE_LITE_REV"')" > "$w/.azur-engine"
  run az_fake cmd_engine default
  [ "$status" -eq 0 ]
  [ "$(cat "$w/$so")" = "metal" ]
  [ ! -e "$w/share/wine/azur-engine.env" ]
  [ ! -e "$w/.azur-engine" ]
  run "$AZ" verify-runtime
  [ "${lines[${#lines[@]}-1]}" = "result=ok" ]
}

@test "repair-runtime: 저사양 엔진을 골라 뒀으면 고친 뒤 다시 깔아요" {
  fake_engine_home
  local w="$AZUR_HOME/wine" so="lib/wine/x86_64-unix/winemetal.so"
  az_fake cmd_engine lite
  echo "# broken" >> "$w/bin/wine"
  run az_fake cmd_repair_runtime
  [ "$status" -eq 0 ]
  [ "$(cat "$w/$so")" = "lite-metal" ]
  [ "$(head -1 "$w/.azur-engine")" = "lite $(lib eval 'echo "$ENGINE_LITE_REV"')" ]
  run "$AZ" verify-runtime
  [ "${lines[${#lines[@]}-1]}" = "result=ok" ]
}

@test "engine_sync: 설정만 lite로 바꿔 두면 다음에 맞추고, 새 런타임을 깔아도 다시 깔아요" {
  fake_engine_home
  local w="$AZUR_HOME/wine" so="lib/wine/x86_64-unix/winemetal.so"
  "$AZ" set engine lite
  [ "$(cat "$w/$so")" = "metal" ]
  run az_fake engine_sync
  [ "$status" -eq 0 ]
  [ "$(cat "$w/$so")" = "lite-metal" ]
  run az_fake cmd_install_runtime --from "$TMP/rt.tar.xz"
  [ "$status" -eq 0 ]
  [ "$(cat "$w/$so")" = "lite-metal" ]
  [ -f "$w/.azur-engine" ]
}

@test "engine lite: 꾸러미를 못 받으면 기본 엔진 그대로 두고 설정도 되돌려요" {
  fake_engine_home
  local w="$AZUR_HOME/wine" so="lib/wine/x86_64-unix/winemetal.so"
  find "$AZUR_HOME/cache" -name 'azur-engine-overlay-*' -delete
  run az_fake cmd_engine lite
  [ "$status" -ne 0 ]
  [[ "$output" == *"엔진을 바꾸지 못했어요"* ]] || false
  [ "$(cat "$w/$so")" = "metal" ]
  [ ! -e "$w/.azur-engine" ]
  [ "$("$AZ" get engine)" = "default" ]
  run "$AZ" verify-runtime
  [ "${lines[${#lines[@]}-1]}" = "result=ok" ]
}

@test "engine lite: 직접 넣은 시험용 런타임에는 깔지 않아요" {
  fake_runtime_tar "$TMP/custom.tar.xz"
  "$AZ" install-runtime --from "$TMP/custom.tar.xz"
  run "$AZ" engine lite
  [ "$status" -ne 0 ]
  [[ "$output" == *"시험용 런타임"* ]] || false
  [ "$("$AZ" get engine)" = "default" ]
}

@test "engine_sync: 예전 꾸러미가 깔려 있으면 기본으로 되돌린 뒤 지금 꾸러미를 다시 깔아요" {
  fake_engine_home
  local w="$AZUR_HOME/wine" so="lib/wine/x86_64-unix/winemetal.so"
  az_fake cmd_engine lite
  echo "lite p0-old" > "$w/.azur-engine"
  run az_fake cmd_engine
  [[ "$output" == "want=lite installed=stale "* ]] || false
  run az_fake engine_sync
  [ "$status" -eq 0 ]
  [ "$(head -1 "$w/.azur-engine")" = "lite $(lib eval 'echo "$ENGINE_LITE_REV"')" ]
  [ "$(cat "$w/$so")" = "lite-metal" ]
  run "$AZ" verify-runtime
  [ "${lines[${#lines[@]}-1]}" = "result=ok" ]
}

@test "engine default: 표식의 경로가 wine 폴더 밖을 가리키면 그 줄은 무시해요" {
  fake_engine_home
  local w="$AZUR_HOME/wine"
  az_fake cmd_engine lite
  echo "keep" > "$AZUR_HOME/outside.txt"
  printf 'A ../outside.txt\nA /etc/hosts\n' >> "$w/.azur-engine"
  run az_fake cmd_engine default
  [ "$status" -eq 0 ]
  [ "$(cat "$AZUR_HOME/outside.txt")" = "keep" ]
  [ ! -e "$w/share/wine/azur-engine.env" ]
  run "$AZ" verify-runtime
  [ "${lines[${#lines[@]}-1]}" = "result=ok" ]
}

@test "engine test: 저사양에서 시험으로 바꾸면 저사양을 지우고 시험을 깔고, 안 쓰는 꾸러미는 남기지 않아요" {
  fake_engine_home
  local w="$AZUR_HOME/wine" so="lib/wine/x86_64-unix/winemetal.so"
  cp "$w/.azur-manifest" "$TMP/manifest.before"
  az_fake cmd_engine lite
  # 저사양을 쓰는 동안 다른 엔진의 꾸러미는 남아 있지 않아요. 시험 엔진의 것은 그때 받아요 (여기서는 받은 것처럼 놓아요).
  [ "$(ls "$AZUR_HOME/cache" | grep -c 'azur-engine-overlay-')" = 1 ]
  fake_overlay test "test-metal"
  run az_fake cmd_engine test
  [ "$status" -eq 0 ]
  [[ "$output" == *"엔진을 지우고 기본 엔진을 깔았어요"*"시험 엔진"* ]] || false
  [ "$(cat "$w/$so")" = "test-metal" ]
  [ "$(cat "$w/share/wine/azur-engine.env")" = "ENGINE=test" ]
  [ "$(head -1 "$w/.azur-engine")" = "test $(lib eval 'echo "$ENGINE_TEST_REV"')" ]
  [ "$(ls "$AZUR_HOME/cache" | grep -c 'azur-engine-overlay-')" = 1 ]
  [ -f "$AZUR_HOME/cache/azur-engine-overlay-$(lib eval 'echo "$ENGINE_TEST_REV"').tar.xz" ]
  run az_fake cmd_engine
  [[ "$output" == "want=test installed=test "* ]] || false
  run "$AZ" verify-runtime
  [ "${lines[${#lines[@]}-1]}" = "result=ok" ]
  run az_fake cmd_engine default
  [ "$status" -eq 0 ]
  [ "$(cat "$w/$so")" = "metal" ]
  cmp "$w/.azur-manifest" "$TMP/manifest.before"
  [ "$(ls "$AZUR_HOME/cache" | grep -c 'azur-engine-overlay-')" = 0 ]
}

@test "engine-plan: 받아 둔 꾸러미가 있으면 0, 없으면 받을 크기를 알려 줘요" {
  fake_engine_home
  run az_fake cmd_engine_plan lite
  [[ "$output" == "download=0 "* ]] || false
  run az_fake cmd_engine_plan test
  [[ "$output" == "download=$(lib eval 'echo "$ENGINE_TEST_BYTES"') "* ]] || false
  run az_fake cmd_engine_plan default
  [[ "$output" == "download=0 "* ]] || false
  # 저사양 엔진을 쓰는 중에 받아 둔 공식 런타임이 없으면, 떠날 때 그것도 받아야 해요
  az_fake cmd_engine lite
  find "$AZUR_HOME/cache" -name 'azur-runtime-*' -delete
  run az_fake cmd_engine_plan default
  [[ "$output" == "download=$(lib eval 'echo "$RUNTIME_BYTES"') "* ]] || false
  run az_fake cmd_engine_plan test
  [[ "$output" == "download=$(( $(lib eval 'echo "$RUNTIME_BYTES"') + $(lib eval 'echo "$ENGINE_TEST_BYTES"') )) "* ]] || false
  run az_fake cmd_engine_plan lite
  [[ "$output" == "download=0 "* ]] || false
}

@test "추천: 고성능 코어 4개 이하이거나 메모리 8GB 이하인 맥에만 저사양 엔진을 권하고, 알아서 바꾸지는 않아요" {
  [ "$(recommend_as "MacBook Air" "Apple M2" 4 16 engine_recommended)" = "lite" ]
  [ "$(recommend_as "Mac mini" "Apple M4" 10 8 engine_recommended)" = "lite" ]
  [ "$(recommend_as "MacBook Pro" "Apple M4 Pro" 10 16 engine_recommended)" = "default" ]
  [ "$(recommend_as "MacBook Pro" "Apple M5 Pro" 5 24 engine_recommended)" = "default" ]
  run recommend_as "MacBook Air" "Apple M2" 4 8
  [[ "$output" == *"tip="*"저사양 엔진"* ]] || false
  [[ "$output" != *"engine="* ]] || false
  run recommend_as "MacBook Air" "Apple M2" 4 8 'cmd_recommend --apply'
  [ "$("$AZ" get engine)" = "default" ]
  run recommend_as "MacBook Pro" "Apple M5 Pro" 5 24
  [[ "$output" != *"저사양 엔진"* ]] || false
  "$AZ" set engine lite
  run recommend_as "MacBook Air" "Apple M2" 4 8
  [[ "$output" != *"저사양 엔진을 골라"* ]] || false
}

@test "fit_fps: 60Hz 화면에서는 40 대신 30, 120Hz에서는 40, 주사율을 모르면 그대로" {
  [ "$(lib fit_fps 40 60)" = 30 ]
  [ "$(lib fit_fps 40 120)" = 40 ]
  [ "$(lib fit_fps 40 144)" = 36 ]
  [ "$(lib fit_fps 30 60)" = 30 ]
  [ "$(lib fit_fps 30 120)" = 30 ]
  [ "$(lib fit_fps 40 0)" = 40 ]
  [ "$(lib fit_fps 40 50)" = 30 ]
  [ "$(AZUR_DISPLAY_HZ=60 lib display_hz)" = 60 ]
  [ "$(AZUR_DISPLAY_HZ=abc lib display_hz)" = 0 ]
  [ "$(AZUR_DISPLAY_HZ=5 lib display_hz)" = 0 ]
}

@test "recommend: 고성능 코어 4개 이하 맥은 60Hz 화면이면 30, 120Hz 화면이면 40으로 고정해요" {
  AZUR_DISPLAY_HZ=60 run recommend_as "Mac mini" "Apple M2" 4
  [[ "$output" == *"fps=30"* ]] || false
  [[ "$output" == *"60Hz"* ]] || false
  AZUR_DISPLAY_HZ=120 run recommend_as "MacBook Pro" "Apple M3" 4
  [[ "$output" == *"fps=40"* ]] || false
  AZUR_DISPLAY_HZ=60 run recommend_as "MacBook Air" "Apple M2" 4
  [[ "$output" == *"fps=30"* ]] || false
}

@test "저사양 엔진: 화면 주사율보다 많이 그리지 않아요 (직접 정한 값과 기본 엔진은 그대로)" {
  env_wine
  export AZUR_DISPLAY_HZ=60
  "$AZ" set battery_fps 0
  run launch_env
  [[ "$output" == *"DXMT_CONFIG="$'\n'* ]] || false          # 기본 엔진: 상한 없음
  echo "lite $(lib eval 'echo "$ENGINE_LITE_REV"')" > "$AZUR_HOME/wine/.azur-engine"
  run launch_env
  [[ "$output" == *"DXMT_CONFIG=d3d11.preferredMaxFrameRate=60;"* ]] || false
  AZUR_DISPLAY_HZ=120 run launch_env
  [[ "$output" == *"DXMT_CONFIG=d3d11.preferredMaxFrameRate=120;"* ]] || false
  AZUR_DISPLAY_HZ=0 run launch_env
  [[ "$output" == *"DXMT_CONFIG="$'\n'* ]] || false          # 주사율을 모르면 상한 없음
  "$AZ" set custom_fps 1; "$AZ" set fps 30
  run launch_env
  [[ "$output" == *"DXMT_CONFIG=d3d11.preferredMaxFrameRate=30;"* ]] || false
}

@test "저사양 엔진: 컨트롤러 보고서를 화면 주사율만큼만 넘겨요 (최소 60, 직접 정한 값과 기본 엔진은 그대로)" {
  env_wine
  unset WINE_AZUR_HID_MAX_HZ
  export AZUR_DISPLAY_HZ=120
  run launch_env
  [[ "$output" != *"WINE_AZUR_HID_MAX_HZ="* ]] || false     # 기본 엔진: 넘기지 않아요
  echo "lite $(lib eval 'echo "$ENGINE_LITE_REV"')" > "$AZUR_HOME/wine/.azur-engine"
  run launch_env
  [[ "$output" == *"WINE_AZUR_HID_MAX_HZ=120"* ]] || false
  AZUR_DISPLAY_HZ=60 run launch_env
  [[ "$output" == *"WINE_AZUR_HID_MAX_HZ=60"* ]] || false
  AZUR_DISPLAY_HZ=0 run launch_env
  [[ "$output" == *"WINE_AZUR_HID_MAX_HZ=60"* ]] || false    # 주사율을 모르면 60
  AZUR_DISPLAY_HZ=48 run launch_env
  [[ "$output" == *"WINE_AZUR_HID_MAX_HZ=60"* ]] || false
  WINE_AZUR_HID_MAX_HZ=250 run launch_env
  [[ "$output" == *"WINE_AZUR_HID_MAX_HZ=250"* ]] || false
}

@test "저사양 엔진: 업로드 나눠 보내기는 굳어서 꺼 둔 기록이 있거나 안전하게 켤 때만 0을 넘겨요 (직접 정한 값이 이겨요)" {
  env_wine
  unset DXMT_STAGING_CAP_MB
  echo "lite $(lib eval 'echo "$ENGINE_LITE_REV"')" > "$AZUR_HOME/wine/.azur-engine"
  run launch_env
  [[ "$output" != *"DXMT_STAGING_CAP_MB="* ]] || false      # 평소: 엔진의 기본값 파일(16)에 맡겨요
  echo "2026-12-05 00:00:00 hang-x.txt" > "$AZUR_HOME/.staging-cap-auto-off"
  run launch_env
  [[ "$output" == *"DXMT_STAGING_CAP_MB=0"* ]] || false
  DXMT_STAGING_CAP_MB=64 run launch_env
  [[ "$output" == *"DXMT_STAGING_CAP_MB=64"* ]] || false
  [ "$(lib staging_cap_state)" = auto-off ]
  rm -f "$AZUR_HOME/.staging-cap-auto-off"
  [ "$(lib staging_cap_state)" = engine ]
  AZUR_SAFE=1 run launch_env
  [[ "$output" == *"DXMT_STAGING_CAP_MB=0"* ]] || false
}

@test "저사양 엔진: 안 보일 때 프레임 낮추기는 굳어서 꺼 둔 기록이 있거나 안전하게 켤 때만 0을 넘기고, 박동 파일 자리는 늘 넘겨요" {
  env_wine
  unset DXMT_HIDDEN_FPS DXMT_HIDDEN_BEAT
  echo "lite $(lib eval 'echo "$ENGINE_LITE_REV"')" > "$AZUR_HOME/wine/.azur-engine"
  run launch_env
  [[ "$output" != *"DXMT_HIDDEN_FPS="* ]] || false      # 평소: 엔진의 기본값 파일(15)에 맡겨요
  grep -qx "DXMT_HIDDEN_BEAT=$AZUR_HOME/.hidden-fps-beat" <<< "$output"   # 빈칸이 든 경로도 그대로
  echo "2026-12-05 00:00:00 hang-x.txt" > "$AZUR_HOME/.hidden-fps-auto-off"
  run launch_env
  grep -qx "DXMT_HIDDEN_FPS=0" <<< "$output"
  DXMT_HIDDEN_FPS=30 run launch_env
  grep -qx "DXMT_HIDDEN_FPS=30" <<< "$output"
  [ "$(lib hidden_fps_state)" = auto-off ]
  rm -f "$AZUR_HOME/.hidden-fps-auto-off"
  [ "$(lib hidden_fps_state)" = engine ]
  AZUR_SAFE=1 run launch_env
  grep -qx "DXMT_HIDDEN_FPS=0" <<< "$output"
}

@test "저사양 엔진: 빠진 초기화 다시 하기는 굳어서 꺼 둔 기록이 있거나 안전하게 켤 때만 0을 넘겨요 (직접 정한 값이 이겨요)" {
  env_wine
  unset DXMT_INIT_GUARD
  echo "lite $(lib eval 'echo "$ENGINE_LITE_REV"')" > "$AZUR_HOME/wine/.azur-engine"
  run launch_env
  [[ "$output" != *"DXMT_INIT_GUARD="* ]] || false      # 평소: 엔진의 기본값 파일(1)에 맡겨요
  echo "2026-12-07 00:00:00 hang-x.txt" > "$AZUR_HOME/.init-guard-auto-off"
  run launch_env
  grep -qx "DXMT_INIT_GUARD=0" <<< "$output"
  DXMT_INIT_GUARD=1 run launch_env
  grep -qx "DXMT_INIT_GUARD=1" <<< "$output"
  [ "$(lib init_guard_state)" = auto-off ]
  rm -f "$AZUR_HOME/.init-guard-auto-off"
  [ "$(lib init_guard_state)" = engine ]
  DXMT_INIT_GUARD=0 run lib init_guard_state
  [ "$output" = 0 ]
  AZUR_SAFE=1 run launch_env
  grep -qx "DXMT_INIT_GUARD=0" <<< "$output"
}

@test "scrub-home.py: 직접 빌드한 파일의 홈 폴더 경로를 같은 길이로 바꾸고, 이름이 다른 데 남으면 1로 끝나요" {
  local tool="$BATS_TEST_DIRNAME/../runtime/scrub-home.py"
  printf 'abc\0/Users/somebody1/azur-runtime-build/llvm/x.cpp\0mid "/Users/somebody1"\0end' > "$TMP/lib.bin"
  cp "$TMP/lib.bin" "$TMP/orig.bin"
  run env AZUR_SCRUB_HOME=/Users/somebody1 python3 -I "$tool" "$TMP/lib.bin"
  [ "$status" -eq 0 ]
  [[ "$output" == *": 2 home paths replaced, 0 other mentions"* ]] || false
  [ "$(wc -c < "$TMP/lib.bin")" = "$(wc -c < "$TMP/orig.bin")" ]
  grep -a -q '/Users/azurbuild/azur-runtime-build/llvm/x.cpp' "$TMP/lib.bin"
  run grep -a -q somebody1 "$TMP/lib.bin"
  [ "$status" -ne 0 ]
  # 바뀐 것은 이름 두 군데뿐이에요 (somebody1 → azurbuild: 아홉 글자 가운데 여덟 글자가 달라요)
  [ "$(cmp -l "$TMP/orig.bin" "$TMP/lib.bin" | wc -l | tr -d ' ')" = 16 ]
  # 다시 돌려도 그대로예요
  cp "$TMP/lib.bin" "$TMP/once.bin"
  run env AZUR_SCRUB_HOME=/Users/somebody1 python3 -I "$tool" "$TMP/lib.bin"
  [ "$status" -eq 0 ]
  cmp "$TMP/once.bin" "$TMP/lib.bin"
  # 홈 폴더 경로가 아닌 곳에 이름이 있으면 그 파일은 그대로 두고 1로 끝나요 (다른 계정의 폴더 somebody12 도 안 건드려요)
  printf 'built by somebody1\0/Users/somebody12/keep\0' > "$TMP/other.bin"
  cp "$TMP/other.bin" "$TMP/other-orig.bin"
  run env AZUR_SCRUB_HOME=/Users/somebody1 python3 -I "$tool" "$TMP/other.bin"
  [ "$status" -eq 1 ]
  cmp "$TMP/other-orig.bin" "$TMP/other.bin"
}

@test "scrub-home.py: 임시 폴더 이름에 든 홈 폴더 경로(/를 -로 적은 것)도 바꾸고, 폴더를 주면 그 안의 파일을 모두 봐요" {
  local tool="$BATS_TEST_DIRNAME/../runtime/scrub-home.py" d="$TMP/rt"
  mkdir -p "$d/lib/sub"
  printf 'MZ\0/private/tmp/tool-501/-Users-somebody1-Library-Application-Support-Tool/s1/scratchpad/wine-src/dlls/a.c\0[/private/tmp/tool-501/-Users-somebody1-Library/x.h\0/Users/somebody1/b.o\0' > "$d/lib/sub/mod.dll"
  printf 'no paths here\n' > "$d/lib/plain.txt"
  cp -R "$d" "$TMP/rt-orig"
  touch -t 202501020304.05 "$d/lib/sub/mod.dll"
  run env AZUR_SCRUB_HOME=/Users/somebody1 python3 -I "$tool" "$d"
  [ "$status" -eq 0 ]
  [[ "$output" == *"2 files, 1 changed, 3 home paths replaced, 0 signed again, 0 need a look"* ]] || false
  grep -a -q '/private/tmp/tool-501/-Users-azurbuild-Library-Application-Support-Tool/s1/scratchpad/wine-src/dlls/a.c' "$d/lib/sub/mod.dll"
  run grep -r -a -q somebody1 "$d"
  [ "$status" -ne 0 ]
  # 길이와 다른 바이트는 그대로예요 (세 군데 × 여덟 글자). 파일 시각도 그대로라서 다시 묶어도 바뀐 파일만 달라져요
  [ "$(cmp -l "$TMP/rt-orig/lib/sub/mod.dll" "$d/lib/sub/mod.dll" | wc -l | tr -d ' ')" = 24 ]
  [ "$(stat -f %Sm -t %Y%m%d%H%M.%S "$d/lib/sub/mod.dll")" = 202501020304.05 ]
  cmp "$TMP/rt-orig/lib/plain.txt" "$d/lib/plain.txt"
  # 다른 계정의 폴더(somebody12)나 이름 한가운데에 든 것은 그 모양이 아니라서 바꾸지 않고, 남았다고 알리며 1로 끝나요.
  # 링크가 가리키는 곳과 파일 이름에 든 것도 알려요 (바꾸지는 않아요).
  printf -- '-Users-somebody12-Library\0x-Users-somebody1-Library\0' > "$d/lib/other.bin"
  cp "$d/lib/other.bin" "$TMP/other-orig.bin"
  ln -s /Users/somebody1/elsewhere "$d/lib/link"
  : > "$d/lib/notes-somebody1.txt"
  run env AZUR_SCRUB_HOME=/Users/somebody1 python3 -I "$tool" "$d"
  [ "$status" -eq 1 ]
  [[ "$output" == *"other.bin: 0 home paths replaced, 2 other mentions"* ]] || false
  [[ "$output" == *"link: the folder name is in the link's target"* ]] || false
  [[ "$output" == *"notes-somebody1.txt: the folder name is in this name"* ]] || false
  [[ "$output" == *"4 files, 0 changed, 0 home paths replaced, 0 signed again, 3 need a look"* ]] || false
  cmp "$TMP/other-orig.bin" "$d/lib/other.bin"
}

@test "scrub-home.py --sign: 바뀐 파일의 코드 서명을 다시 만들어요 (서명이 없던 파일은 그대로 둬요)" {
  command -v clang >/dev/null && command -v codesign >/dev/null || skip "clang이나 codesign이 없어요"
  local tool="$BATS_TEST_DIRNAME/../runtime/scrub-home.py" d="$TMP/libs"
  mkdir -p "$d"
  printf 'const char *where(void) { return "/Users/somebody1/azur-runtime-build/x.c"; }\n' > "$TMP/lib.c"
  # x86_64로 링크하면 서명이 붙지 않아요 (런타임의 Wine 모듈과 같아요). 서명은 따로 붙여요 (런타임의 lib/*.dylib과 같아요).
  clang -arch x86_64 -dynamiclib -o "$d/unsigned.dylib" "$TMP/lib.c" 2>/dev/null || skip "x86_64 라이브러리를 만들 수 없어요"
  cp "$d/unsigned.dylib" "$d/signed.dylib"
  codesign --force --sign - "$d/signed.dylib"
  cp "$d/signed.dylib" "$TMP/left.dylib"
  # --sign 없이: 경로는 바꾸지만 서명은 안 맞는 채로 두고, 다시 서명하라고 알려요
  run env AZUR_SCRUB_HOME=/Users/somebody1 python3 -I "$tool" "$TMP/left.dylib"
  [ "$status" -eq 0 ]
  [[ "$output" == *": 1 home paths replaced, 0 other mentions of the folder name left, its code signature has to be made again"* ]] || false
  run codesign -v "$TMP/left.dylib"
  [ "$status" -ne 0 ]
  # --sign: 서명이 있던 파일만 다시 서명해요
  run env AZUR_SCRUB_HOME=/Users/somebody1 python3 -I "$tool" --sign "$d"
  [ "$status" -eq 0 ]
  [[ "$output" == *"2 files, 2 changed, 2 home paths replaced, 1 signed again, 0 need a look"* ]] || false
  codesign -v "$d/signed.dylib"
  run codesign -d "$d/unsigned.dylib"
  [ "$status" -ne 0 ]
  run grep -a -q somebody1 "$d/signed.dylib" "$d/unsigned.dylib"
  [ "$status" -ne 0 ]
}

# 가짜 런타임 폴더를 build-runtime.sh의 작업 폴더에 만들어요: fake_built_runtime <WORK>
# 파일 하나에 빌드한 맥의 경로가 두 모양으로 들어 있고, 확장 속성에도 들어 있어요.
fake_built_runtime() {
  mkdir -p "$1/dist/wine/bin" "$1/dist/wine/lib/wine/x86_64-windows" "$1/dist/wine/share/wine"
  printf '#!/bin/sh\necho wine-fake\n' > "$1/dist/wine/bin/wine"
  chmod +x "$1/dist/wine/bin/wine"
  printf 'MZ\0/Users/somebody1/azur-runtime-build/wine-src/dlls/a.c\0/private/tmp/t/-Users-somebody1-Library-X/s/a.h\0' \
    > "$1/dist/wine/lib/wine/x86_64-windows/a.dll"
  printf 'same in every package\n' > "$1/dist/wine/share/wine/wine.inf"
  xattr -w com.example.built-in /Users/somebody1/azur-runtime-build "$1/dist/wine/bin/wine"
}
# 압축 안의 머리말을 한 줄로: 소유자·그룹 이름 목록, "._" 파일 수, 확장 속성이 든 머리말 수
tar_headers() {
  python3 -I -c 'import sys, tarfile
ms = tarfile.open(sys.argv[1]).getmembers()
print(sorted({(m.uname, m.gname) for m in ms}), sum(m.name.split("/")[-1].startswith("._") for m in ms),
      sum(1 for m in ms for k in m.pax_headers if "xattr" in k))' "$1"
}

@test "build-runtime.sh package: 꾸러미에 빌드한 맥의 경로, 소유자 이름, macOS 메타데이터가 들어가지 않아요" {
  local script="$BATS_TEST_DIRNAME/../runtime/build-runtime.sh" w="$TMP/work"
  local tgz="$w/out/azur-runtime-cx26.3.0-dxmt0.80-p99.tar.xz"
  [[ "$w" != *" "* ]] || skip "임시 폴더 경로에 공백이 있어요"
  fake_built_runtime "$w"
  run env AZUR_SCRUB_HOME=/Users/somebody1 WORK="$w" PATCH_REV=p99 VARIANT= KEEP_BUILD_PATHS= bash "$script" package
  [ "$status" -eq 0 ]
  [[ "$output" == *"4 files, 1 changed, 2 home paths replaced"* ]] || false
  # 압축을 푼 바이트 어디에도 그 이름이 없어요: 파일 내용, tar 머리말, 확장 속성
  [ "$(xz -dc "$tgz" | LC_ALL=C grep -a -c somebody1)" = 0 ]
  [ "$(tar_headers "$tgz")" = "[('', '')] 0 0" ]
  mkdir "$TMP/x" && tar -xJf "$tgz" -C "$TMP/x"
  grep -a -q '/Users/azurbuild/azur-runtime-build/wine-src/dlls/a.c' "$TMP/x/wine/lib/wine/x86_64-windows/a.dll"
  grep -a -q '/private/tmp/t/-Users-azurbuild-Library-X/s/a.h' "$TMP/x/wine/lib/wine/x86_64-windows/a.dll"
  [ -x "$TMP/x/wine/bin/wine" ]
  grep -q 'revision p99' "$TMP/x/wine/SOURCES.txt"
  # 무엇으로 빌드했는지: 소스 주소 옆에 고정한 sha256과 커밋이 적혀요
  grep -q 'sha256 ac99c8ca4b3848f3e81784135f023df266b61c2345726ea55a50b3e030dd6872' "$TMP/x/wine/SOURCES.txt"
  grep -q 'tree/v0.80 (commit 589adb780354b461645b29999cefaf533594ee99)' "$TMP/x/wine/SOURCES.txt"
  grep -q 'gmp: https://ftp.gnu.org/gnu/gmp/gmp-6.3.0.tar.xz (sha256 a3c2b80201b89e68616f4ad30bc66aee4927c3ce50e33929ca819d5c43538898)' "$TMP/x/wine/SOURCES.txt"
  (cd "$w/out" && shasum -a 256 -c "$(basename "$tgz").sha256")
  # 이름이 다른 모양으로 남으면 묶지 않아요. 전에 묶은 압축도 남겨 두지 않아요 (그걸 결과로 잘못 알지 않게).
  printf 'built by somebody1\n' > "$w/dist/wine/share/wine/note.txt"
  run env AZUR_SCRUB_HOME=/Users/somebody1 WORK="$w" PATCH_REV=p99 VARIANT= KEEP_BUILD_PATHS= bash "$script" package
  [ "$status" -ne 0 ]
  [[ "$output" == *"note.txt: 0 home paths replaced, 1 other mentions"* ]] || false
  [[ "$output" == *"nothing packed"* ]] || false
  [ ! -e "$tgz" ] && [ ! -e "$tgz.sha256" ]
  # KEEP_BUILD_PATHS=1 (GitHub의 러너): 파일은 빌드한 그대로 묶어요. 소유자 이름과 메타데이터는 이때도 안 들어가요.
  run env AZUR_SCRUB_HOME=/Users/somebody1 WORK="$w" PATCH_REV=p99 VARIANT= KEEP_BUILD_PATHS=1 bash "$script" package
  [ "$status" -eq 0 ]
  [ "$(tar_headers "$tgz")" = "[('', '')] 0 0" ]
  [ "$(xz -dc "$tgz" | LC_ALL=C grep -a -c 'built by somebody1')" = 1 ]
}

@test "build-runtime.sh repack-clean: 예전에 묶은 런타임을 파일은 그대로 두고 경로와 소유자 이름만 빼서 다시 묶어요" {
  local script="$BATS_TEST_DIRNAME/../runtime/build-runtime.sh" w="$TMP/work" old="$TMP/old"
  local tgz="$w/out/azur-runtime-cx26.3.0-dxmt0.80-p98.tar.xz"
  [[ "$w" != *" "* ]] || skip "임시 폴더 경로에 공백이 있어요"
  fake_built_runtime "$old"
  printf 'old sources\n' > "$old/dist/wine/SOURCES.txt"
  tar -cJf "$TMP/old.tar.xz" -C "$old/dist" wine   # 예전 방식: 소유자 이름과 "._" 파일이 들어가요
  [ "$(tar_headers "$TMP/old.tar.xz")" != "[('', '')] 0 0" ]
  mkdir -p "$w"
  run env AZUR_SCRUB_HOME=/Users/somebody1 WORK="$w" PATCH_REV=p98 VARIANT= KEEP_BUILD_PATHS= bash "$script" repack-clean "$TMP/old.tar.xz"
  [ "$status" -eq 0 ]
  [ "$(xz -dc "$tgz" | LC_ALL=C grep -a -c somebody1)" = 0 ]
  [ "$(tar_headers "$tgz")" = "[('', '')] 0 0" ]
  mkdir "$TMP/x" && tar -xJf "$tgz" -C "$TMP/x"
  # 파일 목록이 같고, 경로가 없던 파일은 바이트까지 같아요. 바뀐 파일은 이름 글자만 달라요 (두 군데 × 여덟 글자)
  [ "$(cd "$TMP/x" && find wine | sort)" = "$(cd "$old/dist" && find wine | sort)" ]
  cmp "$old/dist/wine/bin/wine" "$TMP/x/wine/bin/wine"
  cmp "$old/dist/wine/share/wine/wine.inf" "$TMP/x/wine/share/wine/wine.inf"
  [ "$(cmp -l "$old/dist/wine/lib/wine/x86_64-windows/a.dll" "$TMP/x/wine/lib/wine/x86_64-windows/a.dll" | wc -l | tr -d ' ')" = 16 ]
  grep -q 'revision p98' "$TMP/x/wine/SOURCES.txt"
  run env WORK="$w" bash "$script" repack-clean
  [ "$status" -ne 0 ]
  [[ "$output" == *"usage: repack-clean"* ]] || false
}

@test "build-runtime.sh overlay: 엔진 꾸러미에 바꿔 넣는 파일도 빌드한 맥의 경로를 빼고 묶어요" {
  local script="$BATS_TEST_DIRNAME/../runtime/build-runtime.sh" w="$TMP/work"
  local tgz="$w/out/azur-engine-overlay-p97-test.tar.xz" so="dxmt/x86_64-unix/winemetal.so"
  [[ "$w" != *" "* ]] || skip "임시 폴더 경로에 공백이 있어요"
  fake_built_runtime "$TMP/b"   # 기본 런타임: 꾸러미에 넣지 않는 파일(a.dll)에는 경로가 그대로 있어요
  mkdir -p "$TMP/b/dist/wine/lib/wine/x86_64-unix" "$w/dxmt-install/x86_64-unix"
  echo metal > "$TMP/b/dist/wine/lib/wine/x86_64-unix/winemetal.so"
  tar -cJf "$TMP/base.tar.xz" -C "$TMP/b/dist" wine
  printf 'metal\0/Users/somebody1/azur-runtime-build/dxmt/llvm/x.cpp\0' > "$w/dxmt-install/x86_64-unix/winemetal.so"
  run env AZUR_SCRUB_HOME=/Users/somebody1 WORK="$w" PATCH_REV=p97 VARIANT=test KEEP_BUILD_PATHS= bash "$script" overlay "$TMP/base.tar.xz" "$so"
  [ "$status" -eq 0 ]
  [[ "$output" == *"winemetal.so: 1 home paths replaced, 0 other mentions"* ]] || false
  [ "$(xz -dc "$tgz" | LC_ALL=C grep -a -c somebody1)" = 0 ]
  [ "$(tar_headers "$tgz")" = "[('', '')] 0 0" ]
  [ "$(tar -tJf "$tgz" | LC_ALL=C sort | tr '\n' ' ')" = "wine/SOURCES.txt wine/lib/wine/x86_64-unix/winemetal.so wine/share/wine/azur-engine.env " ]
  mkdir "$TMP/x" && tar -xJf "$tgz" -C "$TMP/x"
  grep -a -q '/Users/azurbuild/azur-runtime-build/dxmt/llvm/x.cpp' "$TMP/x/wine/lib/wine/x86_64-unix/winemetal.so"
  (cd "$w/out" && shasum -a 256 -c "$(basename "$tgz").sha256")
  # 빌드해 둔 파일(dxmt-install)은 그대로예요. 바꾸는 것은 꾸러미에 넣을 사본이에요
  grep -a -q '/Users/somebody1/azur-runtime-build/dxmt/llvm/x.cpp' "$w/dxmt-install/x86_64-unix/winemetal.so"
  # 이름이 다른 모양으로 남으면 묶지 않고, 전에 묶은 꾸러미도 남겨 두지 않아요
  printf 'metal\0built by somebody1\0' > "$w/dxmt-install/x86_64-unix/winemetal.so"
  run env AZUR_SCRUB_HOME=/Users/somebody1 WORK="$w" PATCH_REV=p97 VARIANT=test KEEP_BUILD_PATHS= bash "$script" overlay "$TMP/base.tar.xz" "$so"
  [ "$status" -ne 0 ]
  [[ "$output" == *"nothing packed"* ]] || false
  [ ! -e "$tgz" ] && [ ! -e "$tgz.sha256" ]
  # 바꿔 넣는 파일이 없는 꾸러미(기본값 파일과 SOURCES.txt만)도 소유자 이름 없이 묶어요
  run env AZUR_SCRUB_HOME=/Users/somebody1 WORK="$w" PATCH_REV=p97 VARIANT=test KEEP_BUILD_PATHS= bash "$script" overlay "$TMP/base.tar.xz"
  [ "$status" -eq 0 ]
  [ "$(tar -tJf "$tgz" | LC_ALL=C sort | tr '\n' ' ')" = "wine/SOURCES.txt wine/share/wine/azur-engine.env " ]
  [ "$(tar_headers "$tgz")" = "[('', '')] 0 0" ]
}

@test "감시는 백그라운드 우선순위로 내려가고(효율 코어), Wine을 띄울 때는 되돌려요" {
  command -v taskpolicy >/dev/null || skip "taskpolicy가 없어요"
  run lib eval 'ps -o pri= -p $$ | tr -d " "; bg_self; ps -o pri= -p $$ | tr -d " "; sh -c "ps -o pri= -p \$\$" | tr -d " "; ( fg_self; sh -c "ps -o pri= -p \$\$" | tr -d " " ); ps -o pri= -p $$ | tr -d " "'
  [ "$status" -eq 0 ]
  local before="${lines[0]}"
  [ "$before" -gt 4 ] || skip "테스트가 이미 백그라운드 우선순위에서 돌고 있어요 (pri=$before)"
  [ "${lines[1]}" = 4 ]           # 내린 뒤
  [ "${lines[2]}" = 4 ]           # 자식도 같이
  [ "${lines[3]}" -gt 4 ]         # fg_self 한 하위 셸의 자식은 보통 우선순위
  [ "${lines[4]}" = 4 ]           # 감시 자신은 그대로 낮게
}


@test "다른 Wine에서 뜬 같은 게임은 우리 게임으로 보지 않아요" {
  # pgrep이 이 런처의 Wine이 아닌 프로세스(여기서는 테스트 셸)를 찾아 줘도 걸러내요
  mkdir -p "$TMP/bin"
  printf '#!/bin/sh\necho %s\n' "$$" > "$TMP/bin/pgrep"; chmod +x "$TMP/bin/pgrep"
  PATH="$TMP/bin:$PATH"
  run lib our_pgrep 'C:\\Nexon\\AzurPromilia\\AzurPromilia.exe'
  [ "$status" -ne 0 ]
  [ -z "$output" ]
  run "$AZ" live
  [[ "$output" == *"plug=no game=no"* ]] || false
  run "$AZ" download-status
  [[ "$output" != *"state=playing"* ]] || false
}

@test "플레이 시간: 판을 열고 닫아 적고, 전체·오늘·판 수를 알려줘요" {
  no_pgrep
  now="$(date +%s)"
  # 끝난 판 둘 (열흘 전 1시간, 방금 10분) + 감시가 죽어서 남은 판 하나 (5분 뒤까지 봄)
  printf '%s %s\n' "$((now - 864000))" "$((now - 860400))" > "$AZUR_HOME/playtime.log"
  run lib play_seen "$((now - 600))"
  [ -f "$AZUR_HOME/.play-open" ]
  run lib play_close "$now"
  [ ! -f "$AZUR_HOME/.play-open" ]
  [ "$(wc -l < "$AZUR_HOME/playtime.log" | tr -d ' ')" = 2 ]
  run "$AZ" playtime
  [ "$status" -eq 0 ]      # 앱은 실패로 끝난 명령의 출력을 버려요 (0.6.0.0에서 열린 판이 없으면 1로 끝나 화면에 안 나왔어요)
  [[ "$output" == *"total=4200 "* ]] || false
  [[ "$output" == *"sessions=2 "* ]] || false
  [[ "$output" == *"last=$now"* ]] || false
  week="$(echo "$output" | tr ' ' '\n' | sed -n 's/^week=//p')"
  [ "$week" = 600 ]
  # 끈 시각이 켠 시각보다 앞이면 적지 않아요
  run lib play_seen "$now"
  run lib play_close "$((now - 5))"
  [ "$(wc -l < "$AZUR_HOME/playtime.log" | tr -d ' ')" = 2 ]
}

@test "업스케일: 켜면 MetalFX 배수를 DXMT에 넘기고 Retina 모드는 꺼요 (끄면 아무것도 안 넘겨요)" {
  env_wine
  export AZUR_DISPLAY_HZ=0
  "$AZ" set battery_fps 0
  run launch_env
  [[ "$output" != *"DXMT_METALFX_SPATIAL_SWAPCHAIN"* ]] || false
  [[ "$output" != *"metalSpatialUpscaleFactor"* ]] || false
  "$AZ" set upscale 2
  run launch_env
  [[ "$output" == *"DXMT_METALFX_SPATIAL_SWAPCHAIN=1"* ]] || false
  [[ "$output" == *"DXMT_CONFIG=d3d11.metalSpatialUpscaleFactor=2;"* ]] || false
  # 주사율 상한과 함께 써도 둘 다 넘겨요
  "$AZ" set custom_fps 1; "$AZ" set fps 60; "$AZ" set upscale 1.5
  run launch_env
  [[ "$output" == *"DXMT_CONFIG=d3d11.preferredMaxFrameRate=60;d3d11.metalSpatialUpscaleFactor=1.5;"* ]] || false
  # Retina 모드: 업스케일을 켜면 설정이 1이어도 꺼서 넣어요 (apply_settings는 reg_sync의 출력을 버려서 stderr로 봐요)
  "$AZ" set retina 1
  run lib eval 'reg_sync() { printf "%s\n" "$@" >&2; }; apply_settings'
  [[ "$output" == *"RetinaMode|sz|n"* ]] || false
  "$AZ" set upscale 0
  run lib eval 'reg_sync() { printf "%s\n" "$@" >&2; }; apply_settings'
  [[ "$output" == *"RetinaMode|sz|y"* ]] || false
  run "$AZ" set upscale 3
  [ "$status" -ne 0 ]
  run "$AZ" set upscale 1.25
  [ "$status" -ne 0 ]
}

@test "업스케일: 주 화면이 1배면 켜 둬도 쓰지 않고 Retina 설정도 그대로 둬요 (2배 화면이나 모를 때는 설정대로)" {
  env_wine
  "$AZ" set battery_fps 0; "$AZ" set upscale 2; "$AZ" set retina 1
  # 4K 모니터를 원래 해상도로 쓰면 창이 이미 3840×2160이라 2배는 7680×4320이 돼요
  AZUR_DISPLAY_SCALE=1 run launch_env
  [[ "$output" != *"DXMT_METALFX_SPATIAL_SWAPCHAIN"* ]] || false
  [[ "$output" != *"metalSpatialUpscaleFactor"* ]] || false
  AZUR_DISPLAY_SCALE=1 run lib eval 'reg_sync() { printf "%s\n" "$@" >&2; }; apply_settings'
  [[ "$output" == *"RetinaMode|sz|y"* ]] || false
  AZUR_DISPLAY_SCALE=2 run launch_env
  [[ "$output" == *"DXMT_CONFIG=d3d11.metalSpatialUpscaleFactor=2;"* ]] || false
  AZUR_DISPLAY_SCALE=2 run lib eval 'reg_sync() { printf "%s\n" "$@" >&2; }; apply_settings'
  [[ "$output" == *"RetinaMode|sz|n"* ]] || false
  [ "$(AZUR_DISPLAY_SCALE=1 lib upscale_factor)" = 0 ]
  [ "$(AZUR_DISPLAY_SCALE=2 lib upscale_factor)" = 2 ]
  [ "$(AZUR_DISPLAY_SCALE=0 lib upscale_factor)" = 2 ]
  [ "$(AZUR_DISPLAY_SCALE=abc lib display_scale)" = 0 ]
  [ "$(AZUR_DISPLAY_SCALE=2 lib display_scale)" = 2 ]
  "$AZ" set upscale 0
  [ "$(AZUR_DISPLAY_SCALE=2 lib upscale_factor)" = 0 ]
}

@test "지난 실행 찌꺼기: 넥슨 플러그가 돌던 wineserver만 남았으면 켜기 전에 정리하고, 다른 wineserver는 건드리지 않아요" {
  fake_wine
  # wineserver가 떠 있는 것처럼 보이게 해요 (복사한 시스템 실행 파일은 macOS가 바로 꺼서 가짜 ps를 써요)
  mkdir -p "$TMP/bin"
  cat > "$TMP/bin/ps" <<'SH'
#!/bin/sh
case "$*" in
  "-axo pid=,comm=") echo " 4242 $AZUR_HOME/wine/bin/wineserver" ;;
  "-axo command=") echo "$AZUR_HOME/wine/bin/wineserver" ;;
  *) exec /bin/ps "$@" ;;
esac
SH
  chmod +x "$TMP/bin/ps"
  PATH="$TMP/bin:$PATH"
  [ "$(lib wineserver_pid)" = 4242 ]
  [ "$("$AZ" running)" = yes ]
  # plug_prepare는 cmd_stop의 출력을 버려서, 불렸는지는 파일로 봐요
  local prep='cmd_stop() { : > "$AZUR_HOME/stopped"; }; plug_prepare'
  # 넥슨 플러그가 돈 적이 없는 wineserver (설치 프로그램, winecfg): 찌꺼기로 보지 않아요
  run lib plug_session_leftover
  [ "$status" -ne 0 ]
  echo 1 > "$AZUR_HOME/.plug-server"
  run lib plug_session_leftover
  [ "$status" -ne 0 ]
  run lib eval "$prep"
  [ ! -e "$AZUR_HOME/stopped" ]
  # 게임 감시가 적어 둔 wineserver인데 넥슨 플러그도 게임도 NGM도 없어요: 찌꺼기라서 켜기 전에 꺼요
  echo 4242 > "$AZUR_HOME/.plug-server"
  run lib plug_session_leftover
  [ "$status" -eq 0 ]
  run lib eval "$prep"
  [ -e "$AZUR_HOME/stopped" ]
  # 종료하면 표시도 지워요
  run "$AZ" stop
  [ "$status" -eq 0 ]
  [ ! -e "$AZUR_HOME/.plug-server" ]
}

@test "engine dxmt: 직접 넣어 둔 꾸러미(engine-packages)가 맞으면 받지 않고 그걸 깔고, default로 원래대로 돌아와요" {
  fake_engine_home
  local w="$AZUR_HOME/wine" so="lib/wine/x86_64-unix/winemetal.so" rev pkg
  rev="$(lib eval 'echo "$ENGINE_DXMT_REV"')"; pkg="azur-engine-overlay-$rev.tar.xz"
  cp "$w/.azur-manifest" "$TMP/manifest.before"
  # 꾸러미가 어디에도 없으면 받을 크기를 알려 주고, 받는 곳이 없으니 바꾸지 못하고 기본 그대로예요
  run az_fake cmd_engine_plan dxmt
  [[ "$output" == "download=$(lib eval 'echo "$ENGINE_DXMT_BYTES"') "* ]] || false
  run az_fake cmd_engine dxmt
  [ "$status" -ne 0 ]
  [ "$(cat "$w/$so")" = "metal" ]
  [ "$("$AZ" get engine)" = "default" ]
  # 꾸러미를 cache가 아니라 engine-packages에 둬요
  fake_overlay dxmt "dxmt-dev-metal"
  mkdir -p "$AZUR_HOME/engine-packages"
  mv "$AZUR_HOME/cache/$pkg" "$AZUR_HOME/engine-packages/$pkg"
  # 체크섬이 다른 파일은 쓰지 않아요 (진짜 체크섬과 견주면 가짜 꾸러미는 안 맞아요)
  run lib cmd_engine_plan dxmt
  [[ "$output" == "download=$(lib eval 'echo "$ENGINE_DXMT_BYTES"') "* ]] || false
  run az_fake cmd_engine_plan dxmt
  [[ "$output" == "download=0 "* ]] || false
  run az_fake cmd_engine dxmt
  [ "$status" -eq 0 ]
  [[ "$output" == *"DXMT 개발판"* ]] || false
  [ "$(cat "$w/$so")" = "dxmt-dev-metal" ]
  [ "$(head -1 "$w/.azur-engine")" = "dxmt $rev" ]
  [ -f "$AZUR_HOME/engine-packages/$pkg" ]      # 넣어 둔 것은 그대로 둬요
  run az_fake cmd_engine
  [[ "$output" == "want=dxmt installed=dxmt "* ]] || false
  [[ "$output" == *"engines=lite,test,dxmt"* ]] || false
  run "$AZ" verify-runtime
  [ "${lines[${#lines[@]}-1]}" = "result=ok" ]
  run az_fake cmd_engine default
  [ "$status" -eq 0 ]
  [ "$(cat "$w/$so")" = "metal" ]
  cmp "$w/.azur-manifest" "$TMP/manifest.before"
}

# 가짜 D3DMetal 꾸러미: GPTK처럼 유닉스 쪽 라이브러리가 external 안의 파일을 가리키는 링크예요
fake_d3dmetal() { # [링크 대상]
  local st="$TMP/gptk/wine/lib" pkg="$AZUR_HOME/engine-packages/azur-engine-overlay-d3dmetal-9.9.tar.xz"
  mkdir -p "$st/external" "$st/wine/x86_64-unix" "$st/wine/x86_64-windows" "$AZUR_HOME/engine-packages"
  echo shared > "$st/external/libd3dshared.dylib"
  echo d3dm-pe > "$st/wine/x86_64-windows/d3d11.dll"
  ln -sf "${1:-../../external/libd3dshared.dylib}" "$st/wine/x86_64-unix/d3d11.so"
  tar -cJf "$pkg" -C "$TMP/gptk" wine
  printf 'rev=d3dmetal-9.9\nsha256=%s\nbytes=%s\n' "$(shasum -a 256 "$pkg" | awk '{print $1}')" "$(stat -f %z "$pkg")" > "$AZUR_HOME/engine-packages/d3dmetal.info"
}

@test "engine d3dmetal: 가져온 꾸러미가 있을 때만 고를 수 있고, 링크째로 깔았다가 default로 원래대로 돌아와요" {
  fake_engine_home
  local w="$AZUR_HOME/wine"
  cp "$w/.azur-manifest" "$TMP/manifest.before"
  ( cd "$w" && find . ! -name '.azur-engine' | sort ) > "$TMP/files.before"
  [ "$(lib engine_available)" = "lite test dxmt" ]
  run az_fake cmd_engine d3dmetal
  [ "$status" -ne 0 ]
  fake_d3dmetal
  [ "$(lib engine_available)" = "lite test dxmt d3dmetal" ]
  run az_fake cmd_engine_plan d3dmetal
  [[ "$output" == "download=0 "* ]] || false
  run az_fake cmd_engine d3dmetal
  [ "$status" -eq 0 ]
  [[ "$output" == *"D3DMetal (d3dmetal-9.9)"* ]] || false
  [ -L "$w/lib/wine/x86_64-unix/d3d11.so" ]
  [ "$(cat "$w/lib/wine/x86_64-unix/d3d11.so")" = "shared" ]
  grep -q '^L lib/wine/x86_64-unix/d3d11.so$' "$w/.azur-engine"
  run "$AZ" verify-runtime
  [ "${lines[${#lines[@]}-1]}" = "result=ok" ]
  run az_fake cmd_engine default
  [ "$status" -eq 0 ]
  [ ! -e "$w/lib/external" ]
  [ ! -L "$w/lib/wine/x86_64-unix/d3d11.so" ]
  cmp "$w/.azur-manifest" "$TMP/manifest.before"
  ( cd "$w" && find . ! -name '.azur-engine' | sort ) | cmp - "$TMP/files.before"
}

@test "engine d3dmetal: 폴더 밖을 가리키는 링크가 든 꾸러미는 깔지 않고 기본 그대로예요" {
  fake_engine_home
  fake_d3dmetal "../../../../../outside"
  run az_fake cmd_engine d3dmetal
  [ "$status" -ne 0 ]
  [ ! -L "$AZUR_HOME/wine/lib/wine/x86_64-unix/d3d11.so" ]
  [ "$("$AZ" get engine)" = "default" ]
}

@test "gptk-import: Apple이 서명하지 않은 D3DMetal은 받지 않아요" {
  fake_engine_home
  local g="$TMP/fakegptk/redist/lib"
  mkdir -p "$g/external/D3DMetal.framework/Versions/A/Resources" "$g/wine/x86_64-windows" "$g/wine/x86_64-unix"
  echo x > "$g/external/D3DMetal.framework/Versions/A/D3DMetal"; echo x > "$g/external/libd3dshared.dylib"
  for f in d3d11 dxgi; do echo x > "$g/wine/x86_64-windows/$f.dll"; echo x > "$g/wine/x86_64-unix/$f.so"; done
  run "$AZ" gptk-import "$TMP/fakegptk"
  [ "$status" -ne 0 ]
  [[ "$output" == *"Apple이 서명한 D3DMetal이 아니에요"* ]] || false
  [ ! -e "$AZUR_HOME/engine-packages/d3dmetal.info" ]
  run "$AZ" gptk-import "$TMP/no-such"
  [ "$status" -ne 0 ]
}

# 가짜 gamepolicyctl: 정책을 파일에 적고, status는 진짜와 같은 문장으로 답해요
fake_gamepolicyctl() { # <처음 정책>
  export AZUR_GAMEPOLICYCTL="$TMP/gamepolicyctl"
  export GM_POLICY_FILE="$TMP/policy"
  echo "$1" > "$GM_POLICY_FILE"
  {
    echo '#!/bin/sh'
    echo 'if [ "$2" = set ]; then echo "$3" > "$GM_POLICY_FILE"; echo "$3" >> "$GM_POLICY_FILE-calls"; exit 0; fi'
    echo 'case "$(cat "$GM_POLICY_FILE")" in'
    echo '  on) echo "Game mode is on."; echo "Game mode enablement policy is currently disabled. Game mode is forced always on." ;;'
    echo '  off) echo "Game mode is off."; echo "Game mode enablement policy is currently disabled. Game mode is forced always off." ;;'
    echo '  *) echo "Game mode is off."; echo "Game mode enablement policy is currently automatic." ;;'
    echo 'esac'
  } > "$AZUR_GAMEPOLICYCTL"
  chmod +x "$AZUR_GAMEPOLICYCTL"
}

@test "게임 모드 강제: 자동일 때만 켜고, 우리가 켰을 때만 자동으로 되돌려요" {
  fake_gamepolicyctl auto
  run lib game_mode_policy; [ "$output" = auto ]
  # 설정이 꺼져 있으면 아무것도 안 해요
  lib game_mode_force_begin
  [ "$(cat "$TMP/policy")" = auto ]; [ ! -f "$TMP/policy-calls" ]
  "$AZ" set game_mode_force 1
  lib game_mode_force_begin
  [ "$(cat "$TMP/policy")" = on ]; [ -f "$AZUR_HOME/.game-mode-forced" ]
  run lib game_mode_policy; [ "$output" = on ]
  lib game_mode_force_end
  [ "$(cat "$TMP/policy")" = auto ]; [ ! -f "$AZUR_HOME/.game-mode-forced" ]
}

@test "게임 모드 강제: 사용자가 이미 켜 두거나 꺼 둔 정책은 건드리지 않아요" {
  fake_gamepolicyctl on
  "$AZ" set game_mode_force 1
  lib game_mode_force_begin; lib game_mode_force_end
  [ "$(cat "$TMP/policy")" = on ]; [ ! -f "$TMP/policy-calls" ]
  echo off > "$TMP/policy"
  run lib game_mode_policy; [ "$output" = off ]
  lib game_mode_force_begin; lib game_mode_force_end
  [ "$(cat "$TMP/policy")" = off ]; [ ! -f "$TMP/policy-calls" ]
}

@test "게임 모드 강제: 설정을 끄면 바로 되돌리고, 도구가 없으면 조용히 넘어가요" {
  fake_gamepolicyctl auto
  "$AZ" set game_mode_force 1
  lib game_mode_force_begin
  [ "$(cat "$TMP/policy")" = on ]
  "$AZ" set game_mode_force 0
  [ "$(cat "$TMP/policy")" = auto ]; [ ! -f "$AZUR_HOME/.game-mode-forced" ]
  run "$AZ" settings; [[ "$output" == *"game_mode_tool=1"* ]] || false
  export AZUR_GAMEPOLICYCTL="$TMP/no-gamepolicyctl"
  "$AZ" set game_mode_force 1
  run lib game_mode_policy; [ "$output" = none ]
  run lib game_mode_force_begin; [ "$status" -eq 0 ]
  run "$AZ" settings; [[ "$output" == *"game_mode_tool=0"* ]] || false
}

@test "굳은 채 꺼진 게임: 남은 것까지 모두 끄고, 평소처럼 꺼진 게임은 건드리지 않아요" {
  mkdir -p "$AZUR_HOME/logs"
  local fake='cmd_stop() { : > "$AZUR_HOME/stopped"; }; game_ended_cleanup'
  run lib eval "$fake 0"
  [ "$status" -ne 0 ]
  [ ! -e "$AZUR_HOME/stopped" ]
  run lib eval "$fake 1"
  [ "$status" -eq 0 ]
  [ -e "$AZUR_HOME/stopped" ]
  grep -q "멈춘 채 꺼져서" "$AZUR_HOME/logs/stalls.log"
}

@test "굳은 채 꺼짐: 기록이 조용했어도 꺼지면서 기록을 남긴 판은 평소처럼 끈 판으로 봐요" {
  local pl now
  pl="$(lib eval 'echo "$PLAYER_LOG"')"
  mkdir -p "$(dirname "$pl")"; : > "$pl"
  now=$(date +%s)
  run lib ended_frozen 0 "$now"; [ "$status" -ne 0 ]
  touch -t "$(date -r $((now - 4)) +%Y%m%d%H%M.%S)" "$pl"    # 꺼지기 4초 전에 썼어요 (창 포커스 줄)
  run lib ended_frozen 1 "$now"; [ "$status" -ne 0 ]
  touch -t "$(date -r $((now - 40)) +%Y%m%d%H%M.%S)" "$pl"   # 40초째 그대로인 채 꺼졌어요
  run lib ended_frozen 1 "$now"; [ "$status" -eq 0 ]
}

# 굳음 감시(stall_tick)를 가짜 CPU로 돌려요: stall_script <파일> <"초 CPU%" ...>
# 줄마다 "<기록이 조용한 초>:<stalled><low><hung><stall_noted>"를 출력하고, 마지막에 기록을 새로 쓰고 한 번 더 봐요.
stall_script() {
  local out="$1" f="$TMP/Player.log" s; shift
  echo x > "$f"
  {
    echo "stalled=0 low=0 hung=0 stall_noted=0 m=\$(stat -f %m '$f')"
    echo "ps() { cat '$TMP/cpu'; }; stall_snapshot() { echo \"상태 \$1\"; }; osascript() { :; }"
    echo "hang_diagnose() { echo \"\$LOG_DIR/hang-test.txt\"; }"
    echo "t() { echo \"\$2\" > '$TMP/cpu'; stall_tick 42 \$((m + \$1)) '$f'; echo \"\$1:\$stalled\$low\$hung\$stall_noted\"; }"
    for s in "$@"; do echo "t $s"; done
    echo "touch '$f'; stall_tick 42 \$(date +%s) '$f'; echo \"back:\$stalled\$low\$hung\$stall_noted\""
  } > "$out"
}

@test "굳음 감시: 기록만 조용하고 게임이 CPU를 쓰면 평소 플레이라서 적지 않아요 (꺼질 때 볼 stalled는 그대로)" {
  mkdir -p "$AZUR_HOME/logs"
  stall_script "$TMP/stall.sh" "10 250.3" "16 280.1" "40 190.0" "70 120.5"
  run lib eval ". '$TMP/stall.sh'"
  [ "$status" -eq 0 ]
  [ "${lines[*]}" = "10:0000 16:1000 40:1000 70:1000 back:0000" ]
  [ ! -s "$AZUR_HOME/logs/stalls.log" ]   # "멈춤?"도 "다시 움직여요"도 없어요
}

@test "굳음 감시: CPU가 낮아진 때부터 적고, 낮은 채 12초 이어지면 한 번만 굳었다고 보고, 다시 움직이면 풀어요" {
  mkdir -p "$AZUR_HOME/logs"
  stall_script "$TMP/stall.sh" "16 280.1" "22 3.5" "25 4.8" "28 30.2" "31 2.0" "34 1.1" "37 0.5" "40 0.0" "43 0.2"
  run lib eval ". '$TMP/stall.sh'; [ -e \"\$HANG_FLAG\" ] && echo flag-left; echo sem=\$(setting sem_reuse)"
  [ "$status" -eq 0 ]
  # CPU가 30%로 오른 28초에 낮은 횟수를 처음부터 세요. 31~40초에 4번 이어져서 굳음이에요.
  [ "${lines[*]}" = "16:1000 22:1101 25:1201 28:1001 31:1101 34:1201 37:1301 40:1411 43:1511 back:0000 sem=0" ]
  local L="$AZUR_HOME/logs/stalls.log"
  [ "$(grep -c '멈춤?' "$L")" = 1 ]
  grep -q '멈춤? 게임 기록이 22초째 그대로고 CPU도 3%예요' "$L"
  [ "$(grep -c '^상태 42$' "$L")" = 7 ]   # CPU가 낮았던 때만 (22 25 31 34 37 40 43)
  [ "$(grep -c '굳었어요. 진단: hang-test.txt' "$L")" = 1 ]
  grep -q '세마포어 재사용을 켠 채 굳어서' "$L"
  [ -s "$AZUR_HOME/.sem-reuse-auto-off" ]
  tail -1 "$L" | grep -q '다시 움직여요'
}

@test "굳음 감시: 안전하게 켠 판이 굳으면 세마포어 재사용 설정은 그대로 둬요 (그 판에는 이미 빼고 켰어요)" {
  mkdir -p "$AZUR_HOME/logs"
  echo "1 default" > "$AZUR_HOME/.safe-session"
  stall_script "$TMP/stall.sh" "22 3.5" "25 4.8" "28 2.0" "31 1.1"
  run lib eval ". '$TMP/stall.sh'; echo sem=\$(setting sem_reuse)"
  [ "$status" -eq 0 ]
  [ "${lines[*]}" = "22:1101 25:1201 28:1301 31:1411 back:0000 sem=1" ]
  local L="$AZUR_HOME/logs/stalls.log"
  [ "$(grep -c '굳었어요. 진단: hang-test.txt' "$L")" = 1 ]
  [ "$(grep -c '세마포어 재사용' "$L")" = 0 ]
  [ ! -e "$AZUR_HOME/.sem-reuse-auto-off" ]
}

@test "굳음 감시: 창이 안 보여서 프레임을 낮춘 동안(박동 파일이 새것)은 굳었다고 보지 않고, 박동도 멈추면 굳었다고 봐요" {
  mkdir -p "$AZUR_HOME/logs" "$AZUR_HOME/wine"
  echo "lite $(lib eval 'echo "$ENGINE_LITE_REV"')" > "$AZUR_HOME/wine/.azur-engine"
  # 줄 끝의 "beat N"은 그다음 확인 전에 DXMT가 박동 파일을 건드린 시각이에요 (기록이 조용해진 뒤 N초). 27초가 마지막이에요.
  stall_script "$TMP/stall.sh" "16 280.1; beat 21" "22 3.5; beat 24" "25 4.8; beat 27" "28 2.0" "31 1.1" "34 0.9" "37 1.0" "40 1.2" \
    "43 0.8" "46 0.9" "49 0.7" "52 0.6"
  run lib eval "beat() { touch -t \"\$(date -r \$((m + \$1)) +%Y%m%d%H%M.%S)\" \"\$HIDDEN_BEAT\"; }; . '$TMP/stall.sh'"
  [ "$status" -eq 0 ]
  # 16초: 기록만 조용하고 CPU는 높아요. 22~40초: CPU가 1~5%여도 박동이 15초 안이라 평소로 봐요.
  # 43초: 박동이 16초째 없어요. 그때부터 CPU가 낮은 횟수를 세서 52초에 굳음이에요.
  [ "${lines[*]}" = "16:1000 22:0000 25:0000 28:0000 31:0000 34:0000 37:0000 40:0000 43:1101 46:1201 49:1301 52:1411 back:0000" ]
  local L="$AZUR_HOME/logs/stalls.log"
  grep -q '멈춤? 게임 기록이 43초째 그대로고 CPU도 0%예요, 안 보여서 낮춘 프레임은 16초 전까지 나왔어요' "$L"
  [ "$(grep -c '굳었어요. 진단: hang-test.txt' "$L")" = 1 ]
  # 저사양 엔진의 세 스위치를 다음 실행부터 꺼요
  grep -q '저사양 엔진의 업로드 나눠 보내기를 켠 채 굳어서' "$L"
  grep -q '저사양 엔진의 안 보일 때 프레임 낮추기를 켠 채 굳어서' "$L"
  grep -q '저사양 엔진의 빠진 초기화 다시 하기를 켠 채 굳어서' "$L"
  [ -s "$AZUR_HOME/.staging-cap-auto-off" ]
  [ -s "$AZUR_HOME/.hidden-fps-auto-off" ]
  [ -s "$AZUR_HOME/.init-guard-auto-off" ]
  grep -q '빠진 초기화 다시 하기(저사양 엔진): 켠 채 굳어서 자동으로 껐어요' "$AZUR_HOME/logs/hang-test.txt"
  grep -q '안 보일 때 프레임 낮추기(저사양 엔진): 켠 채 굳어서 자동으로 껐어요' "$AZUR_HOME/logs/hang-test.txt"
}

@test "강제 종료: 다른 강제 종료가 아직 진단하는 중이면 다시 진단하지 않고 바로 꺼요" {
  mkdir -p "$AZUR_HOME/logs"
  local other q='our_pgrep() { echo 4242; }; cmd_stop() { echo "$AZUR_STOP_WHY" >> "$APP_HOME/stops"; }; hang_diagnose() { echo x >> "$APP_HOME/diags"; echo "$LOG_DIR/hang-test.txt"; };'
  # 혼자면 진단하고 실행 기록에 적고, 끝나면 표시를 지워요
  run lib eval "$q cmd_force_quit"
  [ "$status" -eq 0 ]
  [[ "$output" == *"진단: hang-test.txt"* ]] || false
  [ "$(wc -l < "$AZUR_HOME/diags" | tr -d ' ')" = 1 ]
  [ "$(grep -c ' forcequit ' "$AZUR_HOME/logs/launches.log")" = 1 ]
  grep -q '강제 종료 (게임이 마지막으로 기록한 지 [0-9]*초). 진단: hang-test.txt' "$AZUR_HOME/logs/stalls.log"
  [ ! -e "$AZUR_HOME/.force-quit" ]
  # 다른 강제 종료(살아 있는 프로세스)가 진단하는 중이면 진단과 기록은 맡기고 끄기만 해요
  sleep 30 3>&- &
  other=$!
  echo "$other" > "$AZUR_HOME/.force-quit"
  run lib eval "$q cmd_force_quit"
  kill "$other"; wait "$other" 2>/dev/null || true
  [ "$status" -eq 0 ]
  [[ "$output" == *"먼저 시작한 강제 종료"* ]] || false
  [ "$(wc -l < "$AZUR_HOME/diags" | tr -d ' ')" = 1 ]
  [ "$(grep -c ' forcequit ' "$AZUR_HOME/logs/launches.log")" = 1 ]
  [ "$(grep -c '^force$' "$AZUR_HOME/stops")" = 2 ]
  [ "$(cat "$AZUR_HOME/.force-quit")" = "$other" ]   # 먼저 시작한 쪽의 표시는 그대로 둬요
  # 그 강제 종료가 끝나지 못하고 사라졌으면 이번 것이 진단을 맡아요
  run lib eval "$q cmd_force_quit"
  [ "$status" -eq 0 ]
  [ "$(wc -l < "$AZUR_HOME/diags" | tr -d ' ')" = 2 ]
  [ ! -e "$AZUR_HOME/.force-quit" ]
}

# sample 출력 모양 그대로 (2026-12-04 진단에서 줄여 옮김): 깊이 d인 줄은 앞에 4+2d칸을 써요
sample_fixture() {
  printf '%s\n' 'Analysis of sampling AzurPromilia.exe (pid 1) every 1 millisecond' '' 'Call graph:' \
    '    66 Thread_1   DispatchQueue_1: com.apple.main-thread  (serial)' \
    '    + 66 start  (in dyld) + 3253  [0x1]' \
    '    +   66 __wine_main  (in ntdll.so) + 463  [0x2]' \
    '    +     59 run  (in AppKit) + 522  [0x3]' \
    '    +     ! 59 nextEvent  (in AppKit) + 1  [0x4]' \
    '    +     7 idle  (in AppKit) + 2  [0x5]' \
    '    66 Thread_2' \
    '    + 66 thread_start  (in libsystem_pthread.dylib) + 8  [0x6]' '' \
    'Total number in stack (recursive counted multiple, when >=5):' \
    '        66       start  (in dyld) + 3253  [0x1]' '' \
    'Sort by top of stack, same collapsed (when >= 5):' \
    '        nextEvent  (in AppKit)        59' \
    'Binary Images:' \
    '       0x1 - 0x2 +dyld (1) <ABC> /usr/lib/dyld'
}

@test "굳음 진단: sample의 들여쓰기를 깊이 숫자로 줄이고, 진단 파일은 최근 것만 남겨요" {
  local out
  out="$(sample_fixture | lib sample_compact)"
  [[ "$out" == *"Call graph: (줄 앞 숫자는 함수 깊이예요)"* ]] || false
  [[ "$out" == *$'\n    66 Thread_1   DispatchQueue_1: com.apple.main-thread  (serial)\n   1 66 start  (in dyld) + 3253  [0x1]\n   2 66 __wine_main'* ]] || false
  [[ "$out" == *$'\n   3 59 run  (in AppKit)'*$'\n   4 59 nextEvent'*$'\n   3 7 idle'*$'\n    66 Thread_2\n   1 66 thread_start'* ]] || false
  [[ "$out" == *$'\n        66       start  (in dyld) + 3253  [0x1]'* ]] || false   # 다른 부분은 그대로
  [[ "$out" == *"        nextEvent  (in AppKit)        59" ]] || false
  [[ "$out" != *"Binary Images"* ]] || false

  # 진단을 새로 남기면 굳음 진단은 최근 5개만 남고, 충돌 진단은 건드리지 않아요
  mkdir -p "$AZUR_HOME/logs" "$TMP/bin"
  local i
  for i in 1 2 3 4 5 6; do
    : > "$AZUR_HOME/logs/hang-20261201-00000$i.txt"; touch -t "20261201000$i" "$AZUR_HOME/logs/hang-20261201-00000$i.txt"
  done
  : > "$AZUR_HOME/logs/crash-20261201-000000.txt"; touch -t 202612010000 "$AZUR_HOME/logs/crash-20261201-000000.txt"
  { echo '#!/bin/sh'; echo 'cat "$SAMPLE_FIXTURE"'; } > "$TMP/bin/sample"; chmod +x "$TMP/bin/sample"
  sample_fixture > "$TMP/sample.txt"
  # 강제 종료와 감시처럼 $(...) 안에서 불러요 (없는 프로세스라 ps가 실패해도 진단은 끝까지 남겨요)
  run env PATH="$TMP/bin:$PATH" SAMPLE_FIXTURE="$TMP/sample.txt" bash -c 'AZUR_LIB_ONLY=1 source "$1"; f="$(hang_diagnose 999999 시험)"; echo "$f"' _ "$AZ"
  [ "$status" -eq 0 ]
  [ -f "$output" ]
  grep -q '^   4 59 nextEvent' "$output"
  if grep -q 'Binary Images' "$output"; then false; fi
  [ "$(ls "$AZUR_HOME/logs" | grep -c '^hang-')" -eq 5 ]
  [ ! -e "$AZUR_HOME/logs/hang-20261201-000001.txt" ] && [ ! -e "$AZUR_HOME/logs/hang-20261201-000002.txt" ]
  [ -e "$AZUR_HOME/logs/crash-20261201-000000.txt" ]
}

@test "굳음 진단: Wine 시스템 호출 입구에서 되풀이되는 줄은 접고, 스레드마다 머무는 곳을 맨 앞에 모아요" {
  local out i
  out="$( { printf '%s\n' 'Call graph:' '    32 Thread_7: Worker'
    for i in $(seq 1 507); do printf '    %*s+ 32 __wine_syscall_dispatcher  (in ntdll.so) + 389  [0x9]\n' $((2*i-2)) ''; done
    printf '    %*s+ 32 NtWaitForSingleObject  (in ntdll.so) + 261  [0x1]\n' 1014 ''
    printf '    %*s+ 32 ???  (in <unknown binary>)  [0x7]\n' 1016 ''
    printf '%s\n' '    32 Thread_8: Worker' '    + 32 start  (in dyld) + 1  [0x2]' '    +   20 NtWaitForSingleObject  (in ntdll.so) + 261  [0x1]' '    +   12 other  (in x) + 1  [0x3]' '' 'Binary Images:'; } | lib sample_compact)"
  [[ "$out" == *$'   1 32 __wine_syscall_dispatcher  (in ntdll.so) + 389  [0x9]   (같은 줄 507번, 깊이 1~507)\n 508 32 NtWaitForSingleObject'* ]] || false
  [ "$(grep -c __wine_syscall_dispatcher <<<"$out")" = 1 ]
  # 같은 이름·같은 곳의 스레드는 묶고, 갈라지는 스레드는 많이 머문 쪽(먼저 나온 쪽)을 봐요
  [[ "$out" == *$'    2× Worker | NtWaitForSingleObject  (in ntdll.so) + 261\n'* ]] || false
  [[ "$out" == *$'   2 12 other'* ]] || false
  # 요약이 콜 스택보다 앞에 와요
  [[ "${out%%Call graph*}" == *"스레드별 지금 머무는 곳"* ]] || false
}

# ---- 게임시작 뒤 넥슨 플러그 숨기기 (로그인 창을 계속 내리던 문제) ----

# plugmin.exe 대신: /list는 $AZUR_HOME/list.txt를 그대로 내놓고(Wine처럼 줄 끝에 \r), 최소화는 횟수만 세요
fake_plugmin='plugmin_run() { if [ "${1:-}" = /list ]; then while IFS= read -r l; do printf "%s\r\n" "$l"; done < "$AZUR_HOME/list.txt" > "$PLUGMIN_OUT"; return 0; fi; echo "$*" >> "$AZUR_HOME/plugmin.calls"; }; '

@test "넥슨 플러그 숨기기: 새로 뜬 창만 내리고, 이번 게임시작에서 내렸던 창이 다시 보이면 2를 돌려줘요" {
  : > "$AZUR_HOME/list.txt"
  run lib eval "$fake_plugmin plug_hide_tick ''"
  [ "$status" -eq 1 ]; [ ! -e "$AZUR_HOME/plugmin.calls" ]          # 보이는 창이 없어요

  printf '%s\n' 'wine: 창이 아닌 줄' > "$AZUR_HOME/list.txt"
  run lib eval "$fake_plugmin plug_hide_tick ''"
  [ "$status" -eq 1 ]; [ ! -e "$AZUR_HOME/plugmin.calls" ]          # Wine이 섞은 말은 창이 아니에요

  printf '%s\n' '0000000000010076 class=Chrome_WidgetWin_1 style=16cf0000' 'wine: 창이 아닌 줄' > "$AZUR_HOME/list.txt"
  run lib eval "$fake_plugmin plug_hide_tick ''"
  [ "$status" -eq 0 ]; [ "$(echo $output)" = 0000000000010076 ]      # 새로 뜬 창: 내리고 알려 줘요
  [ "$(wc -l < "$AZUR_HOME/plugmin.calls" | tr -d ' ')" = 1 ]

  run lib eval "$fake_plugmin plug_hide_tick ' 0000000000010076'"
  [ "$status" -eq 2 ]                                               # 내렸던 창이 다시 보여요: 내리지 않아요
  [ "$(wc -l < "$AZUR_HOME/plugmin.calls" | tr -d ' ')" = 1 ]

  printf '%s\n' '00000000000200A4 class=Chrome_WidgetWin_1 style=16cf0000' >> "$AZUR_HOME/list.txt"
  run lib eval "$fake_plugmin plug_hide_tick ' 00000000000200A4'"
  [ "$status" -eq 2 ]                                               # 둘 중 하나라도 내렸던 창이면 2

  printf '%s\n' '00000000000300B8 class=Chrome_WidgetWin_1 style=16cf0000' > "$AZUR_HOME/list.txt"
  run lib eval "$fake_plugmin plug_hide_tick ' 0000000000010076 00000000000200A4'"
  [ "$status" -eq 0 ]; [ "$(echo $output)" = 00000000000300B8 ]      # 로그인 뒤 새로 뜬 창은 내려요
  [ ! -e "$AZUR_HOME/.plug-shown" ]
}

@test "넥슨 플러그 보기와 브라우저 로그인: 게임시작 기다림은 두고 이번에는 더 숨기지 않아요" {
  echo "1796380000 150 1" > "$AZUR_HOME/.play-requested"
  lib play_request_nohide
  [ "$(cat "$AZUR_HOME/.play-requested")" = "1796380000 150 0" ]
  # 넥슨 플러그 보기(show-plug)는 요청을 지우지 않고 숨기기만 멈춘 뒤 창을 되살려요
  echo "1796380000 60 1" > "$AZUR_HOME/.play-requested"
  run lib eval "need_prefix() { :; }; $fake_plugmin cmd_show_plug"
  [ "$status" -eq 0 ]
  [ "$(cat "$AZUR_HOME/.play-requested")" = "1796380000 60 0" ]
  [ "$(cat "$AZUR_HOME/plugmin.calls")" = /restore ]
  # 기다리는 중이 아니면 아무것도 만들지 않아요. 모양이 이상한 요청은 건드리지 않아요
  rm -f "$AZUR_HOME/.play-requested"
  lib play_request_nohide
  [ ! -e "$AZUR_HOME/.play-requested" ]
  echo "abc 150 1" > "$AZUR_HOME/.play-requested"
  lib play_request_nohide
  [ "$(cat "$AZUR_HOME/.play-requested")" = "abc 150 1" ]
}

@test "게임시작: 게임시작으로 게임까지 켜진 적이 있을 때만 넥슨 플러그를 숨겨요 (게임 기록만으로는 숨기지 않아요)" {
  local pl
  pl="$(lib eval 'echo "$PLAYER_LOG"')"
  mkdir -p "$(dirname "$pl")"; : > "$pl"      # 이 맥에서 게임이 켜진 적은 있어요
  run lib play_hide_ok; [ "$status" -ne 0 ]  # 로그인을 기다리다 시간이 지나 PLAY_OK가 지워진 상태
  touch "$AZUR_HOME/.play-ok"
  run lib play_hide_ok; [ "$status" -eq 0 ]
  "$AZ" set minimize_plug 0
  run lib play_hide_ok; [ "$status" -ne 0 ]  # 설정을 끄면 숨기지 않아요
}

@test "auto_quit: 기본은 켜짐이고 0과 1만 받아요" {
  [ "$("$AZ" get auto_quit)" = 1 ]
  "$AZ" set auto_quit 0
  [ "$("$AZ" get auto_quit)" = 0 ]
  run "$AZ" set auto_quit 2
  [ "$status" -ne 0 ]
}

# ---- 충돌과 실행 기록 (넥슨 패치 대응) ----

# Wine 디버거가 남기는 모양 그대로: 64비트 게임 충돌 하나, 그 뒤에 32비트 NGM 충돌 하나
crash_fixture() {
  local d="$AZUR_HOME/prefix/drive_c/windows/temp"
  mkdir -p "$d"
  cat > "$d/azur-crash.txt" <<'EOF'
WineDbg attached to pid 0120
Unhandled exception: page fault on read access to 0x0000000000000010 in 64-bit code (0x00000180a1b2c3).
Register dump:
 rip:00000180a1b2c3 rsp:000000000031fe40 rbp:000000000031fea0 eflags:00010246 (  R- --  I  Z- -P- )
Stack dump:
0x0000000031fe40:  0000000000000001 0000000000000000
Backtrace:
=>0 0x00000180a1b2c3 in unityplayer (+0x1b2c3) (0x0000000031fea0)
  1 0x00000180a10010 in unityplayer (+0x10010) (0x0000000031ff00)
  2 0x006fffff9d14a9 in kernel32 (+0x114a9) (0000000000000000)
  3 0x006fffffbc0da3 in ntdll (+0x10da3) (0000000000000000)
0x00000180a1b2c3 unityplayer+0x1b2c3: movq 0x10(%rax), %rcx
Modules:
Module	Address					Debug info	Name (25 modules)
PE	        140000000-       141000000	Deferred        azurpromilia
Threads:
process  tid      prio    name (all IDs are in hex)
00000120 (D) C:\Nexon\AzurPromilia\AzurPromilia.exe
	00000124    0 main
System information:
    Wine build: wine-11.0
    Platform: x86_64 (guest: i386)
    Version: Windows 10
    Host system: Darwin
    Host version: 27.0.0
EOF
  wc -c < "$d/azur-crash.txt" | tr -d ' ' > "$TMP/first-size"
  cat >> "$d/azur-crash.txt" <<'EOF'
WineDbg attached to pid 0200
Unhandled exception: page fault on write access to 0x00000000 in wow64 32-bit code (0x00401234).
Backtrace:
=>0 0x00401234 in ngm (+0x1234) (0x0062fe80)
  1 0x0040abcd in ngm (+0xabcd) (0x0062fea0)
Modules:
Threads:
00000200 (D) C:\ProgramData\Nexon\NGM\NGM.exe
System information:
    Wine build: wine-11.0
EOF
}

# 버전 정보만 든 가짜 실행 파일: fake_pe <파일> <a.b.c.d>
fake_pe() {
  mkdir -p "$(dirname "$1")"
  python3 - "$1" "$2" <<'PY'
import struct, sys
a, b, c, d = (int(x) for x in sys.argv[2].split("."))
open(sys.argv[1], "wb").write(b"MZ" + b"\0" * 200 + b"\xbd\x04\xef\xfe"
                              + struct.pack("<IIII", 0x10000, (a << 16) | b, (c << 16) | d, 0) + b"\0" * 64)
PY
}

@test "충돌 기록: 프로그램, 예외, 위치를 읽고, 시작 위치 뒤에 덧붙은 것만 봐요" {
  crash_fixture
  run lib crash_read summary 0
  [ "$status" -eq 0 ]
  [ "${#lines[@]}" -eq 2 ]
  [ "${lines[0]}" = "$(printf 'AzurPromilia.exe\tpage fault on read access to 0x0000000000000010\tunityplayer+0x1b2c3 < unityplayer+0x10010 < kernel32+0x114a9 < ntdll+0x10da3')" ]
  [ "${lines[1]}" = "$(printf 'NGM.exe\tpage fault on write access to 0x00000000\tngm+0x1234 < ngm+0xabcd')" ]
  run lib crash_read summary "$(cat "$TMP/first-size")"
  [ "${#lines[@]}" -eq 1 ]
  [[ "${lines[0]}" == "NGM.exe"* ]] || false
  # 파일이 새로 만들어졌으면(시작 위치가 크기보다 크면) 처음부터 봐요
  run lib crash_read summary 999999
  [ "${#lines[@]}" -eq 2 ]
  # 진단에 넣는 글: 레지스터, 스택 값, 모듈 목록은 빼요
  run lib crash_read text 0 AzurPromilia.exe
  [[ "$output" == *"충돌한 프로그램: AzurPromilia.exe"* ]] || false
  [[ "$output" == *"=>0 0x00000180a1b2c3 in unityplayer (+0x1b2c3)"* ]] || false
  [[ "$output" == *"unityplayer+0x1b2c3: movq"* ]] || false
  [[ "$output" == *"Host version: 27.0.0"* ]] || false
  [[ "$output" != *"rip:"* ]] || false
  [[ "$output" != *"Stack dump"* ]] || false
  [[ "$output" != *"Deferred"* ]] || false
  [[ "$output" != *"ngm (+0x1234)"* ]] || false
}

@test "구성 요소 버전: 실행 파일의 버전을 읽고, 바뀌면 versions.log에 적어요" {
  local c="$AZUR_HOME/prefix/drive_c"
  fake_pe "$c/Nexon/NexonPlug/NexonPlug.exe" 4.1.0.76
  fake_pe "$c/ProgramData/Nexon/NGM/NGM.exe" 1.2026.1125.1928
  run lib component_versions
  [[ "$output" == *"plug=4.1.0.76"* ]] || false
  [[ "$output" == *"ngm=1.2026.1125.1928"* ]] || false
  [[ "$output" == *"game=없음"* ]] || false
  [[ "$output" == *"engine=default"* ]] || false
  lib versions_note "시험"
  grep -q "처음 기록 (시험)" "$AZUR_HOME/logs/versions.log"
  lib versions_note "시험"
  [ "$(wc -l < "$AZUR_HOME/logs/versions.log")" -eq 1 ]   # 그대로면 적지 않아요
  fake_pe "$c/ProgramData/Nexon/NGM/NGM.exe" 1.2026.1203.1000
  lib versions_note "게임 시작"
  grep -q "바뀜 (게임 시작): ngm 1.2026.1125.1928 → 1.2026.1203.1000$" "$AZUR_HOME/logs/versions.log"
  run "$AZ" versions
  [[ "$output" == *"ngm=1.2026.1203.1000"* ]] || false
  [[ "$output" == *"바뀜 (게임 시작)"* ]] || false
}

@test "실행 기록: 두 판 연달아 꺼지면 알리고, 잘 끝난 판 뒤로 바뀐 것과 켜 둔 실험 설정을 짚어요" {
  mkdir -p "$AZUR_HOME/cache" "$AZUR_HOME/logs"
  printf 'game=1-1\nngm=1.0.0.1\nplug=4.1.0.76\n' > "$AZUR_HOME/cache/versions.tsv"
  lib launch_note ok 1200
  cmp "$AZUR_HOME/cache/versions.tsv" "$AZUR_HOME/cache/versions-ok.tsv"   # 잘 끝난 판의 버전이 기준이에요
  run lib launch_trouble; [ -z "$output" ]
  lib launch_note crash 30 "page fault"
  run lib launch_trouble; [ -z "$output" ]   # 한 번은 아직 몰라요
  lib launch_note early 12
  run lib launch_trouble
  [[ "$output" == "crash none none "* ]] || false
  # 넥슨 업데이트 뒤로 꺼지면 무엇이 바뀌었는지, 켜 둔 실험 설정은 무엇인지
  printf 'game=1-1\nngm=1.0.0.2\nplug=4.1.0.76\n' > "$AZUR_HOME/cache/versions.tsv"
  "$AZ" set cpu_limit 4
  "$AZ" set hdr 1
  run lib launch_trouble
  [[ "$output" == "update ngm cpu_limit,hdr "* ]] || false
  # 안전하게 켜도 꺼졌어요: 실험 설정과 엔진은 그 판에 뺐으니 짚지 않아요
  lib launch_note crash 20 "page fault [안전하게 켬]"
  run lib launch_trouble
  [[ "$output" == "safe ngm none "* ]] || false
  # 기본 엔진의 파일이 없어서 엔진은 그대로 켠 판이면 엔진만 짚어요
  lib launch_note crash 25 "page fault [안전하게 켬·엔진 그대로]"
  run lib launch_trouble
  [[ "$output" == "safe ngm engine "* ]] || false
  # 그 뒤로 잘 끝나면 알림은 사라지고, 기준 버전도 새로 잡아요
  lib launch_note ok 900
  run lib launch_trouble; [ -z "$output" ]
  cmp "$AZUR_HOME/cache/versions.tsv" "$AZUR_HOME/cache/versions-ok.tsv"
  run lib launch_recent 2
  [[ "${lines[0]}" == *"충돌  25초  page fault [안전하게 켬·엔진 그대로]" ]] || false
  [[ "${lines[1]}" == *"잘 끝남  900초" ]] || false
}

@test "판의 결과: 충돌, 런처로 끔, 강제 종료, 금방 꺼짐, 잘 끝남을 가려 적어요" {
  crash_fixture
  mkdir -p "$AZUR_HOME/logs"
  local now q='osascript() { :; };'   # 맥 알림은 띄우지 않아요
  now=$(date +%s)
  # 게임이 충돌했어요: 진단을 남기고 런처가 물어볼 표시를 해요
  lib eval "$q game_ended_note $((now - 300)) $now 0 0"
  grep -q " crash 300 page fault on read access to 0x0000000000000010 unityplayer+0x1b2c3" "$AZUR_HOME/logs/launches.log"
  read -r _ diag exe < "$AZUR_HOME/.game-crashed"
  [ "$exe" = AzurPromilia.exe ]
  grep -q "충돌한 프로그램: AzurPromilia.exe" "$AZUR_HOME/logs/$diag"
  grep -q "in unityplayer (+0x1b2c3)" "$AZUR_HOME/logs/$diag"
  grep -q "## 넥슨·게임 버전" "$AZUR_HOME/logs/$diag"
  # 충돌 기록에 새로 덧붙은 게 없으면 충돌이 아니에요
  local end n
  end="$(wc -c < "$AZUR_HOME/prefix/drive_c/windows/temp/azur-crash.txt" | tr -d ' ')"
  lib eval "$q game_ended_note $((now - 20)) $now 0 $end"
  tail -1 "$AZUR_HOME/logs/launches.log" | grep -q " early 20$"
  lib eval "$q game_ended_note $((now - 2000)) $now 0 $end"
  tail -1 "$AZUR_HOME/logs/launches.log" | grep -q " ok 2000$"
  lib eval "$q game_ended_note $((now - 2000)) $now 1 $end"
  tail -1 "$AZUR_HOME/logs/launches.log" | grep -q " hang 2000$"
  # 런처의 종료로 꺼졌으면 quit, 강제 종료면 여기서는 적지 않아요 (cmd_force_quit이 적어요)
  echo "$now stop" > "$AZUR_HOME/.stopped"
  lib eval "$q game_ended_note $((now - 20)) $now 0 $end"
  tail -1 "$AZUR_HOME/logs/launches.log" | grep -q " quit 20$"
  echo "$now force" > "$AZUR_HOME/.stopped"
  n="$(wc -l < "$AZUR_HOME/logs/launches.log")"
  lib eval "$q game_ended_note $((now - 20)) $now 0 $end"
  [ "$(wc -l < "$AZUR_HOME/logs/launches.log")" -eq "$n" ]
  # 런처로 끈 지 오래됐으면 상관없어요
  echo "$((now - 600)) stop" > "$AZUR_HOME/.stopped"
  lib eval "$q game_ended_note $((now - 20)) $now 0 $end"
  tail -1 "$AZUR_HOME/logs/launches.log" | grep -q " early 20$"
}

@test "판의 결과: 게임 엔진(Unity)이 스스로 처리한 충돌도 충돌로 적어요" {
  mkdir -p "$AZUR_HOME/logs"
  local pl="$AZUR_HOME/prefix/drive_c/users/crossover/AppData/LocalLow/manjuu/AzurPromilia"
  mkdir -p "$pl"
  printf 'Loading...\nCrash!!!\nSymInit: Symbol-SearchPath: x\n========== OUTPUTTING STACK TRACE ==================\n0x00007FF6A0001234 (UnityPlayer) Foo\n========== END OF STACKTRACE ===========\n' > "$pl/Player.log"
  local now; now=$(date +%s)
  lib eval "osascript() { :; }; game_ended_note $((now - 100)) $now 0 0"
  grep -q " crash 100 Unity 충돌 처리 (Player.log)" "$AZUR_HOME/logs/launches.log"
  read -r _ diag _ < "$AZUR_HOME/.game-crashed"
  grep -q "0x00007FF6A0001234 (UnityPlayer) Foo" "$AZUR_HOME/logs/$diag"
  run grep -q "SymInit" "$AZUR_HOME/logs/$diag"   # 기호 경로 줄은 빼요
  [ "$status" -ne 0 ]
}

@test "게임이 안 켜짐: NGM이 충돌했으면 충돌로, 아니면 안 켜짐으로 적어요" {
  crash_fixture
  mkdir -p "$AZUR_HOME/logs"
  local now end; now=$(date +%s)
  run lib play_failed_note $((now - 150)) "$now" "$(cat "$TMP/first-size")"
  [ "$status" -eq 0 ]
  grep -q " crash 150 NGM.exe page fault on write access to 0x00000000 ngm+0x1234" "$AZUR_HOME/logs/launches.log"
  read -r _ diag exe < "$AZUR_HOME/.game-crashed"
  [ "$exe" = NGM.exe ]
  grep -q "충돌한 프로그램: NGM.exe" "$AZUR_HOME/logs/$diag"
  "$AZ" crash-seen
  [ ! -f "$AZUR_HOME/.game-crashed" ]
  end="$(wc -c < "$AZUR_HOME/prefix/drive_c/windows/temp/azur-crash.txt" | tr -d ' ')"
  run lib play_failed_note $((now - 150)) "$now" "$end"
  [ "$status" -eq 1 ]
  tail -1 "$AZUR_HOME/logs/launches.log" | grep -q " nostart 150 로그인이나 점검 대기$"
}

@test "설정 적용: Wine 오류 창을 끄고, 충돌 위치를 기록 파일에 덧붙이게 해요 (64·32비트)" {
  lib eval 'reg_sync() { printf "%s\n" "$@" > "$AZUR_HOME/reg.txt"; }; apply_settings'
  grep -qxF 'HKCU|Software\Wine\WineDbg|ShowCrashDialog|dword|0' "$AZUR_HOME/reg.txt"
  grep -qxF 'HKLM|Software\Microsoft\Windows NT\CurrentVersion\AeDebug|Debugger|sz|C:\windows\system32\cmd.exe /c C:\windows\system32\winedbg.exe --auto %ld %ld >> C:\windows\temp\azur-crash.txt 2>&1' "$AZUR_HOME/reg.txt"
  grep -qxF 'HKLM|Software\Wow6432Node\Microsoft\Windows NT\CurrentVersion\AeDebug|Debugger|sz|C:\windows\system32\cmd.exe /c C:\windows\system32\winedbg.exe --auto %ld %ld >> C:\windows\temp\azur-crash.txt 2>&1' "$AZUR_HOME/reg.txt"
  grep -qxF 'HKLM|Software\Wow6432Node\Microsoft\Windows NT\CurrentVersion\AeDebug|Auto|sz|1' "$AZUR_HOME/reg.txt"
  # 레지스트리 파일에는 역슬래시를 두 번 써서 들어가요
  fake_wine
  lib eval 'w() { cp "$DRIVE_C/windows/temp/azur-settings.reg" "$AZUR_HOME/out.reg"; }; reg_sync "HKLM|Software\Microsoft\Windows NT\CurrentVersion\AeDebug|Debugger|sz|$CRASH_DEBUGGER" >/dev/null'
  grep -qxF '"Debugger"="C:\\windows\\system32\\cmd.exe /c C:\\windows\\system32\\winedbg.exe --auto %ld %ld >> C:\\windows\\temp\\azur-crash.txt 2>&1"' "$AZUR_HOME/out.reg"
}

@test "안전하게 켜기: 실험 설정(AVX2, 세마포어 재사용, 코어 수, HDR, 업스케일)을 이번만 빼요" {
  env_wine
  unset WINENCPU WINE_AZUR_SEMAPHORE_REUSE
  "$AZ" set cpu_limit 4; "$AZ" set hdr 1; "$AZ" set avx2 1; "$AZ" set sem_reuse 1; "$AZ" set upscale 2
  run launch_env
  [[ "$output" == *"WINENCPU=4"* ]] || false
  [[ "$output" == *"ROSETTA_ADVERTISE_AVX=1"* ]] || false
  [[ "$output" == *"WINE_AZUR_SEMAPHORE_REUSE=1"* ]] || false
  [[ "$output" == *"DXMT_AUTO_HDR=1"* ]] || false
  [[ "$output" == *"DXMT_METALFX_SPATIAL_SWAPCHAIN=1"* ]] || false
  export AZUR_SAFE=1
  run launch_env
  [[ "$output" != *"WINENCPU="* ]] || false
  [[ "$output" != *"ROSETTA_ADVERTISE_AVX"* ]] || false
  [[ "$output" == *"WINE_AZUR_SEMAPHORE_REUSE=0"* ]] || false
  [[ "$output" != *"DXMT_AUTO_HDR"* ]] || false
  [[ "$output" != *"METALFX"* ]] || false
  [[ "$output" != *"metalSpatialUpscaleFactor"* ]] || false
  [ "$("$AZ" get cpu_limit)" = 4 ]   # 저장된 설정은 그대로예요
}

@test "안전하게 켜기: 엔진도 그 판만 기본 엔진으로 깔고, 보통으로 켜면 남겨 둔 꾸러미로 설정의 엔진을 다시 깔아요" {
  fake_engine_home
  local w="$AZUR_HOME/wine" so="lib/wine/x86_64-unix/winemetal.so"
  az_fake cmd_engine lite >/dev/null
  [ "$(cat "$w/$so")" = "lite-metal" ]
  run az_fake engine_wanted; [ "$output" = lite ]
  export AZUR_SAFE=1
  run az_fake engine_wanted; [ "$output" = default ]
  run az_fake engine_sync
  [ "$status" -eq 0 ]
  [ "$(cat "$w/$so")" = "metal" ]
  [ "$(az_fake engine_installed)" = default ]
  [ "$("$AZ" get engine)" = lite ]   # 저장된 설정은 그대로예요
  [ -f "$AZUR_HOME/cache/azur-engine-overlay-$(lib eval 'echo "$ENGINE_LITE_REV"').tar.xz" ]   # 다시 깔 꾸러미는 남겨요
  # 실행 기록의 표시: 기본 엔진으로 켠 판 (play --safe가 "<켠 시각> <깔린 엔진>"을 적어요)
  run az_fake eval 'echo "1 $(engine_installed)" > "$SAFE_SESSION"; safe_mark'
  [ "$output" = "[안전하게 켬]" ]
  # 보통으로 켜면 설정의 엔진으로 돌아와요 (받는 주소는 없는 곳이라, 꾸러미를 지웠으면 실패해요)
  unset AZUR_SAFE
  run az_fake engine_sync
  [ "$status" -eq 0 ]
  [ "$(cat "$w/$so")" = "lite-metal" ]
  [ "$(az_fake engine_installed)" = lite ]
}

@test "안전하게 켜기: 기본 엔진의 파일(받아 둔 런타임 압축)이 없으면 받지 않고 엔진을 그대로 둔 채 기록에 남겨요" {
  fake_engine_home
  local w="$AZUR_HOME/wine" so="lib/wine/x86_64-unix/winemetal.so" tgz
  az_fake cmd_engine lite >/dev/null
  tgz="$(lib eval 'echo "$RUNTIME_TGZ"')"
  mv "$tgz" "$TMP/rt-moved.tar.xz"
  export AZUR_SAFE=1
  run az_fake engine_wanted; [ "$output" = lite ]
  run az_fake engine_sync
  [ "$status" -eq 0 ]
  [ "$(cat "$w/$so")" = "lite-metal" ]
  run az_fake eval 'echo "1 $(engine_installed)" > "$SAFE_SESSION"; safe_mark'
  [ "$output" = "[안전하게 켬·엔진 그대로]" ]
  # 받아 둔 압축이 망가졌어도(체크섬이 달라요) 마찬가지예요
  cp "$TMP/rt-moved.tar.xz" "$tgz"; echo x >> "$tgz"
  run az_fake engine_wanted; [ "$output" = lite ]
  # 예전 런처가 적은 표시(시각만)는 엔진을 몰라서 그냥 안전하게 켠 판이에요
  run lib eval 'echo 1 > "$SAFE_SESSION"; safe_mark'
  [ "$output" = "[안전하게 켬]" ]
}

@test "live: 보낼 충돌 진단과 연달아 꺼짐을 알려요" {
  mkdir -p "$AZUR_HOME/logs"
  run "$AZ" live
  [[ "$output" == *"crash=none crash_exe=none trouble=none trouble_what=none risky=none trouble_at=0 safe=no safe_engine=none"* ]] || false
  : > "$AZUR_HOME/logs/crash-20261204-120000.txt"
  echo "1733300000 crash-20261204-120000.txt NGM.exe" > "$AZUR_HOME/.game-crashed"
  lib launch_note crash 30 x
  lib launch_note early 10
  run "$AZ" live
  [[ "$output" == *"crash=crash-20261204-120000.txt crash_exe=NGM.exe"* ]] || false
  [[ "$output" == *"trouble=crash trouble_what=none risky=none trouble_at="* ]] || false
  [[ "$output" != *"trouble_at=0 "* ]] || false
  # 진단 파일이 지워졌으면 묻지 않아요
  rm -f "$AZUR_HOME/logs/crash-20261204-120000.txt"
  run "$AZ" live
  [[ "$output" == *"crash=none crash_exe=none"* ]] || false
}

@test "문제 보고: 최근 실행, 구성 요소 버전, 최근 충돌을 넣고 다른 사용자 경로는 가려요" {
  crash_fixture
  mkdir -p "$AZUR_HOME/logs"
  lib launch_note crash 30 "page fault"
  run lib eval 'echo "/Users/someone/x Z:\Users\someone\y" | redact'
  [ "$output" = '/Users/*/x Z:\Users\*\y' ]
  run "$AZ" report
  [[ "$output" == *"#### 최근 실행"*"충돌  30초  page fault"* ]] || false
  [[ "$output" == *"#### 넥슨·게임 버전"*"plug=없음"* ]] || false
  [[ "$output" == *"#### 최근 충돌"*"NGM.exe"* ]] || false
  # 맨 끝 줄은 사양 요약이에요 (보고를 중간부터 잘라 붙여도 남게)
  last="$(printf '%s\n' "$output" | tail -1)"
  [[ "$last" == "사양 요약: 런처 "*" · macOS "*"GB · 런타임 "*" · 엔진 "*" engine=default hdr=0 "*"frame_log=0" ]] || false
  [[ "$output" == *"#### 시스템 멈춤 기록 (최근 14일)"* ]] || false
}

# ---- 시스템 멈춤 기록 (system_reports) ----

# 가짜 시스템 보고서. 모양은 공개된 실제 보고서(macOS 15~27)를 따랐어요. 시각은 "지금부터 N초 전"이에요.
#   sysrep <폴더> <종류> <N초 전> [값...]
sysrep() {
  mkdir -p "$1"
  python3 -I - "$@" <<'PY'
import json, os, sys, time
d, kind, ago, *v = sys.argv[1:]
t = time.time() - int(ago)
lt = time.localtime(t)
name, iso = time.strftime("%Y-%m-%d-%H%M%S", lt), time.strftime("%Y-%m-%d %H:%M:%S", lt)
zone = time.strftime("%z", lt)
def put(n, *parts):
    with open(os.path.join(d, n), "w") as f:
        f.write("\n".join(p if isinstance(p, str) else json.dumps(p) for p in parts))
head = {"timestamp": iso + ".00 " + zone, "os_version": "macOS 27.2.1 (26B131)", "incident_id": "SECRET-INCIDENT"}
if kind == "watchdog":
    put("WindowServer-%s.ips" % name, dict(head, bug_type="409", app_name="WindowServer"),
        {"procName": "WindowServer", "pid": 223, "captureTime": iso + ".1234 " + zone, "crashReporterKey": "SECRET-KEY",
         "termination": {"namespace": "WATCHDOG", "code": 1, "indicator": "monitoring timed out for service", "details": [
             "(1 monitored services unresponsive): checkin with service: WindowServer (0 induced crashes) returned not alive with context:",
             "unresponsive dispatch queue(s): com.apple.SkyLight.mtl_submit",
             v[0] + " seconds since last successful checkin, 770 total successful checkins since 7823 seconds ago"]},
         "stackshot": {"processByPid": {"9": {"procname": "SecretApp"}}}})
elif kind == "spin":
    put("WindowServer_%s_Secret-MacBook.userspace_watchdog_timeout.spin" % name,
        "Date/Time:        " + iso, "Reason:           (1 monitored services unresponsive): checkin with service: WindowServer returned not alive with context: unresponsive work processor(s): WindowServer main thread 40 seconds since last successful checkin, 5 total",
        "Command:          WindowServer", "PID:              223")
elif kind == "crash":
    put("WindowServer-%s.ips" % name, dict(head, bug_type="309", app_name="WindowServer"),
        {"captureTime": iso + ".1234 " + zone, "exception": {"type": "EXC_CRASH", "signal": "SIGABRT"},
         "termination": {"namespace": "SIGNAL", "indicator": "Abort trap: 6", "byProc": "WindowServer"}})
elif kind == "panic":
    put("panic-full-%s.0002.panic" % name, dict(head, bug_type="210"),
        {"crashReporterKey": "SECRET-KEY", "panicString": v[0].replace("|", "\n"), "otherString": "A" * 1000})
elif kind == "gpu":
    put("gpuEvent-%s-%s.ips" % (v[0][:16], name), dict(head, bug_type="284"),
        {"process_name": v[0], "timestamp": int(t), "registers": {}, "analysis": {"restart_reason": 4, "restart_reason_desc": v[1]}})
PY
}

@test "시스템 멈춤 기록: WindowServer 강제 종료를 까닭, 횟수와 함께 한 줄로 묶어요" {
  export AZUR_SYSREPORT_DIR="$TMP/sys"
  sysrep "$TMP/sys/Retired" watchdog 3700 40
  sysrep "$TMP/sys" watchdog 3650 80
  sysrep "$TMP/sys" spin 3648            # 위 .ips와 짝이라 따로 세지 않아요
  sysrep "$TMP/sys" spin 7200            # .ips가 없으면 이걸 봐요
  run lib system_reports 7
  [ "$status" -eq 0 ]
  [ "${#lines[@]}" -eq 2 ]
  [[ "${lines[0]}" == *"화면 처리(WindowServer)가 응답하지 않아 macOS가 끔  40초 무응답  unresponsive work processor(s): WindowServer main thread"* ]] || false
  [[ "${lines[1]}" == *"2번  80초 무응답  unresponsive dispatch queue(s): com.apple.SkyLight.mtl_submit"* ]] || false
  [[ "$output" != *[Ss]ecret* ]] || false
  [[ "$output" != *SECRET* ]] || false
  [[ "$output" != *"게임 중"* ]] || false
}

@test "시스템 멈춤 기록: 커널 패닉은 까닭만, GPU 복구는 다른 앱의 이름을 가려요" {
  export AZUR_SYSREPORT_DIR="$TMP/sys"
  sysrep "$TMP/sys" panic 9000 'panic(cpu 0 caller 0xfffffe004218df90): userspace watchdog timeout: no successful checkins from WindowServer (2 induced crashes) in 120 seconds|service: logd|Panicked task 0xfffffe16704e5398: 2972 pages, 6 threads: pid 1084: SecretApp|      Kernel Extensions in backtrace:|         com.apple.iokit.IOGPUFamily(162.11)[ABC]@0xfffffe0->0xfffffe1|            dependency: com.apple.iokit.IOSurface|last started kext'
  sysrep "$TMP/sys" panic 8000 'panic(cpu 1 caller 0xfffffe00486b885c): DCPEXT1--  - iomfb_mailbox(53)|apt firmware: dual_pipe.c:317 bad'
  sysrep "$TMP/sys" gpu 5003 AzurPromilia.exe "firmware-detected lockup"
  sysrep "$TMP/sys" gpu 5001 AzurPromilia.exe "BIF0 page fault"
  sysrep "$TMP/sys" gpu 4000 SecretApp "MMU interrupt"
  sysrep "$TMP/sys" crash 3000
  run lib system_reports 7
  [ "${#lines[@]}" -eq 5 ]
  [[ "${lines[0]}" == *"커널 패닉  userspace watchdog timeout: no successful checkins from WindowServer (2 induced crashes) in 120 seconds · GPU 드라이버가 관련된 듯" ]] || false
  [[ "${lines[1]}" == *"커널 패닉  DCPEXT1-- - iomfb_mailbox(53) apt firmware: dual_pipe.c:317 bad" ]] || false
  [[ "${lines[2]}" == *"GPU 멈춤 복구 (AzurPromilia.exe)  2번  firmware-detected lockup / BIF0 page fault" ]] || false
  [[ "${lines[3]}" == *"GPU 멈춤 복구 (다른 앱)  MMU interrupt" ]] || false
  [[ "${lines[4]}" == *"화면 처리(WindowServer) 충돌  EXC_CRASH · SIGABRT · Abort trap: 6" ]] || false
  [[ "$output" != *[Ss]ecret* ]] || false
  [[ "$output" != *SECRET* ]] || false
}

@test "시스템 멈춤 기록: 게임을 켠 동안의 것을 표시하고, 오래된 것과 다른 보고서는 빼요" {
  export AZUR_SYSREPORT_DIR="$TMP/sys"
  mkdir -p "$AZUR_HOME/logs"
  echo "$(( $(date +%s) - 3352 )) $(( $(date +%s) - 3000 ))" > "$AZUR_HOME/playtime.log"
  sysrep "$TMP/sys" watchdog 3010 40     # 게임이 켜져 있을 때
  sysrep "$TMP/sys" watchdog 9000 40     # 게임이 꺼져 있을 때
  sysrep "$TMP/sys" watchdog 777600 40   # 9일 전
  touch "$TMP/sys/WindowServer_2026-12-15-000000_Mac.cpu_resource.diag" "$TMP/sys/.contents.panic"
  run lib system_reports 7
  [ "${#lines[@]}" -eq 2 ]
  [[ "${lines[0]}" != *"게임 중"* ]] || false
  [[ "${lines[1]}" == *"← 게임 중이거나 끝난 직후" ]] || false
}

@test "시스템 멈춤 기록: 맥째로 멈춘 판은 다시 켠 뒤에도 게임 중으로 표시해요" {
  export AZUR_SYSREPORT_DIR="$TMP/sys"
  sysrep "$TMP/sys" watchdog 3590 40
  sysrep "$TMP/sys" panic 3200 'panic(cpu 1 caller 0xfe): "bad" @IOGPU.cpp:2468'   # 다시 켜진 뒤의 시각
  echo "$(( $(date +%s) - 9000 ))" > "$AZUR_HOME/.play-open"
  touch -t "$(date -r "$(( $(date +%s) - 3600 ))" +%Y%m%d%H%M.%S)" "$AZUR_HOME/.play-open"
  run lib system_reports 7
  [[ "${lines[0]}" == *"← 게임 중이거나 끝난 직후" ]] || false
  [[ "${lines[1]}" == *'"bad" @IOGPU.cpp:2468  ← 게임 중이거나 끝난 직후' ]] || false
  before="$output"
  lib play_close                       # 감시가 다시 시작하면 열린 판을 플레이 시간 기록으로 옮겨요
  [ ! -f "$AZUR_HOME/.play-open" ]
  run lib system_reports 7
  [ "$output" = "$before" ]
}

@test "시스템 멈춤 기록: 다른 앱의 GPU 복구가 많아도 패닉과 강제 종료는 남고, 잇단 .spin은 모두 세요" {
  export AZUR_SYSREPORT_DIR="$TMP/sys"
  sysrep "$TMP/sys" panic 90000 'panic(cpu 1 caller 0xfe): bad pid 1084: SecretApp, /Volumes/Secret Disk/x'
  sysrep "$TMP/sys" panic 89000 "panic(cpu 1 caller 0xfe): Secret Helper (Renderer)[1084]: busy timeout[1], (60s)"
  sysrep "$TMP/sys" panic 88000 "panic(cpu 1 caller 0xfe): $(head -c 100000 /dev/zero | tr '\0' A)"   # 느려지지 않는지
  for i in 0 50 100 150; do sysrep "$TMP/sys" spin $((80000 - i)); done
  for i in $(seq 1 14); do sysrep "$TMP/sys" gpu $((i * 600)) WineskinSecret "MMU interrupt"; done
  run lib system_reports 7
  [ "${#lines[@]}" -eq 13 ]
  [[ "${lines[0]}" == *"커널 패닉  bad pid 1084, [경로]" ]] || false
  [[ "${lines[1]}" == *"커널 패닉  [1084]: busy timeout[1], (60s)" ]] || false
  [[ "${lines[3]}" == *"macOS가 끔  4번  40초 무응답"* ]] || false
  [[ "${lines[4]}" == *"GPU 멈춤 복구 (다른 앱)"* ]] || false
  [ "${lines[12]}" = "(그 밖에 6건은 뺐어요)" ]
  [[ "$output" != *Secret* ]] || false
}

@test "시스템 멈춤 기록: 폴더가 없거나 비었거나, 깨졌거나, 읽을 수 없어도 보고서는 끝까지 나와요" {
  export AZUR_SYSREPORT_DIR="$TMP/sys"
  run lib system_reports 7
  [ "$output" = "(시스템 보고서 폴더가 없어요)" ]
  mkdir -p "$TMP/sys"
  run lib system_reports 7
  [ "$output" = "(최근 7일 동안 없어요)" ]
  sysrep "$TMP/sys" watchdog 100 40
  f="$(ls "$TMP"/sys/*.ips)"; printf 'not json{' > "$f"
  run "$AZ" report
  [ "$status" -eq 0 ]
  [[ "$output" == *"#### 시스템 멈춤 기록 (최근 14일)"$'\n```\n(읽지 못한 보고서 1개)\n```'* ]] || false
  [ "$(id -u)" = 0 ] && return 0
  chmod 000 "$f"
  run lib system_reports 7
  [ "$output" = "(읽지 못한 보고서 1개)" ]
  chmod 000 "$TMP/sys"
  run lib system_reports 7
  chmod 755 "$TMP/sys"
  [[ "$output" == "(읽을 수 없어요."* ]] || false
}

# ---- 프레임 기록 (frames) ----

# 가짜 넥슨 플러그 기록: 이번 판 게임(AzurPromilia.exe) HUD 줄 100초(길이는 셋째 인자). 마지막 30초만 40FPS(GPU 15ms), 그 앞은 60FPS,
# 10초마다 첫 프레임은 60ms로 튀고 40초째에 1.2초 멈춰요. 넥슨 플러그의 HUD 줄, libMTLHud 알림, Wine 줄이 섞여 있고
# 기록 위치($TMP/hud-mark) 앞에는 지난 판 게임 줄이 있어요. 이름을 주면 모든 줄의 프로그램 이름을 그것으로 (Wine은 "wine")
hud_fixture() { # <기록 파일> [프로그램 이름] [초]
  python3 - "$1" "$TMP/hud-mark" "${2:-}" "${3:-100}" <<'PY'
import sys, time
path, markf, only, secs = sys.argv[1:]
secs = int(secs)
base = time.mktime((2026, 12, 4, 21, 0, 0, 0, 0, -1))
def stamp(t): return time.strftime('%Y-%m-%d %H:%M:%S', time.localtime(t)) + '.%03d' % int((t % 1) * 1000)
def hud(t, name, pid, frame, pairs):
    name = only or name
    return f"{stamp(t)} {name}[{pid}:777] metal-HUD: {frame},5.33,150.05," + ",".join(f"{a:.2f},{b:.2f}" for a, b in pairs) + "\n"
with open(path, 'w') as f:
    for s in range(5):
        f.write(hud(base - 100 + s, 'AzurPromilia.exe', 111, s * 30, [(33.33, 20.0)] * 30))
    f.write('err:   something from wine\n')
    mark = f.tell()
    t, frame = base, 0
    for s in range(secs):
        heavy = s >= secs - 30
        pairs = []
        for k in range(40 if heavy else 60):
            if s % 10 == 0 and k == 0: pairs.append((60.0, 4.0))
            elif s == 40 and k == 30: pairs.append((1200.0, 3.0))
            else: pairs.append((25.0, 15.0) if heavy else (16.67, 6.0))
        t += sum(a for a, _ in pairs) / 1000.0; frame += len(pairs)
        f.write(hud(t, 'AzurPromilia.exe', 222, frame, pairs))
        if s % 7 == 0: f.write(hud(t, 'NexonPlug.exe', 333, frame, [(16.67, 1.0)] * 60))
        if s % 5 == 0: f.write(stamp(t) + ' AzurPromilia.exe[222:777] [libMTLHud] Metric com.apple.hud-stat.fps already exist\n')
open(markf, 'w').write(str(mark))
PY
}

@test "frames: 이번 판 게임의 HUD 줄만 골라 끊김, GPU, 알맞은 FPS 상한을 정리해요" {
  mkdir -p "$AZUR_HOME/logs"
  hud_fixture "$AZUR_HOME/logs/nexonplug.log"
  printf 'engine=default\ncap=\nhz=0\nsem=1\npower=ac\n' > "$AZUR_HOME/.plug-env"
  lib frames_save 1764849600 "$(cat "$TMP/hud-mark")"
  run "$AZ" frames
  [[ "$output" == *"프레임 5,400개"* ]] || false
  [[ "$output" == *"설정: 엔진 default · FPS 상한 없음"* ]] || false
  [[ "$output" == *"튄 프레임"*": 10번"* ]] || false
  [[ "$output" == *"0.25초 넘게 멈춘 프레임: 1번"* ]] || false
  [[ "$output" == *"GPU에 여유가 있어요"* ]] || false
  [[ "$output" == *"## 가장 무거운 1분"* ]] || false
  grep -qE '^  40: +0\.2% / +0\.2%  ← 가장 무거운 1분에도' <<< "$output"
  grep -E '^  60: ' <<< "$output" | grep -vq '←'
  # 원본 줄은 이번 판 게임 것만 (지난 판, 넥슨 플러그, libMTLHud 알림은 빼요)
  gz="$(ls "$AZUR_HOME"/logs/frames-*.hud.gz)"
  run bash -c "gzip -dc '$gz'"
  [[ "$output" == *"AzurPromilia.exe[222:777] metal-HUD:"* ]] || false
  [[ "$output" == *"# env: engine=default"* ]] || false
  [[ "$output" != *"NexonPlug.exe"* ]] || false
  [[ "$output" != *"[111:"* ]] || false
  [[ "$output" != *"libMTLHud"* ]] || false
  # 원본을 다시 분석해도 같은 요약이 나와요
  run "$AZ" frames "$(basename "$gz")"
  [[ "$output" == *"프레임 5,400개"*"  40:   0.2% /   0.2%  ←"* ]] || false
  # 1분 반보다 짧은 기록은 가장 무거운 1분을 따로 보지 않아요
  rm -f "$AZUR_HOME"/logs/frames-*
  hud_fixture "$AZUR_HOME/logs/nexonplug.log" "" 40
  lib frames_save 1764849600 "$(cat "$TMP/hud-mark")"
  run "$AZ" frames
  [[ "$output" == *"프레임 1,800개"* ]] || false
  [[ "$output" != *"가장 무거운 1분"* ]] || false
  grep -qE '^  40: +0\.2%  ← 99% 넘게 지켜요$' <<< "$output"
}

@test "frames: 이름이 wine으로 찍혀도 게임의 프로세스 번호로 골라요" {
  mkdir -p "$AZUR_HOME/logs"
  hud_fixture "$AZUR_HOME/logs/nexonplug.log" wine
  lib frames_save 1764849600 "$(cat "$TMP/hud-mark")"
  run bash -c "ls '$AZUR_HOME'/logs/frames-* 2>/dev/null | wc -l"
  [ "$(echo "$output" | tr -d ' ')" = 0 ]
  lib frames_save 1764849600 "$(cat "$TMP/hud-mark")" 222
  run "$AZ" frames
  [[ "$output" == *"· AzurPromilia.exe"*"프레임 5,400개"* ]] || false
  run bash -c "gzip -dc '$AZUR_HOME'/logs/frames-*.hud.gz"
  [[ "$output" == *"wine[222:777] metal-HUD:"* ]] || false
  [[ "$output" != *"[333:"* ]] || false
  [[ "$output" == *"# exe: AzurPromilia.exe"* ]] || false
}

@test "frames: 상한을 건 기록은 그보다 높은 상한을 따지지 않고, 기록이 없으면 아무것도 남기지 않아요" {
  mkdir -p "$AZUR_HOME/logs"
  hud_fixture "$AZUR_HOME/logs/nexonplug.log"
  printf 'cap=60\nhz=120\n' > "$AZUR_HOME/.plug-env"
  lib frames_save 1764849600 "$(cat "$TMP/hud-mark")"
  run "$AZ" frames
  [[ "$output" == *"FPS 상한 60 · 화면 120Hz"* ]] || false
  [[ "$output" == *"상한 60을 건 기록이라"* ]] || false
  [[ "$output" != *" 120: "* ]] || false
  [[ "$output" == *"  60: "* ]] || false
  # HUD 줄이 없는 기록 (프레임 기록을 켜지 않았어요)
  rm -f "$AZUR_HOME"/logs/frames-*
  echo "err:   nothing here" > "$AZUR_HOME/logs/nexonplug.log"
  lib frames_save 1764849600 0
  run bash -c "ls '$AZUR_HOME'/logs/frames-* 2>/dev/null | wc -l"
  [ "$(echo "$output" | tr -d ' ')" = 0 ]
  run "$AZ" frames
  [[ "$output" == *"아직 프레임 기록이 없어요"* ]] || false
}

@test "frames: 최근 기록 5개만 남겨요" {
  mkdir -p "$AZUR_HOME/logs"
  for i in 1 2 3 4 5 6; do
    : > "$AZUR_HOME/logs/frames-2026120${i}-000000.txt"; : > "$AZUR_HOME/logs/frames-2026120${i}-000000.hud.gz"
    touch -t "20261201000${i}" "$AZUR_HOME/logs/frames-2026120${i}-000000.txt"
  done
  hud_fixture "$AZUR_HOME/logs/nexonplug.log"
  lib frames_save 1764849600 "$(cat "$TMP/hud-mark")"
  run bash -c "ls '$AZUR_HOME'/logs/frames-*.txt | wc -l"
  [ "$(echo "$output" | tr -d ' ')" = 5 ]
  [ ! -f "$AZUR_HOME/logs/frames-20261201-000000.txt" ]
  [ ! -f "$AZUR_HOME/logs/frames-20261201-000000.hud.gz" ]
  [ -f "$AZUR_HOME/logs/frames-20261206-000000.txt" ]
}

@test "frames on/off: HUD와 기록 환경 변수를 넘기고, 실행 값을 적어 둬요" {
  env_wine
  run launch_env
  [[ "$output" != *"MTL_HUD_LOG_ENABLED"* ]] || false
  [[ "$output" == *"MTL_HUD_ENABLED=0"* ]] || false
  [ ! -f "$AZUR_HOME/.plug-env" ]
  run "$AZ" frames on
  [[ "$output" == *"프레임 기록을 켰어요"* ]] || false
  [ "$("$AZ" get frame_log)" = 1 ]
  "$AZ" set custom_fps 1
  "$AZ" set fps 60
  run launch_env
  [[ "$output" == *"MTL_HUD_ENABLED=1"* ]] || false
  [[ "$output" == *"MTL_HUD_LOG_ENABLED=1"* ]] || false
  [[ "$output" == *"DXMT_PACING_LOG=1"* ]] || false
  grep -qx 'cap=60' "$AZUR_HOME/.plug-env"
  grep -qx 'engine=default' "$AZUR_HOME/.plug-env"
  run "$AZ" frames off
  [ "$("$AZ" get frame_log)" = 0 ]
  run launch_env
  [[ "$output" != *"MTL_HUD_LOG_ENABLED"* ]] || false
  [ ! -f "$AZUR_HOME/.plug-env" ]
}

@test "문제 보고: 프레임 요약을 넣고, 넥슨 플러그 기록의 HUD 줄은 빼요" {
  mkdir -p "$AZUR_HOME/logs"
  hud_fixture "$AZUR_HOME/logs/nexonplug.log"
  echo "err:   last real plug line" >> "$AZUR_HOME/logs/nexonplug.log"
  python3 -c "import sys; open(sys.argv[1],'a').write(''.join('2026-12-04 21:02:%02d.000 NexonPlug.exe[333:777] metal-HUD: 1,1,1,16.67,5.0\n' % i for i in range(40)))" "$AZUR_HOME/logs/nexonplug.log"
  lib frames_save 1764849600 "$(cat "$TMP/hud-mark")"
  run "$AZ" report
  [[ "$output" == *"#### 프레임 기록 (가장 최근"*"프레임 5,400개"* ]] || false
  [[ "$output" != *"## 10초마다"* ]] || false
  [[ "$output" == *"#### nexonplug.log (마지막 30줄)"*"last real plug line"* ]] || false
  [[ "$output" != *"metal-HUD:"* ]] || false
}

@test "frames: 가변 주사율 화면이면 나누어떨어지지 않는 상한(80, 48)도 보고, GPU는 사용률로 판단해요" {
  mkdir -p "$AZUR_HOME/logs"
  # 120Hz ProMotion 전체 화면처럼 12.5ms, 20.8ms 간격이 섞인 100초 (GPU는 간격의 90%)
  python3 - "$AZUR_HOME/logs/nexonplug.log" <<'PY'
import sys, time
base = time.mktime((2026, 12, 4, 21, 0, 0, 0, 0, -1))
cyc = [12.5, 20.83, 16.67]
with open(sys.argv[1], 'w') as f:
    t = base
    for s in range(100):
        pairs = [(cyc[k % 3], cyc[k % 3] * 0.9) for k in range(60)]
        t += sum(a for a, _ in pairs) / 1000.0
        st = time.strftime('%Y-%m-%d %H:%M:%S', time.localtime(t)) + '.%03d' % int((t % 1) * 1000)
        f.write(f"{st} AzurPromilia.exe[222:7] metal-HUD: {s},1,1," + ",".join(f"{a:.2f},{b:.2f}" for a, b in pairs) + "\n")
PY
  printf 'cap=\nhz=120\n' > "$AZUR_HOME/.plug-env"
  lib frames_save 1764849600 0 222
  run "$AZ" frames
  [[ "$output" == *"가변 주사율"* ]] || false
  grep -qE '^  80: ' <<< "$output"
  grep -qE '^  48: ' <<< "$output"
  [[ "$output" == *"사용률 90%. GPU가 거의 쉬지 않아요"* ]] || false
  # 고정 주사율 기록(간격이 8.3ms의 배수)에는 나누어떨어지는 값만 나와요
  rm -f "$AZUR_HOME"/logs/frames-*
  hud_fixture "$AZUR_HOME/logs/nexonplug.log"
  lib frames_save 1764849600 "$(cat "$TMP/hud-mark")"
  run "$AZ" frames
  [[ "$output" == *"화면 120Hz를 고르게 나누는 값만 봐요"* ]] || false
  run grep -qE '^  (80|48): ' <<< "$output"
  [ "$status" -ne 0 ]
}

@test "frames: HUD가 GPU 시간을 재지 못한 줄과 강제 종료를 시작한 뒤는 빼요 (원본 줄은 남기고 다시 분석해도 같아요)" {
  mkdir -p "$AZUR_HOME/logs"
  hud_fixture "$AZUR_HOME/logs/nexonplug.log"
  # 10~19초째 게임 줄은 GPU가 모두 0.00 (HUD가 못 잼), 강제 종료는 95초째 줄의 시각에 시작했어요
  python3 - "$AZUR_HOME/logs/nexonplug.log" "$AZUR_HOME/.frames-cut" <<'PY'
import sys, time
path, cutf = sys.argv[1:]
lines = open(path).read().split('\n')
game = [i for i, l in enumerate(lines) if 'AzurPromilia.exe[222:' in l and 'metal-HUD:' in l]
for i in game[10:20]:
    head, _, vals = lines[i].partition('metal-HUD: ')
    v = vals.split(',')
    v[4::2] = ['0.00'] * len(v[4::2])
    lines[i] = head + 'metal-HUD: ' + ','.join(v)
open(path, 'w').write('\n'.join(lines))
open(cutf, 'w').write(str(int(time.mktime(time.strptime(lines[game[95]][:19], '%Y-%m-%d %H:%M:%S')))))
PY
  lib frames_save 1764849600 "$(cat "$TMP/hud-mark")"
  [ ! -f "$AZUR_HOME/.frames-cut" ]
  run "$AZ" frames
  [[ "$output" == *"프레임 4,600개"* ]] || false
  [[ "$output" == *"HUD가 GPU 시간을 재지 못한 10초"* ]] || false
  [[ "$output" == *"에 강제 종료를 시작해서 그 뒤는 뺐어요"* ]] || false
  gz="$(ls "$AZUR_HOME"/logs/frames-*.hud.gz)"
  [ "$(gzip -dc "$gz" | grep -c 'metal-HUD:')" = 100 ]
  run "$AZ" frames "$(basename "$gz")"
  [[ "$output" == *"프레임 4,600개"*"강제 종료를 시작해서"* ]] || false
  # 지난 판에 남은 강제 종료 시각(이번 판보다 앞)은 쓰지 않아요
  rm -f "$AZUR_HOME"/logs/frames-*
  echo 1700000000 > "$AZUR_HOME/.frames-cut"
  lib frames_save 1764849600 "$(cat "$TMP/hud-mark")"
  run "$AZ" frames
  [[ "$output" == *"프레임 4,800개"* ]] || false
  [[ "$output" != *"강제 종료"* ]] || false
}

@test "frames: 창이 안 보여서 프레임을 낮춘 동안은 빼요 (표시 줄은 원본에 남기고 다시 분석해도 같아요)" {
  mkdir -p "$AZUR_HOME/logs"
  # 62 FPS 40초 → 가려져서 30 FPS 20초 → 15 FPS 20초 → 다시 보여서 62 FPS 40초. 넥슨 플러그의 표시 줄은 상관없어요.
  python3 - "$AZUR_HOME/logs/nexonplug.log" <<'PY'
import sys, time
t = time.mktime((2026, 12, 4, 21, 0, 0, 0, 0, -1))
n = 0
def st(): return time.strftime('%Y-%m-%d %H:%M:%S', time.localtime(t)) + '.%03d' % int((t % 1) * 1000)
with open(sys.argv[1], 'w') as f:
    def second(iv, count):
        global t, n
        t += iv * count / 1000.0; n += 1
        f.write(f"{st()} AzurPromilia.exe[222:7] metal-HUD: {n},1,1," + ",".join(f"{iv:.2f},5.00" for _ in range(count)) + "\n")
    def mark(what, who="AzurPromilia.exe[222:9]"):
        f.write(f"{st()} {who} azur hidden-fps: window {what}\n")
    for _ in range(40): second(16.1, 62)
    mark("not visible, 30 frames a second", "NexonPlug.exe[333:5]")
    mark("not visible, 30 frames a second")
    for _ in range(20): second(33.33, 30)
    mark("not visible, 15 frames a second")
    for _ in range(20): second(66.67, 15)
    mark("visible again")
    for _ in range(40): second(16.1, 62)
PY
  printf 'cap=\nhz=60\n' > "$AZUR_HOME/.plug-env"
  lib frames_save 1764849600 0 222
  run "$AZ" frames
  # 4,960개 가운데 표시 2초 앞부터(125개)와 다시 보인 뒤 0.1초(6개)까지 뺀 4,829개. 낮춘 프레임(33ms, 67ms)은 하나도 안 남아요.
  [[ "$output" == *"프레임 4,829개 · 평균 62.1 FPS"* ]] || false
  [[ "$output" == *"게임 창이 안 보여서 프레임을 낮춘 40초(1번, "* ]] || false
  [[ "$output" == *"가장 긴 것 16.1ms"* ]] || false
  gz="$(ls "$AZUR_HOME"/logs/frames-*.hud.gz)"
  [ "$(gzip -dc "$gz" | grep -c 'azur hidden-fps: window')" = 3 ]   # 게임의 표시 줄만 (넥슨 플러그 것은 빼고)
  run "$AZ" frames "$(basename "$gz")"
  [[ "$output" == *"프레임 4,829개 · 평균 62.1 FPS"*"프레임을 낮춘 40초(1번, "* ]] || false
}

@test "frames: 가장 무거운 1분은 GPU가 한가한 로딩보다 전투에서 고르고, 99%를 지키는 상한이 없으면 95%를 알려 줘요" {
  mkdir -p "$AZUR_HOME/logs"
  # 상한 48 · 120Hz: 로딩 60초(30 FPS, GPU 3ms) → 필드 80초(48 FPS, GPU 7ms) → 전투 60초(1초에 20.8ms 34개, 29.2ms 7개, 41.7ms 1개, GPU 15ms)
  python3 - "$AZUR_HOME/logs/nexonplug.log" <<'PY'
import sys, time
base = time.mktime((2026, 12, 4, 21, 0, 0, 0, 0, -1))
with open(sys.argv[1], 'w') as f:
    t = base
    for s in range(200):
        if s < 60: pairs = [(33.33, 3.0)] * 30
        elif s < 140: pairs = [(20.83, 7.0)] * 48
        else: pairs = [(20.83, 15.0)] * 34 + [(29.17, 15.0)] * 7 + [(41.67, 15.0)]
        t += sum(a for a, _ in pairs) / 1000.0
        st = time.strftime('%Y-%m-%d %H:%M:%S', time.localtime(t)) + '.%03d' % int((t % 1) * 1000)
        f.write(f"{st} AzurPromilia.exe[222:7] metal-HUD: {s + 1},1,1," + ",".join(f"{a:.2f},{b:.2f}" for a, b in pairs) + "\n")
PY
  printf 'cap=48\nhz=120\n' > "$AZUR_HOME/.plug-env"
  lib frames_save 1764849600 0 222
  run "$AZ" frames
  grep -A2 '^## 가장 무거운 1분' <<< "$output" | grep -q 'GPU 시간: 중간 15.0ms'
  # 상한 시간 안에 나온 프레임이 90%가 안 되면 "상한에 붙어 있다"고 하지 않아요
  [[ "$output" != *"붙어 있어서"* ]] || false
  grep -qE '^  30: +[0-9.]+% / +2\.4%  ← 가장 무거운 1분에도 95% 넘게 지켜요$' <<< "$output"
  [[ "$output" == *"99% 넘게 지키는 상한은 없어요."* ]] || false
  grep -E '^  40: ' <<< "$output" | grep -vq '←'
}

@test "시험 엔진 실험: 끈 뒤와 안전하게 켤 때만 기본값 파일을 건너뛰라고 넘기고, 직접 준 값이 이겨요" {
  env_wine
  unset AZUR_NO_ENGINE_DEFAULTS AZUR_SAFE
  nodef() { grep -c '^AZUR_NO_ENGINE_DEFAULTS=' <<< "$output" || true; }   # bats가 내보내는 테스트 이름과 안 섞이게 줄 머리로 봐요
  echo "2026-12-05 03:00:00 hang-x.txt" > "$AZUR_HOME/.test-engine-auto-off"
  run launch_env   # 기본 엔진에서는 꺼 둔 표시가 있어도 넘기지 않아요
  [ "$(nodef)" = 0 ]
  echo "test $(lib eval 'engine_spec test; echo "$E_REV"')" > "$AZUR_HOME/wine/.azur-engine"
  [ "$(lib engine_installed)" = test ]
  run launch_env
  grep -qx 'AZUR_NO_ENGINE_DEFAULTS=1' <<< "$output"
  grep -q '^test_off=1$' "$AZUR_HOME/.plug-env" 2>/dev/null || [ ! -f "$AZUR_HOME/.plug-env" ]
  rm -f "$AZUR_HOME/.test-engine-auto-off"
  run launch_env
  [ "$(nodef)" = 0 ]
  AZUR_SAFE=1 run launch_env
  grep -qx 'AZUR_NO_ENGINE_DEFAULTS=1' <<< "$output"
  AZUR_NO_ENGINE_DEFAULTS=yes run launch_env
  grep -qx 'AZUR_NO_ENGINE_DEFAULTS=yes' <<< "$output"
}

@test "시험 엔진 실험: 켠 채 굳거나 충돌하면 다음 실행부터 끄고 live로 알리고, 시험 엔진을 다시 고르면 다시 켜요" {
  fake_engine_home
  fake_overlay test "test-metal"
  az_fake cmd_engine test >/dev/null
  [ "$(az_fake engine_installed)" = test ]
  mkdir -p "$AZUR_HOME/logs"
  echo "### 게임 진단" > "$AZUR_HOME/logs/hang-20261205-030000.txt"
  date +%s > "$AZUR_HOME/.safe-session"   # 안전하게 켠 판은 이미 꺼진 채 돌았어요
  run az_fake test_engine_auto_off "$AZUR_HOME/logs/hang-20261205-030000.txt" 굳어서
  [ "$status" = 1 ]
  [ ! -f "$AZUR_HOME/.test-engine-auto-off" ]
  rm -f "$AZUR_HOME/.safe-session"
  az_fake test_engine_auto_off "$AZUR_HOME/logs/hang-20261205-030000.txt" 굳어서   # 껐으면 0(알림에 한 마디)
  grep -q " hang-20261205-030000.txt$" "$AZUR_HOME/.test-engine-auto-off"
  grep -q "시험 엔진의 실험을 켠 채 굳어서 다음 실행부터 껐어요" "$AZUR_HOME/logs/stalls.log"
  grep -q "자동으로 껐어요" "$AZUR_HOME/logs/hang-20261205-030000.txt"
  run az_fake cmd_live
  [[ "$output" == *"testoff=yes"* ]] || false
  az_fake cmd_engine test >/dev/null   # 다시 고르면 다시 켜요
  [ ! -f "$AZUR_HOME/.test-engine-auto-off" ]
  run az_fake cmd_live
  [[ "$output" == *"testoff=no"* ]] || false
  # 켜 둔 실험이 없는 꾸러미(주석만)면 아무것도 하지 않아요
  echo "# nothing on" > "$AZUR_HOME/wine/share/wine/azur-engine.env"
  run az_fake test_engine_auto_off "$AZUR_HOME/logs/hang-20261205-030000.txt" 충돌해서
  [ "$status" = 1 ]
  [ ! -f "$AZUR_HOME/.test-engine-auto-off" ]
}

# ---- 넥슨 서버가 응답하지 않아 로딩에서 멈춤 ----
# 게임 기록(Player.log) 흉내: net_log <파일> <줄...>
net_log() { local f="$1"; shift; printf '%s\n' "$@" > "$f"; }
NS_START='[Important]-[Login]-[NetSupport] 请求开始 URL:https://ap-prd-version.nexon.com/version/client/v1_0/patch attempt:'
NS_FAIL='[Error]-[None]-Request Failed : StatusCode: 0, Message: Connection Timed Out!, Content: , StackTrace:   at Azur.Gameplay.Core.Net.NetSupport.RequestUrlByTask (System.String url)'
NS_OK='[Important]-[Login]-[NetSupport] 请求成功 URL:https://ap-prd-version.nexon.com/version/client/v1_0/patch {"api":"x"}'
NS_503='[Error]-[None]-Request Failed : StatusCode: 503, Message: Service Unavailable, Content: , StackTrace:   at Azur.Gameplay.Core.Net.NetSupport.RequestUrlByTask (System.String url)'

@test "서버 응답 없음: 연결 실패 뒤로 요청이 끝나지 않거나 마지막 시도까지 실패하면 알아채요" {
  local f="$TMP/Player.log"
  # 2026-12-04 실측 모양: 세 번 실패하고 네 번째 시도가 끝나지 않음 (그 뒤로는 다른 기록만)
  net_log "$f" "${NS_START}0/3" "$NS_FAIL" "${NS_START}1/3" "$NS_FAIL" "${NS_START}2/3" "$NS_FAIL" "${NS_START}3/3" '[ApplicationFocusEvent] CONSTRAINT'
  run lib net_stuck "$f"
  [ "$status" -eq 0 ]
  [ "$output" = "ap-prd-version.nexon.com 7" ]
  # 실패 뒤 다시 묻는 중: 감시가 30초 동안 그대로인지 봐요 (요청 기록 수가 바뀌면 처음부터)
  net_log "$f" "${NS_START}0/3" "$NS_FAIL" "${NS_START}1/3"
  run lib net_stuck "$f"
  [ "$status" -eq 0 ]
  [ "$output" = "ap-prd-version.nexon.com 3" ]
  # 마지막 시도까지 실패하고 더 묻지 않음
  net_log "$f" "${NS_START}0/3" "$NS_FAIL" "${NS_START}1/3" "$NS_FAIL" "${NS_START}2/3" "$NS_FAIL"
  run lib net_stuck "$f"
  [ "$status" -eq 0 ]
  # 시도가 남은 실패, 다시 물어서 성공, 실패 없이 진행 중, 서버가 답한 실패(점검 등), 요청 없음, 기록 없음은 아니에요
  net_log "$f" "${NS_START}0/3" "$NS_FAIL"; run lib net_stuck "$f"; [ "$status" -ne 0 ]
  net_log "$f" "${NS_START}0/3" "$NS_FAIL" "${NS_START}1/3" "$NS_OK"; run lib net_stuck "$f"; [ "$status" -ne 0 ]
  net_log "$f" "${NS_START}0/3"; run lib net_stuck "$f"; [ "$status" -ne 0 ]
  net_log "$f" "${NS_START}0/3" "$NS_503" "${NS_START}1/3"; run lib net_stuck "$f"; [ "$status" -ne 0 ]
  net_log "$f" 'nothing here'; run lib net_stuck "$f"; [ "$status" -ne 0 ]
  run lib net_stuck "$TMP/none.log"; [ "$status" -ne 0 ]
}

@test "서버 응답 없음: 처음에는 적고 알린 뒤 새로 켜고, 30분 안에 또 그러면 알리기만 해요" {
  mkdir -p "$AZUR_HOME/logs"
  local now q='osascript() { :; };'   # 맥 알림은 띄우지 않아요
  now=$(date +%s)
  run lib eval "$q net_restart ap-prd-version.nexon.com $((now - 80)) $now"
  [ "$status" -eq 0 ]
  [ "$(cat "$AZUR_HOME/.net-restart")" = "$now" ]
  grep -qE ' net 80 ap-prd-version\.nexon\.com$' "$AZUR_HOME/logs/launches.log"
  grep -q '응답하지 않아 게임이 로딩에서 멈췄어요' "$AZUR_HOME/logs/stalls.log"
  run lib eval "$q net_restart ap-prd-version.nexon.com $((now + 100)) $((now + 200))"
  [ "$status" -ne 0 ]
  [ "$(wc -l < "$AZUR_HOME/logs/launches.log" | tr -d ' ')" = 1 ]
  grep -q '이번에는 다시 켜지 않았어요' "$AZUR_HOME/logs/stalls.log"
  # 30분이 지나면 다시 새로 켜요
  run lib eval "$q net_restart ap-prd-version.nexon.com $((now + 1800)) $((now + 1900))"
  [ "$status" -eq 0 ]
  # 실행 기록에는 "서버 응답 없어 새로 켬"으로 보이고, 연달아 꺼짐(trouble)에는 세지 않아요
  run lib launch_recent 1
  [[ "$output" == *"서버 응답 없어 새로 켬"* ]] || false
  printf '%s crash 10\n%s net 80 x\n' "$now" "$now" >> "$AZUR_HOME/logs/launches.log"
  run lib launch_trouble
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "서버 응답 없음: 감시는 같은 상태가 30초 넘게 그대로일 때 게임마다 한 번만 새로 켜요" {
  local f="$TMP/Player.log" s
  net_log "$f" "${NS_START}0/3" "$NS_FAIL" "${NS_START}1/3"
  s=$(( $(stat -f %m "$f") - 100 ))   # 게임을 켠 시각 (기록은 그 뒤에 써졌어요)
  cat > "$TMP/tick.sh" <<SH
net_seen='' net_since=0 net_done='' net_host=''
t() { if net_tick "\$1" $s "\$2" '$f'; then echo "\$2 yes \$net_host"; else echo "\$2 no"; fi; }
t 42 $((s + 10)); t 42 $((s + 100)); t 42 $((s + 120)); t 42 $((s + 130)); t 42 $((s + 133))
t 43 $((s + 140))
printf '%s\n' '${NS_START}2/3' >> '$f'
t 43 $((s + 150)); t 43 $((s + 175)); t 43 $((s + 181)); t 44 $((s + 700))
m=\$(stat -f %m '$f')
if net_tick 45 \$((m + 100)) \$((m + 150)) '$f'; then echo late-yes; else echo late-no; fi
SH
  run lib eval ". '$TMP/tick.sh'"
  [ "$status" -eq 0 ]
  # 켠 지 20초 전, 처음 본 때, 20초째는 아니고 30초째에 새로 켜요. 같은 게임은 다시 안 켜요.
  # 다음 게임에서 요청이 하나 더 움직이면 처음부터 세요. 켠 지 10분 뒤와 지난 판의 기록은 보지 않아요.
  [ "${lines[*]}" = "$((s + 10)) no $((s + 100)) no $((s + 120)) no $((s + 130)) yes ap-prd-version.nexon.com $((s + 133)) no $((s + 140)) no $((s + 150)) no $((s + 175)) no $((s + 181)) yes ap-prd-version.nexon.com $((s + 700)) no late-no" ]
}

@test "vprot_fast: 기본은 꺼서 넘기고, 켠 설정·직접 준 값·안전하게 켜기를 따라요" {
  env_wine
  unset WINE_AZUR_VPROT_FAST AZUR_SAFE
  [ "$("$AZ" get vprot_fast)" = 0 ]
  run launch_env
  [[ "$output" == *"WINE_AZUR_VPROT_FAST=0"* ]] || false
  WINE_AZUR_VPROT_FAST=1 run launch_env
  [[ "$output" == *"WINE_AZUR_VPROT_FAST=1"* ]] || false
  "$AZ" set vprot_fast 1
  run launch_env
  [[ "$output" == *"WINE_AZUR_VPROT_FAST=1"* ]] || false
  WINE_AZUR_VPROT_FAST=0 run launch_env
  [[ "$output" == *"WINE_AZUR_VPROT_FAST=0"* ]] || false
  export AZUR_SAFE=1
  run launch_env
  [[ "$output" == *"WINE_AZUR_VPROT_FAST=0"* ]] || false
  [ "$("$AZ" get vprot_fast)" = 1 ]   # 저장된 설정은 그대로예요
  run "$AZ" set vprot_fast 2
  [ "$status" -ne 0 ]
}

@test "vprot_fast: 켠 채 굳거나 충돌하면 다음 실행부터 끄고 live로 알려요 (안전하게 켠 판은 그대로)" {
  mkdir -p "$AZUR_HOME/logs"
  echo "### 충돌 진단" > "$AZUR_HOME/logs/crash-20261205-010000.txt"
  "$AZ" set vprot_fast 1
  date +%s > "$AZUR_HOME/.safe-session"
  lib vprot_fast_auto_off "$AZUR_HOME/logs/crash-20261205-010000.txt" 충돌해서
  [ "$("$AZ" get vprot_fast)" = 1 ]
  [ ! -f "$AZUR_HOME/.vprot-fast-auto-off" ]
  rm -f "$AZUR_HOME/.safe-session"
  lib vprot_fast_auto_off "$AZUR_HOME/logs/crash-20261205-010000.txt" 충돌해서
  [ "$("$AZ" get vprot_fast)" = 0 ]
  grep -q " crash-20261205-010000.txt$" "$AZUR_HOME/.vprot-fast-auto-off"
  grep -q "vprot_fast.*충돌해서 다음 실행부터 껐어요" "$AZUR_HOME/logs/stalls.log"
  grep -q "자동으로 껐어요" "$AZUR_HOME/logs/crash-20261205-010000.txt"
  run "$AZ" live
  [[ "$output" == *"semoff=no vprotoff=yes crash="* ]] || false
  # 다시 켜면 알리지 않아요. 꺼진 설정에서는 아무것도 하지 않아요
  "$AZ" set vprot_fast 1
  run "$AZ" live
  [[ "$output" == *"vprotoff=no"* ]] || false
  "$AZ" set vprot_fast 0; rm -f "$AZUR_HOME/.vprot-fast-auto-off"
  lib vprot_fast_auto_off "$AZUR_HOME/logs/crash-20261205-010000.txt" 굳어서
  [ ! -f "$AZUR_HOME/.vprot-fast-auto-off" ]
}

@test "build-runtime.sh fetch: 고정한 sha256과 다른 소스는 풀지 않고, 고정값이 없는 버전은 값을 줘야 받아들여요" {
  local script="$BATS_TEST_DIRNAME/../runtime/build-runtime.sh" w="$TMP/work"
  [[ "$w" != *" "* ]] || skip "임시 폴더 경로에 공백이 있어요"
  mkdir -p "$w"
  # 이미 받아 둔 파일이 있으면 네트워크를 쓰지 않아요. 내용이 다르면 풀지 않고 이름을 바꿔 둬요.
  printf 'not the real source\n' > "$w/crossover-sources-26.3.0.tar.gz"
  run env WORK="$w" CX_VER=26.3.0 CX_SHA256= bash "$script" fetch
  [ "$status" -ne 0 ]
  [[ "$output" == *"is not the pinned file"* ]] || false
  [ ! -e "$w/crossover-sources-26.3.0.tar.gz" ] && [ -f "$w/crossover-sources-26.3.0.tar.gz.rejected" ]
  [ ! -d "$w/wine-src" ]
  # 고정값이 없는 버전은 값을 주기 전에는 풀지 않아요
  mkdir -p "$TMP/s/sources/wine"; echo wine-99 > "$TMP/s/sources/wine/VERSION"
  tar -czf "$w/crossover-sources-99.0.0.tar.gz" -C "$TMP/s" sources
  run env WORK="$w" CX_VER=99.0.0 CX_SHA256= bash "$script" fetch
  [ "$status" -ne 0 ]
  [[ "$output" == *"has no pinned sha256"* ]] || false
  [[ "$output" == *"CX_SHA256"* ]] || false
  [ ! -d "$w/wine-src" ] && [ -f "$w/crossover-sources-99.0.0.tar.gz" ]
  # 준 값과 같으면 풀어요 (가짜 소스라 그 뒤 패치 단계는 실패해요)
  run env WORK="$w" CX_VER=99.0.0 CX_SHA256="$(shasum -a 256 "$w/crossover-sources-99.0.0.tar.gz" | cut -d' ' -f1)" bash "$script" fetch
  [[ "$output" == *"crossover-sources-99.0.0.tar.gz sha256 ok"* ]] || false
  [[ "$output" == *"Wine source: wine-99"* ]] || false
}

# ---- 폴더 지우기 (safe_rm) ----

@test "safe_rm: 빈 경로, 상대 경로, .., 홈과 큰 폴더, 허용 밖 경로는 지우지 않고 멈춰요" {
  export HOME="$TMP/home"; mkdir -p "$HOME/Library/Caches" "$HOME/keep"
  local bad
  for bad in "" "rel/x" "/" "$HOME" "$HOME/" "$HOME//" "$HOME/Library" "$HOME/Library/Caches" "$HOME/keep/../keep" "$HOME/./keep" "/Users" "/Applications/Foo.app" "/Volumes/Ext"; do
    run lib safe_rm "$bad"
    [ "$status" -ne 0 ] || { echo "지워졌어요: '$bad'"; false; }
    [[ "$output" == *"멈췄어요"* ]] || false
  done
  [ -d "$HOME/keep" ] && [ -d "$HOME/Library/Caches" ]
  # 여러 개 중 하나라도 이상하면 그 앞까지만 지우고 멈춰요
  mkdir -p "$HOME/a" "$HOME/b"
  run lib safe_rm "$HOME/a" "" "$HOME/b"
  [ "$status" -ne 0 ] && [ ! -e "$HOME/a" ] && [ -d "$HOME/b" ]
}

@test "safe_rm: 홈 아래와 임시 폴더 아래는 지워요 (빈칸, 끝의 /, 없는 경로도)" {
  export HOME="$TMP/home"; mkdir -p "$HOME/x y/z" "$HOME/w"
  run lib safe_rm "$HOME/x y" "$HOME/w/" "$HOME/none"
  [ "$status" -eq 0 ] && [ ! -e "$HOME/x y" ] && [ ! -e "$HOME/w" ]
  local t; t="$(mktemp -d)"; mkdir -p "$t/in"
  run lib safe_rm "$t"
  [ "$status" -eq 0 ] && [ ! -e "$t" ]
}

# ---- 받은 Windows 실행 파일 서명 (경고만) ----

@test "sig_check: 서명을 확인하지 못해도 멈추지 않고 경고와 기록만 남겨요" {
  mkdir -p "$TMP/x"; printf 'not a pe' > "$TMP/x/NGM.exe"
  run lib sig_check "$TMP/x/NGM.exe" NEXON
  [ "$status" -eq 0 ]
  [[ "$output" == *"@note 주의: NGM.exe의 서명을 확인하지 못했어요"* ]] || false
  grep -q 'NGM.exe: ' "$AZUR_HOME/logs/signature.log"
  # 서명 없는 PE
  python3 -c 'import struct,sys; d=bytearray(512); d[0:2]=b"MZ"; struct.pack_into("<I",d,0x3c,64); d[64:68]=b"PE\0\0"; struct.pack_into("<H",d,88,0x20b); open(sys.argv[1],"wb").write(d)' "$TMP/x/u.exe"
  run python3 -I "$BATS_TEST_DIRNAME/../pe_sigcheck.py" "$TMP/x/u.exe" NEXON
  [ "$status" -eq 2 ] && [ "${lines[0]}" = unsigned ]
}

# ---- 저장 공간 정리 ----

@test "cleanup: 옛 런타임·엔진 꾸러미, 지난 진단, 옛 셰이더 캐시만 고르고, 지금 쓰는 것은 남겨요" {
  local cur old_hang sc
  cur="$(lib bash -c 'echo "$RUNTIME_NAME"')"
  mkdir -p "$AZUR_HOME/cache" "$AZUR_HOME/logs" "$AZUR_HOME/engine-packages" "$AZUR_HOME/.update"
  head -c 2048 /dev/zero > "$AZUR_HOME/cache/$cur.tar.xz"
  head -c 4096 /dev/zero > "$AZUR_HOME/cache/azur-runtime-old-p9.tar.xz"
  head -c 4096 /dev/zero > "$AZUR_HOME/cache/azur-engine-overlay-old.tar.xz"
  : > "$AZUR_HOME/engine-packages/azur-engine-overlay-old-p13.tar.xz"; : > "$AZUR_HOME/engine-packages/notes.txt"
  local lite; lite="$(lib eval 'engine_spec lite; basename "$E_FILE"')"
  : > "$AZUR_HOME/engine-packages/$lite"
  : > "$AZUR_HOME/logs/hang-20261101-000000.txt"; touch -t 202611010000 "$AZUR_HOME/logs/hang-20261101-000000.txt"
  : > "$AZUR_HOME/logs/hang-new.txt"; : > "$AZUR_HOME/logs/setup.log"; touch -t 202611010000 "$AZUR_HOME/logs/setup.log"
  sc="$TMP/ucache/dxmt/AzurPromilia.exe"; mkdir -p "$sc"
  head -c 4096 /dev/zero > "$sc/shaders_18.db"; : > "$sc/shaders_18.db-wal"; touch -t 202611010000 "$sc/shaders_18.db" "$sc/shaders_18.db-wal"
  : > "$sc/shaders_32.db"; : > "$sc/shaders_32.db-wal"
  export AZUR_USER_CACHE_DIR="$TMP/ucache"

  run lib cmd_cleanup
  echo "$output"
  [ "$status" -eq 0 ]
  [[ "$output" == *"item runtime "* ]] && [[ "$output" == *"item engines "* ]] && [[ "$output" == *"item logs "* ]] || false
  [[ "$output" == *"item shaders "* ]] && [[ "$output" == *"item leftovers "* ]] && [[ "$output" == *"total "* ]] || false
  [ -e "$AZUR_HOME/cache/azur-runtime-old-p9.tar.xz" ]   # 보기만 해서는 지우지 않아요

  run lib eval 'cmd_running() { echo no; }; cmd_cleanup --apply'
  [ "$status" -eq 0 ]
  [[ "$output" == "정리했어요: "* ]] || false
  [ ! -e "$AZUR_HOME/cache/azur-runtime-old-p9.tar.xz" ] && [ -e "$AZUR_HOME/cache/$cur.tar.xz" ]
  [ ! -e "$AZUR_HOME/cache/azur-engine-overlay-old.tar.xz" ] && [ ! -e "$AZUR_HOME/engine-packages/azur-engine-overlay-old-p13.tar.xz" ] && [ -e "$AZUR_HOME/engine-packages/$lite" ] && [ -e "$AZUR_HOME/engine-packages/notes.txt" ] && [ ! -e "$AZUR_HOME/.update" ]
  [ ! -e "$AZUR_HOME/logs/hang-20261101-000000.txt" ] && [ -e "$AZUR_HOME/logs/hang-new.txt" ] && [ -e "$AZUR_HOME/logs/setup.log" ]
  [ ! -e "$sc/shaders_18.db" ] && [ ! -e "$sc/shaders_18.db-wal" ] && [ -e "$sc/shaders_32.db" ] && [ -e "$sc/shaders_32.db-wal" ]
  run lib cmd_cleanup
  [ "$output" = "total 0" ]
  # 게임이 켜져 있으면 지우지 않아요, 모르는 항목은 멈춰요
  run lib eval 'cmd_running() { echo yes; }; cmd_cleanup --apply'
  [ "$status" -ne 0 ]
  run lib cmd_cleanup --apply prefix
  [ "$status" -ne 0 ] && [[ "$output" == *"모르는 항목"* ]] || false
}

# 게임 감시를 가짜 넥슨 플러그·게임으로 돌려요. $T/plug, $T/game 파일에 틱마다의 상태(1=보임, 0=안 보임)를 한 줄씩 적어요.
watch_sim() { # <게임이 끝나면 설정>
  local T="$TMP/sim"; mkdir -p "$T" "$AZUR_HOME/prefix/drive_c" "$AZUR_HOME/logs"
  printf 'after_game=%s\n' "$1" > "$AZUR_HOME/settings.conf"
  T="$T" lib eval '
    tick() { local n; n=$(( $(cat "$T/n.$1" 2>/dev/null || echo 0) + 1 )); echo $n > "$T/n.$1"; [ "$(sed -n "${n}p" "$T/$1")" = 1 ]; }
    our_pgrep() { case "$1" in *NexonPlug*) tick plug && echo 100 ;; *AzurPromilia*) tick game && echo 200 ;; *) return 1 ;; esac; }
    cmd_running() { [ -f "$T/wine_off" ] && echo no || echo yes; }
    sleep() { :; }; cmd_stop() { echo stop >> "$T/actions"; }; plugmin_run() { echo "plugmin $*" >> "$T/actions"; }
    game_ended_note() { echo "note $1" >> "$T/actions"; }; frames_save() { :; }; play_close() { :; }; game_mode_force_end() { :; }
    game_mode_force_begin() { :; }; versions_note() { :; }; plug_snapshot() { :; }; game_baseline() { :; }; net_tick() { return 1; }
    bg_self() { :; }; fg_self() { :; }; crash_size() { echo 0; }; stall_tick() { :; }
    wineserver_pid() { local n; n=$(cat "$T/n.plug" 2>/dev/null || echo 1); [ -f "$T/ws" ] && sed -n "${n}p" "$T/ws" || echo 1; }
    ( game_watch_loop )'
}

@test "게임 감시: 넥슨 플러그가 잠깐 안 보여도 끝나지 않고, 게임이 끝나면 Wine 끄기를 해요" {
  local T="$TMP/sim"; mkdir -p "$T"
  # 넥슨 플러그가 3번째 확인에서 한 번 안 보이고(스스로 다시 켜짐), 게임은 2~5번째 확인 동안 돌아요
  printf '1\n1\n0\n1\n1\n1\n1\n1\n' > "$T/plug"
  printf '0\n1\n1\n1\n1\n0\n0\n0\n' > "$T/game"
  run watch_sim quit
  [ "$status" -eq 0 ]
  grep -qx stop "$T/actions"
}

@test "게임 감시: 넥슨 플러그가 안 보이는 동안에도 게임을 계속 보고, 게임만 없으면 몇 번 뒤에 끝나요" {
  local T="$TMP/sim"; mkdir -p "$T"
  # 넥슨 플러그 없이 게임만 돌다가 넥슨 플러그가 돌아온 뒤 게임이 끝나요 → Wine 끄기
  printf '1\n0\n0\n0\n0\n0\n1\n1\n' > "$T/plug"
  printf '1\n1\n1\n1\n1\n1\n0\n0\n' > "$T/game"
  run watch_sim quit
  grep -qx stop "$T/actions"
  # 게임 없이 넥슨 플러그가 계속 안 보이면 감시만 끝나요 (아무것도 끄지 않아요)
  rm -f "$T"/n.* "$T/actions"
  printf '1\n0\n0\n0\n0\n0\n0\n0\n0\n' > "$T/plug"
  printf '0\n0\n0\n0\n0\n0\n0\n0\n0\n' > "$T/game"
  run watch_sim quit
  [ "$status" -eq 0 ]
  [ ! -e "$T/actions" ]
  [ "$(cat "$T/n.game")" -le 6 ]
  # 넥슨 플러그가 없는 동안 게임이 끝나도(Wine은 떠 있음) Wine 끄기를 해요
  rm -f "$T"/n.* "$T/actions"
  printf '1\n0\n0\n0\n0\n0\n0\n0\n0\n' > "$T/plug"
  printf '1\n1\n1\n0\n0\n0\n0\n0\n0\n' > "$T/game"
  run watch_sim quit
  grep -qx stop "$T/actions"
  # Wine이 통째로 꺼졌으면 바로 끝나요
  rm -f "$T"/n.* "$T/actions" "$AZUR_HOME/.play-open"; touch "$T/wine_off"
  run watch_sim quit
  [ "$(cat "$T/n.game")" -le 1 ]
}

@test "게임 감시 번호 파일: 번호가 다른 프로세스에 다시 쓰여도 감시가 켜지고, 지난 감시는 새 파일을 지우지 않아요" {
  mkdir -p "$AZUR_HOME"
  sleep 30 & local other=$!
  # 예전 모양(pid만)인데 그 번호가 bash가 아닌 프로세스예요 → 죽은 감시로 봐요
  echo "$other" > "$AZUR_HOME/.game-watcher.pid"
  run lib watcher_alive; [ "$status" -ne 0 ]
  # 새 모양인데 시작 시각이 달라요 (번호를 다른 프로세스가 다시 씀) → 죽은 감시
  echo "$other tok Mon_Jan_1_00:00:00_2001" > "$AZUR_HOME/.game-watcher.pid"
  run lib watcher_alive; [ "$status" -ne 0 ]
  # 시작 시각까지 같으면 산 감시
  echo "$other tok $(LC_ALL=C TZ=UTC ps -o lstart= -p "$other" | tr -s ' ' '_')" > "$AZUR_HOME/.game-watcher.pid"
  run lib watcher_alive; [ "$status" -eq 0 ]
  # 끝나는 감시는 자기 표가 적힌 파일만 지워요
  AZUR_WATCH_TOKEN=old run lib watch_release
  [ -e "$AZUR_HOME/.game-watcher.pid" ]
  AZUR_WATCH_TOKEN=tok run lib watch_release
  [ ! -e "$AZUR_HOME/.game-watcher.pid" ]
  kill "$other" 2>/dev/null || true
  # 감시를 새로 띄우면 번호, 표, 시작 시각을 적어요
  run lib eval 'game_watch_loop() { exec sleep 5; }; start_game_watcher; read -r p t s < "$GAME_WATCH_PID"; [ -n "$t" ] && [ -n "$s" ] && watcher_alive && kill "$p"'
  [ "$status" -eq 0 ]
}

@test "게임 감시: 감시 도중 Wine이 새로 켜지면 지난 판을 정리하고 새 Wine을 처음부터 봐요" {
  local T="$TMP/sim"; mkdir -p "$T"
  # 1~3번째: 첫 Wine에서 게임이 돌다가, 4번째부터 새 wineserver(번호 2)에서 넥슨 플러그만 떠요 → Wine 끄기를 새 세션에 하지 않아요
  printf '1\n1\n1\n1\n1\n1\n1\n0\n0\n0\n0\n0\n' > "$T/plug"
  printf '1\n1\n1\n0\n0\n0\n0\n0\n0\n0\n0\n0\n' > "$T/game"
  printf '1\n1\n1\n2\n2\n2\n2\n2\n2\n2\n2\n2\n' > "$T/ws"
  run watch_sim quit
  [ "$status" -eq 0 ]
  ! grep -qx stop "$T/actions"
  grep -q '^note ' "$T/actions"
}

@test "게임 감시: 게임 중에 다시 띄운 감시는 열린 판을 이어받아요 (한 판을 둘로 나누지 않아요)" {
  local T="$TMP/sim"; mkdir -p "$T" "$AZUR_HOME"
  local s0=$(( $(date +%s) - 600 ))
  echo "$s0" > "$AZUR_HOME/.play-open"
  # 처음 확인(이어받을지 보기)부터 게임이 돌고 있어요
  printf '1\n1\n1\n1\n1\n1\n' > "$T/plug"; printf '1\n1\n1\n0\n0\n0\n' > "$T/game"
  run watch_sim restore
  grep -qx "note $s0" "$T/actions"   # 판의 시작은 처음 연 때 그대로예요
}

@test "watch_heal: 감시가 없으면 런처 밖에서 감시를 다시 띄우되, 15초에 한 번까지만 해요" {
  mkdir -p "$AZUR_HOME"
  printf '#!/bin/bash\necho "$@" >> "%s/started"\n' "$TMP" > "$TMP/fake-azurctl"; chmod +x "$TMP/fake-azurctl"
  # bash -c 의 마지막 인자가 $0이에요: watch_heal은 "$SCRIPT_DIR/$(basename "$0")" watch-start 를 띄워요
  heal() { AZ="$AZ" TMP="$TMP" A="$1" bash -c 'AZUR_LIB_ONLY=1 source "$AZ"; AZUR_LIB_ONLY=0; SCRIPT_DIR="$TMP"
    watcher_alive() { [ "$A" = alive ]; }; watch_heal; watch_heal; wait' fake-azurctl; sleep 0.3; }
  heal dead
  [ "$(cat "$TMP/started")" = watch-start ]       # 두 번 불러도 한 번만
  touch -t 200101010000 "$AZUR_HOME/.watch-heal"  # 15초가 지났어요
  heal dead
  [ "$(grep -c watch-start "$TMP/started")" = 2 ]
  touch -t 200101010000 "$AZUR_HOME/.watch-heal"
  heal alive                                       # 감시가 살아 있으면 띄우지 않아요
  [ "$(grep -c watch-start "$TMP/started")" = 2 ]
  # 함수만 불러왔을 때(테스트)는 아무것도 띄우지 않아요
  run lib watch_heal; [ "$status" -eq 0 ]
}
