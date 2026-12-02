#!/usr/bin/env bats
# azurctl.sh 테스트. 네트워크, Wine, 게임 없이 임시 폴더에서만 돌아요.
#   bats tests/        (brew install bats-core)
# 실제 런처 데이터는 건드리지 않게 AZUR_HOME을 늘 임시 폴더로 둬요.

setup() {
  AZ="${AZ_UNDER_TEST:-$BATS_TEST_DIRNAME/../azurctl.sh}"
  TMP="$(mktemp -d)"
  export AZUR_HOME="$TMP/Azur Promilia Launcher"
  export AZUR_NO_DETACH=1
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
  run "$AZ" download-status
  [ "$status" -eq 0 ]
  [[ "$output" == *"state=none"* ]]
}

@test "download-status: 게임이 있으면 installed" {
  fake_wine; fake_game
  run "$AZ" download-status
  [ "$status" -eq 0 ]
  [[ "$output" == *"state=installed"* ]]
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
  [[ "$output" == *"fresh=1"* ]]
  [[ "$output" == *"runtime"* ]]
  [[ "$output" == *"plug"* ]]
  [[ "$output" == *"ngm"* ]]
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
  [[ "$output" == *"missing=1"* ]]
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
  [[ "$output" == *"result=ok"* ]]

  echo "changed and longer" > "$AZUR_HOME/prefix/drive_c/Nexon/AzurPromilia/UnityPlayer.dll"
  run "$AZ" check-files
  [[ "$output" == *"크기 다름: UnityPlayer.dll"* ]]
  [[ "$output" == *"result=bad"* ]]
}

@test "check-files: 게임이 스스로 바꾸는 리소스와 기록은 비교하지 않아요" {
  fake_wine; fake_game
  lib game_baseline
  echo "new log line" >> "$AZUR_HOME/prefix/drive_c/Nexon/AzurPromilia/PersistentDataPath/Log/a.log"
  echo "patched resource" > "$AZUR_HOME/prefix/drive_c/Nexon/AzurPromilia/AzurPromilia_Data/.res/x.r"
  run "$AZ" check-files
  [[ "$output" == *"result=ok"* ]]
}

# ---- 권장 설정 (칩 등급) ----

recommend_as() { # <모델> <칩> <고성능 코어 수>
  MO="$1" CH="$2" PC="$3" AZ="$AZ" bash -c 'AZUR_LIB_ONLY=1 source "$AZ"
    mac_model_name() { echo "$MO"; }; mac_chip_name() { echo "$CH"; }; sysctl() { echo "$PC"; }
    cmd_recommend'
}

@test "recommend: Air는 30 FPS 고정, 4코어는 40, Pro는 제한 없음" {
  run recommend_as "MacBook Air" "Apple M2" 4
  [[ "$output" == *"tier=팬 없음"* ]]
  [[ "$output" == *"fps=30"* ]]
  run recommend_as "Mac mini" "Apple M2" 4
  [[ "$output" == *"fps=40"* ]]
  run recommend_as "MacBook Pro" "Apple M4 Pro" 10
  [[ "$output" != *"custom_fps=1"* ]]
}

@test "recommend: 직접 정한 120 FPS는 Pro 맥에서 건드리지 않아요" {
  "$AZ" set custom_fps 1; "$AZ" set fps 120
  run recommend_as "MacBook Pro" "Apple M5 Pro" 5
  [[ "$output" != *"custom_fps=0"* ]]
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
  [[ "$(cat "$dir/result")" == fail* ]]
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
