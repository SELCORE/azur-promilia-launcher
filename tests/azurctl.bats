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

@test "detect-sources: eval로 읽으면 공백 경로가 쪼개지지 않아요" {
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

@test "setup-plan: 빈 폴더면 처음 준비이고 다 받아야 해요" {
  export HOME="$TMP/home"; mkdir -p "$HOME"
  run "$AZ" setup-plan
  [ "$status" -eq 0 ]
  [[ "$output" == *"fresh=1"* ]] || false
  [[ "$output" == *"runtime"* ]] || false
  [[ "$output" == *"plug"* ]] || false
  [[ "$output" == *"ngm"* ]] || false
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
  run az_fake cmd_engine lite
  [ "$status" -eq 0 ]
  [[ "$output" == *"저사양 엔진"*"파일 2개"* ]] || false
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
