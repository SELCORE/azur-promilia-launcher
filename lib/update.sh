# shellcheck shell=bash disable=SC2034  # 여기서 정한 변수는 azurctl.sh와 다른 lib 파일이 써요
# azurctl.sh가 불러와요 (혼자 실행하지 않아요): 런처 업데이트와 이전 버전으로 되돌리기.
# 변수와 도우미 함수(say, die, w, setting 등)는 azurctl.sh에 있어요.

# ---- 런처 업데이트 ----
# 이 저장소의 GitHub 릴리스에서 새 런처(zip)를 받아 바꿔요. 런처의 "업데이트" 버튼이 불러요.
#   self-update --app <런처 .app> [--version X.Y.Z] [--wait-pid <런처 pid>]
# 1. GitHub API에서 가장 최근 런처 릴리스와 zip의 sha256(GitHub가 올라간 파일로 계산한 값)을 받아요.
# 2. zip을 받아 sha256을 맞춰 보고, 풀어서 번들 ID, 버전, 코드 서명이 맞는지 봐요.
# 3. --wait-pid가 있으면 그 런처가 꺼진 뒤에 바꾸고 다시 열어요. 런처가 꺼질 때 같이 꺼지지 않게 launchd 작업으로 돌려요.
#    없으면 바로 바꿔요(터미널에서 쓸 때). 바꾸다 실패하면 원래 앱으로 되돌려요.
# 결과는 .update/result에 남겨요. 새 런처가 켜질 때 읽어서 알려 주고, 그때는 "열면 바로 게임 시작"을 건너뛰어요.
UPDATE_REPO="SELCORE/azur-promilia-launcher"
UPDATE_ASSET="Azur-Promilia-Launcher.zip"
# 업데이트 작업 폴더는 늘 내장 디스크의 캐시에 둬요. 런처 데이터를 외장 드라이브로 옮겼으면 그쪽에서는
# launchd가 마무리 작업을 못 읽거나, 앱을 다른 디스크로 옮기며(복사 후 지우기) macOS 앱 보호에 막혔어요.
UPDATE_DIR="${AZUR_UPDATE_DIR:-$HOME/Library/Caches/local.azur-promilia-launcher/update}"
LAUNCHER_ID="local.azur-promilia-launcher"

version_newer() { # <a> <b>: a가 b보다 새 버전이면 참
  python3 -I -c '
import sys
p = lambda s: [int(x) if x.isdigit() else 0 for x in s.split(".")]
a, b = p(sys.argv[1]), p(sys.argv[2]); n = max(len(a), len(b))
sys.exit(0 if a + [0] * (n - len(a)) > b + [0] * (n - len(b)) else 1)' "$1" "$2"
}

plist_get() { /usr/libexec/PlistBuddy -c "Print :$2" "$1/Contents/Info.plist" 2>/dev/null || true; }

write_update_finisher() { # <작업 폴더>  런처가 꺼진 뒤 앱을 갈아 끼우는 마무리 스크립트(finish.sh)를 써요
  cat > "$1/finish.sh" <<'FINISH'
#!/bin/bash
# 앱이 있는 폴더 안에서 이름만 바꿔서 갈아 끼워요 (다른 디스크로 옮기면 복사 후 지우기라 macOS 앱 보호에 막혀요).
dir="$1" app="$2" ver="$3" pid="$4" relaunch="$5" label="${6:-}" mode="${7:-update}"
parent="$(dirname "$app")"
prev="$(dirname "$dir")/previous"
new="$dir/new/Azur Promilia Launcher.app"
stage_new="$parent/.Azur Promilia Launcher.update-new.app" stage_old="$parent/.Azur Promilia Launcher.update-old.app"
result() { printf '%s\n' "$*" > "$dir/result"; echo "$*"; }
why() { tr '\n' ' ' < "$dir/mv.err" | sed 's|/Users/[^/ ]*|~|g' | cut -c1-200; }
if [ -n "$pid" ]; then
  for _ in $(seq 1 600); do kill -0 "$pid" 2>/dev/null || break; sleep 0.1; done
fi
rm -rf "$stage_new" "$stage_old" 2>/dev/null
if [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null; then
  result "fail 런처가 꺼지지 않아서 업데이트를 그만뒀어요."; relaunch=0
elif ! mv "$new" "$stage_new" 2>"$dir/mv.err"; then
  rm -rf "$stage_new"; result "fail 새 런처를 런처 폴더에 넣지 못했어요: $(why)"
elif ! mv "$app" "$stage_old" 2>"$dir/mv.err"; then
  rm -rf "$stage_new"; result "fail 지금 런처를 옮기지 못했어요: $(why)"
elif mv "$stage_new" "$app" 2>"$dir/mv.err"; then
  # 업데이트면 옛 런처를 zip으로 한 벌 남겨요 ("이전 버전으로 되돌리기"). .app 그대로 두면 숨은 옛 앱이
  # 링크 열기를 가로챌 수 있어서 zip으로 묶어요. 되돌리기였으면 남겨 둔 것을 다 썼으니 지워요.
  if [ "$mode" = rollback ]; then rm -rf "$prev"
  else
    old_ver="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$stage_old/Contents/Info.plist" 2>/dev/null)"
    rm -rf "$prev.tmp"; mkdir -p "$prev.tmp"
    if [ -n "$old_ver" ] && ditto -c -k "$stage_old" "$prev.tmp/launcher.zip" 2>/dev/null &&
       echo "$old_ver" > "$prev.tmp/version"; then rm -rf "$prev"; mv "$prev.tmp" "$prev"; else rm -rf "$prev.tmp"; fi
  fi
  # 옛 런처는 지우고, 지우지 못하면 휴지통으로 (숨은 옛 앱이 남아 링크 열기를 가로채지 않게)
  rm -rf "$stage_old" 2>/dev/null || mv "$stage_old" "$HOME/.Trash/Azur Promilia Launcher $ver 이전.app" 2>/dev/null
  rm -rf "$dir/new"
  # 되돌린 런처(옛 버전)는 결과를 "업데이트했어요"로 읽어요. 그래서 되돌리기는 결과를 남기지 않아요.
  if [ "$mode" = rollback ]; then rm -f "$dir/result"; echo "ok $ver"; else result "ok $ver"; fi
else
  mv "$stage_old" "$app"; rm -rf "$stage_new"; result "fail 새 런처로 바꾸지 못해서 원래 런처로 되돌렸어요: $(why)"
fi
rm -f "$dir/mv.err"
[ "$relaunch" = 1 ] && open -a "$app"
rm -f "$dir/finish.plist"
[ -n "$label" ] && launchctl bootout "gui/$(id -u)/$label" 2>/dev/null
exit 0
FINISH
}

cmd_self_update() {
  local app="" want="" wait_pid="" cur info ver sha url got new label relaunch=1
  while [ $# -gt 0 ]; do
    case "$1" in
      --app) app="${2:-}"; shift 2 ;;
      --version) want="${2:-}"; shift 2 ;;
      --wait-pid) wait_pid="${2:-}"; shift 2 ;;
      *) die "모르는 옵션이에요: $1" ;;
    esac
  done
  [ -n "$app" ] && [ -f "$app/Contents/Info.plist" ] || die "런처 앱 위치를 --app 으로 알려 주세요."
  app="$(cd "$app" && pwd -P)"
  [ -z "$wait_pid" ] || [[ "$wait_pid" =~ ^[0-9]+$ ]] || die "--wait-pid 는 숫자예요."
  case "$app" in
    */AppTranslocation/*) die "런처가 받은 위치에서 바로 켜져 있어서 바꿀 수 없어요. 응용 프로그램 폴더로 옮긴 뒤 다시 열어 주세요." ;;
  esac
  # 런처는 응용 프로그램 폴더에서만 바꿔요 (다른 곳이면 macOS 앱 보호나 다른 디스크 때문에 실패할 수 있어요)
  if [ "${AZUR_UPDATE_ANY_LOCATION:-0}" != 1 ]; then
    case "$(dirname "$app")" in
      /Applications|"$HOME/Applications") ;;
      *) die "런처가 응용 프로그램 폴더 밖($(dirname "$app" | sed "s|^$HOME|~|"))에 있어서 업데이트할 수 없어요. 런처를 응용 프로그램 폴더로 옮긴 뒤 다시 열어 주세요." ;;
    esac
  fi
  [ "$(plist_get "$app" CFBundleIdentifier)" = "$LAUNCHER_ID" ] || die "$app 은 이 런처가 아니에요."
  [ -w "$(dirname "$app")" ] && [ -w "$app" ] || die "런처가 있는 폴더에 쓸 수 없어요. 릴리스 페이지에서 직접 받아 주세요."
  our_pgrep 'C:\\Nexon\\AzurPromilia\\AzurPromilia.exe' >/dev/null && die "게임을 끈 뒤에 업데이트해 주세요."
  launchctl list 2>/dev/null | grep -q "$LAUNCHER_ID.self-update" && die "이미 업데이트하는 중이에요."
  cur="$(plist_get "$app" CFBundleShortVersionString)"

  say "새 런처 찾기"
  info="$(curl -fsSL --retry 2 --connect-timeout 10 --max-time 30 -A "$UA" \
            -H 'Accept: application/vnd.github+json' "https://api.github.com/repos/$UPDATE_REPO/releases?per_page=15" |
          python3 -I -c '
import json, sys
want, asset = sys.argv[1], sys.argv[2]
for r in json.load(sys.stdin):
    tag = r.get("tag_name") or ""
    if not tag.startswith("v") or r.get("draft") or (want and tag[1:] != want):
        continue
    for a in r.get("assets") or []:
        d = a.get("digest") or ""
        if a.get("name") == asset and d.startswith("sha256:"):
            print(tag[1:], d[7:], a.get("browser_download_url") or "")
            sys.exit(0)
    sys.exit(3)   # 이 릴리스에는 zip이 없어요
sys.exit(2)' "$want" "$UPDATE_ASSET")" ||
    die "GitHub에서 새 런처를 찾지 못했어요. 잠시 뒤에 다시 해 보거나 릴리스 페이지에서 직접 받아 주세요."
  read -r ver sha url <<< "$info"
  [[ "$ver" =~ ^[0-9]+(\.[0-9]+){1,3}$ ]] && [[ "$sha" =~ ^[0-9a-f]{64}$ ]] &&
    [ "$url" = "https://github.com/$UPDATE_REPO/releases/download/v$ver/$UPDATE_ASSET" ] ||
    die "GitHub 릴리스 정보가 예상과 달라요."
  version_newer "$ver" "$cur" || { echo "이미 최신이에요 (v$cur)."; return 0; }

  say "v$ver 받기 (지금 v$cur)"
  safe_rm "$UPDATE_DIR"; mkdir -p "$UPDATE_DIR"
  fetch "$url" "$UPDATE_DIR/$UPDATE_ASSET" "새 런처 v$ver" ||
    die "새 런처를 받지 못했어요. 네트워크를 확인하고 다시 해 보세요."
  got="$(shasum -a 256 "$UPDATE_DIR/$UPDATE_ASSET" | awk '{print $1}')"
  [ "$got" = "$sha" ] || die "받은 파일이 GitHub에 올라간 파일과 달라요 (sha256). 다시 해 보세요."

  say "새 런처 검사"
  ditto -x -k "$UPDATE_DIR/$UPDATE_ASSET" "$UPDATE_DIR/new" || die "zip을 풀지 못했어요."
  rm -f "$UPDATE_DIR/$UPDATE_ASSET"
  new="$UPDATE_DIR/new/Azur Promilia Launcher.app"
  [ -f "$new/Contents/Info.plist" ] || die "zip 안에 런처 앱이 없어요."
  [ "$(plist_get "$new" CFBundleIdentifier)" = "$LAUNCHER_ID" ] && [ "$(plist_get "$new" CFBundleShortVersionString)" = "$ver" ] ||
    die "zip 안의 앱이 v$ver 런처가 아니에요."
  codesign --verify --deep --strict "$new" 2>/dev/null || die "새 런처의 코드 서명이 깨져 있어요."

  update_finish "$app" "$ver" "$wait_pid" update
}

update_finish() { # <앱> <버전> <기다릴 pid 또는 빈칸> <update|rollback>  $UPDATE_DIR/new의 앱으로 갈아 끼워요
  local app="$1" ver="$2" wait_pid="$3" mode="$4" label relaunch=1 r done_msg="v$2 으로 바꿨어요: $1"
  [ "$mode" = rollback ] && done_msg="v$ver 으로 되돌렸어요: $app"
  # 마무리 스크립트: 런처가 꺼지길 기다렸다가(최대 60초) 바꾸고, 결과를 남기고, 다시 열어요.
  write_update_finisher "$UPDATE_DIR"

  if [ -z "$wait_pid" ]; then
    r="$(bash "$UPDATE_DIR/finish.sh" "$UPDATE_DIR" "$app" "$ver" "" 0 "" "$mode")"
    [[ "$r" == "ok "* ]] || die "${r#fail }"
    rm -f "$UPDATE_DIR/result"
    say "$done_msg"
    return 0
  fi
  [ "${AZUR_UPDATE_NO_RELAUNCH:-0}" = 1 ] && relaunch=0
  label="$LAUNCHER_ID.self-update.$(date +%s).$$"
  python3 -I - "$UPDATE_DIR/finish.plist" "$label" "$UPDATE_DIR/finish.log" \
      "$UPDATE_DIR" "$app" "$ver" "$wait_pid" "$relaunch" "$mode" <<'PLIST' || die "업데이트 마무리 작업을 만들지 못했어요."
import plistlib, sys
plist, label, log, d, app, ver, pid, relaunch, mode = sys.argv[1:]
with open(plist, "wb") as f:
    plistlib.dump({"Label": label, "ProgramArguments": ["/bin/bash", d + "/finish.sh", d, app, ver, pid, relaunch, label, mode],
                   "StandardOutPath": log, "StandardErrorPath": log, "RunAtLoad": True,
                   "ProcessType": "Interactive", "LimitLoadToSessionType": "Aqua"}, f)
PLIST
  launchctl bootstrap "gui/$(id -u)" "$UPDATE_DIR/finish.plist" || die "업데이트 마무리 작업을 시작하지 못했어요."
  echo "self-update: ready v$ver"
}

# 업데이트 전 런처로 되돌려요. 업데이트할 때 옛 런처를 zip으로 남겨 둬요 (한 벌만, 되돌리면 지워요).
#   self-rollback --app <런처 .app> [--wait-pid <런처 pid>] [--check]
# --check는 되돌릴 수 있는 버전만 출력해요 ("previous: X.Y.Z.W", 없으면 아무것도 안 써요).
# 새 런처가 켜지지 않으면 터미널에서:
#   "/Applications/Azur Promilia Launcher.app/Contents/Resources/azurctl.sh" self-rollback --app "/Applications/Azur Promilia Launcher.app"
UPDATE_PREV="$(dirname "$UPDATE_DIR")/previous"
cmd_self_rollback() {
  local app="" wait_pid="" check=0 ver cur new
  while [ $# -gt 0 ]; do
    case "$1" in
      --app) app="${2:-}"; shift 2 ;;
      --wait-pid) wait_pid="${2:-}"; shift 2 ;;
      --check) check=1; shift ;;
      *) die "모르는 옵션이에요: $1" ;;
    esac
  done
  ver="$(head -1 "$UPDATE_PREV/version" 2>/dev/null)" || true
  if ! [[ "$ver" =~ ^[0-9]+(\.[0-9]+){1,3}$ ]] || [ ! -f "$UPDATE_PREV/launcher.zip" ]; then
    [ "$check" = 1 ] && return 0
    die "되돌릴 이전 런처가 없어요. 이전 버전은 런처 안에서 업데이트한 뒤에만 남아요. 릴리스 페이지에서 직접 받아 주세요."
  fi
  [ "$check" = 1 ] && { echo "previous: $ver"; return 0; }
  [ -n "$app" ] && [ -f "$app/Contents/Info.plist" ] || die "런처 앱 위치를 --app 으로 알려 주세요."
  app="$(cd "$app" && pwd -P)"
  [ -z "$wait_pid" ] || [[ "$wait_pid" =~ ^[0-9]+$ ]] || die "--wait-pid 는 숫자예요."
  [ "$(plist_get "$app" CFBundleIdentifier)" = "$LAUNCHER_ID" ] || die "$app 은 이 런처가 아니에요."
  [ -w "$(dirname "$app")" ] && [ -w "$app" ] || die "런처가 있는 폴더에 쓸 수 없어요. 릴리스 페이지에서 직접 받아 주세요."
  our_pgrep 'C:\\Nexon\\AzurPromilia\\AzurPromilia.exe' >/dev/null && die "게임을 끈 뒤에 되돌려 주세요."
  launchctl list 2>/dev/null | grep -q "$LAUNCHER_ID.self-update" && die "이미 업데이트하는 중이에요."
  cur="$(plist_get "$app" CFBundleShortVersionString)"
  [ "$cur" != "$ver" ] || die "이미 v$ver 이에요."

  say "v$ver 으로 되돌리기 (지금 v$cur)"
  safe_rm "$UPDATE_DIR"; mkdir -p "$UPDATE_DIR"
  new="$UPDATE_DIR/new/Azur Promilia Launcher.app"   # zip에는 앱 안쪽(Contents)만 들어 있어요
  ditto -x -k "$UPDATE_PREV/launcher.zip" "$new" || die "남겨 둔 이전 런처를 풀지 못했어요."
  [ -f "$new/Contents/Info.plist" ] || die "남겨 둔 zip 안에 런처 앱이 없어요."
  [ "$(plist_get "$new" CFBundleIdentifier)" = "$LAUNCHER_ID" ] && [ "$(plist_get "$new" CFBundleShortVersionString)" = "$ver" ] ||
    die "남겨 둔 앱이 v$ver 런처가 아니에요."
  codesign --verify --deep --strict "$new" 2>/dev/null || die "남겨 둔 런처의 코드 서명이 깨져 있어요."
  update_finish "$app" "$ver" "$wait_pid" rollback
}
