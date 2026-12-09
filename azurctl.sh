#!/bin/bash
# azurctl: CrossOver 없이 무료 Wine + DXMT로 넥슨 플러그와 아주르 프로밀리아를 돌리는 런처의 핵심 스크립트.
#
#   ./azurctl.sh setup            Wine, DXMT, 넥슨 플러그, NGM을 설치하고 설정해요 (처음 한 번)
#   ./azurctl.sh plug             넥슨 플러그를 켜요
#   ./azurctl.sh stop             이 런처의 Wine 프로세스를 모두 종료해요
#   ./azurctl.sh status           설치 상태를 보여줘요
#   ./azurctl.sh settings         설정 보기 / set <이름> <값> 으로 바꾸기
#     metal_hud(0/1) retina(0/1) left_cmd_ctrl(0/1) minimize_plug(0/1) after_game(restore/quit/none) avx2(0/1)
#     battery_fps(0/1) menu_bar(0/1) screenshot_key(0/1) auto_play(0/1) custom_fps(0/1) fps
#     hdr(0/1) hdr_peak(2 은은하게 / 4 보통 / 8 강하게) sem_reuse(0/1, 실험) quit_key(0/1, ⌃⌥⌘G 게임 강제 종료)
#     auto_quit(0/1, 굳은 게임을 60초 뒤 자동으로 끄기) game_mode_force(0/1, 게임 중 게임 모드 강제로 켜기)
#     frame_log(0/1, 프레임 기록. frames on/off와 같아요)
#     http_proxy(0/1) http_proxy_host(호스트:포트, 예: 127.0.0.1:8080. 비우려면 ""): 게임 통신을 HTTP 프록시로 보내요. 런처 앱 자체에는 쓰지 않아요
#     vprot_fast(0/1, 실험, 런타임 p13부터: Wine의 메모리 장부를 한꺼번에 정리해요. 켠 채 굳거나 충돌하면 자동으로 꺼요)
#     cpu_limit(0 전체 / 2 이상: 게임에 알릴 CPU 코어 수, 실험) engine(default 기본 / lite 저사양 / test 시험 / dxmt DXMT 개발판 / d3dmetal 받아 둔 GPTK의 D3DMetal)
#     upscale(0 끔 / 1.5 / 2: 게임 창 크기에 그 배수를 곱한 크기로 MetalFX가 키워서 내보내요. 켜면 Retina 모드는 꺼요.
#             주 화면의 배율이 1배(일반 외장 모니터)면 켜 둬도 쓰지 않아요)
#
# 개별 단계: install-runtime, init-prefix, install-webview2, install-plug, install-ngm,
#           configure, link-game, import-crossover, game-direct, winecfg,
#           open-url <ngm://... | nexonplug://...> (브라우저 로그인 결과를 넥슨 플러그에 넘겨요. 런처 앱이 불러요)
#           minimize-plug (넥슨 플러그 창 최소화. 게임이 켜지면 런처가 알아서 해요),
#           play [--safe] (넥슨 플러그를 켜고 로그인되면 바로 게임 실행. --safe는 실험 설정을 이번만 빼고 기본 엔진으로 새로 켜요),
#           live (지금 상태 한 줄),
#           verify-runtime / repair-runtime (런타임 파일 검사 / 고치기), engine [default|lite|test|dxmt|d3dmetal] (엔진 보기 / 바꾸기), gptk-import [dmg] (받아 둔 GPTK로 D3DMetal 엔진 만들기)
#           self-update --app <런처 .app> (GitHub 릴리스의 새 런처로 바꾸기. 런처의 업데이트 버튼이 불러요)
#           force-quit (진단을 남기고 게임과 Wine을 끄기. 런처의 ⌃⌥⌘G가 불러요)
#           versions (넥슨·게임 구성 요소 버전, 바뀐 기록, 최근 실행 결과), crash-seen (충돌 진단 알림 지우기. 런처가 불러요)
#           frames [on|off|list|<파일>] (프레임 기록: 게임 한 판의 프레임 시간과 GPU 시간으로 끊김과 알맞은 FPS 상한을 봐요)
#           playtime (게임을 켜 둔 시간: 전체, 오늘, 최근 7일. 이 맥에만 적어요),
#           check-files (런타임, 넥슨 플러그, 게임 파일 검사), recommend [--apply] (이 맥에 맞는 권장 설정),
#           wine-terminal (Wine 환경이 잡힌 터미널 열기), home-info, move-home <폴더>|--internal (설치 위치 옮기기)
# 내려받는 곳: 이 저장소의 GitHub 릴리스(직접 빌드한 Wine + DXMT 런타임), Microsoft(WebView2), 넥슨 공식 서버.
set -euo pipefail

APP_HOME="${AZUR_HOME:-$HOME/Library/Application Support/Azur Promilia Launcher}"
WINE_DIR="$APP_HOME/wine"
PREFIX="$APP_HOME/prefix"
LOG_DIR="$APP_HOME/logs"
DRIVE_C="$PREFIX/drive_c"
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"

# Wine + DXMT 런타임: CodeWeavers가 공개한 CrossOver 소스로 이 저장소의 GitHub Actions에서 직접 빌드하고
# DXMT 공식 릴리스를 넣은 것이에요 (runtime/build-runtime.sh). 이 저장소의 릴리스에서 받아요.
RUNTIME_TAG="runtime-cx26.3.0-dxmt0.80-p13r2"
RUNTIME_NAME="azur-runtime-cx26.3.0-dxmt0.80-p13r2"
RUNTIME_URL="https://github.com/SELCORE/azur-promilia-launcher/releases/download/$RUNTIME_TAG/$RUNTIME_NAME.tar.xz"
RUNTIME_SHA256="772ffeda4cd3d18400a38a81d1c454bc5d44e3750f7579064623f1a518ab55a1"
RUNTIME_BYTES=295934228

PLUG_URL="https://platform.nexon.com/NexonPlug/Install/InstallData/65538.z00"
NGM_URL="https://platform.nexon.com/NGM/Bin"
NGM_EXE='C:\ProgramData\Nexon\NGM\NGM.exe'
UA="Mozilla/5.0"
# Wine에서는 Chromium 계열(넥슨 플러그, WebView2) 화면의 GPU 렌더링이 검게 나와서 소프트웨어 렌더링을 써요.
GL_FLAGS="--use-gl=swiftshader --use-angle=swiftshader --in-process-gpu"

say()  { printf '\n==> %s\n' "$*"; }
warn() { printf '주의: %s\n' "$*" >&2; }
die()  { printf '오류: %s\n' "$*" >&2; exit 1; }

wine_env() { # 런타임에 넣어 둔 FreeType, GnuTLS 등을 Wine이 찾도록 해요
  hid_hz_once
  env WINEPREFIX="$PREFIX" WINEDEBUG="${WINEDEBUG:--all}" WINEMSYNC=1 WINEESYNC=1 \
    DXMT_LOG_PATH="$LOG_DIR" DYLD_FALLBACK_LIBRARY_PATH="$WINE_DIR/lib:$WINE_DIR/lib/external:/usr/lib" DYLD_FALLBACK_FRAMEWORK_PATH="$WINE_DIR/lib/external" "$@"
}
# 저사양 엔진: 컨트롤러 보고서를 화면 주사율만큼만 게임에 넘겨요 (최소 60, 60Hz 맥은 60, 120Hz 맥은 120).
# 게임 주 스레드가 보고서를 직접 읽어서, 횟수를 줄이면 주 스레드 시간이 그만큼 남아요.
# 사용자가 WINE_AZUR_HID_MAX_HZ를 직접 정했으면 그대로 둬요. 한 명령 안에서 한 번만 계산해요.
HID_HZ_DONE=0
hid_hz_once() {
  [ "$HID_HZ_DONE" = 1 ] && return 0
  HID_HZ_DONE=1
  [ -n "${WINE_AZUR_HID_MAX_HZ:-}" ] && return 0
  [ "$(head -1 "$WINE_DIR/.azur-engine" 2>/dev/null | cut -d' ' -f1)" = lite ] || return 0
  local hz; hz="$(display_hz)"
  [[ "$hz" =~ ^[0-9]+$ ]] || hz=0
  [ "$hz" -lt 60 ] && hz=60
  export WINE_AZUR_HID_MAX_HZ="$hz"
}
w() { wine_env "$WINE_DIR/bin/wine" "$@"; }
wserver() { wine_env "$WINE_DIR/bin/wineserver" "$@"; }
reg_add() { w reg add "$@" /f >/dev/null 2>&1 || die "레지스트리 설정 실패: $*"; }
need_wine()   { [ -x "$WINE_DIR/bin/wine" ] || die "Wine이 없어요. 먼저 ./azurctl.sh install-runtime"; }
need_prefix() { need_wine; [ -d "$DRIVE_C" ] || die "Wine 환경이 없어요. 먼저 ./azurctl.sh init-prefix"; }
running_in_prefix() { w tasklist 2>/dev/null | grep -qiE "^($1)\.exe"; }

fetch_parallel() { # url dest 이름 전체바이트  조각을 동시에 받아 이어 붙여요. 하나라도 실패하면 1
  local url="$1" dest="$2" name="$3" total="$4" n=4 i a b chunk part_pids=() size f ok=1
  chunk=$(( (total + n - 1) / n ))
  for i in $(seq 0 $((n - 1))); do
    a=$(( i * chunk )); b=$(( a + chunk - 1 )); [ "$b" -ge "$total" ] && b=$(( total - 1 ))
    rm -f "$dest.part$i"
    curl -fsSL --retry 3 -A "$UA" -r "$a-$b" -o "$dest.part$i" "$url" & part_pids+=($!)
  done
  while :; do
    size=0; for i in $(seq 0 $((n - 1))); do f="$(stat -f %z "$dest.part$i" 2>/dev/null || echo 0)"; size=$(( size + f )); done
    echo "@progress $size $total $name"
    local alive=0; for i in "${part_pids[@]}"; do kill -0 "$i" 2>/dev/null && alive=1; done
    [ "$alive" = 0 ] && break
    sleep 0.5
  done
  for i in "${part_pids[@]}"; do wait "$i" || ok=0; done
  if [ "$ok" = 1 ]; then
    : > "$dest"; for i in $(seq 0 $((n - 1))); do cat "$dest.part$i" >> "$dest" || ok=0; done
    [ "$(stat -f %z "$dest" 2>/dev/null || echo 0)" = "$total" ] || ok=0
  fi
  for i in $(seq 0 $((n - 1))); do rm -f "$dest.part$i"; done
  [ "$ok" = 1 ] && { echo "@progress $total $total $name"; return 0; }
  rm -f "$dest"; return 1
}

# 다음 단계 파일 미리 받기: 처음 준비에서 런타임을 풀고 Wine을 준비하는 동안(네트워크가 노는 시간)
# Wine Mono, 넥슨 플러그, NGM을 뒤에서 받아 둬요. 각 단계는 다 받아 둔 파일이 있으면 그걸 써요.
# 이미 깔린 것은 받지 않아요. 조건은 cmd_setup이 그 단계를 건너뛰는 조건과 같아요
# (전에는 런타임만 바뀐 업데이트에서도 쓰지 않을 플러그·NGM 약 190MB를 받았다가 버렸어요).
PREFETCH_DIR="$APP_HOME/cache/prefetch"
prefetch_start() {
  mkdir -p "$PREFETCH_DIR"
  (
    pf() { [ -f "$PREFETCH_DIR/$1.ok" ] && return 0
           curl -fsSL --retry 3 -A "$UA" -o "$PREFETCH_DIR/$1.part" "$2" &&
             mv "$PREFETCH_DIR/$1.part" "$PREFETCH_DIR/$1" && touch "$PREFETCH_DIR/$1.ok"; }
    { mono_current || pf mono.tar.xz "$MONO_URL"; } &
    { [ -f "$PLUG_DIR/NexonPlug.exe" ] || pf plug.zip "$PLUG_URL"; } &
    { ngm_present || for f in NGM.exe NGM64.exe SIG.exe; do pf "$f" "$NGM_URL/$f"; done; } &
    wait
  ) </dev/null >/dev/null 2>&1 &
  echo $! > "$PREFETCH_DIR/.pid"
}
prefetched() { # <이름> [보여줄 이름]  미리 받은 파일 경로를 출력해요. 아직 받는 중이면 끝날 때까지 진행을 보여 주며 기다려요.
  local f="$PREFETCH_DIR/$1" pid total=0 size
  [ -f "$f.ok" ] && { echo "$f"; return 0; }
  pid="$(cat "$PREFETCH_DIR/.pid" 2>/dev/null)"
  if [ -f "$f.part" ] && [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null; then
    echo "받는 중: ${2:-$1}" >&2
    while [ ! -f "$f.ok" ] && kill -0 "$pid" 2>/dev/null; do
      size="$(stat -f %z "$f.part" 2>/dev/null || stat -f %z "$f" 2>/dev/null || echo 0)"
      echo "@progress $size 0 ${2:-$1}" >&2
      sleep 0.5
    done
    [ -f "$f.ok" ] && { echo "$f"; return 0; }
  fi
  return 1
}

fetch() { # url dest [이름]  터미널이면 curl 진행 막대, 앱에서 돌 때는 0.5초마다 진행 한 줄:
  #   "@progress <받은 바이트> <전체 바이트(모르면 0)> <이름>"  런처가 막대, 속도, 남은 시간으로 보여 줘요.
  local url="$1" dest="$2" name="${3:-파일}" total pid size rc
  echo "받는 중: $name"
  if [ -t 2 ]; then
    curl -fL -# --retry 3 -A "$UA" -o "$dest" "$url"; return
  fi
  # 전체 크기와 나눠 받기 지원: 리디렉션 끝의 Content-Length, Accept-Ranges (서버가 안 알려 주면 0, 없음)
  local head ranges=no
  head="$(curl -fsSLI --max-time 15 -A "$UA" "$url" 2>/dev/null)" || head=""
  total="$(printf '%s\n' "$head" | awk 'tolower($1) == "content-length:" { v = $2 } END { gsub(/\r/, "", v); print v + 0 }')"
  printf '%s\n' "$head" | tr -d '\r' | grep -qi '^accept-ranges: *bytes' && ranges=yes
  # 큰 파일은 4조각으로 나눠 동시에 받아요. 한 연결로 23MB/s 나오던 GitHub에서 42MB/s까지 나왔어요.
  if [ "$ranges" = yes ] && [ "${total:-0}" -gt 50000000 ] && fetch_parallel "$url" "$dest" "$name" "$total"; then
    return 0
  fi
  curl -fsSL --retry 3 -A "$UA" -o "$dest" "$url" & pid=$!
  while kill -0 "$pid" 2>/dev/null; do
    size="$(stat -f %z "$dest" 2>/dev/null || echo 0)"
    echo "@progress $size ${total:-0} $name"
    sleep 0.5
  done
  rc=0; wait "$pid" || rc=$?
  [ "$rc" = 0 ] && echo "@progress $(stat -f %z "$dest" 2>/dev/null || echo 0) ${total:-0} $name"
  return "$rc"
}

sha_of() { shasum -a 256 "$1" | awk '{print $1}'; }

cmd_install_runtime() { # [--from <런타임 tar.xz>]  Wine + DXMT 런타임 설치
  mkdir -p "$APP_HOME"
  local tmp; tmp="$(mktemp -d)"
  local cached="$APP_HOME/cache/$RUNTIME_NAME.tar.xz" official=1
  if [ "${1:-}" = "--from" ]; then
    [ -f "${2:-}" ] || { rm -rf "$tmp"; die "런타임 파일이 없어요: ${2:-}"; }
    cp "$2" "$tmp/runtime.tar.xz"
    # 직접 넣은 파일이 공식 런타임과 다르면(시험용 빌드) 받아 둔 공식 파일 자리에 두지 않아요.
    [ "$(sha_of "$tmp/runtime.tar.xz")" = "$RUNTIME_SHA256" ] || official=0
  elif [ -f "$cached" ] && [ "$(sha_of "$cached")" = "$RUNTIME_SHA256" ]; then
    echo "@note 받아 둔 런타임 파일을 써요 (다시 받지 않아요)."
    cp -c "$cached" "$tmp/runtime.tar.xz" 2>/dev/null || cp "$cached" "$tmp/runtime.tar.xz"
  else
    fetch "$RUNTIME_URL" "$tmp/runtime.tar.xz" "Wine + DXMT 런타임"
    [ "$(sha_of "$tmp/runtime.tar.xz")" = "$RUNTIME_SHA256" ] || { rm -rf "$tmp"; die "런타임 파일 체크섬이 맞지 않아요."; }
  fi
  mkdir -p "$tmp/x" && tar -xJf "$tmp/runtime.tar.xz" -C "$tmp/x"
  [ -x "$tmp/x/wine/bin/wine" ] && [ -f "$tmp/x/wine/lib/wine/x86_64-unix/winemetal.so" ] \
    || { rm -rf "$tmp"; die "런타임 압축 안에 Wine이나 DXMT가 없어요."; }
  xattr -dr com.apple.quarantine "$tmp/x/wine" 2>/dev/null || true
  runtime_manifest "$tmp/x/wine" > "$tmp/x/wine/.azur-manifest"   # 파일 검사용 기준 (verify-runtime)
  # Wine Mono는 런타임 압축에 없고 따로 받아 wine 폴더 안에 둔 것이라, 런타임을 바꿀 때 잠깐 옮겨 뒀다가
  # 되돌려요. 안 그러면 런타임이 바뀔 때마다 Wine Mono를 다시 받아요.
  local mono_keep="$APP_HOME/.mono-keep-$MONO_VER"
  if [ -d "$(mono_dir)/lib" ]; then rm -rf "$mono_keep"; mv "$(mono_dir)" "$mono_keep"; fi
  rm -rf "$WINE_DIR"; mv "$tmp/x/wine" "$WINE_DIR"
  if [ -d "$mono_keep/lib" ] && [ ! -e "$(mono_dir)" ]; then   # 지난번에 도중에 멈춰 남은 것도 여기서 되돌려요
    mkdir -p "$WINE_DIR/share/wine/mono"; mv "$mono_keep" "$(mono_dir)"
  fi
  rm -rf "$APP_HOME"/.mono-keep-*
  mkdir -p "$APP_HOME/cache"
  if [ "$official" = 1 ]; then
    # 받은 압축 파일은 남겨 둬서, 파일이 깨졌을 때 다시 받지 않고 고칠 수 있게 해요 (repair-runtime).
    rm -f "$APP_HOME"/cache/azur-runtime-*.tar.xz
    mv "$tmp/runtime.tar.xz" "$APP_HOME/cache/$RUNTIME_NAME.tar.xz"
  else
    # 시험용 파일: 받아 둔 공식 파일은 그대로 두고, 무엇을 깔았는지만 적어 둬요 (문제 보고에 나와요).
    echo "$(sha_of "$tmp/runtime.tar.xz" | cut -c1-12) $(basename "$2")" > "$WINE_DIR/.azur-runtime-custom"
    echo "@note 공식 런타임과 다른 파일을 깔았어요 (시험용). 공식 런타임으로 돌아가려면: ./azurctl.sh repair-runtime"
  fi
  rm -rf "$tmp"
  echo "$RUNTIME_NAME" > "$WINE_DIR/.azur-runtime"   # 어떤 런타임인지 기록 (바뀌면 다시 받아요)
  echo "Wine: $(w --version 2>/dev/null) + DXMT"
  engine_sync || true   # 저사양 엔진을 골라 뒀으면 새 런타임에 다시 깔아요
}

runtime_manifest() { # <wine 폴더>  파일마다 sha256 (링크는 대상 경로)
  python3 -I - "$1" <<'PY'
import hashlib, os, sys
root = sys.argv[1]
for d, dirs, files in os.walk(root):
    dirs.sort()
    for f in sorted(files):
        p = os.path.join(d, f); rel = os.path.relpath(p, root)
        if rel.startswith(".azur-"): continue
        if os.path.islink(p): print("link", os.readlink(p), rel, sep="\t"); continue
        h = hashlib.sha256()
        with open(p, "rb") as fh:
            for b in iter(lambda: fh.read(1 << 20), b""): h.update(b)
        print(h.hexdigest(), rel, sep="\t")
PY
}

cmd_verify_runtime() { # 런타임 파일이 받았을 때와 같은지 확인해요. 마지막 줄: result=ok|bad <개수>|unknown
  need_wine
  [ -f "$WINE_DIR/.azur-manifest" ] || { echo "이 런타임에는 검사 기준이 없어요 (0.4.6 전에 받은 런타임). 고치기를 하면 만들어요."; echo "result=unknown"; return 0; }
  local bad
  bad="$(python3 -I - "$WINE_DIR" <<'PY'
import hashlib, os, sys
root = sys.argv[1]; bad = []
for line in open(os.path.join(root, ".azur-manifest"), encoding="utf-8"):
    want, rel = line.rstrip("\n").split("\t", 1)
    if want == "link":
        target, rel = rel.split("\t", 1); p = os.path.join(root, rel)
        if not (os.path.islink(p) and os.readlink(p) == target): bad.append(rel)
        continue
    p = os.path.join(root, rel)
    try:
        h = hashlib.sha256()
        with open(p, "rb") as fh:
            for b in iter(lambda: fh.read(1 << 20), b""): h.update(b)
        if h.hexdigest() != want: bad.append(rel)
    except OSError:
        bad.append(rel)
for b in bad[:10]: print("  다름: " + b)
print(len(bad))
PY
)"
  local n; n="$(echo "$bad" | tail -1)"
  echo "$bad" | sed '$d'
  if [ "$n" = 0 ]; then echo "런타임 파일이 모두 받았을 때 그대로예요."; echo "result=ok"
  else echo "런타임 파일 ${n}개가 받았을 때와 달라요. 고치기를 눌러 주세요."; echo "result=bad $n"; fi
}

cmd_repair_runtime() { # 받아 둔(없으면 새로 받은) 런타임 압축에서 다르거나 없는 파일만 다시 풀어요
  runtime_repair
  engine_sync || true   # 저사양 엔진을 골라 뒀으면 고친 런타임에 다시 깔아요
}
RUNTIME_TGZ="$APP_HOME/cache/$RUNTIME_NAME.tar.xz"   # 받아 둔 공식 런타임 압축 (고치기와 기본 엔진 깔기에 써요)
runtime_tarball_have() { [ -f "$RUNTIME_TGZ" ] && [ "$(sha_of "$RUNTIME_TGZ")" = "$RUNTIME_SHA256" ]; }   # 받아 둔 공식 런타임 압축이 맞아요
runtime_tarball() { # 공식 런타임 압축을 준비해요: 받아 둔 것이 맞으면 그대로, 아니면 새로 받아요 (약 296MB). 못 하면 1
  local part="$RUNTIME_TGZ.part"
  if runtime_tarball_have; then return 0; fi
  mkdir -p "$APP_HOME/cache" || return 1
  rm -f "$APP_HOME"/cache/azur-runtime-*.tar.xz
  echo "런타임을 받아요 (약 296MB)…"
  fetch "$RUNTIME_URL" "$part" "Wine + DXMT 런타임" || { rm -f "$part"; return 1; }
  if [ "$(sha_of "$part")" != "$RUNTIME_SHA256" ]; then
    rm -f "$part"; warn "런타임 파일 체크섬이 맞지 않아요."; return 1
  fi
  mv "$part" "$RUNTIME_TGZ"
}
runtime_repair() { # 공식 런타임(기본 엔진)으로 되돌려요
  [ "$(cmd_running)" = no ] || die "넥슨 플러그나 게임이 켜져 있어요. 종료한 뒤 고쳐 주세요."
  local tgz="$RUNTIME_TGZ" tmp n
  runtime_tarball || die "런타임을 받지 못했어요. 인터넷 연결을 확인해 주세요."
  tmp="$(mktemp -d)"; mkdir -p "$tmp/x"; tar -xJf "$tgz" -C "$tmp/x"
  xattr -dr com.apple.quarantine "$tmp/x/wine" 2>/dev/null || true
  runtime_manifest "$tmp/x/wine" > "$tmp/x/wine/.azur-manifest"
  mkdir -p "$WINE_DIR"
  # 저사양 엔진만 가진 파일은 먼저 지워요 (공식 런타임에 없는 파일이라 아래에서 되돌려지지 않아서요).
  engine_files clean "$ENGINE_MARK" "$ENGINE_ENV_REL" >/dev/null 2>&1 || true
  rm -f "$ENGINE_MARK"
  n="$(python3 -I - "$tmp/x/wine" "$WINE_DIR" <<'PY'
import filecmp, os, shutil, sys
src, dst = sys.argv[1], sys.argv[2]; fixed = 0
for d, dirs, files in os.walk(src):
    rel_d = os.path.relpath(d, src)
    os.makedirs(os.path.join(dst, rel_d), exist_ok=True)
    for f in files:
        s = os.path.join(d, f); t = os.path.join(dst, rel_d, f)
        if os.path.islink(s):
            if not (os.path.islink(t) and os.readlink(t) == os.readlink(s)):
                if os.path.lexists(t): os.remove(t)
                os.symlink(os.readlink(s), t); fixed += 1
        elif os.path.islink(t) or not os.path.isfile(t) or not filecmp.cmp(s, t, shallow=False):
            if os.path.lexists(t): os.remove(t)
            shutil.copy2(s, t); fixed += 1
print(fixed)
PY
)"
  echo "$RUNTIME_NAME" > "$WINE_DIR/.azur-runtime"
  rm -f "$WINE_DIR/.azur-runtime-custom"
  rm -rf "$tmp"
  echo "런타임 파일 ${n}개를 고쳤어요."
}

runtime_current() { [ -x "$WINE_DIR/bin/wine" ] && [ "$(cat "$WINE_DIR/.azur-runtime" 2>/dev/null)" = "$RUNTIME_NAME" ]; }

# ---- 엔진 (기본 / 저사양 / 시험 / DXMT 개발판) ----
# 엔진을 바꾸면 전에 쓰던 엔진의 파일을 지우고 새 엔진의 파일을 깔아요. 두 엔진을 함께 두지 않아요.
# 엔진들은 같은 소스에서 빌드해서 파일 몇 개만 달라요 (runtime/build-runtime.sh의 VARIANT). 그래서
#   저사양이나 시험 엔진으로 갈 때는 다른 파일만 든 꾸러미(약 9MB)를 받아서 깔고,
#   기본으로 돌아올 때는 받아 둔 공식 런타임 압축에서 그 파일만 다시 꺼내 깔고 꾸러미는 지워요.
#   저사양과 시험 사이를 오갈 때는 기본을 거쳐요.
# 바꾼 결과는 그 엔진의 런타임 전체를 새로 푼 것과 파일 하나하나가 같아요.
# 저사양과 시험 엔진은 실행 파일은 같고, 꾸러미에 든 share/wine/azur-engine.env 가 켜는 기능이 달라요.
# 런처가 같은 이름의 환경 변수를 넘기면 그 값이 이겨요.
#   저사양 (lite): 컨트롤러 입력을 화면 주사율만큼만 전달 (최소 60, hid_hz_once. DualSense는 초당 250번 보내요)
#                  + 로딩 때 텍스처 업로드를 16MB씩 나눠 GPU로 보내기 (DXMT 10번 패치, DXMT_STAGING_CAP_MB=16).
#                    시험 창에서 텍스처 341MB를 한 프레임에 만들 때 그래픽 메모리 최대 695→439MB, 다 쓴 뒤에도 남는
#                    업로드용 메모리 353→97MB, 세 번 거듭 로딩하면 1079→439MB. 켠 채 게임이 굳으면 감시가 다음 실행부터
#                    꺼요(STAGING_AUTO_OFF).
#                  + 게임 창이 하나도 안 보이는 동안(최소화, 다른 창에 다 가려짐) 프레임 낮추기 (DXMT 11번 패치,
#                    DXMT_HIDDEN_FPS=15): 가려지고 1초 뒤부터 30 FPS, 1분 뒤부터 15 FPS. macOS는 안 보이는 창을 늦추지
#                    않고 프레임 상한도 그때는 안 들어서, 시험 창(60Hz, 상한 60)이 가려지면 60 → 120 FPS로 오히려 올랐어요.
#                    낮춘 동안은 DXMT가 HIDDEN_BEAT 파일을 1초마다 건드려서 감시가 굳은 게임과 구별해요 (stall_tick).
#                    켠 채 게임이 굳으면 감시가 다음 실행부터 꺼요(HIDDEN_AUTO_OFF).
#                  + 빠진 초기화 다시 하기 (DXMT 12번 패치, DXMT_INIT_GUARD=1): DXMT는 텍스처나 버퍼를 처음 채울 자리를
#                    못 잡으면 밀린 일을 GPU로 보낸 뒤 그 채우기를 건너뛰어요 (명령 힙 1MB가 찼을 때, 0으로 채울 버퍼를
#                    키울 때, Metal이 업로드 블록이나 그 버퍼를 안 줬을 때). 켜면 건너뛰지 않고 두 번까지 다시 해요.
#                    시험 프로그램에서 BC7 256x256 텍스처 3,000개를 한 프레임에 만들면 되읽은 387,000줄 가운데 5줄이
#                    틀렸는데 0줄이 됐어요 (16MB씩 나눠 보내면 명령 힙이 차기 전에 보내서 그 시험은 원래도 안 틀려요).
#                    Metal이 업로드 블록을 한 번 안 주면 원본은 그 빈 블록을 링에 둔 채 계속 돌려 써서 그 뒤 업로드가
#                    되풀이해서 빠져요: 시험용으로 블록 하나를 거절시키면 라운드마다 65,600줄 가운데 약 6,000줄, 16MB
#                    상한에서는 약 23,000줄이 틀렸고, 켜면 0줄이에요 (빈 블록은 링에서 빼고, 보낸 묶음을 2초까지 기다려
#                    끝난 블록을 다시 써요). 진짜 맥에서 Metal이 블록을 거절하는 일이 있는지는 아직 몰라요.
#                    GPU에서 실패한 업로드는 d3d11 기록에 "azur init-guard: upload N failed"로 남겨요 (원래는 안 남아요).
#                    실제 게임에서 화면이 달라지는지는 아직 못 봤어요. 켠 채 게임이 굳으면 감시가 다음 실행부터
#                    꺼요(INIT_GUARD_AUTO_OFF).
#                  + 장치를 읽을 때 메모리 잠금을 쥔 채 기다리지 않기, 화면 색 정보를 2초 동안 기억하기.
#                  M5 Pro 실제 게임에서 재니(DualSense 연결, 그때는 초당 100번 제한, 같은 자리 3분씩, 2026-12-03)
#                  FPS는 같고 CPU만 코어의 약 16% 줄었어요. 컨트롤러를 안 쓰면 차이가 없고,
#                  코어나 메모리가 적은 맥에서 FPS나 로딩으로 이어지는지는 아직 못 쟀어요.
#                  그런 맥에 권하기만 하고(engine_recommended) 알아서 바꾸지는 않아요.
#   시험 (test):   개발 중인 변경을 먼저 켜 보는 엔진. p13: QueryPerformanceCounter를 시스템 콜 없이 계산하기
#                  (WINE_AZUR_QPC_USER=1, runtime/patches/apply.py 15). 켠 채 게임이 굳거나 충돌하면 감시가 다음
#                  실행부터 꾸러미의 기본값을 읽지 않게 해요(TEST_AUTO_OFF, 시험 엔진을 다시 고르면 다시 켜져요).
#                  p12까지 켜던 두 가지(장치 읽기 때 메모리 잠금, 화면 색 정보 캐시)는 게임에서 효과가 없어서 뺐어요.
# 꾸러미는 정해진 기본 런타임(ENGINE_BASE)에 맞춰 만든 것이라, RUNTIME_NAME을 올리면 꾸러미도 새로 만들어야 해요.
# 맞는 꾸러미가 없으면(체크섬을 비우면) 그 엔진은 고를 수 없고, 골라 둔 설정이 있어도 기본 엔진으로 돌아요.
ENGINE_BASE="azur-runtime-cx26.3.0-dxmt0.80-p13r2"
ENGINE_URL_BASE="https://github.com/SELCORE/azur-promilia-launcher/releases/download/runtime-cx26.3.0-dxmt0.80-p13r2-engines"
ENGINE_NAMES="lite test dxmt d3dmetal"
# 저사양 꾸러미 p15-lite: 기본값 파일에 더해 DXMT 11번 패치(안 보일 때 프레임 낮추기)가 든 winemetal.so와, 11번과
# 12번 패치(빠진 초기화 다시 하기)가 든 d3d11.dll이 들어 있어요. 기본 런타임 p13은 그 패치들 없이 빌드한 것이라서요
# (기본 런타임을 그 패치들로 다시 빌드하면 다시 2KB가 돼요). winemetal.so는 p14-lite에 든 것과 같은 파일이에요.
ENGINE_LITE_REV="p15-lite"
ENGINE_LITE_SHA256="a3594620cf4da93e82edddeff942f4c0af7e088834c8be8f98f7cd934399be16"
ENGINE_LITE_BYTES=9595104
ENGINE_TEST_REV="p13r2-test"
ENGINE_TEST_SHA256="6a2e084c625fe2a0493ed5258e9a556eb77c610824c5b4b2ea83523e7781bff8"
ENGINE_TEST_BYTES=1128
# DXMT 개발판 (dxmt): 그래픽 변환기 DXMT만 정식판 0.80 대신 개발 중인 최신 소스(main, 2026-12-02의 41cb137)로 바꿔요.
#   Wine 쪽은 기본 엔진과 같아요. 0.80 뒤로 셰이더 변환과 D3D11 쪽 고침이 들어가 있어서 맥에 따라 더 잘 돌 수도,
#   새 문제가 생길 수도 있어요. 우리 수정(자동 HDR, GPU 멈춤 방지 등)은 runtime/patches/dxmt-main-apply.py로 옮겨 얹었어요.
#   시험 창(D3D11, 64비트·32비트)에서 화면 내보내기·업스케일·자동 HDR·주사율 상한이 도는 것을 확인했고,
#   실제 게임은 M5 Pro 한 대에서 2026-12-03부터 써 봤어요. 꾸러미가 받는 곳이 달라서 주소를 따로 둬요.
#   꾸러미는 41cb137에 늦은 프레임 추적(dxmt-main-apply.py 9)과 0.80 쪽 패치 9·10(기록 바로 쓰기, 업로드 나눠 보내기,
#   기본 꺼짐)을 더한 거예요. 프레임 기록을 켜면 늦은 프레임마다 "azur spike" 줄을 남겨요.
#   p15 꾸러미(2026-12-09, p13r2 런타임 기준)는 0.80 쪽 11·12(안 보일 때 프레임 낮추기, 빠진 초기화 다시 하기)의 코드도
#   들어 있지만 이 엔진에서는 꺼져 있어요 (DXMT_HIDDEN_FPS, DXMT_INIT_GUARD를 직접 주면 켜져요).
ENGINE_DXMT_REV="dxmt-main-41cb137-p15"
ENGINE_DXMT_SHA256="fd14dd0cce5f27d6d25d0469a39305a88fa7f07a0dfab9afb852e285428ef88e"
ENGINE_DXMT_BYTES=11496008
ENGINE_DXMT_URL_BASE="https://github.com/SELCORE/azur-promilia-launcher/releases/download/engine-dxmt-main-41cb137-p15"
# 직접 받아 둔 꾸러미를 두는 폴더: 여기에 체크섬이 맞는 꾸러미가 있으면 받지 않고 그걸 써요 (인터넷 없이 깔 때, 올리기 전에 써 볼 때).
ENGINE_LOCAL_DIR="$APP_HOME/engine-packages"
# D3DMetal (d3dmetal): 그래픽 변환기를 DXMT 대신 Apple Game Porting Toolkit의 D3DMetal로 바꿔요 (64비트 D3D10/11/12).
#   D3DMetal은 런처가 받아 주지 않아요. 쓰는 사람이 Apple 개발자 사이트에서 받은 "Evaluation environment for
#   Windows games" 디스크 이미지에서 gptk-import 가 꾸러미를 만들어 engine-packages 폴더에 둬요. 그 꾸러미의
#   버전·체크섬·크기는 d3dmetal.info 에 적어요 (이 파일이 없으면 이 엔진은 고를 수 없어요).
#   DXMT의 기능(자동 HDR, MetalFX 업스케일, 프레임 상한)은 이 엔진에서 듣지 않아요. 32비트 프로그램은 그대로 DXMT로 그려요.
GPTK_INFO="$ENGINE_LOCAL_DIR/d3dmetal.info"
ENGINE_ENV_REL="share/wine/azur-engine.env"     # 엔진의 기본값 파일 (기본 엔진에는 없어요)
# 깔린 엔진: 이 파일이 없으면 기본. 있으면 첫 줄이 "<엔진> <꾸러미 버전>", 다음 줄부터 그 엔진이 깐 파일 목록
# ("R <경로>" 기본 엔진의 파일을 지우고 깐 것, "A <경로>" 기본 엔진에는 없던 것, "L <경로>" 기본 엔진에는 없던 링크).
ENGINE_MARK="$WINE_DIR/.azur-engine"

# engine_spec <엔진>  그 엔진의 꾸러미 정보를 E_REV E_SHA256 E_BYTES E_TITLE E_FILE E_URL 에 넣어요.
# 모르는 엔진이거나 지금 런타임에 맞는 꾸러미가 없으면 1
engine_spec() {
  E_REV="" E_SHA256="" E_BYTES=0 E_TITLE="" E_FILE="" E_URL=""
  local base="$ENGINE_URL_BASE"
  case "$1" in
    lite) E_REV="$ENGINE_LITE_REV"; E_SHA256="$ENGINE_LITE_SHA256"; E_BYTES="$ENGINE_LITE_BYTES"; E_TITLE="저사양" ;;
    test) E_REV="$ENGINE_TEST_REV"; E_SHA256="$ENGINE_TEST_SHA256"; E_BYTES="$ENGINE_TEST_BYTES"; E_TITLE="시험" ;;
    dxmt) E_REV="$ENGINE_DXMT_REV"; E_SHA256="$ENGINE_DXMT_SHA256"; E_BYTES="$ENGINE_DXMT_BYTES"; E_TITLE="DXMT 개발판"; base="$ENGINE_DXMT_URL_BASE" ;;
    d3dmetal)
      [ -f "$GPTK_INFO" ] || return 1
      E_REV="$(sed -n 's/^rev=//p' "$GPTK_INFO" | head -1)"; E_SHA256="$(sed -n 's/^sha256=//p' "$GPTK_INFO" | head -1)"
      E_BYTES="$(sed -n 's/^bytes=//p' "$GPTK_INFO" | head -1)"; E_TITLE="D3DMetal"; base=""
      [[ "$E_REV" =~ ^d3dmetal-[0-9A-Za-z.]+$ ]] && [[ "$E_SHA256" =~ ^[0-9a-f]{64}$ ]] && [[ "$E_BYTES" =~ ^[0-9]+$ ]] || { E_SHA256=""; return 1; } ;;
    *) return 1 ;;
  esac
  [ -n "$E_SHA256" ] && [ "$ENGINE_BASE" = "$RUNTIME_NAME" ] || return 1
  E_FILE="$APP_HOME/cache/azur-engine-overlay-$E_REV.tar.xz"
  [ -z "$base" ] || E_URL="$base/azur-engine-overlay-$E_REV.tar.xz"   # 주소가 없는 엔진은 직접 넣어 둔 꾸러미로만 깔아요
}
# 그 엔진의 꾸러미가 이미 있어요 (받아 둔 것, 또는 직접 넣어 둔 것). engine_spec을 먼저 불러요.
engine_package_have() {
  if [ -f "$E_FILE" ] && [ "$(sha_of "$E_FILE")" = "$E_SHA256" ]; then return 0; fi
  local own; own="$ENGINE_LOCAL_DIR/$(basename "$E_FILE")"
  [ -f "$own" ] && [ "$(sha_of "$own")" = "$E_SHA256" ]
}
engine_available() { # 지금 런타임에 깔 수 있는 엔진 이름 (기본 말고)
  local e out=""
  for e in $ENGINE_NAMES; do if engine_spec "$e"; then out="$out $e"; fi; done
  echo "${out# }"
}
engine_installed() { # default | lite | test | stale (예전 꾸러미가 깔려 있어요)
  local first name rev
  first="$(head -1 "$ENGINE_MARK" 2>/dev/null || true)"
  name="${first%% *}"; rev="${first#* }"
  if [ -z "$name" ]; then echo default
  elif engine_spec "$name" && [ "$rev" = "$E_REV" ]; then echo "$name"
  else echo stale; fi
}
engine_wanted() { # 설정에서 고른 엔진. 그 엔진을 깔 수 없는 런타임이면 기본
  local e; e="$(setting engine)"
  # 안전하게 켜기(play --safe)는 그 판만 기본 엔진으로 켜요. 엔진도 실험 설정이라, 엔진을 그대로 두면 또 꺼졌을 때
  # "실험 설정 때문은 아니에요"라고 잘못 알렸어요. 기본 엔진의 파일은 받아 둔 공식 런타임 압축에서 꺼내요 (M5 Pro에서
  # 10초쯤). 그게 없으면 한 번 누른 안전하게 켜기가 296MB를 받게 되니, 그때는 엔진을 그대로 두고 기록에 남겨요
  # (safe_mark). 다음에 보통으로 켜면 engine_sync가 설정의 엔진으로 다시 깔아요 (꾸러미는 남겨 둬요).
  if [ "${AZUR_SAFE:-}" = 1 ] && [ "$e" != default ] && runtime_tarball_have; then echo default; return 0; fi
  if [ "$e" != default ] && engine_spec "$e" && runtime_current && [ ! -f "$WINE_DIR/.azur-runtime-custom" ]; then
    echo "$e"
  else echo default; fi
}
engine_label() { # 사람이 읽는 이름
  local e; e="$(engine_installed)"
  case "$e" in
    default) echo "기본" ;;
    stale) echo "예전 꾸러미 ($(head -1 "$ENGINE_MARK" 2>/dev/null))" ;;
    *) engine_spec "$e"; echo "$E_TITLE ($E_REV)" ;;
  esac
}
engine_recommended() { # 이 맥에 권하는 엔진: 고성능 코어가 4개 이하이거나 메모리가 8GB 이하면 저사양 (권하기만 해요)
  local pcores mem
  pcores="$(sysctl -n hw.perflevel0.physicalcpu 2>/dev/null || sysctl -n hw.physicalcpu 2>/dev/null || echo 0)"
  mem="$(sysctl -n hw.memsize 2>/dev/null || echo 0)"
  [[ "$pcores" =~ ^[0-9]+$ ]] || pcores=0
  [[ "$mem" =~ ^[0-9]+$ ]] || mem=0
  if engine_spec lite && { { [ "$pcores" -ge 1 ] && [ "$pcores" -le 4 ]; } || { [ "$mem" -ge 1 ] && [ "$mem" -le 8589934592 ]; }; }; then
    echo lite
  else echo default; fi
}

# 한 엔진의 파일을 지우고 다른 엔진의 파일을 깔아요. 검사 기준(.azur-manifest)의 그 줄도 함께 고쳐서,
# 바꾼 뒤에도 런타임 검사가 통과하고 다른 파일이 깨지면 여전히 잡아내요. 파일을 지우는 일은 여기서만 하고,
# wine 폴더 안의 일반 파일만 지워요 (폴더, 링크, 폴더 밖을 가리키는 경로는 건드리지 않아요).
#   install <새 엔진의 파일을 푼 wine 폴더>          그 안의 파일을 모두 깔아요. 출력: 깐 파일마다 "R <경로>" 또는 "A <경로>",
#           꾸러미에 든 링크(wine 폴더 안쪽을 가리키는 것만)는 "L <경로>"
#   remove  <기본 엔진의 파일을 푼 wine 폴더> <표식>  표식의 R 파일은 지우고 기본 엔진 것을 깔고, A 파일은 지워요. 출력: 파일 수
#           기본 엔진의 파일이 하나라도 없으면 아무것도 안 바꾸고 3으로 끝나요.
#   members <표식>                                    표식의 R 파일 경로 (공식 런타임 압축에서 꺼낼 이름: wine/<경로>)
#   clean   <표식> [경로...]                          표식의 A 파일과 넘겨받은 경로를 지워요 (검사 기준은 그대로)
#   packages <cache 폴더> [남길 파일 이름]            받아 둔 엔진 꾸러미(azur-engine-overlay-*) 가운데 남길 것 말고는 지워요
engine_files() {
  python3 -I - "$WINE_DIR" "$@" <<'PY'
import hashlib, os, shutil, sys
wine, mode = sys.argv[1], sys.argv[2]
man = os.path.join(wine, ".azur-manifest")

def sha(p):
    h = hashlib.sha256()
    with open(p, "rb") as fh:
        for b in iter(lambda: fh.read(1 << 20), b""): h.update(b)
    return h.hexdigest()

def put(new, dst):  # 옆에 새 파일을 써 놓고 이름을 바꿔요: 전의 파일은 이때 지워지고, 도중에 멈춰도 반쪽 파일이 남지 않아요
    os.makedirs(os.path.dirname(dst), exist_ok=True)
    shutil.copy2(new, dst + ".azur-new")
    os.replace(dst + ".azur-new", dst)

def drop(rel):      # wine 폴더 안의 일반 파일 하나만 지워요
    p = os.path.join(wine, rel)
    if inside(rel) and os.path.isfile(p) and not os.path.islink(p): os.remove(p)

def rows_of(path):  # [sha 또는 "link", 나머지]
    with open(path, encoding="utf-8") as fh:
        return [line.rstrip("\n").split("\t", 1) for line in fh if "\t" in line]

def write_rows(rows):
    with open(man + ".azur-new", "w", encoding="utf-8") as fh:
        fh.write("".join("\t".join(r) + "\n" for r in rows))
    os.replace(man + ".azur-new", man)

def inside(rel):
    return bool(rel) and not os.path.isabs(rel) and ".." not in rel.split("/")

def link_ok(rel, target):  # 꾸러미의 링크는 wine 폴더 안쪽을 가리키는 상대 경로만 받아요
    if not target or os.path.isabs(target): return False
    return inside(os.path.normpath(os.path.join(os.path.dirname(rel), target)))

def unlink(rel):    # 엔진이 만든 링크 하나만 지워요
    p = os.path.join(wine, rel)
    if inside(rel) and os.path.islink(p): os.remove(p)

def prune(rels):    # 파일을 지워서 빈 폴더가 됐으면 그 폴더도 지워요 (wine 폴더 안에서만)
    for rel in rels:
        d = os.path.dirname(rel)
        while d and inside(d):
            try: os.rmdir(os.path.join(wine, d))
            except OSError: break
            d = os.path.dirname(d)

def marked(path):   # 표식의 목록: (지우고 깐 것, 새로 생긴 것, 새로 생긴 링크)
    replaced, added, linked = [], [], []
    try:
        with open(path, encoding="utf-8") as fh: lines = fh.read().split("\n")[1:]
    except OSError:
        lines = []
    for line in lines:
        kind, _, rel = line.partition(" ")
        if not inside(rel): continue
        if kind == "R": replaced.append(rel)
        elif kind == "A": added.append(rel)
        elif kind == "L": linked.append(rel)
    return replaced, added, linked

if mode == "install":
    src = sys.argv[3]
    files, links = [], []
    for d, dirs, names in os.walk(src):
        dirs.sort()
        for n in sorted(dirs + names):
            p = os.path.join(d, n); rel = os.path.relpath(p, src)
            if os.path.islink(p):
                if not link_ok(rel, os.readlink(p)): sys.exit("꾸러미에 폴더 밖을 가리키는 링크가 있어요: " + n)
                links.append((rel, os.readlink(p)))
            elif os.path.isdir(p): continue
            elif not os.path.isfile(p): sys.exit("꾸러미에 일반 파일이 아닌 것이 있어요: " + n)
            else: files.append(rel)
    if not files: sys.exit("꾸러미가 비어 있어요.")
    for rel in files:
        if os.path.islink(os.path.join(wine, rel)): sys.exit("런타임의 링크는 바꾸지 않아요: " + rel)
    for rel, target in links:
        if os.path.lexists(os.path.join(wine, rel)): sys.exit("런타임에 이미 있는 것은 링크로 바꾸지 않아요: " + rel)
    rows = rows_of(man)
    known = {r[1]: r for r in rows if r[0] != "link"}
    out = []
    for rel in files:
        had = os.path.isfile(os.path.join(wine, rel))
        put(os.path.join(src, rel), os.path.join(wine, rel))
        h = sha(os.path.join(wine, rel))
        if rel in known: known[rel][0] = h
        else: rows.append([h, rel])
        out.append(("R " if had else "A ") + rel)
    for rel, target in links:
        dst = os.path.join(wine, rel)
        os.makedirs(os.path.dirname(dst), exist_ok=True)
        os.symlink(target, dst)
        rows.append(["link", target + "\t" + rel])
        out.append("L " + rel)
    write_rows(rows)
    print("\n".join(out))
elif mode == "remove":
    src = sys.argv[3]
    replaced, added, linked = marked(sys.argv[4])
    if not replaced and not added: sys.exit(3)
    for rel in replaced:
        p = os.path.join(src, rel)
        if os.path.islink(p) or not os.path.isfile(p): sys.exit(3)     # 깔 기본 엔진 파일이 없어요
    rows = rows_of(man)
    known = {r[1]: r for r in rows if r[0] != "link"}
    for rel in replaced:
        put(os.path.join(src, rel), os.path.join(wine, rel))
        h = sha(os.path.join(wine, rel))
        if rel in known: known[rel][0] = h
        else: rows.append([h, rel])
    for rel in added: drop(rel)
    for rel in linked: unlink(rel)
    prune(added + linked)
    gone, ungone = set(added), set(linked)
    write_rows([r for r in rows if (r[0] == "link" and r[1].split("\t")[-1] not in ungone)
                or (r[0] != "link" and r[1] not in gone)])
    print(len(replaced) + len(added) + len(linked))
elif mode == "members":
    for rel in marked(sys.argv[3])[0]: print("wine/" + rel)
elif mode == "clean":
    m = marked(sys.argv[3])
    for rel in m[1] + sys.argv[4:]: drop(rel)
    for rel in m[2]: unlink(rel)
    prune(m[1] + m[2])
elif mode == "packages":
    cache, keep = sys.argv[3], sys.argv[4:]
    if os.path.isdir(cache):
        for n in os.listdir(cache):
            p = os.path.join(cache, n)
            if n.startswith("azur-engine-overlay-") and n not in keep and os.path.isfile(p) and not os.path.islink(p):
                os.remove(p)
else:
    sys.exit("install, remove, members, clean, packages 중 하나")
PY
}

engine_fetch() { # <엔진>  그 엔진의 꾸러미를 받아 둬요 (받아 둔 것이 맞으면 그대로 써요). 다른 엔진의 꾸러미는 지워요
  engine_spec "$1" || return 1
  local part="$E_FILE.part"
  engine_files packages "$APP_HOME/cache" "$(basename "$E_FILE")" || true
  if [ -f "$E_FILE" ] && [ "$(sha_of "$E_FILE")" = "$E_SHA256" ]; then return 0; fi
  mkdir -p "$APP_HOME/cache" || return 1
  if engine_package_have; then   # 직접 넣어 둔 꾸러미 (체크섬이 맞아요)
    cp "$ENGINE_LOCAL_DIR/$(basename "$E_FILE")" "$part" && mv "$part" "$E_FILE" && return 0
    rm -f "$part"
  fi
  [ -n "$E_URL" ] || { warn "$E_TITLE 엔진의 꾸러미가 없어요. ./azurctl.sh gptk-import 로 다시 만들어 주세요."; return 1; }
  fetch "$E_URL" "$part" "$E_TITLE 엔진" || { rm -f "$part"; return 1; }
  if [ "$(sha_of "$part")" != "$E_SHA256" ]; then
    rm -f "$part"; warn "$E_TITLE 엔진 파일 체크섬이 맞지 않아요."; return 1
  fi
  mv "$part" "$E_FILE"
}

# 깔려 있는 저사양(또는 시험) 엔진의 파일을 지우고 기본 엔진의 파일을 깔아요. 기본 엔진의 파일은 받아 둔 공식 런타임
# 압축에서 꺼내요 (받아 둔 것이 없으면 약 296MB를 받아요). 표식의 목록을 쓸 수 없으면 공식 런타임 전체와 맞춰요.
engine_to_default() {
  local tmp n="" ok=0 m members=() was
  was="$(engine_label)"
  say "$was 엔진을 지우고 기본 엔진을 까는 중"
  while read -r m; do [ -n "$m" ] && members+=("$m"); done < <(engine_files members "$ENGINE_MARK" 2>/dev/null || true)
  if [ "${#members[@]}" -gt 0 ] && runtime_tarball; then
    tmp="$(mktemp -d)" || return 1
    if tar -xJf "$RUNTIME_TGZ" -C "$tmp" "${members[@]}" 2>/dev/null \
       && n="$(engine_files remove "$tmp/wine" "$ENGINE_MARK")"; then ok=1; fi
    rm -rf "$tmp"
  fi
  if [ "$ok" = 1 ]; then
    rm -f "$ENGINE_MARK"
    echo "$was 엔진을 지우고 기본 엔진을 깔았어요 (파일 ${n}개)."
  else
    runtime_repair || return 1
    echo "$was 엔진을 지우고 기본 엔진을 깔았어요."
  fi
}

engine_apply() { # <엔진>  기본 엔진의 파일을 지우고 그 엔진의 파일을 깔아요 (기본 엔진이 깔려 있을 때만 불러요)
  [ -f "$WINE_DIR/.azur-manifest" ] || { warn "런타임에 검사 기준이 없어요. 엔진 탭의 런타임 검사를 먼저 눌러 주세요."; return 1; }
  engine_fetch "$1" || { warn "엔진을 받지 못했어요. 인터넷 연결을 확인해 주세요."; return 1; }
  say "$E_TITLE 엔진을 까는 중"
  local tmp list="" ok=0
  tmp="$(mktemp -d)" || return 1
  if tar -xJf "$E_FILE" -C "$tmp" 2>/dev/null && [ -d "$tmp/wine" ]; then
    xattr -dr com.apple.quarantine "$tmp/wine" 2>/dev/null || true
    if list="$(engine_files install "$tmp/wine")"; then ok=1; fi
  fi
  rm -rf "$tmp"
  if [ "$ok" != 1 ]; then
    warn "$E_TITLE 엔진을 깔지 못했어요. 기본 엔진으로 되돌려요."
    runtime_repair >/dev/null || true
    return 1
  fi
  printf '%s %s\n%s\n' "$1" "$E_REV" "$list" > "$ENGINE_MARK"
  # 저사양 엔진을 새로 깔면 업로드 나눠 보내기, 안 보일 때 프레임 낮추기, 빠진 초기화 다시 하기의 자동 끄기 기록을
  # 지워서 다시 켜요 (또 굳으면 감시가 다시 꺼요).
  if [ "$1" = lite ]; then rm -f "$STAGING_AUTO_OFF" "$HIDDEN_AUTO_OFF" "$INIT_GUARD_AUTO_OFF"; fi
  echo "기본 엔진의 파일을 지우고 $E_TITLE 엔진($E_REV)을 깔았어요 (파일 $(printf '%s\n' "$list" | grep -c .)개)."
}

# 고른 엔진(설정의 engine)과 깔린 엔진이 다르면 맞춰요. Wine이 꺼져 있을 때만 바꿔요. 0=맞아요, 1=못 맞췄어요
engine_sync() {
  [ -x "$WINE_DIR/bin/wine" ] || return 0
  local want have keep=""
  want="$(engine_wanted)"; have="$(engine_installed)"
  if [ "$want" != "$have" ]; then
    if [ "$(cmd_running)" != no ]; then
      echo "게임이나 넥슨 플러그가 켜져 있어요. 엔진은 모두 끈 뒤 다음에 켤 때 바뀌어요."; return 1
    fi
    if [ "$have" != default ]; then engine_to_default || return 1; fi
    if [ "$want" != default ]; then engine_apply "$want" || return 1; fi
  fi
  # 쓰지 않는 엔진의 꾸러미는 남겨 두지 않아요 (설정에서 고른 엔진의 것은 고치기와 다시 깔기에 쓰려고 남겨요.
  # 안전하게 켜기로 그 판만 기본 엔진을 깔았을 때도 남겨서, 다음에 보통으로 켤 때 다시 받지 않게 해요).
  local conf; conf="$(setting engine)"
  if [ "$conf" != default ] && engine_spec "$conf"; then keep="$(basename "$E_FILE")"; fi
  engine_files packages "$APP_HOME/cache" ${keep:+"$keep"} || true
  return 0
}

# 앱이 쓰는 한 줄. 인자가 없을 때: want= installed= available=<0|1> engines=<쉼표로 이은 이름> recommend=<default|lite> <이름>_rev=…
cmd_engine() { # [default|lite|test|dxmt]  엔진 보기 / 바꾸기
  local to="${1:-}" e avail revs=""
  if [ -z "$to" ]; then
    avail="$(engine_available)"
    for e in $avail; do engine_spec "$e"; revs="$revs ${e}_rev=$E_REV"; done
    echo "want=$(setting engine) installed=$(engine_installed) available=$([ -n "$avail" ] && echo 1 || echo 0) engines=${avail// /,} recommend=$(engine_recommended)$revs"
    return 0
  fi
  need_wine
  if [ "$to" != default ]; then
    [ ! -f "$WINE_DIR/.azur-runtime-custom" ] || die "직접 넣은 시험용 런타임에는 다른 엔진을 깔 수 없어요. 먼저 ./azurctl.sh repair-runtime"
    runtime_current || die "런타임이 옛것이에요. 런처에서 준비를 먼저 마쳐 주세요."
  fi
  local before; before="$(setting engine)"
  cmd_set engine "$to" >/dev/null
  # 시험 엔진을 (다시) 고르면 굳거나 충돌해서 꺼 둔 실험을 다시 켜요 (TEST_AUTO_OFF)
  if [ "$to" = test ]; then rm -f "$TEST_AUTO_OFF"; fi
  if [ "$(engine_wanted)" != "$(engine_installed)" ] && [ "$(cmd_running)" != no ]; then
    echo "골라 뒀어요. 게임과 넥슨 플러그를 모두 끈 뒤 다음에 켤 때 바뀌어요."
    return 0
  fi
  if ! engine_sync; then
    cmd_set engine "$before" >/dev/null
    engine_sync >/dev/null 2>&1 || true
    die "엔진을 바꾸지 못했어요. 원래 엔진 그대로예요."
  fi
  echo "지금 엔진: $(engine_label)"
}

# 앱의 엔진 받기 화면이 쓰는 한 줄: 그 엔진으로 바꾸려면 받아야 할 바이트 (받을 것이 없으면 0)
#   download=<합계> package=<엔진 꾸러미> runtime=<공식 런타임 압축>
cmd_engine_plan() { # <default|lite|test|dxmt>
  local to="${1:?엔진 이름}" pkg=0 rt=0 have
  have="$(engine_installed)"
  if [ "$to" != default ]; then
    engine_spec "$to" || die "이 버전에는 지금 런타임에 맞는 그 엔진이 없어요: $to"
    if [ "$have" != "$to" ] && ! engine_package_have; then pkg="$E_BYTES"; fi
  fi
  # 저사양이나 시험 엔진에서 떠날 때는 기본 엔진의 파일을 공식 런타임 압축에서 꺼내요. 받아 둔 것이 없으면 그것도 받아요.
  if [ "$have" != default ] && [ "$have" != "$to" ] \
     && ! runtime_tarball_have; then
    rt="$RUNTIME_BYTES"
  fi
  echo "download=$((pkg + rt)) package=$pkg runtime=$rt"
}

# 받아 둔 GPTK에서 D3DMetal 엔진 꾸러미를 만들어요. 인자가 없으면 연결된 디스크 이미지와 다운로드 폴더에서 찾아요
# (정식판을 베타보다 먼저 골라요). Apple이 서명한 D3DMetal인지 확인하고, 파일을 이 맥의 engine-packages 폴더에만 둬요.
#   출력의 마지막 줄: d3dmetal rev=<버전> bytes=<크기>
gptk_find() {
  local c best="" beta=""
  for c in "$HOME"/Downloads/Evaluation_environment_for_Windows_games*.dmg /Volumes/Evaluation\ environment\ for\ Windows\ games*; do
    [ -e "$c" ] || continue
    case "$c" in *[Bb]eta*) beta="$c" ;; *) best="$c" ;; esac
  done
  echo "${best:-$beta}"
}
gptk_mounted() { # <dmg>  그 이미지가 이미 연결돼 있으면 연결된 자리
  hdiutil info -plist 2>/dev/null | python3 -I -c '
import os, plistlib, sys
want = os.path.realpath(sys.argv[1])
try: info = plistlib.loads(sys.stdin.buffer.read())
except Exception: sys.exit(0)
for im in info.get("images", []):
    if os.path.realpath(im.get("image-path", "")) == want:
        for e in im.get("system-entities", []):
            if e.get("mount-point"): print(e["mount-point"]); sys.exit(0)
' "$1"
}
cmd_gptk_import() { # [디스크 이미지(.dmg) | 연결된 볼륨 | redist가 든 폴더]
  local src="${1:-}" mnt="" tmp rc=0
  [ -n "$src" ] || src="$(gptk_find)"
  [ -n "$src" ] && [ -e "$src" ] || die "GPTK를 찾지 못했어요. Apple 개발자 사이트에서 Evaluation environment for Windows games 를 받아 주세요."
  tmp="$(mktemp -d)" || die "임시 폴더를 만들지 못했어요."
  if [ -f "$src" ]; then
    local open; open="$(gptk_mounted "$src")"
    if [ -n "$open" ] && [ -d "$open" ]; then src="$open"      # 이미 열어 둔 이미지는 그 자리에서 읽어요
    else
      mnt="$tmp/mnt"; mkdir -p "$mnt"
      hdiutil attach -nobrowse -readonly -mountpoint "$mnt" "$src" >/dev/null 2>&1 || { rmdir "$mnt" "$tmp" 2>/dev/null; die "디스크 이미지를 열지 못했어요: $(basename "$src")"; }
      src="$mnt"
    fi
  fi
  if gptk_pack "$src" "$tmp"; then :; else rc=$?; fi
  [ -z "$mnt" ] || hdiutil detach "$mnt" >/dev/null 2>&1 || true
  rm -rf "$tmp"
  return "$rc"
}
gptk_pack() { # <GPTK 폴더> <임시 폴더>
  local src="$1" tmp="$2" lib="" fw ver rev pkg d st f n
  for d in "$src/redist/lib" "$src/lib" "$src"; do
    if [ -d "$d/external/D3DMetal.framework" ]; then lib="$d"; break; fi
  done
  [ -n "$lib" ] || { warn "여기에는 D3DMetal이 없어요. Evaluation environment for Windows games 가 맞는지 확인해 주세요."; return 1; }
  fw="$lib/external/D3DMetal.framework"
  for f in "$fw/Versions/A/D3DMetal" "$lib/external/libd3dshared.dylib" "$lib/wine/x86_64-windows/d3d11.dll" \
           "$lib/wine/x86_64-windows/dxgi.dll" "$lib/wine/x86_64-unix/d3d11.so" "$lib/wine/x86_64-unix/dxgi.so"; do
    [ -f "$f" ] || { warn "GPTK에 있어야 할 파일이 없어요: ${f#"$lib"/}"; return 1; }
  done
  codesign -v -R="anchor apple" "$fw" >/dev/null 2>&1 || { warn "Apple이 서명한 D3DMetal이 아니에요. 쓰지 않아요."; return 1; }
  ver="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$fw/Versions/A/Resources/Info.plist" 2>/dev/null | tr -cd '0-9A-Za-z.')"
  [ -n "$ver" ] || { warn "D3DMetal 버전을 읽지 못했어요."; return 1; }
  rev="d3dmetal-$ver"
  # GPTK의 배치 그대로 옮겨요. 유닉스 쪽 라이브러리(d3d11.so 등)는 모두 external/libd3dshared.dylib 을 가리키는 링크라서
  # 링크째로 옮겨야 한 벌만 올라와요. 링크가 wine 폴더 안쪽만 가리키는지는 깔 때(engine_files install) 확인해요.
  st="$tmp/stage/wine/lib"
  mkdir -p "$st/external" "$st/wine/x86_64-windows" "$st/wine/x86_64-unix" || return 1
  ditto "$fw" "$st/external/D3DMetal.framework" || return 1
  cp "$lib/external/libd3dshared.dylib" "$st/external/" || return 1
  for d in x86_64-windows x86_64-unix; do
    for f in "$lib/wine/$d"/*; do
      [ -e "$f" ] || continue
      n="$(basename "$f")"
      cp -P "$f" "$st/wine/$d/${n/nvngx-on-metalfx/nvngx}" || return 1   # DXMT의 nvngx가 남지 않게 같은 이름으로 깔아요
    done
  done
  xattr -cr "$tmp/stage" 2>/dev/null || true
  mkdir -p "$ENGINE_LOCAL_DIR" || return 1
  pkg="$ENGINE_LOCAL_DIR/azur-engine-overlay-$rev.tar.xz"
  COPYFILE_DISABLE=1 tar -cJf "$pkg.part" -C "$tmp/stage" wine || { rm -f "$pkg.part"; return 1; }
  for f in "$ENGINE_LOCAL_DIR"/azur-engine-overlay-d3dmetal-*.tar.xz; do   # 전에 만든 다른 버전의 꾸러미는 남기지 않아요
    if [ -f "$f" ] && [ "$f" != "$pkg" ]; then rm -f "$f"; fi
  done
  mv "$pkg.part" "$pkg" || return 1
  printf 'rev=%s\nsha256=%s\nbytes=%s\n' "$rev" "$(sha_of "$pkg")" "$(stat -f %z "$pkg")" > "$GPTK_INFO.part" && mv "$GPTK_INFO.part" "$GPTK_INFO" || return 1
  echo "D3DMetal $ver 꾸러미를 만들었어요. 설정 → 엔진에서 D3DMetal을 고르거나 ./azurctl.sh engine d3dmetal"
  echo "d3dmetal rev=$rev bytes=$(stat -f %z "$pkg")"
}

cmd_init_prefix() {
  need_wine
  mkdir -p "$LOG_DIR"
  if [ ! -d "$DRIVE_C" ]; then
    say "Wine 환경 만들기 (1~2분)"
    echo "@note Windows 환경을 처음 만드는 중이에요. 보통 1~2분 걸리고, 그동안은 진행 막대가 움직이지 않아요."
    WINEDLLOVERRIDES="mscoree,mshtml=" w wineboot -i >"$LOG_DIR/wineboot.log" 2>&1 || true
    wserver -w
  fi
  [ -d "$DRIVE_C" ] || die "Wine 환경을 만들지 못했어요. 로그: $LOG_DIR/wineboot.log"
  reg_add 'HKCU\Software\Wine' /v Version /t REG_SZ /d win11
  [ -f "$WINE_DIR/lib/wine/x86_64-windows/winemetal.dll" ] && cp "$WINE_DIR/lib/wine/x86_64-windows/winemetal.dll" "$DRIVE_C/windows/system32/winemetal.dll"
  echo "Wine 환경: $PREFIX"
}

WV2_APPGUID='{F3017226-FE2A-4295-8BDF-00C3A9A7E4C5}'
WV2_BOOTSTRAP_URL="https://go.microsoft.com/fwlink/p/?LinkId=2124703"   # Microsoft 공식 WebView2 설치 프로그램
version_dirs() { # <폴더>  그 안의 1.2.3.4 모양 폴더 이름을 버전 순으로 (마지막이 가장 새 것)
  local d
  for d in "$1"/*/; do d="${d%/}"; d="${d##*/}"; [[ "$d" =~ ^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$ ]] && echo "$d"; done |
    sort -t. -k1,1n -k2,2n -k3,3n -k4,4n
}
webview2_version() {
  version_dirs "$DRIVE_C/Program Files (x86)/Microsoft/EdgeWebView/Application" | tail -1
}
webview2_freeze() {
  # Wine에서 동작이 확인된 버전에 고정해요. 자동 업데이트로 최신 버전이 깔리면 NGM 화면이 안 뜰 수 있어요.
  reg_add 'HKLM\Software\Policies\Microsoft\EdgeUpdate' /v "Update$WV2_APPGUID" /t REG_DWORD /d 0
  reg_add 'HKLM\Software\Wow6432Node\Policies\Microsoft\EdgeUpdate' /v "Update$WV2_APPGUID" /t REG_DWORD /d 0
  local s
  for s in edgeupdate edgeupdatem; do
    w reg query "HKLM\\System\\CurrentControlSet\\Services\\$s" >/dev/null 2>&1 \
      && reg_add "HKLM\\System\\CurrentControlSet\\Services\\$s" /v Start /t REG_DWORD /d 4
  done
  return 0
}

cmd_install_webview2() { # [--from <EdgeWebView 폴더>]  WebView2 런타임 (NGM 설치 화면에 필요)
  need_prefix
  mkdir -p "$LOG_DIR"
  local key="HKLM\\Software\\Wow6432Node\\Microsoft\\EdgeUpdate\\Clients\\$WV2_APPGUID" ver
  if [ "${1:-}" = "--from" ]; then
    local src="$2"
    ver="$(version_dirs "$src/Application" | tail -1)"
    [ -n "$ver" ] || die "WebView2 런타임 버전 폴더를 찾지 못했어요: $src/Application"
    local dest="$DRIVE_C/Program Files (x86)/Microsoft/EdgeWebView"
    mkdir -p "$(dirname "$dest")"; rm -rf "$dest"
    cp -cR "$src" "$dest" 2>/dev/null || cp -R "$src" "$dest"
    reg_add "$key" /v location /t REG_SZ /d 'C:\Program Files (x86)\Microsoft\EdgeWebView\Application'
    reg_add "$key" /v name /t REG_SZ /d 'Microsoft Edge WebView2 Runtime'
    reg_add "$key" /v pv /t REG_SZ /d "$ver"
  elif [ -z "$(webview2_version)" ]; then
    # 최신 WebView2는 Wine에서 잘 돌지 않아요. 설치하는 동안만 Windows 7로 인식시키면
    # Microsoft가 Windows 7용 마지막 버전(109)을 줘요. CrossOver 보틀에도 이 버전이 깔려 있어요.
    fetch "$WV2_BOOTSTRAP_URL" "$DRIVE_C/windows/temp/MicrosoftEdgeWebview2Setup.exe" "WebView2 설치 프로그램"
    reg_add 'HKCU\Software\Wine' /v Version /t REG_SZ /d win7
    echo "@note WebView2를 설치하는 중이에요. Microsoft 서버에서 약 150MB를 받아서 보통 2~5분 걸려요."
    echo "WebView2 설치 중 (Microsoft 서버에서 약 150MB를 받아요)"
    w 'C:\windows\temp\MicrosoftEdgeWebview2Setup.exe' /silent /install >"$LOG_DIR/webview2-install.log" 2>&1 || true
    local i=0
    until w reg query "$key" /v pv >/dev/null 2>&1 && [ -n "$(webview2_version)" ]; do
      i=$((i + 1)); [ "$i" -gt 120 ] && break; sleep 5   # 최대 10분
    done
    sleep 5
    wserver -k 2>/dev/null || true   # 설치 프로그램과 업데이트 도우미 종료
    reg_add 'HKCU\Software\Wine' /v Version /t REG_SZ /d win11
    rm -f "$DRIVE_C/windows/temp/MicrosoftEdgeWebview2Setup.exe"
  fi
  ver="$(webview2_version)"
  [ -n "$ver" ] || die "WebView2 런타임을 설치하지 못했어요. 기록: $LOG_DIR/webview2-install.log"
  webview2_freeze
  echo "WebView2 런타임 $ver 준비 완료"
}

# shellcheck disable=SC2120  # 인자는 디스패처("cmd_${sub}" "$@")가 넘겨요
cmd_install_plug() { # [--zip <65538.z00>]
  need_prefix
  running_in_prefix 'NexonPlug|NGM64|NGM' && die "넥슨 플러그나 NGM이 실행 중이에요. ./azurctl.sh stop 후 다시 해 주세요."
  local tmp; tmp="$(mktemp -d)"
  local pre
  if [ "${1:-}" = "--zip" ]; then cp "$2" "$tmp/plug.zip"
  elif pre="$(prefetched plug.zip "넥슨 플러그")"; then cp -c "$pre" "$tmp/plug.zip" 2>/dev/null || cp "$pre" "$tmp/plug.zip"
  else fetch "$PLUG_URL" "$tmp/plug.zip" "넥슨 플러그"; fi
  mkdir -p "$DRIVE_C/Nexon/NexonPlug"
  python3 -I "$SCRIPT_DIR/extract_zip.py" "$tmp/plug.zip" "$DRIVE_C/Nexon/NexonPlug"
  rm -rf "$tmp"
  reg_add 'HKLM\Software\Nexon\NexonPlug' /v RootPath /t REG_SZ /d 'C:\Nexon\NexonPlug'
  reg_add 'HKLM\Software\Nexon\NexonPlug' /v Executable /t REG_SZ /d 'C:\Nexon\NexonPlug\NexonPlug.exe'
  local u='HKLM\Software\Microsoft\Windows\CurrentVersion\Uninstall\NexonPlug'
  reg_add "$u" /v DisplayName /t REG_SZ /d 'NexonPlug'
  reg_add "$u" /v InstallLocation /t REG_SZ /d 'C:\Nexon\NexonPlug'
  reg_add "$u" /v Publisher /t REG_SZ /d 'NEXON Korea Corp.'
  plug_snapshot
  echo "넥슨 플러그 설치 완료"
}

# shellcheck disable=SC2120  # 인자는 디스패처("cmd_${sub}" "$@")가 넘겨요
cmd_install_ngm() { # [--src <folder with NGM.exe NGM64.exe SIG.exe>]
  need_prefix
  local dir="$DRIVE_C/ProgramData/Nexon/NGM" f pre
  mkdir -p "$dir"
  for f in NGM.exe NGM64.exe SIG.exe; do
    if [ "${1:-}" = "--src" ]; then cp "$2/$f" "$dir/$f"
    elif pre="$(prefetched "$f" "NGM ($f)")"; then cp "$pre" "$dir/$f"
    else fetch "$NGM_URL/$f" "$dir/$f" "NGM ($f)"; fi
  done
  for f in NGM.exe NGM64.exe; do
    reg_add 'HKLM\Software\Microsoft\Internet Explorer\MAIN\FeatureControl\FEATURE_BROWSER_EMULATION' /v "$f" /t REG_DWORD /d 11001
    reg_add 'HKLM\Software\Wow6432Node\Microsoft\Internet Explorer\MAIN\FeatureControl\FEATURE_BROWSER_EMULATION' /v "$f" /t REG_DWORD /d 11001
  done
  echo "NGM 설치 완료"
}

cmd_configure() {
  need_prefix
  local root e
  for root in HKCU HKLM; do
    for e in NGM.exe NGM64.exe; do
      reg_add "$root\\Software\\Policies\\Microsoft\\Edge\\WebView2\\AdditionalBrowserArguments" /v "$e" /t REG_SZ /d "$GL_FLAGS"
    done
  done
  reg_add 'HKCU\Software\Wine\Mac Driver' /v WindowsFloatWhenInactive /t REG_SZ /d none
  echo "설정 완료"
}

# ---- Wine Mono (.NET) ----
# 게임 안 넥슨 웹 화면(공지, 커뮤니티)을 그리는 cefhelper.exe가 .NET 프로그램이라 Wine Mono가 필요해요.
# 없으면 웹 화면이 하얀 상자로만 나와요. WineHQ 공식 배포본을 받아요.
MONO_VER="10.4.1"
MONO_URL="https://dl.winehq.org/wine/wine-mono/$MONO_VER/wine-mono-$MONO_VER-x86.tar.xz"
MONO_SHA256="a16606ef0724202e6a6848ece6e0cbba64d11e2f11aefe744af1d93c6d9f99bb"
mono_dir() { echo "$WINE_DIR/share/wine/mono/wine-mono-$MONO_VER"; }
mono_current() { [ -d "$(mono_dir)/lib" ] && [ -f "$DRIVE_C/windows/.azur-mono" ]; }
cmd_install_mono() {
  need_prefix
  if [ ! -d "$(mono_dir)/lib" ]; then
    local tmp pre; tmp="$(mktemp -d)"
    if pre="$(prefetched mono.tar.xz "Wine Mono")"; then cp "$pre" "$tmp/mono.tar.xz"
    else fetch "$MONO_URL" "$tmp/mono.tar.xz" "Wine Mono"; fi
    [ "$(sha_of "$tmp/mono.tar.xz")" = "$MONO_SHA256" ] || { rm -rf "$tmp"; die "Wine Mono 파일 체크섬이 맞지 않아요."; }
    mkdir -p "$WINE_DIR/share/wine/mono"
    tar -xJf "$tmp/mono.tar.xz" -C "$WINE_DIR/share/wine/mono"; rm -rf "$tmp"
  fi
  # 같은 폴더의 .cab이 필요해서 Z: 드라이브(맥 경로) 그대로 설치해요.
  local msi
  msi="Z:$(printf '%s' "$(mono_dir)/support/winemono-support.msi" | tr '/' '\\')"
  w msiexec /i "$msi" /qn >/dev/null 2>&1 || true
  [ -d "$DRIVE_C/windows/Microsoft.NET/Framework64" ] || die "Wine Mono 지원 패키지를 설치하지 못했어요."
  echo "$MONO_VER" > "$DRIVE_C/windows/.azur-mono"
  echo "Wine Mono $MONO_VER 준비 완료"
}

# ---- 한글 글꼴 ----
# 게임은 윈도우에 깔린 글꼴을 이름으로 찾아요(MiSans, Noto Sans S Chinese, Malgun Gothic).
# Wine 환경에는 이 글꼴들이 없어서 한글이 빠져 보여요. 맥에 원래 있는 한글 글꼴(AppleGothic)을
# 그 이름으로 복사해서 C:\windows\Fonts에 넣어요. 이 맥 안에서만 쓰는 복사본이에요.
FONTS_VERSION=1
KO_FONT_SRC="/System/Library/Fonts/Supplemental/AppleGothic.ttf"
fonts_current() { [ "$(cat "$DRIVE_C/windows/Fonts/.azur-fonts" 2>/dev/null)" = "$FONTS_VERSION" ]; }
cmd_install_fonts() {
  need_prefix
  [ -f "$KO_FONT_SRC" ] || die "맥 한글 글꼴을 찾지 못했어요: $KO_FONT_SRC"
  local fd="$DRIVE_C/windows/Fonts" key='HKLM\Software\Microsoft\Windows NT\CurrentVersion\Fonts' entry fam file
  mkdir -p "$fd"
  for entry in "Malgun Gothic|malgun.ttf" "MiSans|MiSans-Regular.ttf" "Noto Sans S Chinese|NotoSansSC-Regular.ttf"; do
    fam="${entry%%|*}"; file="${entry#*|}"
    python3 -I "$SCRIPT_DIR/rename_font.py" "$KO_FONT_SRC" "$fd/$file" "$fam" >/dev/null || die "글꼴을 만들지 못했어요: $fam"
    reg_add "$key" /v "$fam (TrueType)" /t REG_SZ /d "$file"
  done
  local arialuni="/System/Library/Fonts/Supplemental/Arial Unicode.ttf"
  if [ -f "$arialuni" ]; then
    cp "$arialuni" "$fd/ARIALUNI.TTF"
    reg_add "$key" /v "Arial Unicode MS (TrueType)" /t REG_SZ /d ARIALUNI.TTF
  fi
  echo "$FONTS_VERSION" > "$fd/.azur-fonts"
  echo "한글 글꼴 설치 완료"
}

cmd_link_game() { # <이미 받은 AzurPromilia 폴더>  다시 받지 않고 가져와요
  # 링크로 연결하면 한쪽에서 게임을 지울 때 다른 쪽 게임까지 지워져요. 그래서 APFS 복제(cp -c)로
  # 따로 된 사본을 만들어요. 복제는 거의 바로 끝나고, 바뀐 부분이 생기기 전까지 추가 공간도 거의 안 써요.
  need_prefix
  [ -f "${1:-}/AzurPromilia.exe" ] || die "AzurPromilia.exe가 있는 폴더를 지정해 주세요."
  local dest="$DRIVE_C/Nexon/AzurPromilia"
  if [ -L "$dest" ]; then rm "$dest"; fi
  if [ -d "$dest" ] && [ -n "$(ls -A "$dest" 2>/dev/null)" ]; then die "이미 게임 폴더가 있어요: $dest"; fi
  rmdir "$dest" 2>/dev/null || true
  mkdir -p "$DRIVE_C/Nexon"
  echo "게임 복제 중 (APFS 복제라 추가 공간은 거의 안 써요)…"
  cp -cR "$1" "$dest" || { rm -rf "$dest"; die "게임을 복제하지 못했어요. 같은 APFS 디스크인지 확인해 주세요."; }
  echo "가져왔어요: C:\\Nexon\\AzurPromilia"
}

migrate_game_link() { # 0.3.1까지 만든 링크를 따로 된 사본으로 바꿔요 (한쪽에서 지우면 둘 다 지워지는 문제)
  local dest="$DRIVE_C/Nexon/AzurPromilia" target
  [ -L "$dest" ] || return 0
  target="$(readlink "$dest")"
  rm "$dest"
  if [ -f "$target/AzurPromilia.exe" ]; then
    echo "게임 링크를 따로 된 사본으로 바꾸는 중…"
    cp -cR "$target" "$dest" || mkdir -p "$dest"
  else
    mkdir -p "$dest"   # 링크가 끊어져 있었으면 빈 폴더로 (넥슨 플러그에서 다시 설치)
  fi
}

game_install_key() { # <system.reg>  NGM이 게임 설치 위치를 기억하는 키 이름 (2887_<태그>_live_<번호>의 base64)
  { grep -F -B3 '"RootPath"="C:\\Nexon\\AzurPromilia"' "$1" 2>/dev/null || true; } \
    | sed -nE 's/^\[Software\\\\Wow6432Node\\\\Nexon\\\\([A-Za-z0-9+=]+)\].*/\1/p' | tail -1
}

register_game_install() { # <키 이름> [2887.dat]  NGM이 "설치됨"으로 알도록 기록해요.
  # 이 기록이 없으면 넥슨 플러그에서 설치를 누를 때 NGM이 게임 폴더를 비우고 처음부터 받아요.
  local key="$1" dat="${2:-}"
  reg_add "HKLM\\Software\\Wow6432Node\\Nexon\\$key" /v RootPath /t REG_SZ /d 'C:\Nexon\AzurPromilia'
  local u="HKLM\\Software\\Wow6432Node\\Microsoft\\Windows\\CurrentVersion\\Uninstall\\$key"
  reg_add "$u" /v DisplayName /t REG_SZ /d '아주르 프로밀리아'
  reg_add "$u" /v DisplayIcon /t REG_SZ /d 'C:\Nexon\AzurPromilia\AzurPromilia.exe'
  reg_add "$u" /v InstallLocation /t REG_SZ /d 'C:\Nexon\AzurPromilia'
  reg_add "$u" /v Publisher /t REG_SZ /d 'NEXON Korea Corp.'
  reg_add "$u" /v UninstallString /t REG_SZ /d '"C:\Nexon\AzurPromilia\NGM64.exe" -mode:uninstall -game:2887 -service:0 -use_local_dll'
  reg_add 'HKLM\Software\Wow6432Node\Nexon\NGM' /v NxDownload /t REG_SZ /d 'C:\Nexon\Download'
  mkdir -p "$DRIVE_C/ProgramData/Nexon/NGM" "$DRIVE_C/Nexon/Download"
  [ -n "$dat" ] && [ -f "$dat" ] && cp "$dat" "$DRIVE_C/ProgramData/Nexon/NGM/2887.dat"
  return 0
}

cmd_import_crossover() { # [보틀 이름]  CrossOver 보틀에 받아 둔 게임을 다시 받지 않고 가져와요 (APFS 복제)
  need_prefix
  local bottle="${1:-Azur Promilia}"
  local b="$HOME/Library/Application Support/CrossOver/Bottles/$bottle"
  [ -f "$b/drive_c/Nexon/AzurPromilia/AzurPromilia.exe" ] || die "보틀 '$bottle'에 설치된 게임이 없어요."
  running_in_prefix 'NexonPlug|NGM64|NGM' && die "넥슨 플러그가 실행 중이에요. ./azurctl.sh stop 후 다시 해 주세요."
  local key; key="$(game_install_key "$b/system.reg")"
  [ -n "$key" ] || die "보틀에서 게임 설치 정보를 찾지 못했어요."
  cmd_link_game "$b/drive_c/Nexon/AzurPromilia"
  register_game_install "$key" "$b/drive_c/ProgramData/Nexon/NGM/2887.dat"
  echo "CrossOver 보틀 '$bottle'의 게임을 가져왔어요 (설치 정보 키: $key)."
}

# ---- 설정 (settings.conf, key=value) ----
SETTINGS="$APP_HOME/settings.conf"
SETTING_KEYS="metal_hud retina left_cmd_ctrl game_hangul game_mode minimize_plug after_game avx2 battery_fps menu_bar screenshot_key auto_play custom_fps fps hdr hdr_peak sem_reuse quit_key cpu_limit engine upscale game_mode_force auto_quit frame_log vprot_fast http_proxy http_proxy_host"
setting_default() {
  case "$1" in fps) echo 60 ;; hdr_peak) echo 4 ;; game_hangul|game_mode|minimize_plug|avx2|battery_fps|menu_bar|screenshot_key|quit_key|sem_reuse|auto_quit) echo 1 ;; after_game) echo restore ;; engine) echo default ;; http_proxy_host) echo "" ;; *) echo 0 ;; esac
}
setting() { # key
  local v; v="$(grep -E "^$1=" "$SETTINGS" 2>/dev/null | tail -1 | cut -d= -f2-)" || true
  echo "${v:-$(setting_default "$1")}"
}
cmd_settings() {
  local k; for k in $SETTING_KEYS; do echo "$k=$(setting "$k")"; done
  # 설정이 아니라 알림: 게임 모드를 강제로 켜는 도구(Xcode의 gamepolicyctl)가 있는지
  if [ -n "$(gamepolicyctl_bin)" ]; then echo "game_mode_tool=1"; else echo "game_mode_tool=0"; fi
}
cmd_get() { setting "${1:?설정 이름}"; }
cmd_set() { # key value
  local k="${1:?설정 이름}" v="${2-}"
  # 프록시 주소만 비울 수 있어요 (프록시를 안 쓸 때)
  [ -n "$v" ] || [ "$k" = http_proxy_host ] || die "$k 의 값을 넣어 주세요."
  case "$k" in
    after_game) [[ "$v" =~ ^(restore|quit|none)$ ]] || die "after_game 은 restore, quit, none 중 하나예요." ;;
    metal_hud|retina|left_cmd_ctrl|game_hangul|game_mode|minimize_plug|avx2|battery_fps|menu_bar|screenshot_key|auto_play|custom_fps|hdr|sem_reuse|quit_key|game_mode_force|auto_quit|frame_log|vprot_fast|http_proxy) [[ "$v" =~ ^[01]$ ]] || die "$k 는 0 또는 1이에요." ;;
    hdr_peak) [[ "$v" =~ ^(2|4|8)$ ]] || die "hdr_peak 는 2, 4, 8 중 하나예요." ;;
    fps) [[ "$v" =~ ^[0-9]{2,3}$ ]] && [ "$v" -ge 30 ] || die "fps 는 30 이상의 숫자예요." ;;
    cpu_limit) [[ "$v" =~ ^[0-9]{1,2}$ ]] && { [ "$v" = 0 ] || [ "$v" -ge 2 ]; } || die "cpu_limit 은 0(전체) 또는 2 이상의 숫자예요." ;;
    upscale) [[ "$v" =~ ^(0|1\.5|2)$ ]] || die "upscale 은 0(끔), 1.5, 2 중 하나예요." ;;
    http_proxy_host)
      # http://를 붙여 넣거나 끝에 /가 붙어도 받아요. 저장은 호스트:포트로만 해요.
      v="${v#http://}"; v="${v%/}"
      if [ -n "$v" ]; then
        [[ "$v" =~ ^[A-Za-z0-9.-]+:([0-9]{1,5})$ ]] && [ "${BASH_REMATCH[1]}" -ge 1 ] && [ "${BASH_REMATCH[1]}" -le 65535 ] \
          || die "프록시 주소는 호스트:포트 모양으로 넣어 주세요 (예: 127.0.0.1:8080)."
      fi ;;
    engine) [[ "$v" =~ ^(default|lite|test|dxmt|d3dmetal)$ ]] || die "engine 은 default(기본), lite(저사양), test(시험), dxmt(DXMT 개발판), d3dmetal(D3DMetal) 중 하나예요."
            [ "$v" = default ] || engine_spec "$v" || die "이 버전에는 지금 런타임에 맞는 그 엔진이 없어요: $v" ;;
    *) die "알 수 없는 설정: $k" ;;
  esac
  mkdir -p "$APP_HOME"; touch "$SETTINGS"
  # 설정 창은 값 여러 개를 한꺼번에 저장해요. 예전에는 모두 같은 임시 파일에 써서 줄이 섞이고
  # (custom_recustom_resoretina=0 같은 줄) 값이 사라졌어요. 한 번에 하나씩, 각자 임시 파일로 써요.
  local lock="$SETTINGS.lock" tries=0 tmp
  until mkdir "$lock" 2>/dev/null; do
    tries=$((tries + 1))
    # 꺼진 프로세스가 남긴 잠금(5초 넘게 그대로)은 치워요.
    if [ "$tries" -gt 50 ] || [ $(( $(date +%s) - $(stat -f %m "$lock" 2>/dev/null || date +%s) )) -gt 5 ]; then
      rmdir "$lock" 2>/dev/null || true; tries=0
    fi
    sleep 0.1
  done
  tmp="$(mktemp "$SETTINGS.XXXXXX")"
  # 알려진 설정 줄만 남겨요 (예전에 섞여서 생긴 이상한 줄은 이때 사라져요).
  { grep -E "^($(echo "$SETTING_KEYS" | tr ' ' '|'))=" "$SETTINGS" | grep -vE "^$k=" || true; echo "$k=$v"; } > "$tmp" \
    && mv -f "$tmp" "$SETTINGS"
  rm -f "$tmp"; rmdir "$lock" 2>/dev/null || true
  # 게임 모드 강제: 끄면 바로 원래대로, 게임 중에 켜면 바로 켜요
  if [ "$k" = game_mode_force ]; then
    if [ "$v" = 0 ]; then game_mode_force_end
    elif our_pgrep 'C:\\Nexon\\AzurPromilia\\AzurPromilia.exe' >/dev/null 2>&1; then game_mode_force_begin; fi
  fi
  echo "$k=$v"
}
yn() { [ "$1" = 1 ] && echo y || echo n; }

# 원하는 레지스트리 값을 Wine 레지스트리 파일(user.reg, system.reg)과 비교해서 다른 것만 한 번에 넣어요.
# 다 같으면 Wine을 띄우지 않아요. 값마다 `wine reg add`를 부르면 그때마다 Wine이 부팅돼서 넥슨 플러그를
# 켜는 데 1분 가까이 걸렸어요.
# 인자 하나가 값 하나: "HKCU|키|이름|sz|값", "HKLM|키|이름|dword|값", 앞에 "?"를 붙이면 키가 있을 때만.
reg_sync() {
  local regfile="$DRIVE_C/windows/temp/azur-settings.reg" n
  mkdir -p "$DRIVE_C/windows/temp"
  n="$(python3 -I - "$PREFIX" "$regfile" "$@" <<'PY'
import os, re, sys
prefix, out, wants = sys.argv[1], sys.argv[2], sys.argv[3:]

def load(path):
    keys, cur = {}, None
    try:
        lines = open(path, encoding="utf-8", errors="replace").read().splitlines()
    except OSError:
        return keys
    for line in lines:
        if line.startswith("["):
            m = re.match(r"\[(.*)\](?:\s+\d+)?$", line)
            cur = m.group(1).replace("\\\\", "\\").lower() if m else None
            keys.setdefault(cur, {})
        elif cur is not None and line.startswith('"'):
            m = re.match(r'"((?:[^"\\]|\\.)*)"=(.*)$', line)
            if m:
                keys[cur][m.group(1).replace('\\"', '"').replace("\\\\", "\\").lower()] = m.group(2)
        elif cur is not None and line.startswith("@="):   # 키의 기본값
            keys[cur]["@"] = line[2:]
    return keys

hives = {"HKCU": load(os.path.join(prefix, "user.reg")), "HKLM": load(os.path.join(prefix, "system.reg"))}
roots = {"HKCU": "HKEY_CURRENT_USER", "HKLM": "HKEY_LOCAL_MACHINE"}
esc = lambda s: s.replace("\\", "\\\\").replace('"', '\\"')
sections = {}
for w in wants:
    only_if_exists = w.startswith("?")
    hive, key, name, typ, value = w.lstrip("?").split("|", 4)
    lk = key.lower()
    if lk.startswith("system\\currentcontrolset\\"):   # Wine이 system.reg에는 ControlSet001로 적어 둬요
        lk = "system\\controlset001\\" + lk[len("system\\currentcontrolset\\"):]
    have = hives[hive].get(lk)
    if only_if_exists and have is None:
        continue
    data = "dword:%08x" % int(value) if typ == "dword" else '"%s"' % esc(value)
    if have is not None and have.get(name.lower()) == data:
        continue
    line = "@=%s" % data if name == "@" else '"%s"=%s' % (esc(name), data)
    sections.setdefault("%s\\%s" % (roots[hive], key), []).append(line)
if sections:
    with open(out, "w", encoding="utf-8") as f:
        f.write("REGEDIT4\n")
        for k, vals in sections.items():
            f.write("\n[%s]\n%s\n" % (k, "\n".join(vals)))
print(sum(len(v) for v in sections.values()))
PY
)" || die "레지스트리 설정을 확인하지 못했어요."
  if [ "${n:-0}" -gt 0 ]; then
    w regedit /S 'C:\windows\temp\azur-settings.reg' >/dev/null 2>&1 || die "레지스트리 설정 실패"
  fi
  rm -f "$regfile"
  echo "$n"
}

apply_settings() { # 넥슨 플러그를 켜기 직전에 적용해요 (게임은 넥슨 플러그가 켜요)
  local k='Software\manjuu\AzurPromilia' vals=()   # k: 게임(Unity)이 화면 설정을 저장하는 곳
  # NGM은 게임을 켤 때 "Nexon Launcher" 서비스를 시작하려고 해요. Wine에서는 끝내 시작되지 않아서 NGM이
  # 한참 기다리고, 그동안 넥슨 플러그가 "게임 실행에 실패했습니다"를 띄워요. 꺼 두면 바로 게임을 켜요.
  vals+=("?HKLM|System\CurrentControlSet\Services\Nexon Launcher|Start|dword|4")
  # 충돌: Wine은 기본으로 "프로그램 오류" 창을 띄우고, 그 창을 닫을 때까지 충돌한 프로그램을 멈춘 채 붙잡아 둬요.
  # 창이 전체 화면 게임 뒤에 숨으면 게임이 굳은 것처럼 보여요. 창은 끄고, Wine 디버거가 충돌 위치를 CRASH_TXT에
  # 덧붙인 뒤 바로 끝내게 해요 ("충돌과 실행 기록"). 64비트(게임, 넥슨 플러그)와 32비트(NGM) 모두요.
  vals+=("HKCU|Software\Wine\WineDbg|ShowCrashDialog|dword|0")
  local aed
  for aed in 'Software\Microsoft\Windows NT\CurrentVersion\AeDebug' 'Software\Wow6432Node\Microsoft\Windows NT\CurrentVersion\AeDebug'; do
    vals+=("HKLM|$aed|Debugger|sz|$CRASH_DEBUGGER" "HKLM|$aed|Auto|sz|1")
  done
  # 업스케일(upscale)을 켜면 Retina 모드는 꺼요: 게임은 화면 크기(포인트)로 그리고 DXMT가 MetalFX로 키워서 내보내요.
  # 둘 다 켜면 이미 화면의 원래 해상도로 그린 것을 화면보다 크게 키웠다가 다시 줄이느라 GPU만 더 써요.
  local retina; retina="$(setting retina)"
  [ "$(upscale_factor)" != 0 ] && retina=0
  vals+=("HKCU|Software\Wine\Mac Driver|RetinaMode|sz|$(yn "$retina")")
  vals+=("HKCU|Software\Wine\Mac Driver|LeftCommandIsCtrl|sz|$(yn "$(setting left_cmd_ctrl)")")
  # 게임은 자기 창의 IME를 꺼 둬서 맥 한글 입력기가 조합을 못 해요. 런타임(p2 이상)의 ImeFallback이
  # 게임 창의 키를 맥 입력기에 먼저 보내고 완성된 글자를 게임에 넘겨요. 넥슨 플러그에는 영향이 없어요.
  vals+=("HKCU|Software\Wine\AppDefaults\AzurPromilia.exe\Mac Driver|ImeFallback|sz|$(yn "$(setting game_hangul)")")
  # 브라우저 로그인(구글, 애플 등)은 끝나면 링크로 돌아와요. 한국 넥슨 플러그는 ngm:// 링크를 NGM이 받아
  # 넥슨 플러그에 넘기고, 일본 쪽 로그인은 nexonplug:// 링크를 넥슨 플러그가 직접 받아요. Windows에서는 넥슨
  # 설치 프로그램이 이 연결을 해 두는데, 이 런처는 설치 프로그램을 쓰지 않아서 직접 해요.
  # 맥(Safari)에서 열린 링크는 런처 앱이 받아서 open-url로 넘겨요.
  local proto='Software\Classes\nexonplug'
  vals+=("HKLM|$proto|@|sz|URL:nexonplug")
  vals+=("HKLM|$proto|URL Protocol|sz|")
  vals+=("HKLM|$proto\shell\open\command|@|sz|\"C:\\Nexon\\NexonPlug\\NexonPlug.exe\" \"%1\" $GL_FLAGS")
  proto='Software\Classes\ngm'
  vals+=("HKLM|$proto|@|sz|URL:ngm protocol")
  vals+=("HKLM|$proto|URL Protocol|sz|")
  vals+=("HKLM|$proto\shell\open\command|@|sz|\"$NGM_EXE\" \"%1\"")
  if [ "$(setting custom_fps)" = 1 ]; then
    vals+=("HKCU|$k|Screenmanager RefreshRate Numerator_h3473131500|dword|$(setting fps)")
    vals+=("HKCU|$k|Screenmanager RefreshRate Denominator_h3597814599|dword|1")
  fi
  reg_sync "${vals[@]}" >/dev/null
}

cmd_apply_settings() { need_prefix; apply_settings; echo "설정을 적용했어요."; }  # 넥슨 플러그 없이 설정만 넣어요

# NGM은 실행될 때마다 "Nexon Launcher" 서비스를 자동 시작으로 다시 등록할 수 있어요. Wine에서는 이 서비스가
# 끝내 시작되지 않아서, Wine을 처음 켤 때마다 40초쯤 기다리다 넘어가요. Wine이 꺼져 있을 때는 Wine을 켜기 전에
# 레지스트리 파일에서 바로 꺼 둬요 (Wine은 켜질 때 이 파일을 읽어요).
disable_nexon_launcher_service_offline() {
  python3 -I - "$PREFIX/system.reg" <<'PY' || true
import re, sys
path = sys.argv[1]
try:
    text = open(path, encoding="utf-8", errors="surrogateescape").read()
except OSError:
    sys.exit(0)
head = re.compile(r'^\[System\\\\(?:ControlSet001|CurrentControlSet)\\\\Services\\\\Nexon Launcher\][^\n]*\n', re.I | re.M)
m = head.search(text)
if not m:
    sys.exit(0)
end = text.find("\n[", m.end())
end = len(text) if end < 0 else end
block = text[m.end():end]
new = re.sub(r'^"Start"=dword:[0-9a-fA-F]{8}$', '"Start"=dword:00000004', block, flags=re.M)
if new != block:
    tmp = path + ".azur-tmp"
    open(tmp, "w", encoding="utf-8", errors="surrogateescape").write(text[:m.end()] + new + text[end:])
    import os; os.replace(tmp, path)
PY
}

cmd_plug() {
  plug_prepare
  plug_launch "$LOG_DIR/nexonplug.log"
  echo "넥슨 플러그를 켰어요."
}

# ---- 넥슨 플러그 파일 되살리기 ----
# 게임을 처음 설치할 때 넥슨 플러그 폴더의 파일 몇 개가 지워져 넥슨 플러그가 안 켜진다는 제보가 있어요(2026-12-01).
# 맥 백신이나 보안 프로그램이 Windows 보안 모듈(grap64.dll 등)을 위험한 파일로 보고 지웠을 수 있어요.
# 설치할 때와 게임이 잘 켜질 때 넥슨 플러그 프로그램 파일의 사본을 떠 두고(APFS 복제라 공간을 거의 안 써요),
# 넥슨 플러그를 켜기 전에 없어진 파일만 사본에서 되살려요. 로그인 정보가 든 LocalCache, save_file은 사본에 넣지 않아요.
PLUG_DIR="$DRIVE_C/Nexon/NexonPlug"
PLUG_SNAPSHOT="$APP_HOME/cache/nexonplug-files"
plug_snapshot() {
  [ -f "$PLUG_DIR/NexonPlug.exe" ] && [ -f "$PLUG_DIR/libcef.dll" ] || return 0
  local tmp="$PLUG_SNAPSHOT.new"
  rm -rf "$tmp"; mkdir -p "$(dirname "$tmp")"
  cp -cR "$PLUG_DIR" "$tmp" 2>/dev/null || cp -R "$PLUG_DIR" "$tmp" 2>/dev/null || { rm -rf "$tmp"; return 0; }
  rm -rf "$tmp/LocalCache" "$tmp/save_file"
  find "$tmp" -name '*.log' -delete 2>/dev/null || true
  rm -rf "$PLUG_SNAPSHOT"; mv "$tmp" "$PLUG_SNAPSHOT"
}
plug_restore_missing() {
  local f n=0 list=""
  if [ -d "$PLUG_SNAPSHOT" ]; then
    while IFS= read -r f; do
      [ -e "$PLUG_DIR/$f" ] && continue
      mkdir -p "$PLUG_DIR/$(dirname "$f")"
      cp -c "$PLUG_SNAPSHOT/$f" "$PLUG_DIR/$f" 2>/dev/null || cp "$PLUG_SNAPSHOT/$f" "$PLUG_DIR/$f" 2>/dev/null || continue
      n=$((n + 1)); list="$list $f"
    done < <(cd "$PLUG_SNAPSHOT" && find . -type f | sed 's|^\./||')
  fi
  # 사본이 없는데(0.5.1 이전에 설치) 넥슨 플러그 자체가 없어졌으면 넥슨에서 다시 받아 풀어요.
  if [ ! -f "$PLUG_DIR/NexonPlug.exe" ]; then
    local tmp; tmp="$(mktemp -d)"
    fetch "$PLUG_URL" "$tmp/plug.zip" "넥슨 플러그" && python3 -I "$SCRIPT_DIR/extract_zip.py" "$tmp/plug.zip" "$PLUG_DIR" &&
      { n=$((n + 1)); list="$list (넥슨 플러그를 다시 받아 풀었어요)"; }
    rm -rf "$tmp"
  fi
  if [ "$n" -gt 0 ]; then
    mkdir -p "$LOG_DIR"
    echo "$(date '+%F %T') 넥슨 플러그 파일 ${n}개가 없어져 있어서 되살렸어요:$list" >> "$LOG_DIR/plug-restored.log"
    echo "넥슨 플러그 파일 ${n}개가 지워져 있어서 되살렸어요. 맥 백신이나 보안 프로그램이 지웠을 수 있어요 (logs/plug-restored.log)."
  fi
  return 0
}

# ---- 설치 위치 ----
# 런처 데이터(Wine, 넥슨 플러그, 게임 약 85GB)를 다른 디스크로 옮기고, 원래 자리에는 그쪽을 가리키는 링크를 둬요.
# 모든 명령과 앱이 원래 경로를 그대로 쓰니 따로 바꿀 곳이 없어요. 외장 드라이브가 빠져 있으면 링크가 끊겨요(home_missing).
home_real() { if [ -L "$APP_HOME" ]; then (cd -P "$APP_HOME" 2>/dev/null && pwd) || readlink "$APP_HOME"; else echo "$APP_HOME"; fi; }
home_missing() { [ -L "$APP_HOME" ] && [ ! -d "$APP_HOME" ]; }
fs_type() { # <경로>  그 경로가 있는 디스크의 파일 시스템 (apfs, hfs, exfat, msdos, ntfs, smbfs …)
  local mnt; mnt="$(df -P "$1" 2>/dev/null | awk 'NR==2 {for (i=6; i<=NF; i++) printf "%s%s", (i>6?" ":""), $i}')"
  mount | awk -v m="$mnt" '{ i = index($0, " on " m " ("); if (i) { s = substr($0, i + length(" on " m " (")); split(s, a, ","); print a[1]; exit } }'
}
same_disk() { [ "$(df -P "$1" | awk 'NR==2 {print $1}')" = "$(df -P "$2" | awk 'NR==2 {print $1}')" ]; }
tree_stat() { # <폴더>  "파일수 바이트" (링크는 링크 자체로 세요)
  # 옮기는 동안 런처가 고칠 수 있는 기록(logs), 캐시(cache), 맨 위 상태 파일(.으로 시작)은 비교에서 빼요.
  python3 -I - "$1" <<'PY'
import os, sys
n = b = 0
top = sys.argv[1]
for root, dirs, files in os.walk(top):
    if root == top:
        dirs[:] = [d for d in dirs if d not in ("logs", "cache") and not d.startswith(".")]
        files = [f for f in files if not f.startswith(".")]
    for f in files + [d for d in dirs if os.path.islink(os.path.join(root, d))]:
        st = os.lstat(os.path.join(root, f)); n += 1; b += st.st_size
print(n, b)
PY
}
cmd_home_info() { # 앱이 쓰는 한 줄: real=<실제 위치> linked=0|1 missing=0|1 kb=<크기>
  local real kb=0
  real="$(home_real)"
  if home_missing; then echo "real=$(readlink "$APP_HOME") linked=1 missing=1 kb=0"; return 0; fi
  [ -d "$real" ] && kb="$(du -sk "$real" 2>/dev/null | awk '{print $1}')"
  echo "real=$real linked=$([ -L "$APP_HOME" ] && echo 1 || echo 0) missing=0 kb=${kb:-0}"
}
cmd_move_home() { # <새 위치의 폴더> | --internal   런처 데이터를 옮겨요
  home_missing && die "지금 설치 위치($(readlink "$APP_HOME"))가 연결되어 있지 않아요. 그 드라이브를 먼저 연결해 주세요."
  [ "$(cmd_running)" = no ] || die "넥슨 플러그나 게임이 켜져 있어요. 모두 종료한 뒤 옮겨 주세요."
  local real target tmp need free fst
  real="$(home_real)"
  [ -d "$real" ] || die "옮길 런처 데이터가 없어요. 런처를 먼저 준비해 주세요."
  case "$real" in */"Azur Promilia Launcher") ;; *) die "런처 데이터 위치가 예상과 달라요: $real" ;; esac
  if [ "${1:-}" = --internal ]; then
    [ -L "$APP_HOME" ] || die "이미 내장 디스크(원래 자리)에 있어요."
    target="$APP_HOME"; tmp="$APP_HOME.moving"
  else
    local dest="${1:?옮길 폴더}"
    [ -d "$dest" ] || die "폴더가 없어요: $dest"
    dest="$(cd -P "$dest" && pwd)"
    case "$dest/" in "$real"/*) die "런처 데이터 폴더 안으로는 옮길 수 없어요." ;; esac
    target="$dest/Azur Promilia Launcher"; tmp="$target.moving"
    [ "$target" = "$real" ] && die "이미 그 위치에 있어요."
    if [ "$target" = "$APP_HOME" ]; then cmd_move_home --internal; return; fi
    fst="$(fs_type "$dest")"
    case "$fst" in
      apfs|hfs) ;;
      exfat|msdos|ntfs|ufsd_NTFS|tuxera_ntfs) die "이 드라이브는 ${fst} 형식이라 막아 뒀어요. 파일 권한을 저장하지 못하고, 모든 폴더에 ._ 파일이 생기고, 드라이브가 빠지면 파일이 깨지기 쉬워요. Wine이 이 형식에서 제대로 도는지도 확인하지 않았어요. 디스크 유틸리티에서 APFS로 포맷한 드라이브를 골라 주세요." ;;
      *) die "이 위치(${fst:-알 수 없는 형식})에는 둘 수 없어요. APFS나 Mac OS 확장 형식의 디스크를 골라 주세요." ;;
    esac
  fi
  [ -e "$target" ] && [ "$target" != "$APP_HOME" ] && die "이미 그 자리에 'Azur Promilia Launcher' 폴더가 있어요: $target"
  rm -rf "$tmp"
  mkdir -p "$(dirname "$tmp")"
  say "설치 위치 옮기기"
  if same_disk "$real" "$(dirname "$tmp")"; then
    mv "$real" "$tmp"   # 같은 디스크라 바로 끝나요
  else
    need="$(du -sk "$real" | awk '{print $1}')"
    free="$(df -Pk "$(dirname "$tmp")" | awk 'NR==2 {print $4}')"
    [ "$free" -gt $((need + 2 * 1024 * 1024)) ] ||
      die "공간이 모자라요. 필요: 약 $((need / 1024 / 1024 + 2))GB, 남은 공간: $((free / 1024 / 1024))GB"
    echo "@note 원래 자리의 파일은 다 옮긴 걸 확인한 뒤에 지워요. 드라이브를 빼지 마세요."
    local pid got
    ditto "$real" "$tmp" & pid=$!
    caffeinate -i -w "$pid" 2>/dev/null &   # 옮기는 동안 맥이 잠들지 않게
    while kill -0 "$pid" 2>/dev/null; do
      got="$(du -sk "$tmp" 2>/dev/null | awk '{print $1}')" || true
      echo "@progress $(( ${got:-0} * 1024 )) $(( need * 1024 )) 런처 데이터"
      sleep 3
    done
    wait "$pid" || { rm -rf "$tmp"; die "옮기다가 실패했어요. 원래 자리의 파일은 그대로예요."; }
    echo "@progress $(( need * 1024 )) $(( need * 1024 )) 런처 데이터"
    echo "@note 옮긴 파일을 확인하는 중…"
    local a b
    a="$(tree_stat "$real")"; b="$(tree_stat "$tmp")"
    [ "$a" = "$b" ] || { rm -rf "$tmp"; die "옮긴 파일이 원래와 달라요 (원래 $a, 옮긴 곳 $b). 원래 자리의 파일은 그대로예요."; }
  fi
  # 링크(또는 원래 폴더)를 새 위치로 바꿔요
  if [ -L "$APP_HOME" ]; then rm "$APP_HOME"; fi
  if [ "$target" = "$APP_HOME" ]; then
    mv "$tmp" "$APP_HOME"
  else
    mv "$tmp" "$target"
    [ -d "$APP_HOME" ] && mv "$APP_HOME" "$APP_HOME.old"   # 같은 디스크에서 mv 했으면 이미 없어요
    ln -s "$target" "$APP_HOME"
  fi
  # 다 옮기고 확인한 뒤에 원래 자리를 지워요
  [ -d "$APP_HOME.old" ] && rm -rf "$APP_HOME.old"
  if [ -d "$real" ] && [ "$real" != "$APP_HOME" ] && [ "$real" != "$target" ]; then rm -rf "$real"; fi
  echo "옮겼어요: $(home_real)"
}

# ---- 게임 파일 검사 ----
# 넥슨은 파일 목록(obd-manifest-2887)을 자기 형식으로 압축해 둬서 읽을 수 없어요. 그래서 게임이 잘 켜졌을 때
# 파일 이름과 크기를 기준으로 적어 두고, 검사할 때 그 기준과 비교해요. 게임이 스스로 받는 리소스(.res)와
# 기록(PersistentDataPath)은 바뀌는 게 정상이라 빼요. 넥슨 패치로 목록 파일이 바뀌면 다음에 게임이 켜질 때 기준을 새로 만들어요.
GAME_DIR="$DRIVE_C/Nexon/AzurPromilia"
GAME_BASE="$APP_HOME/cache/game-files.tsv"
game_stamp() { stat -f '%z %m' "$GAME_DIR/obd-manifest-2887" 2>/dev/null || echo none; }
game_list() { # 크기<TAB>경로
  (cd "$GAME_DIR" && find . -type f -not -path './PersistentDataPath/*' -not -path './AzurPromilia_Data/.res/*' \
     -not -name '*.log' -exec stat -f '%z%t%N' {} + | sed 's|	\./|	|' | LC_ALL=C sort -t'	' -k2)
}
game_baseline() {
  [ -f "$GAME_DIR/AzurPromilia.exe" ] || return 0
  mkdir -p "$APP_HOME/cache"
  { echo "# $(game_stamp)"; game_list; } > "$GAME_BASE.new" && mv "$GAME_BASE.new" "$GAME_BASE"
}
cmd_check_files() { # 런타임, 넥슨 플러그, 게임 파일을 검사해요. 마지막 줄: result=ok|bad <개수>|none
  need_prefix
  local bad=0 out n
  echo "## 런타임"
  out="$(cmd_verify_runtime 2>&1)" || true
  echo "$out" | sed '$d'
  case "$(echo "$out" | tail -1)" in result=bad*) bad=$((bad + 1)) ;; esac

  echo; echo "## 넥슨 플러그"
  out="$(plug_restore_missing 2>&1)"
  if [ -n "$out" ]; then echo "$out"
  elif [ -f "$PLUG_DIR/NexonPlug.exe" ]; then
    if [ -d "$PLUG_SNAPSHOT" ]; then echo "넥슨 플러그 파일이 모두 있어요."
    else echo "넥슨 플러그가 있어요. 빠진 파일은 게임이 한 번 켜진 뒤부터 알아낼 수 있어요."; fi
  else echo "넥슨 플러그를 되살리지 못했어요. 인터넷 연결을 확인해 주세요."; bad=$((bad + 1)); fi

  echo; echo "## 게임"
  if [ ! -f "$GAME_DIR/AzurPromilia.exe" ]; then
    echo "게임이 아직 설치되지 않았어요. 넥슨 플러그에서 설치해 주세요."
    echo "result=$([ "$bad" = 0 ] && echo none || echo "bad $bad")"; return 0
  fi
  local f missing=""
  for f in AzurPromilia.exe GameAssembly.dll UnityPlayer.dll baselib.dll AzurPromilia_Data/globalgamemanagers AzurPromilia_Data/il2cpp_data; do
    [ -s "$GAME_DIR/$f" ] || [ -d "$GAME_DIR/$f" ] || missing="$missing $f"
  done
  if [ -f "$GAME_BASE" ] && [ "$(head -1 "$GAME_BASE")" = "# $(game_stamp)" ]; then
    out="$(python3 -I - "$GAME_BASE" <(game_list) <<'PY'
import sys
def load(p):
    d = {}
    for line in open(p, encoding="utf-8", errors="replace"):
        if line.startswith("#") or "\t" not in line: continue
        size, path = line.rstrip("\n").split("\t", 1); d[path] = size
    return d
want, have = load(sys.argv[1]), load(sys.argv[2])
gone = [p for p in want if p not in have]
diff = [p for p in want if p in have and have[p] != want[p]]
for p in gone[:8]: print("  없음: " + p)
for p in diff[:8]: print("  크기 다름: " + p)
print(len(gone) + len(diff), len(want))
PY
)"
    n="$(echo "$out" | tail -1 | cut -d' ' -f1)"
    echo "$out" | sed '$d'
    if [ "$n" = 0 ] && [ -z "$missing" ]; then
      echo "게임 파일 $(echo "$out" | tail -1 | cut -d' ' -f2)개가 마지막으로 잘 켜졌을 때와 같아요."
    else
      echo "게임 파일 ${n}개가 마지막으로 잘 켜졌을 때와 달라요.$missing"
      echo "넥슨 플러그에서 게임을 지우고 다시 설치하면 고쳐져요. 맥 백신이 게임 파일을 지웠을 수도 있어요."
      bad=$((bad + 1))
    fi
  else
    if [ -n "$missing" ]; then
      echo "꼭 필요한 게임 파일이 없어요:$missing"
      echo "넥슨 플러그에서 게임을 지우고 다시 설치하면 고쳐져요."
      bad=$((bad + 1))
    else
      echo "꼭 필요한 게임 파일은 모두 있어요."
      echo "게임이 한 번 잘 켜지면 파일 목록을 기준으로 적어 두고, 그다음부터는 모든 파일을 비교해요."
    fi
  fi
  echo "result=$([ "$bad" = 0 ] && echo ok || echo "bad $bad")"
}

# ---- 프레임 기록 (끊김과 FPS 상한 재기) ----
#   frames            가장 최근 기록의 요약
#   frames on|off     기록 켜기/끄기 (넥슨 플러그를 새로 켤 때부터)
#   frames list       남은 기록 목록
#   frames <파일>     그 기록을 보여 줘요 (.txt) / 다시 분석해요 (.hud.gz, nexonplug.log)
# frame_log=1이면 넥슨 플러그를 켤 때 Metal HUD와 그 기록(MTL_HUD_LOG_ENABLED)을 켜요. HUD는 1초마다
# "metal-HUD: <프레임 번호>,?,?,<화면 간격 ms>,<GPU 시간 ms>,…" 한 줄을 stderr에 남기는데, 넥슨 플러그 → NGM → 게임으로
# 이어진 stderr라 nexonplug.log에 쌓여요. 게임이 끝나면 frames_save가 이번 판의 게임 줄만 골라
# logs/frames-<시각>.hud.gz(원본 줄)와 .txt(요약)로 남겨요. DXMT의 60프레임 평균 기록(DXMT_PACING_LOG)도 함께 켜요.
# 2026-12-04 시험 창으로 확인 (macOS 27.0): 프레임마다 (화면에 머문 간격, GPU 시간) 한 쌍이에요. HUD를 끄면 남지 않고,
# stderr가 파일이어도 남아요. CPU를 40ms 붙잡은 프레임은 간격 58.3ms, GPU 0.02ms로 남아서 CPU 쪽 끊김과 GPU 부담을 가를 수 있어요.
# 줄 앞의 프로그램 이름은 Wine으로 바로 켠 시험 창이면 "wine", 넥슨 플러그가 켠 게임이면 "AzurPromilia.exe"였어요
# (같은 날 확인). 그래서 게임은 프로세스 번호로 먼저 고르고, 이름은 그다음이에요.
# HUD가 GPU 시간을 재지 못한 줄(프레임의 절반 이상이 GPU 0.00)은 줄째로 빼요. 같은 날 M5 Pro 상한 48 판에서 1분 반 동안
# 이런 줄이 이어졌고, 그중 절반 넘게는 화면 간격까지 20.83ms로 똑같아서 간격도 믿을 수 없었어요 (상한 120 판에는 없었어요).
# 강제 종료(cmd_force_quit)는 끄기 전에 게임을 sample로 2초 붙잡고 진단해서 그 뒤 10초쯤은 느려져요. 그 시각부터는 빼요.
# 저사양 엔진은 게임 창이 안 보이는 동안 프레임을 30, 15 FPS로 낮춰요 (DXMT 11번 패치). 낮추기 시작할 때와 창이 다시
# 보일 때 같은 stderr에 "<시각> <프로그램>[<번호>:…] azur hidden-fps: window not visible…/visible again" 줄을 남기니,
# 그 사이의 프레임은 빼요 (원본 줄은 표시 줄과 함께 남겨요).
PLUG_ENV="$APP_HOME/.plug-env"   # 프레임 기록을 켠 넥슨 플러그가 받은 성능 관련 값 (wine_launch가 적어요)
FRAMES_CUT="$APP_HOME/.frames-cut"   # 강제 종료를 시작한 시각 (cmd_force_quit이 적고 frames_save가 읽고 지워요)
FRAMES_KEEP=5
frames_tool() { # save <기록> <시작 위치> <저장 이름> <게임 exe> [게임 프로세스 번호] [이 시각(초)부터 빼기] | show <기록> <게임 exe>
  local mode="$1"; shift
  if [ "$mode" = save ]; then
    export FR_MODEL FR_CHIP FR_PCORES
    FR_MODEL="$(mac_model_name)"
    FR_CHIP="$(sysctl -n machdep.cpu.brand_string 2>/dev/null || true)"
    FR_PCORES="$(sysctl -n hw.perflevel0.physicalcpu 2>/dev/null || true)"
  fi
  FR_ENV="$PLUG_ENV" python3 -I - "$mode" "$@" <<'PY'
import gzip, math, os, re, sys, time

LINE = re.compile(r'^(\d{4}-\d\d-\d\d \d\d:\d\d:\d\d(?:\.\d+)?) (.+?)\[(\d+):\d+\] metal-HUD: ([0-9.,]+)\s*$')
HID = re.compile(r'^(\d{4}-\d\d-\d\d \d\d:\d\d:\d\d(?:\.\d+)?) (.+?)\[(\d+):\d+\] azur hidden-fps: window (not visible|visible again)')
GAP = 250.0     # 이보다 긴 프레임(ms)은 장면 전환·로딩·창 가림으로 보고 따로 세요
BUCKET = 10.0   # 표 한 줄의 길이 (초)

def lines(path, offset):
    if path.endswith('.gz'):
        with gzip.open(path, 'rt', encoding='utf-8', errors='replace') as f:
            yield from f
        return
    with open(path, 'rb') as f:
        if offset > os.fstat(f.fileno()).st_size:
            offset = 0   # 그사이 넥슨 플러그가 새로 켜져서 기록이 새로 시작됐어요
        f.seek(offset)
        for raw in f:
            yield raw.decode('utf-8', 'replace')

def epoch(s):
    whole, _, frac = s.partition('.')
    return time.mktime(time.strptime(whole, '%Y-%m-%d %H:%M:%S')) + (float('0.' + frac) if frac else 0.0)

def collect(path, offset):
    groups, head = {}, []
    for ln in lines(path, offset):
        ln = ln.rstrip('\r\n')
        if ln.startswith('# '):   # 저장한 기록의 머리말
            head.append(ln[2:])
            continue
        if 'metal-HUD:' not in ln:
            m = HID.match(ln) if 'azur hidden-fps:' in ln else None
            if m:   # 표시 줄: 프레임 값 자리에 None을 둬요
                groups.setdefault((m.group(2), m.group(3)), []).append((epoch(m.group(1)), None, ln))
            continue
        m = LINE.match(ln)
        if not m:
            continue
        try:
            vals = [float(x) for x in m.group(4).split(',') if x]
        except ValueError:
            continue
        pairs = vals[3:]
        if len(pairs) % 2:
            pairs = pairs[:-1]
        if pairs:
            groups.setdefault((m.group(2), m.group(3)), []).append((epoch(m.group(1)), pairs, ln))
    return groups, head

def pick(groups, exe, pid='', fallback=False):
    # 프로세스 번호가 가장 확실해요 (Wine 프로그램은 이름이 모두 "wine"이에요). 다음은 이름, 다시 분석할 때는 가장 많이 그린 쪽
    cand = [k for k in groups if pid and k[1] == pid]
    if not cand:
        w = exe.lower()
        stem = w[:-4] if w.endswith('.exe') else w
        cand = [k for k in groups if k[0].lower() == w] or [k for k in groups if stem and stem in k[0].lower()]
    if not cand and fallback:
        cand = list(groups)
    return max(cand, key=lambda k: sum(len(p or ()) for _, p, _ in groups[k])) if cand else None

def unmeasured(pairs):   # HUD가 GPU 시간을 재지 못한 줄 (프레임의 절반 이상이 GPU 0.00)
    gp = pairs[1::2]
    return bool(gp) and 2 * sum(1 for g in gp if g == 0) >= len(gp)

def frames(rows, until=0.0):
    T, IV, GP, skip, hid, since = [], [], [], [], [], None
    for ts, pairs, ln in rows:   # 한 줄의 마지막 프레임이 그 줄의 시각에 끝나요
        if until and ts >= until:
            continue
        if pairs is None:   # 창이 안 보여서 프레임을 낮추기 시작했거나("not visible", 30에서 15로 바꿀 때도), 다시 보여요
            if 'not visible' in ln:
                since = ts if since is None else since
            elif since is not None:
                hid.append((since, ts)); since = None
            continue
        if unmeasured(pairs):
            skip.append(ts)
            continue
        iv, gp = pairs[0::2], pairs[1::2]
        tt, t = [0.0] * len(iv), ts
        for i in range(len(iv) - 1, -1, -1):
            tt[i] = t
            t -= iv[i] / 1000.0
        T += tt; IV += iv; GP += gp
    if since is not None:   # 안 보이는 채로 끝났어요
        hid.append((since, max(since, T[-1] if T else since)))
    if hid:
        # 표시는 창이 가려지고 1~2초 뒤에 남아요 (1초는 그냥 둬 보니까요). 그사이는 상한 없이 그리니 2초 앞부터 빼고,
        # 다시 보인 뒤 0.1초(낮춘 채 기다리던 프레임 하나)까지 빼요.
        keep = [i for i in range(len(T)) if not any(a - 2.0 <= T[i] <= b + 0.1 for a, b in hid)]
        T, IV, GP = [T[i] for i in keep], [IV[i] for i in keep], [GP[i] for i in keep]
    return T, IV, GP, skip, hid

def pct(s, p):   # s는 정렬된 값
    return s[min(len(s) - 1, max(0, math.ceil(p / 100.0 * len(s)) - 1))] if s else 0.0
def med(v): return pct(sorted(v), 50)
def fps(iv):
    t = sum(iv)
    return 1000.0 * len(iv) / t if t > 0 else 0.0
def low1(s):   # 가장 느린 1% 프레임의 평균 (FPS)
    if not s: return 0.0
    k = max(1, len(s) // 100)
    return 1000.0 * k / sum(s[-k:])
def ms(v): return f'{v / 1000:.2f}초' if v >= 1000 else f'{v:.1f}ms'
def clock(t): return time.strftime('%H:%M:%S', time.localtime(t))
def span(sec):
    sec = int(round(sec)); h, r = divmod(sec, 3600); m, s = divmod(r, 60)
    return (f'{h}시간 ' if h else '') + (f'{m}분 ' if h or m else '') + f'{s}초'
def num(v):
    try: return int(float(v))
    except (TypeError, ValueError): return 0

def verdict(ivs, gps, limit, what):
    # 사용률 = GPU가 일한 시간 / 걸린 시간. 화면 간격은 주사율 단위로 끊겨서 중간값끼리 나누면 부풀어요
    # (2026-12-04 M5 Pro 전투: 중간값으로 96%, 실제 사용률 84%였고 메인 스레드도 85~90%를 썼어요).
    # 상한을 걸면 GPU는 남는 시간만큼 클럭을 낮추는지 GPU 시간이 길게 찍혀서, 설정끼리 GPU 시간을 견주기 어려워요
    # (같은 날 상한 48: Retina를 끄니 전투 GPU 시간이 15ms에서 19ms로 늘었는데 늦은 프레임은 14%에서 4~7%로 줄었어요).
    # 상한에 붙어 있다는 말은 프레임의 90% 넘게 상한 시간 안에 나올 때만 해요 (중간값만 보면 2026-12-04 상한 48
    # 판처럼 늦은 프레임이 33%인 1분도 "붙어 있다"고 나왔어요).
    total = sum(ivs)
    r = sum(gps) / total if total else 0.0
    head = f'사용률 {r:.0%}'
    if limit and ivs and sum(1 for v in ivs if v <= 1000.0 / limit * 1.15) / len(ivs) >= 0.9:
        return f'{head}. FPS가 {what}({limit})에 붙어 있어서 여유가 있어요.'
    if r >= 0.85:
        return f'{head}. GPU가 거의 쉬지 않아요: 해상도·Retina·업스케일·HDR·게임 그래픽 설정이 FPS를 막아요.'
    if r <= 0.6:
        return f'{head}. GPU에 여유가 있어요: CPU(게임 메인 스레드·Rosetta) 쪽이 막혀서 그래픽 설정을 낮춰도 FPS는 거의 그대로예요.'
    return f'{head}. CPU와 GPU가 비슷하게 바빠요: GPU를 줄이면 조금 오를 수 있지만 곧 CPU에 막혀요.'

def is_vrr(ivs, hz):
    # 화면이 프레임에 맞춰 주사율을 바꾸는지 (ProMotion 같은 가변 주사율). 간격이 화면 주기의 배수에서 자주 벗어나면 그래요.
    # 2026-12-04 M5 Pro 120Hz 전체 화면: 12.5ms, 20.8ms 같은 간격이 30% 가까이 나왔어요 (4.17ms 단위).
    if hz < 30 or not ivs:
        return False
    step = 1000.0 / hz
    return sum(1 for v in ivs if abs(v - round(v / step) * step) > 1.0) / len(ivs) > 0.05

def caps_for(hz, vrr=False):
    if hz >= 30 and vrr:   # 가변 주사율: 나누어떨어지지 않아도 프레임마다 같은 시간씩 보여요
        return sorted({round(hz * f) for f in (1, 2 / 3, 1 / 2, 2 / 5, 1 / 3, 1 / 4)
                       if hz * f >= 30 and abs(hz * f - round(hz * f)) < 1e-6}, reverse=True)
    if hz >= 30:   # 고정 주사율: 화면 주사율을 고르게 나누는 값만 (60Hz에서 40으로 묶으면 16ms, 33ms가 번갈아 보여요)
        return [hz // k for k in range(1, 9) if hz % k == 0 and hz // k >= 30]
    return [120, 60, 40, 30]

def summary(T, IV, GP, name, head, env, skip=(), until=0.0, hid=()):
    n = len(IV)
    mine = [h for h in head if not h.startswith(('env:', 'exe:', 'until:'))]
    notes = []   # 계산에서 뺀 것
    if skip:
        notes.append(f'HUD가 GPU 시간을 재지 못한 {len(skip)}초({clock(skip[0])}~{clock(skip[-1])} 사이)는 뺐어요.')
    if hid:
        notes.append(f'게임 창이 안 보여서 프레임을 낮춘 {span(sum(b - a for a, b in hid))}'
                     f'({len(hid)}번, {clock(hid[0][0])}~{clock(hid[-1][1])} 사이)는 뺐어요.')
    if until:
        notes.append(f'{clock(until)}에 강제 종료를 시작해서 그 뒤는 뺐어요 (끄기 전 진단 때문에 게임이 느려져요).')
    if not n:
        return [f'# 프레임 기록: {name}'] + mine + notes + ['정리할 프레임이 없어요.']
    t0, t1 = T[0] - IV[0] / 1000.0, T[-1]
    out = [f'# 프레임 기록: {time.strftime("%Y-%m-%d %H:%M:%S", time.localtime(t0))} ~ {clock(t1)} ({span(t1 - t0)}) · {name}']
    out += mine
    ok = [i for i in range(n) if IV[i] <= GAP]
    if not ok:
        return out + notes + ['0.25초 안에 그린 프레임이 없어요 (화면이 거의 멈춰 있었어요).']
    cap, hz = num(env.get('cap')), num(env.get('hz'))
    limit, what = (cap, '상한') if cap else (hz, '화면 주사율') if hz else (0, '')
    ivo = [IV[i] for i in ok]; s = sorted(ivo); g = [GP[i] for i in ok]; gs = sorted(g)
    bk = {}
    for i in range(n):
        bk.setdefault(int((T[i] - t0) // BUCKET), []).append(i)
    keys = sorted(bk)
    bmed = {b: med([IV[i] for i in idx if IV[i] <= GAP] or [0.0]) for b, idx in bk.items()}
    hitch = [i for i in ok if IV[i] >= 20 and IV[i] > 2 * bmed[int((T[i] - t0) // BUCKET)]]
    gaps = [i for i in range(n) if IV[i] > GAP]
    mins = max(sum(IV) / 60000.0, 1 / 60.0)   # 뺀 줄을 빼고 잰 시간
    out += ['', '## 전체',
            f'프레임 {n:,}개 · 평균 {fps(ivo):.1f} FPS'] + notes + [
            f'프레임 시간: 중간 {pct(s, 50):.1f}ms · 95% {pct(s, 95):.1f}ms · 99% {pct(s, 99):.1f}ms · 1% 최저 {low1(s):.0f} FPS · 가장 긴 것 {ms(max(IV))}',
            f'튄 프레임 (그 10초의 중간값보다 두 배 넘게 길고 20ms 이상): {len(hitch)}번 (분당 {len(hitch) / mins:.1f}번)']
    if gaps:
        top = sorted(sorted(gaps, key=lambda i: -IV[i])[:3])
        out.append(f'0.25초 넘게 멈춘 프레임: {len(gaps)}번 ({", ".join(clock(T[i]) + " " + ms(IV[i]) for i in top)}). '
                   '장면 전환·로딩·창 가림이 섞여 있어서 위 계산에서는 뺐어요.')
    out.append(f'GPU 시간: 중간 {pct(gs, 50):.1f}ms · 95% {pct(gs, 95):.1f}ms → {verdict(ivo, g, limit, what)}')
    # 가장 무거운 1분: 연속 6칸 중 프레임마다 GPU가 가장 오래 일한 곳 (같으면 FPS가 낮은 곳). 전투는 효과가 많아서
    # GPU 시간이 길고, 로딩·장면 전환은 끊김은 많아도 GPU가 한가해요. FPS만 보면 2026-12-04 상한 48 판에서
    # 로딩 1분(GPU 7ms, 32 FPS)이 전투 1분(GPU 15ms, 45 FPS)보다 먼저 골라졌어요. 45초 넘게 잰 곳만 봐요
    # (HUD가 못 잰 줄을 빼면 비어요). 1분 반보다 짧은 기록은 전체와 같아서 따로 보지 않아요.
    W = int(60 // BUCKET)
    heavy = None
    if sum(ivo) >= 90000:
        wins = []
        for b0 in [b for b in keys if b + W - 1 <= keys[-1]]:
            idx = [i for b in range(b0, b0 + W) for i in bk.get(b, ()) if IV[i] <= GAP]
            if idx and sum(IV[i] for i in idx) >= 45000:
                f = fps([IV[i] for i in idx])
                wins.append((round(sum(GP[i] for i in idx) / len(idx), 1), -f, f, b0, idx))
        if wins:
            heavy = max(wins)[2:]
    if heavy:
        f, b0, idx = heavy
        hv = sorted(IV[i] for i in idx); hg = [GP[i] for i in idx]; hgs = sorted(hg)
        out += ['', f'## 가장 무거운 1분 ({clock(t0 + b0 * BUCKET)} ~ {clock(min(t1, t0 + (b0 + W) * BUCKET))}, 전투였을 가능성이 커요)',
                f'평균 {f:.1f} FPS · 중간 {pct(hv, 50):.1f}ms · 95% {pct(hv, 95):.1f}ms · 99% {pct(hv, 99):.1f}ms · 1% 최저 {low1(hv):.0f} FPS',
                f'GPU 시간: 중간 {pct(hgs, 50):.1f}ms · 95% {pct(hgs, 95):.1f}ms → {verdict(hv, hg, limit, what)}']
    vrr = is_vrr(ivo, hz)
    cands = caps_for(hz, vrr)
    out += ['', '## FPS 상한을 걸면 (상한보다 늦게 나온 프레임' + (': 전체 / 가장 무거운 1분)' if heavy else ')')]
    if vrr:
        out.append(f'이 화면은 프레임에 맞춰 주사율을 바꿔요 (가변 주사율). {hz}Hz를 나누는 값이 아니어도 상한을 걸면 프레임마다 같은 시간씩 보여요.')
    elif hz:
        out.append(f'화면 {hz}Hz를 고르게 나누는 값만 봐요. 걸면 프레임마다 같은 시간씩 보여서 덜 들쭉날쭉해요.')
    if cap:
        cands = [c for c in cands if c <= cap] or [cap]
        out.append(f'상한 {cap}을 건 기록이라 그보다 높은 상한은 이 기록으로 알 수 없어요.')
    rows, late = [], {}
    for c in cands:
        thr = 1000.0 / c * 1.15
        a = sum(1 for v in s if v > thr) / len(s)
        late[c] = sum(1 for v in hv if v > thr) / len(hv) if heavy else a
        rows.append((c, a))
    where = '가장 무거운 1분에도 ' if heavy else ''
    best = next((c for c in cands if late[c] <= 0.01), None)
    mark = f'  ← {where}99% 넘게 지켜요'
    if best is None:   # 게임 자체의 긴 프레임은 상한으로 줄지 않아서, 99%를 지키는 상한이 없을 때가 많아요
        best = next((c for c in cands if late[c] <= 0.05), None)
        mark = f'  ← {where}95% 넘게 지켜요'
    for c, a in rows:
        m = mark if c == best else ''
        out.append(f'{c:>4}: {a:6.1%} / {late[c]:6.1%}{m}' if heavy else f'{c:>4}: {a:6.1%}{m}')
    if best is None:
        out.append('이 기록으로는 고르게 지킬 수 있는 상한이 없어요.')
    elif mark.endswith('95% 넘게 지켜요'):
        out.append('99% 넘게 지키는 상한은 없어요.')
    out += ['', '## 10초마다 (시각 · FPS · 프레임 시간 중간/99%/최대 ms · GPU 중간 ms · 튐 · 멈춤)']
    hs = set(hitch)
    for b in keys:
        idx = bk[b]
        o = sorted(IV[i] for i in idx if IV[i] <= GAP)
        gg = sorted(GP[i] for i in idx if IV[i] <= GAP)
        nh = sum(1 for i in idx if i in hs)
        ng = sum(1 for i in idx if IV[i] > GAP)
        out.append(f'{clock(t0 + b * BUCKET)} {fps(o):6.1f} {pct(o, 50):6.1f} {pct(o, 99):6.1f} '
                   f'{max(IV[i] for i in idx):7.1f} {pct(gg, 50):6.1f} {nh:4d} {ng:3d}')
    return out

def env_read(path):
    d = {}
    try:
        with open(path, encoding='utf-8') as f:
            for ln in f:
                k, _, v = ln.strip().partition('=')
                if k: d[k] = v
    except OSError:
        pass
    return d

def env_text(e):
    on = lambda k: '켬' if e.get(k, '0') not in ('', '0') else '끔'
    has = lambda k: e.get(k, '0') not in ('', '0')
    parts = [f"엔진 {e.get('engine') or 'default'}" + (' (실험 끔)' if has('test_off') else ''),
             f"FPS 상한 {e['cap']}" if has('cap') else 'FPS 상한 없음']
    if has('hz'): parts.append(f"화면 {e['hz']}Hz")
    parts += [f"업스케일 {e['upscale']}배" if has('upscale') else '업스케일 끔', f"HDR {on('hdr')}", f"Retina {on('retina')}",
              f"코어 제한 {e['cpu']}개" if has('cpu') else '코어 제한 없음', f"세마포어 재사용 {on('sem')}",
              f"AVX2 {on('avx2')}", f"게임 모드 {on('game_mode')}", '전원 배터리' if e.get('power') == 'battery' else '전원 어댑터']
    if has('safe'): parts.append('안전하게 켬')
    return '설정: ' + ' · '.join(parts)

def env_from_head(head):
    for h in head:
        if h.startswith('env: '):
            return dict(kv.split('=', 1) for kv in h[5:].split() if '=' in kv)
    return {}

mode, args = sys.argv[1], sys.argv[2:]
if mode == 'save':
    log, offset, base, exe = args[0], int(args[1] or 0), args[2], args[3]
    pid = args[4] if len(args) > 4 else ''
    until = float(args[5]) if len(args) > 5 and args[5] else 0.0
    groups, _ = collect(log, offset)
    key = pick(groups, exe, pid)
else:
    log, exe = args[0], args[1]
    groups, head = collect(log, 0)
    key = pick(groups, exe, fallback=True)
    exe = next((h[5:] for h in head if h.startswith('exe: ')), key[0] if key else exe)
    until = next((float(h[7:]) for h in head if h.startswith('until: ')), 0.0)
if key is None:
    sys.exit(1)
rows = groups[key]
T, IV, GP, skip, hid = frames(rows, until)
if mode == 'save':
    env = env_read(os.environ.get('FR_ENV', ''))
    pc = os.environ.get('FR_PCORES', '')
    head = ['맥: ' + ' · '.join(x for x in (os.environ.get('FR_MODEL', ''), os.environ.get('FR_CHIP', ''),
                                            f'고성능 코어 {pc}개' if pc.isdigit() else '') if x)]
    if env:
        head += [env_text(env), 'env: ' + ' '.join(f'{k}={v}' for k, v in env.items() if v and ' ' not in v)]
    head.append('exe: ' + exe)
    if until:
        head.append(f'until: {until:.0f}')   # 다시 분석할 때도 이 시각부터 빼요 (원본 줄은 모두 남겨요)
    with gzip.open(base + '.hud.gz', 'wt', encoding='utf-8') as f:
        for h in head:
            f.write('# ' + h + '\n')
        for _, _, ln in rows:
            f.write(ln + '\n')
    text = '\n'.join(summary(T, IV, GP, exe, head, env, skip, until, hid)) + '\n'
    with open(base + '.txt', 'w', encoding='utf-8') as f:
        f.write(text)
    print(base + '.txt')
else:
    sys.stdout.write('\n'.join(summary(T, IV, GP, exe, head, env_from_head(head), skip, until, hid)) + '\n')
PY
}
frames_save() { # <게임 시작 시각> <기록 위치(바이트)> [게임 프로세스 번호]  넥슨 플러그 기록에서 이번 판 게임의 Metal HUD 줄을 골라 정리해요
  local log="$LOG_DIR/nexonplug.log" old cut=""
  cut="$(cat "$FRAMES_CUT" 2>/dev/null)" || true   # 이 판을 강제 종료했으면 그 시각
  rm -f "$FRAMES_CUT"
  [[ "$cut" =~ ^[0-9]+$ ]] && [ "$cut" -ge "$1" ] || cut=""
  [ -f "$log" ] || return 0
  grep -q 'metal-HUD:' "$log" 2>/dev/null || return 0   # 프레임 기록을 켜지 않았어요
  frames_tool save "$log" "${2:-0}" "$LOG_DIR/frames-$(date -r "$1" +%Y%m%d-%H%M%S)" "${AZUR_FRAMES_EXE:-AzurPromilia.exe}" \
    "${3:-}" "$cut" >/dev/null 2>&1 || return 0
  # 최근 기록만 남겨요 (한 시간에 원본 1MB쯤)
  { ls -1t "$LOG_DIR"/frames-*.txt 2>/dev/null || true; } | tail -n +$((FRAMES_KEEP + 1)) | while IFS= read -r old; do
    rm -f "$old" "${old%.txt}.hud.gz"
  done
  return 0
}
cmd_frames() { # [on|off|list|<기록 파일>]
  local f
  case "${1:-}" in
    on)
      cmd_set frame_log 1 >/dev/null
      echo "프레임 기록을 켰어요. 넥슨 플러그를 새로 켤 때부터 Metal HUD가 함께 보이고, 게임이 끝나면 요약을 남겨요."
      if our_pgrep 'C:\\Nexon\\NexonPlug\\NexonPlug.exe' >/dev/null 2>&1; then
        echo "지금 켜져 있는 넥슨 플러그에는 적용되지 않아요. 넥슨 플러그를 끄고 다시 켜 주세요."
      fi ;;
    off)
      cmd_set frame_log 0 >/dev/null
      echo "프레임 기록을 껐어요. 넥슨 플러그를 새로 켤 때부터 적용돼요." ;;
    list) { ls -1t "$LOG_DIR"/frames-*.txt 2>/dev/null || true; } | sed 's#.*/##' ;;
    "")
      f="$(ls -1t "$LOG_DIR"/frames-*.txt 2>/dev/null | head -1)" || true
      if [ -n "$f" ]; then cat "$f"
      else echo "아직 프레임 기록이 없어요. './azurctl.sh frames on'으로 켜고 넥슨 플러그를 새로 켜서 게임을 한 판 하면 남아요."; fi ;;
    *)
      f="$1"; [ -f "$f" ] || f="$LOG_DIR/$1"
      [ -f "$f" ] || die "기록 파일이 없어요: $1"
      case "$f" in
        *.txt) cat "$f" ;;
        *) frames_tool show "$f" "${AZUR_FRAMES_EXE:-AzurPromilia.exe}" || die "이 파일에는 게임의 프레임 기록이 없어요." ;;
      esac ;;
  esac
}

# ---- 권장 설정 ----
#   recommend          이 맥에 맞는 권장 값을 보여줘요 (키=값<TAB>이유)
#   recommend --apply  그 값으로 바꿔요
mac_model_name() { system_profiler SPHardwareDataType 2>/dev/null | awk -F': ' '/Model Name/{print $2; exit}'; }
mac_chip_name()  { system_profiler SPHardwareDataType 2>/dev/null | awk -F': ' '/Chip/{print $2; exit}'; }
cmd_recommend() {
  # 칩 등급: 고성능 코어 수(4개 이하 / 5개 이상)와 팬 유무(Air). 전투는 Rosetta CPU 부담에 막혀서
  # 고성능 코어 수가 FPS를 가장 크게 가르고(M2 Air 실측: 필드 21~30, 전투 10~21), GPU는 여유가 있었어요.
  local model chip air=0 pcores recs=() tier tip="" hz cap
  hz="$(display_hz)"
  model="$(mac_model_name)"; chip="$(mac_chip_name)"
  case "$model" in *Air*) air=1 ;; esac
  pcores="$(sysctl -n hw.perflevel0.physicalcpu 2>/dev/null || sysctl -n hw.physicalcpu)"
  [[ "$pcores" =~ ^[0-9]+$ ]] || pcores=4
  echo "mac=${model:-알 수 없음} · ${chip:-알 수 없음}$([ "$hz" -gt 0 ] && echo " · 화면 ${hz}Hz")"
  # 게임이 굳어서 자동으로 꺼진 필드 FPS 향상은 다시 켜지 않아요
  [ -f "$SEM_AUTO_OFF" ] || recs+=("sem_reuse=1	필드 FPS 향상 켜기 (게임이 굳으면 알아서 꺼져요)")
  [ "$(uname -m)" = arm64 ] && recs+=("avx2=1	AVX2 켜기")
  recs+=("game_mode=1	macOS 게임 모드 켜기" "minimize_plug=1	게임 중 넥슨 플러그 최소화" "battery_fps=1	배터리일 때 60 FPS 제한")
  if [ "$air" = 1 ]; then
    tier="팬 없음 · 고성능 코어 ${pcores}개"
    cap="$(fit_fps 30 "$hz")"
    recs+=("custom_fps=1	FPS를 ${cap}으로 고정 (팬이 없어 오래 하면 뜨거워지고 느려져요. 고정하면 덜 들쭉날쭉해요)" "fps=$cap	"
           "retina=0	레티나 끄기 (가볍게 그려요)" "hdr=0	HDR 끄기")
    tip="게임 안 그래픽 설정을 '낮음'으로 낮추면 전투가 조금 더 부드러워져요."
  elif [ "$pcores" -le 4 ]; then
    tier="고성능 코어 ${pcores}개"
    cap="$(fit_fps 40 "$hz")"
    if [ "$cap" = 40 ]; then recs+=("custom_fps=1	FPS를 40으로 고정 (들쭉날쭉한 걸 줄여요)")
    else recs+=("custom_fps=1	FPS를 ${cap}으로 고정 (이 화면은 ${hz}Hz라서 40보다 ${cap}이 고르게 보여요)"); fi
    recs+=("fps=$cap	" "retina=0	레티나 끄기 (가볍게 그려요)")
    tip="게임 안 그래픽 설정을 '낮음'으로 낮추면 전투가 조금 더 부드러워져요."
  else
    tier="고성능 코어 ${pcores}개"
    # 직접 정한 주사율(예: 120)은 그대로 두고, 60 아래로 묶여 있을 때만 풀어요
    if [ "$(setting custom_fps)" = 1 ] && [ "$(setting fps)" -lt 60 ]; then
      recs+=("custom_fps=0	FPS 제한 풀기 (이 맥은 여유가 있어요)")
    fi
  fi
  echo "tier=$tier"
  # 저사양 엔진은 권하기만 해요: 바꾸려면 파일을 받아야 해서, 설정 → 엔진에서 직접 고르게 해요.
  if [ "$(engine_recommended)" = lite ] && [ "$(setting engine)" != lite ]; then
    tip="${tip:+$tip }설정 → 엔진에서 저사양 엔진을 골라 보세요. 컨트롤러를 쓸 때 Wine이 쓰는 CPU가 줄어요."
  fi
  [ -n "$tip" ] && echo "tip=$tip"
  local r k v
  for r in "${recs[@]}"; do
    k="${r%%=*}"; v="${r#*=}"; v="${v%%	*}"
    if [ "${1:-}" = --apply ]; then [ "$(setting "$k")" = "$v" ] || cmd_set "$k" "$v" >/dev/null
    else echo "$r$([ "$(setting "$k")" = "$v" ] && echo '	(이미 같아요)')"; fi
  done
  [ "${1:-}" = --apply ] && echo "권장 설정으로 바꿨어요. 다음에 게임을 켤 때 적용돼요."
  return 0
}

# ---- Wine 명령줄 ----
# 이 런처의 Wine 환경이 잡힌 터미널을 열어요. wine cmd, wine regedit, wine winecfg 를 바로 쓸 수 있어요.
cmd_wine_terminal() {
  need_prefix
  local f="$APP_HOME/wine-terminal.command"
  {
    echo '#!/bin/bash'
    printf 'export WINEPREFIX=%q\n' "$PREFIX"
    printf 'export PATH=%q:"$PATH"\n' "$WINE_DIR/bin"
    printf 'export DYLD_FALLBACK_LIBRARY_PATH=%q\n' "$WINE_DIR/lib:$WINE_DIR/lib/external:/usr/lib"
    printf 'export DYLD_FALLBACK_FRAMEWORK_PATH=%q\n' "$WINE_DIR/lib/external"
    echo 'export WINEMSYNC=1 WINEESYNC=1 WINEDEBUG=-all'
    printf 'cd %q || exit 1\n' "$DRIVE_C"
    echo 'clear'
    echo 'echo "아주르 프로밀리아 런처의 Wine 환경이에요 (C: 드라이브에 있어요)."'
    echo 'echo "  wine cmd        Windows 명령 프롬프트"'
    echo 'echo "  wine regedit    레지스트리 편집기"'
    echo 'echo "  wine winecfg    Wine 설정"'
    echo 'echo "넥슨 플러그나 게임이 켜져 있으면 같은 Wine을 써요. 잘 모르는 값은 바꾸지 마세요."'
    echo 'echo'
    echo 'exec "${SHELL:-/bin/zsh}" -i'
  } > "$f"
  chmod +x "$f"
  open -a Terminal "$f"
}

# 넥슨 플러그가 돌던 wineserver가 아직 떠 있는데 넥슨 플러그도 게임도 NGM도 없으면 지난 실행이 남긴 찌꺼기예요.
# 넥슨 플러그나 게임을 macOS의 "강제 종료"로 끄면 그 프로세스만 죽고 같은 Wine의 나머지는 계속 돌아요.
# 강제로 죽은 프로세스의 메뉴 막대 아이콘은 Wine이 스스로 지워요. 남는 아이콘은 아직 살아 있는 프로세스 것이에요.
# (2026-12-04 모래상자에서 확인: 가짜 넥슨 플러그 + 도우미를 켜고 플러그만 kill -9 하면 아이콘 2개 중 1개만 없어져요.)
# (설치 프로그램이나 winecfg만 띄운 wineserver는 넥슨 플러그가 돈 적이 없어서 건드리지 않아요.)
PLUG_SERVER="$APP_HOME/.plug-server"   # 넥슨 플러그가 돌던 wineserver의 pid (게임 감시가 적어요)
wineserver_pid() { ps -axo pid=,comm= | awk -v d="$WINE_DIR/" 'index($0, d) && /wineserver$/ && !p { p = $1 } END { if (p) print p }'; }
plug_session_leftover() {
  local srv; srv="$(wineserver_pid)"
  [ -n "$srv" ] && [ "$(cat "$PLUG_SERVER" 2>/dev/null)" = "$srv" ] || return 1
  our_pgrep 'C:\\Nexon\\NexonPlug\\NexonPlug.exe' >/dev/null && return 1
  our_pgrep 'C:\\Nexon\\AzurPromilia\\AzurPromilia.exe' >/dev/null && return 1
  our_pgrep "$NGM_PATTERN" >/dev/null && return 1
  return 0
}

plug_prepare() { # 넥슨 플러그를 켜기 전에 글꼴, Mono, 설정을 맞춰요
  need_prefix
  [ "${AZUR_SAFE:-}" = 1 ] || rm -f "$SAFE_SESSION"   # 보통으로 켜요: "안전하게 켬" 표시를 지워요
  # 지난 실행의 찌꺼기 위에 새로 켜면 남은 프로세스의 아이콘 옆에 새 아이콘이 또 생기고(2026-12-04 베타 제보.
  # 모래상자에서 0.6.0.1은 아이콘 2개, 정리하고 켜면 1개), 엔진도 못 바꿔요. 먼저 모두 끄고 깨끗한 Wine에서 켜요.
  # 넥슨 플러그가 살아 있는 채로 남은 경우는 여기서 다루지 않아요 (런처의 종료나 ⌃⌥⌘G로 꺼요).
  if [ "$(cmd_running)" = yes ] && plug_session_leftover; then cmd_stop >/dev/null 2>&1 || true; fi
  [ "$(cmd_running)" = no ] && disable_nexon_launcher_service_offline
  plug_restore_missing
  [ -f "$DRIVE_C/Nexon/NexonPlug/NexonPlug.exe" ] || die "넥슨 플러그가 없어요. 먼저 ./azurctl.sh setup"
  mkdir -p "$LOG_DIR"
  fonts_current || cmd_install_fonts >/dev/null
  mono_current || cmd_install_mono >/dev/null
  migrate_game_link
  # wineserver 없이 남은 프로세스는 멈춘 찌꺼기라 먼저 정리해요 (새 넥슨 플러그와 섞이지 않게).
  if [ "$(cmd_running)" != yes ]; then
    local stale; stale="$(our_wine_pids)"
    # shellcheck disable=SC2086
    [ -n "$stale" ] && kill -9 $stale 2>/dev/null
  fi
  # 고른 엔진(기본 / 저사양)과 깔린 엔진이 다르면 켜기 전에 맞춰요. 못 맞추면 지금 깔린 엔진으로 켜요.
  if [ "$(engine_wanted)" != "$(engine_installed)" ] && [ "$(cmd_running)" = no ]; then
    engine_sync >/dev/null 2>&1 || warn "엔진을 바꾸지 못해서 지금 깔린 엔진으로 켜요."
  fi
  apply_settings
}

plug_launch() { # <기록 파일> [넥슨 플러그에 넘길 인자...]
  local log="$1"; shift
  # 직전 실행 기록은 nexonplug-prev.log로 남겨요 (멈춘 뒤 다시 켜도 원인을 볼 수 있게).
  [ "$log" = "$LOG_DIR/nexonplug.log" ] && [ -s "$log" ] && mv -f "$log" "$LOG_DIR/nexonplug-prev.log"
  wine_launch "$log" 'C:\Nexon\NexonPlug\NexonPlug.exe' "$@" $GL_FLAGS
  start_game_watcher
}

# 넥슨 플러그를 켜고, 로그인되면 바로 게임을 실행해요. 넥슨 플러그는 -gamecode:<NGM 게임 번호> -launchgame 인자를
# 받으면 로그인 뒤 그 게임을 실행하고, 이미 켜져 있으면 두 번째 실행에서 받은 인자로 실행해요.
NGM_GAMECODE=2887   # 아주르 프로밀리아
PLAY_REQUEST="$APP_HOME/.play-requested"   # "<시작 시각> <기다릴 초> <플러그 숨기기 0/1>"
# 로그인 대기가 끝났는데 게임이 안 켜졌어요 (처음이거나 로그인이 풀렸거나 넥슨 플러그에 오류가 떴어요).
# 런처가 "넥슨 플러그에서 직접 로그인해 주세요" 띠를 띄워요 (live의 stage=needlogin). 게임이 켜지면 지워요.
LOGIN_NEEDED="$APP_HOME/.login-needed"
# 숨긴 채 자동 로그인으로 게임까지 켜진 적이 있어요. 없으면 (처음이면) 넥슨 플러그를 숨기지 않아요:
# 숨기면 직접 로그인해야 하는 사람이 로그인 창을 볼 수 없어요.
PLAY_OK="$APP_HOME/.play-ok"
NGM_PATTERN='\\NGM\\NGM(64)?\.exe'           # 게임을 켜는 NGM (명령줄은 읽지 않고 있는지만 봐요)
# 게임시작 뒤 넥슨 플러그를 숨겨도 되는 때: 게임시작으로 게임까지 켜진 적이 있어요(PLAY_OK). 로그인을 기다리다 시간이
# 지나면 감시가 PLAY_OK를 지워서 다음 게임시작은 숨기지 않아요 (직접 로그인해야 할 수 있어요).
# 0.6.2.0까지는 이 맥에 게임 기록만 있어도 숨겨서, 로그인이 풀린 뒤에도 게임시작마다 로그인 창을 내렸어요.
play_hide_ok() { [ "$(setting minimize_plug)" = 1 ] && [ -f "$PLAY_OK" ]; }
cmd_play() {
  need_prefix
  if [ "${1:-}" = --safe ]; then
    # 안전하게 켜기: 실험 설정을 이번 한 번만 빼고(wine_launch, upscale_factor), 엔진도 그 판만 기본 엔진으로 켜요
    # (engine_wanted, plug_prepare의 engine_sync). 환경은 넥슨 플러그를 켤 때
    # 정해지니 켜져 있으면 끄고 새로 켜요. 지난 감시도 끝내요 (새 넥슨 플러그를 지난 판의 상태로 보지 않게).
    export AZUR_SAFE=1
    if [ "$(cmd_running)" != no ]; then cmd_stop >/dev/null 2>&1 || true; fi
    local old; old="$(cat "$GAME_WATCH_PID" 2>/dev/null)" || true
    if [ -n "$old" ]; then kill "$old" 2>/dev/null || true; fi
    rm -f "$GAME_WATCH_PID"
  fi
  # 게임 감시가 넥슨 플러그를 바로 최소화해서, 런처에서 게임으로 곧장 넘어가요. 정해진 시간 안에 게임이 안 켜지면
  # (로그인이 필요하거나 점검 중) 넥슨 플러그를 다시 띄워요. 처음 켤 때는 Wine과 넥슨 플러그가 뜨고 로그인하는 데
  # 1분 넘게 걸려서 150초, 넥슨 플러그가 이미 켜져 있으면 60초를 기다려요. NGM이 게임을 켜는 중이면 더 기다려요.
  local hide=0 limit=150 warm=0
  if play_hide_ok; then hide=1; fi
  rm -f "$LOGIN_NEEDED"
  [ -z "${AZUR_SAFE:-}" ] && [ "$(cmd_running)" = yes ] && running_in_prefix 'NexonPlug' && warm=1 && limit=60
  # 이 맥에서 게임이 처음 켜지는 거면 넥슨 플러그 첫 화면, NGM 파일 받기, 게임 첫 준비까지 몇 분 걸려요
  [ -f "$DRIVE_C/users/crossover/AppData/LocalLow/manjuu/AzurPromilia/Player.log" ] || limit=300
  echo "$(date +%s) $limit $hide" > "$PLAY_REQUEST"
  if [ "$warm" = 1 ]; then
    plug_launch /dev/null "-gamecode:$NGM_GAMECODE" -launchgame
    # 켜져 있던 넥슨 플러그가 막 꺼지는 중이었으면 요청이 같이 사라져요 (2026-12-01: 80초 동안 아무것도 안 뜸).
    # 요청을 넘기는 두 번째 NexonPlug.exe는 잠깐 떴다 꺼지니, 8초 뒤에도 Wine과 넥슨 플러그가 있는지 봐요. 없으면 새로 켜요.
    sleep 8
    if [ "$(cmd_running)" != yes ] || ! our_pgrep 'C:\\Nexon\\NexonPlug\\NexonPlug.exe' >/dev/null; then
      warm=0; limit=150; echo "$(date +%s) $limit $hide" > "$PLAY_REQUEST"
      echo "켜져 있던 넥슨 플러그가 꺼져 있어서 새로 켜요."
    fi
  fi
  if [ "$warm" = 0 ]; then
    plug_prepare
    # 이번 넥슨 플러그를 안전하게 켰다는 표시 (live, 실행 기록, 진단이 봐요. 넥슨 플러그가 꺼지면 감시가 지워요)
    if [ "${AZUR_SAFE:-}" = 1 ]; then echo "$(date +%s) $(engine_installed)" > "$SAFE_SESSION"; fi
    plug_launch "$LOG_DIR/nexonplug.log" "-gamecode:$NGM_GAMECODE" -launchgame
  fi
  echo "넥슨 플러그에 게임 실행을 맡겼어요. 로그인되면 게임이 켜져요."
}

# ---- 게임 감시 ----
# 넥슨 플러그가 켜져 있는 동안 3초마다 게임을 살펴요. 넥슨 플러그가 꺼지면 감시도 끝나요.
# - 게임이 켜지면 (minimize_plug): 넥슨 플러그 창을 최소화해요. 넥슨 플러그는 Wine에서 화면을 소프트웨어로 그리는데,
#   Wine은 게임이 전체 화면이어도 넥슨 플러그 창이 가려졌다고 알려 주지 않아서 게임 내내 CPU를 50~60% 써요.
#   NGM이 게임이 켜진 뒤에도 "게임 실행에 실패했습니다"를 알려 넥슨 플러그가 다시 뜨곤 해서 10, 30, 60초에 최소화해요.
# - 게임이 멈추면: 게임 기록(Player.log)이 15초 넘게 그대로면 그때의 CPU 상태를 logs/stalls.log에 남겨요.
#   CPU가 바쁘면 셰이더 컴파일 같은 일, 거의 0이면 무언가를 기다리는 거예요. 문제 보고에 들어가요.
#   기록이 그대로인 채 게임 CPU가 15% 아래로 12초 넘게 있으면 굳은 거예요(2026-11-29 20:15에 본 모양). 그때
#   logs/hang-<시각>.txt에 스레드 상태와 Wine 콜 스택(sample)을 남기고, 맥 알림으로 ⌃⌥⌘G(게임 강제 종료)를 알려요.
#   런처 창에도 "게임 끄기" 띠가 떠요 (live의 hang=yes).
# - 패드: 게임이 맥에서 앞 창인데 Wine 안에서는 바탕 화면이 앞 창이면, 클릭하기 전까지 듀얼센스가 게임에 안 가요.
#   게임이 켜진 뒤 20, 40, 70초에 그런 상태면 plugmin.exe /focusgame으로 게임 창을 Wine의 앞 창으로 만들어요.
# - 게임이 꺼지면 (after_game): restore면 넥슨 플러그를 다시 띄우고, quit면 Wine을 모두 꺼요(배터리 아끼기).
PLUGMIN="$SCRIPT_DIR/plugmin.exe"
GAME_WATCH_PID="$APP_HOME/.game-watcher.pid"
STALL_LOG="$LOG_DIR/stalls.log"
HANG_FLAG="$APP_HOME/.game-hung"   # "<게임 pid> <진단 파일>"
SEM_AUTO_OFF="$APP_HOME/.sem-reuse-auto-off"   # 세마포어 재사용을 켠 채 굳어서 자동으로 끈 시각과 진단 파일
VPROT_AUTO_OFF="$APP_HOME/.vprot-fast-auto-off" # 메모리 장부 빠르게를 켠 채 굳거나 충돌해서 자동으로 끈 시각과 진단 파일
TEST_AUTO_OFF="$APP_HOME/.test-engine-auto-off"   # 시험 엔진의 실험을 켠 채 굳거나 충돌해서 자동으로 끈 시각과 진단 파일
STAGING_AUTO_OFF="$APP_HOME/.staging-cap-auto-off"   # 저사양 엔진의 업로드 나눠 보내기를 켠 채 굳어서 끈 시각과 진단 파일
staging_cap_state() { # 진단용: auto-off(굳어서 끔) | 직접 준 DXMT_STAGING_CAP_MB 값 | engine(엔진 기본값: 저사양 16, 그 밖은 꺼짐)
  if [ -f "$STAGING_AUTO_OFF" ]; then echo auto-off; else echo "${DXMT_STAGING_CAP_MB:-engine}"; fi
}
HIDDEN_AUTO_OFF="$APP_HOME/.hidden-fps-auto-off"   # 저사양 엔진의 안 보일 때 프레임 낮추기를 켠 채 굳어서 끈 시각과 진단 파일
HIDDEN_BEAT="$APP_HOME/.hidden-fps-beat"   # 안 보여서 프레임을 낮춘 동안 DXMT가 1초마다 건드리는 파일 (wine_launch가 경로를 넘겨요)
hidden_fps_state() { # 진단용: auto-off(굳어서 끔) | 직접 준 DXMT_HIDDEN_FPS 값 | engine(엔진 기본값: 저사양 15, 그 밖은 꺼짐)
  if [ -f "$HIDDEN_AUTO_OFF" ]; then echo auto-off; else echo "${DXMT_HIDDEN_FPS:-engine}"; fi
}
INIT_GUARD_AUTO_OFF="$APP_HOME/.init-guard-auto-off"   # 저사양 엔진의 빠진 초기화 다시 하기를 켠 채 굳어서 끈 시각과 진단 파일
init_guard_state() { # 진단용: auto-off(굳어서 끔) | 직접 준 DXMT_INIT_GUARD 값 | engine(엔진 기본값: 저사양 1, 그 밖은 꺼짐)
  if [ -f "$INIT_GUARD_AUTO_OFF" ]; then echo auto-off; else echo "${DXMT_INIT_GUARD:-engine}"; fi
}
# ---- 충돌과 실행 기록 (넥슨 패치 대응) ----
# 넥슨이 게임, 넥슨 플러그, NGM, 보안 모듈을 바꾸면 Wine에서 깨질 수 있어요. 그때 "무엇이 바뀌었고 그 뒤로 어떻게
# 됐는지"를 바로 알 수 있게 이 맥에만 적어 둬요 (어디에도 보내지 않아요. 문제 보고와 진단 파일에만 들어가요).
# - 충돌: Wine 디버거가 CRASH_TXT에 충돌마다 덧붙여요 (apply_settings). 2026-12-04 시험 프로그램으로 확인:
#   기본값(오류 창)이면 창이 떠 있는 내내 충돌한 프로그램이 살아 있었고(14초 넘게), 창을 끄고 출력을 파일로 보내면
#   1~2초 안에 꺼지면서 예외, 백트레이스(모듈+위치), 충돌한 프로그램(Threads의 (D) 줄)이 남았어요. 32비트도 같아요.
#   게임 엔진(Unity)이 스스로 충돌을 처리하면 디버거까지 오지 않을 수 있어서 Player.log의 "Crash!!!"도 봐요.
# - 실행 기록(launches.log): 판마다 "<시각> <결과> <초> [자세히]". 결과는 ok(잘 끝남), quit(런처로 끔),
#   crash(충돌), early(켜진 지 60초 안에 꺼짐), hang(굳은 채 꺼짐), nostart(게임이 안 켜짐), forcequit(강제 종료),
#   net(넥슨 서버가 응답하지 않아 로딩에서 멈춰서 감시가 새로 켬. 게임 문제가 아니라서 trouble에 세지 않아요).
# - 버전 기록(versions.log): 게임이 켜질 때(안 켜졌을 때도) 구성 요소 버전이 지난번과 다르면 한 줄.
# - 최근 두 판이 연달아 crash나 early면 live가 trouble로 알려요. 마지막으로 잘 끝난 판과 버전이 다르면 update예요.
CRASH_TXT="$DRIVE_C/windows/temp/azur-crash.txt"
CRASH_DEBUGGER='C:\windows\system32\cmd.exe /c C:\windows\system32\winedbg.exe --auto %ld %ld >> C:\windows\temp\azur-crash.txt 2>&1'
CRASH_FLAG="$APP_HOME/.game-crashed"          # "<시각> <진단 파일 이름> <충돌한 프로그램>" 런처가 진단을 보낼지 물어요
SAFE_SESSION="$APP_HOME/.safe-session"        # 지금 넥슨 플러그는 안전하게 켜기로 켰어요: "<켠 시각> <깔린 엔진>"
# 실행 기록에 붙이는 "안전하게 켬" 표시. 안전하게 켜기는 그 판만 기본 엔진으로 켜는데(engine_wanted), 기본 엔진의 파일을
# 꺼낼 공식 런타임 압축이 없어서 다른 엔진을 그대로 둔 판은 따로 적어요 (연달아 꺼졌을 때 엔진 탓일 수 있다고 알리게).
safe_mark() {
  local t="" e=""
  read -r t e < "$SAFE_SESSION" 2>/dev/null || true
  if [ -n "$e" ] && [ "$e" != default ]; then echo "[안전하게 켬·엔진 그대로]"; else echo "[안전하게 켬]"; fi
}
STOP_MARK="$APP_HOME/.stopped"                # "<시각> <stop|force|net>" 런처가 Wine을 끈 때
LAUNCH_LOG="$LOG_DIR/launches.log"
VERSIONS_LOG="$LOG_DIR/versions.log"
VERSIONS_STATE="$APP_HOME/cache/versions.tsv"
VERSIONS_OK="$APP_HOME/cache/versions-ok.tsv"  # 마지막으로 잘 끝난 판의 버전
PLAYER_LOG="$DRIVE_C/users/crossover/AppData/LocalLow/manjuu/AzurPromilia/Player.log"

crash_size() { stat -f %z "$CRASH_TXT" 2>/dev/null || echo 0; }
crash_read() { # summary <시작 바이트> | text <시작 바이트> <프로그램 이름>
  # summary: 그 뒤에 덧붙은 충돌마다 "프로그램<TAB>예외<TAB>위치" 한 줄
  # text: 그 프로그램의 마지막 충돌. 레지스터, 스택 값, 모듈 목록은 빼요 (공개 이슈에 붙일 수 있게)
  [ -f "$CRASH_TXT" ] || return 0
  python3 -I - "$1" "$CRASH_TXT" "${2:-0}" "${3:-}" <<'PY'
import re, sys
mode, path, start = sys.argv[1], sys.argv[2], int(sys.argv[3] or 0)
want = sys.argv[4].lower() if len(sys.argv) > 4 else ""
try:
    with open(path, "rb") as f:
        size = f.seek(0, 2)
        if start > size:
            start = 0   # 파일이 새로 만들어졌어요
        f.seek(start)
        data = f.read().decode("utf-8", "replace").replace("\r", "")
except OSError:
    sys.exit(0)
blocks = [b for b in re.split(r"(?m)^(?=WineDbg attached to pid )", data) if b.startswith("WineDbg attached")]

def info(b):
    m = re.search(r"(?m)^[0-9a-f]{8} \(D\) (.+)$", b)
    exe = m.group(1).strip().split("\\")[-1] if m else "?"
    m = re.search(r"(?m)^Unhandled exception: (.+?)(?: in (?:64-bit|32-bit|wow64 32-bit) code \(0x[0-9a-f]+\))?\.?$", b)
    exc = m.group(1).strip() if m else "?"
    frames = re.findall(r"(?m)^(?:=>|\s+)\d+ 0x[0-9a-f]+ in (\S+) \(\+0x([0-9a-f]+)\)", b)
    where = " < ".join("%s+0x%s" % fr for fr in frames[:4]) or "?"
    return exe, exc, where

if mode == "summary":
    for b in blocks:
        print("\t".join(info(b)))
    sys.exit(0)
for b in reversed(blocks):
    exe = info(b)[0]
    if want and want != exe.lower():
        continue
    lines = b.splitlines()
    out = ["충돌한 프로그램: " + exe]
    out += [l for l in lines if l.startswith("Unhandled exception:")][:1]
    if "Backtrace:" in lines:
        i = lines.index("Backtrace:")
        out.append("Backtrace:")
        for l in lines[i + 1:i + 41]:
            if re.match(r"^(=>|\s+)\d+ 0x", l):
                out.append(l)
            elif re.match(r"^0x[0-9a-f]+ \S+: ", l):   # 죽은 자리의 명령
                out.append(l)
                break
            else:
                break
    if "System information:" in b:
        out += b[b.index("System information:"):].splitlines()[:7]
    print("\n".join(out))
    break
PY
}
crash_handler_running() { # 충돌 처리기(Wine 디버거, 충돌 보고)가 떠 있으면 그 이름
  # UnityCrashHandler64는 Unity가 게임을 켤 때 함께 띄워 두는 감시 프로그램이라 넣지 않아요 (2026-12-04 강제 종료
  # 직전, 게임이 아직 그리고 있을 때도 떠 있었어요). Unity의 충돌은 unity_crash_since로 봐요.
  local p
  for p in winedbg CrashReportClient; do
    if our_pgrep "$p" >/dev/null 2>&1; then echo "$p"; return 0; fi
  done
  return 1
}
unity_crash_since() { # <켠 시각>  그 뒤로 게임 엔진(Unity)이 스스로 충돌을 처리했으면 한 줄로 알려요
  local d m
  for d in "$DRIVE_C"/users/crossover/AppData/Local/Temp/manjuu/AzurPromilia/Crashes/Crash_* "$DRIVE_C"/users/crossover/Temp/manjuu/AzurPromilia/Crashes/Crash_*; do
    [ -d "$d" ] || continue
    m="$(stat -f %m "$d" 2>/dev/null || echo 0)"
    if [ "$m" -ge "$1" ]; then echo "Unity 충돌 처리 (${d##*/})"; return 0; fi
  done
  if [ -f "$PLAYER_LOG" ] && [ "$(stat -f %m "$PLAYER_LOG" 2>/dev/null || echo 0)" -ge "$1" ] && grep -q -F 'Crash!!!' "$PLAYER_LOG" 2>/dev/null; then
    echo "Unity 충돌 처리 (Player.log)"; return 0
  fi
  return 1
}

launcher_version() {
  if [ -n "${AZUR_APP_VERSION:-}" ]; then echo "$AZUR_APP_VERSION"; return 0; fi
  /usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$SCRIPT_DIR/../Info.plist" 2>/dev/null || echo '?'
}
component_versions() { # 넥슨·게임·런처 구성 요소의 버전, 한 줄에 하나 "이름=값"
  # 실행 파일의 버전 정보(VS_FIXEDFILEINFO)를 읽어요. 게임 본체(GameAssembly.dll)에는 없어서 크기로 가려요.
  python3 -I - "$DRIVE_C" <<'PY'
import os, struct, sys
d = sys.argv[1]
SIG = b"\xbd\x04\xef\xfe"
def pe_version(p):
    try:
        size = os.path.getsize(p)
        with open(p, "rb") as f:
            tail = min(size, 8 << 20)   # 버전 정보(리소스)는 보통 파일 끝쪽에 있어요
            f.seek(size - tail)
            data = f.read()
            i = data.find(SIG)
            if i < 0 and size > tail and size <= (160 << 20):
                f.seek(0)
                data = f.read()
                i = data.find(SIG)
    except OSError:
        return "?"
    if i < 0 or i + 16 > len(data):
        return "크기%d" % size
    ms, ls = struct.unpack_from("<II", data, i + 8)
    return "%d.%d.%d.%d" % (ms >> 16, ms & 0xffff, ls >> 16, ls & 0xffff)
def size(p):
    try:
        return str(os.path.getsize(p))
    except OSError:
        return "없음"
g = "Nexon/AzurPromilia/"
items = [
    ("game", None),
    ("unity", g + "UnityPlayer.dll"),
    ("game_nugu", g + "AzurPromilia_Data/Plugins/x86_64/nugu64.dll"),
    ("game_grap", g + "AzurPromilia_Data/Plugins/x86_64/grap64.dll"),
    ("plug", "Nexon/NexonPlug/NexonPlug.exe"),
    ("plug_grap", "Nexon/NexonPlug/grap64.dll"),
    ("ngm", "ProgramData/Nexon/NGM/NGM.exe"),
    ("ngm_sig", "ProgramData/Nexon/NGM/SIG.exe"),
    ("ngm_nugu", "ProgramData/Nexon/NGM/nugu64.dll"),
]
for key, rel in items:
    if rel is None:   # 게임 본체와 넥슨 파일 목록의 크기 (패치마다 바뀌어요)
        v = size(os.path.join(d, g + "GameAssembly.dll")) + "-" + size(os.path.join(d, g + "obd-manifest-2887"))
        v = "없음" if v == "없음-없음" else v
    else:
        p = os.path.join(d, rel)
        v = pe_version(p) if os.path.exists(p) else "없음"
    print("%s=%s" % (key, v))
PY
  echo "runtime=$(cat "$WINE_DIR/.azur-runtime" 2>/dev/null || echo 없음)"
  echo "engine=$(engine_installed 2>/dev/null || echo '?')"
  echo "launcher=$(launcher_version)"
}
versions_note() { # <언제>  구성 요소 버전이 지난번과 다르면 logs/versions.log에 적어요
  local cur changed
  cur="$(component_versions 2>/dev/null)" || return 0
  [ -n "$cur" ] || return 0
  mkdir -p "$(dirname "$VERSIONS_STATE")" "$LOG_DIR"
  if [ -s "$VERSIONS_STATE" ]; then
    changed="$(printf '%s\n' "$cur" | awk -F= 'NR == FNR { old[$1] = $2; next } ($1 in old) && old[$1] != $2 { printf "%s %s → %s, ", $1, old[$1], $2 }' "$VERSIONS_STATE" -)"
    if [ -n "$changed" ]; then echo "$(date '+%F %T') 바뀜 ($1): ${changed%, }" >> "$VERSIONS_LOG"; fi
  else
    echo "$(date '+%F %T') 처음 기록 ($1): $(printf '%s\n' "$cur" | tr '\n' ' ')" >> "$VERSIONS_LOG"
  fi
  printf '%s\n' "$cur" > "$VERSIONS_STATE"
  return 0
}
cmd_versions() { # 넥슨·게임 구성 요소의 지금 버전, 바뀐 기록, 최근 실행 결과
  echo "## 지금 버전"; component_versions
  echo; echo "## 바뀐 기록 (마지막 15줄)"
  if [ -s "$VERSIONS_LOG" ]; then tail -15 "$VERSIONS_LOG"; else echo "(아직 없어요. 게임이 한 번 켜지면 적어요)"; fi
  echo; echo "## 최근 실행"; launch_recent 10
}

launch_note() { # <결과> <초> [자세히]
  mkdir -p "$LOG_DIR"
  echo "$(date +%s) $1 ${2:-0}${3:+ $3}" >> "$LAUNCH_LOG"
  if [ "$(wc -l < "$LAUNCH_LOG")" -gt 400 ]; then
    tail -300 "$LAUNCH_LOG" > "$LAUNCH_LOG.tmp" && mv -f "$LAUNCH_LOG.tmp" "$LAUNCH_LOG"
  fi
  # 잘 끝난 판의 버전을 기준으로 적어 둬요 (넥슨 업데이트 뒤로 깨졌는지 비교할 때 써요)
  if [ -s "$VERSIONS_STATE" ] && { [ "$1" = ok ] || { [ "$1" = quit ] && [ "${2:-0}" -ge 60 ]; }; }; then
    cp -f "$VERSIONS_STATE" "$VERSIONS_OK"
  fi
  return 0
}
launch_label() {
  case "$1" in ok) echo "잘 끝남" ;; quit) echo "런처로 끔" ;; crash) echo "충돌" ;; early) echo "금방 꺼짐" ;;
    hang) echo "굳음" ;; nostart) echo "안 켜짐" ;; forcequit) echo "강제 종료" ;; net) echo "서버 응답 없어 새로 켬" ;; *) echo "$1" ;; esac
}
launch_recent() { # [개수]  사람이 읽는 최근 실행
  [ -s "$LAUNCH_LOG" ] || { echo "(기록 없음)"; return 0; }
  local t r d rest
  tail -"${1:-10}" "$LAUNCH_LOG" | while read -r t r d rest; do
    echo "$(date -r "$t" '+%m-%d %H:%M' 2>/dev/null || echo "$t")  $(launch_label "$r")  ${d}초${rest:+  $rest}"
  done
}
launch_trouble() { # 최근 두 판이 연달아 충돌했거나 금방 꺼졌으면 "<update|crash|safe> <바뀐 것|none> <켜 둔 실험 설정|none> <마지막 판 시각>"
  [ -s "$LAUNCH_LOG" ] || return 0
  local two last r1 r2 at what="" risky="" kind=crash
  two="$(tail -2 "$LAUNCH_LOG")"
  [ "$(printf '%s\n' "$two" | wc -l | tr -d ' ')" = 2 ] || return 0
  r1="$(printf '%s\n' "$two" | head -1 | awk '{print $2}')"
  last="$(printf '%s\n' "$two" | tail -1)"
  at="$(printf '%s\n' "$last" | awk '{print $1}')"; r2="$(printf '%s\n' "$last" | awk '{print $2}')"
  case "$r1" in crash|early) ;; *) return 0 ;; esac
  case "$r2" in crash|early) ;; *) return 0 ;; esac
  if [ -s "$VERSIONS_OK" ] && [ -s "$VERSIONS_STATE" ]; then
    what="$(awk -F= 'NR == FNR { old[$1] = $2; next } ($1 in old) && old[$1] != $2 { printf "%s,", $1 }' "$VERSIONS_OK" "$VERSIONS_STATE")"
  fi
  if [ "$(setting cpu_limit)" -ge 2 ] 2>/dev/null; then risky="${risky}cpu_limit,"; fi
  if [ "$(setting hdr)" = 1 ]; then risky="${risky}hdr,"; fi
  if [ "$(setting upscale)" != 0 ]; then risky="${risky}upscale,"; fi
  if [ "$(setting engine)" != default ]; then risky="${risky}engine,"; fi
  what="${what%,}"; risky="${risky%,}"
  if [ -n "$what" ]; then kind=update; fi
  # 안전하게 켠 판: 실험 설정을 빼고 켰으니 의심할 것은 엔진뿐이에요 (기본 엔진 파일이 없어서 엔진을 그대로 둔 판만)
  case "$last" in *"[안전하게 켬"*) kind=safe; risky=""; case "$last" in *"엔진 그대로"*) risky=engine ;; esac ;; esac
  echo "$kind ${what:-none} ${risky:-none} ${at:-0}"
}
stopped_by_launcher() { # <켠 시각> <끈 시각>  그 사이(끈 때 30초 전까지)에 런처가 Wine을 껐으면 stop이나 force를 출력해요
  local st="" why=""
  read -r st why < "$STOP_MARK" 2>/dev/null || true
  [[ "$st" =~ ^[0-9]+$ ]] || return 1
  [ "$st" -ge "$1" ] && [ $(( $2 - st )) -le 30 ] || return 1
  echo "${why:-stop}"
}

crash_diagnose() { # <충돌 기록 시작 바이트> <프로그램 이름> [이유]  진단 파일 경로를 출력해요
  local f
  mkdir -p "$LOG_DIR"
  f="$LOG_DIR/crash-$(date +%Y%m%d-%H%M%S).txt"
  {
    set +e +o pipefail
    echo "### 충돌 진단 (${3:-충돌}) $(date '+%F %T')"
    echo "런처 $(launcher_version), 런타임 $(cat "$WINE_DIR/.azur-runtime" 2>/dev/null || echo '?'), 엔진 $(engine_installed 2>/dev/null || echo '?')$([ -f "$SAFE_SESSION" ] && echo ', 안전하게 켬')"
    echo "설정: cpu_limit=$(setting cpu_limit) avx2=$(setting avx2) sem_reuse=$(setting sem_reuse) vprot_fast=$(setting vprot_fast) test_off=$([ -f "$TEST_AUTO_OFF" ] && echo 1 || echo 0) hdr=$(setting hdr) upscale=$(setting upscale) retina=$(setting retina) game_mode=$(setting game_mode) staging_cap=$(staging_cap_state) hidden_fps=$(hidden_fps_state) init_guard=$(init_guard_state) proxy=$(setting http_proxy)"
    echo; echo "## 충돌 (Wine 디버거)"; crash_read text "$1" "$2"
    if [ "$2" = AzurPromilia.exe ] && [ -f "$PLAYER_LOG" ] && grep -q -F 'Crash!!!' "$PLAYER_LOG"; then
      echo; echo "## 게임 엔진(Unity)의 충돌 기록"
      awk '/Crash!!!/ { print; c = 1 } c && /OUTPUTTING STACK TRACE/ { s = 1 } s { print; if (++n >= 40 || /END OF STACKTRACE/) exit }' "$PLAYER_LOG" | cut -c1-220
    fi
    echo; echo "## 넥슨·게임 버전"; component_versions
    echo; echo "## 버전이 바뀐 기록 (마지막 3줄)"; tail -3 "$VERSIONS_LOG" 2>/dev/null || echo "(없음)"
    echo; echo "## 최근 실행"; launch_recent 8
    if [ -f "$PLAYER_LOG" ]; then echo; echo "## 게임 로그 오류 (마지막 15개)"; grep -E 'Exception|\[Error\]' "$PLAYER_LOG" | tail -15 | cut -c1-200; fi
    true
  } 2>/dev/null | redact > "$f" || true
  keep_recent crash "$CRASH_KEEP"
  echo "$f"
}
# 시험 엔진의 실험(꾸러미의 share/wine/azur-engine.env가 켜요. p13은 WINE_AZUR_QPC_USER=1)을 켠 채 게임이 굳거나
# 충돌하면 다음 실행부터 그 파일을 읽지 않게 해요(wine_launch가 AZUR_NO_ENGINE_DEFAULTS=1을 넘겨요). 원인이 다른 데
# 있어도 안전한 쪽으로. 시험 엔진을 다시 고르면(cmd_engine test) 다시 켜져요. 켜 둔 실험이 없거나 안전하게 켠 판은 그대로 둬요.
test_engine_auto_off() { # <진단 파일> <굳어서|충돌해서>  껐으면 0, 그대로 뒀으면 1
  [ "$(engine_installed)" = test ] && [ ! -f "$TEST_AUTO_OFF" ] && [ ! -f "$SAFE_SESSION" ] || return 1
  grep -q '^[A-Za-z_][A-Za-z0-9_]*=' "$WINE_DIR/share/wine/azur-engine.env" 2>/dev/null || return 1
  echo "$(date '+%F %T') ${1##*/}" > "$TEST_AUTO_OFF"
  echo "$(date '+%F %T') 시험 엔진의 실험을 켠 채 $2 다음 실행부터 껐어요." >> "$STALL_LOG"
  [ -f "$1" ] && echo "시험 엔진의 실험: 켠 채 $2 자동으로 껐어요 (다음 실행부터, 시험 엔진을 다시 고르면 다시 켜져요)" >> "$1"
  return 0
}
# 메모리 장부 빠르게(vprot_fast, 런타임 p13)를 켠 채 게임이 굳거나 충돌하면 다음 실행부터 꺼요. 원인이 다른 데
# 있어도 안전한 쪽으로: 꺼도 게임에서 프레임당 0.05ms쯤 늘 뿐이에요. 알림은 따로 띄우지 않고 기록에만 남겨요.
# 안전하게 켠 판은 이미 꺼진 채 돌았으니 그대로 둬요.
vprot_fast_auto_off() { # <진단 파일> <굳어서|충돌해서>
  [ "$(setting vprot_fast)" = 1 ] && [ ! -f "$SAFE_SESSION" ] || return 0
  cmd_set vprot_fast 0 >/dev/null 2>&1 || return 0
  echo "$(date '+%F %T') ${1##*/}" > "$VPROT_AUTO_OFF"
  echo "$(date '+%F %T') 메모리 장부 빠르게(vprot_fast)를 켠 채 $2 다음 실행부터 껐어요." >> "$STALL_LOG"
  [ -f "$1" ] && echo "메모리 장부 빠르게(vprot_fast): 켠 채 $2 자동으로 껐어요 (다음 실행부터)" >> "$1"
  return 0
}
game_ended_note() { # <켠 시각> <끈 시각> <굳었으면 1> <충돌 기록 시작 바이트>  판의 결과를 적고, 충돌이면 진단을 남겨요
  local dur=$(( $2 - $1 )) cs="" uc="" stop="" res det="" diag
  stop="$(stopped_by_launcher "$1" "$2")" || stop=""
  [ "$stop" = force ] && return 0   # 강제 종료는 cmd_force_quit이 적어요
  cs="$(crash_read summary "$4" 2>/dev/null | awk -F'\t' 'tolower($1) == "azurpromilia.exe"' | tail -1)" || true
  if [ -n "$cs" ]; then res=crash; det="$(printf '%s' "$cs" | cut -f2,3 | tr '\t' ' ')"
  elif uc="$(unity_crash_since "$1")"; then res=crash; det="$uc"
  elif [ "$3" = 1 ]; then res=hang
  elif [ -n "$stop" ]; then res=quit
  elif [ "$dur" -lt 60 ]; then res=early
  else res=ok; fi
  if [ -f "$SAFE_SESSION" ]; then det="${det:+$det }$(safe_mark)"; fi
  launch_note "$res" "$dur" "$det"
  if [ "$res" = crash ]; then
    diag="$(crash_diagnose "$4" AzurPromilia.exe "게임이 켜진 지 ${dur}초에 충돌")"
    echo "$2 ${diag##*/} AzurPromilia.exe" > "$CRASH_FLAG"
    echo "$(date '+%F %T') 게임이 충돌해서 꺼졌어요 ($det). 진단: ${diag##*/}" >> "$STALL_LOG"
    vprot_fast_auto_off "$diag" 충돌해서
    local test_note=""
    if test_engine_auto_off "$diag" 충돌해서; then test_note=" 시험 엔진의 실험은 다음부터 꺼 둘게요."; fi
    osascript -e "display notification \"충돌한 곳을 기록해 뒀어요. 런처에서 진단을 보낼 수 있어요.${test_note}\" with title \"아주르 프로밀리아가 충돌해서 꺼졌어요\"" >/dev/null 2>&1 || true
  fi
  return 0
}
play_failed_note() { # <게임시작 누른 시각> <지금> <충돌 기록 시작 바이트> [자세히]  게임이 안 켜졌어요. 넥슨 프로그램이 충돌했으면 0
  local cs exe diag
  versions_note "게임이 안 켜짐" || true
  cs="$(crash_read summary "$3" 2>/dev/null | awk -F'\t' 'tolower($1) ~ /^(ngm|ngm64|sig|nexonplug|azurpromilia)\.exe$/' | tail -1)" || true
  if [ -z "$cs" ]; then
    launch_note nostart $(( $2 - $1 )) "${4:-로그인이나 점검 대기}"
    return 1
  fi
  exe="$(printf '%s' "$cs" | cut -f1)"
  launch_note crash $(( $2 - $1 )) "$exe $(printf '%s' "$cs" | cut -f2,3 | tr '\t' ' ')$([ -f "$SAFE_SESSION" ] && echo " $(safe_mark)")"
  diag="$(crash_diagnose "$3" "$exe" "게임시작 뒤 $exe 충돌")"
  echo "$2 ${diag##*/} $exe" > "$CRASH_FLAG"
  echo "$(date '+%F %T') 게임이 안 켜졌어요. 충돌한 프로그램: $exe, 진단: ${diag##*/}" >> "$STALL_LOG"
  return 0
}
cmd_crash_seen() { rm -f "$CRASH_FLAG"; }   # 런처가 충돌 진단을 보낼지 물었어요

keep_recent() { # <이름 앞부분(hang, crash)> <남길 개수>  기록 폴더에 그 진단의 가장 최근 파일만 남겨요
  { ls -1t "$LOG_DIR/$1"-*.txt 2>/dev/null || true; } | tail -n +$(($2 + 1)) | while IFS= read -r old; do
    rm -f "$old"
  done
  return 0
}
# sample의 Call graph는 함수 깊이만큼 들여써요. 게임은 Wine과 Rosetta를 거쳐 스택이 깊어서(들여쓰기 1,000칸 넘게)
# 진단 하나가 40~50MB였고 그중 89%가 들여쓰기였어요 (2026-12-04). GitHub 이슈에 붙일 수 있는 파일은 25MB까지라서
# 들여쓰기를 깊이 숫자로 바꿔요 ("깊이 샘플수 함수", 6MB쯤). 스레드 머리줄과 다른 부분은 그대로 두고, Binary Images부터는 버려요.
sample_compact() {
  awk '/^Binary Images:/ { exit }
    /^Call graph:/ { cg = 1; print "Call graph: (줄 앞 숫자는 함수 깊이예요)"; next }
    /^(Total number in stack|Sort by top of stack)/ { cg = 0 }
    cg && match($0, /^    [+!:| ]+/) { printf "%4d %s\n", (RLENGTH - 4) / 2, substr($0, RLENGTH + 1); next }
    { print }'
}
# 게임 진단: 명령줄(로그인 토큰)은 읽지 않아요. sample의 경로에서 사용자 이름을, 스레드 이름의 주소 뒤 값을 가려요.
HANG_KEEP=5    # 진단 파일은 최근 것만 남겨요 (굳음 하나 6MB쯤, 충돌 하나 수십 KB)
CRASH_KEEP=10
hang_diagnose() { # <게임 pid> [이유]  진단 파일 경로를 출력해요
  local g="$1" why="${2:-멈춤}" f ws
  f="$LOG_DIR/hang-$(date +%Y%m%d-%H%M%S).txt"
  ws="$(ps -axo pid=,comm= | awk '/Azur Promilia Launcher\/wine\/.*bin\/wineserver$/ {print $1; exit}')"
  {
    echo "### 게임 진단 ($why) $(date '+%F %T')"
    echo "런처 $(launcher_version), 런타임 $(cat "$WINE_DIR/.azur-runtime" 2>/dev/null || echo '?')"
    echo "설정: engine=$(engine_installed 2>/dev/null || echo '?') test_off=$([ -f "$TEST_AUTO_OFF" ] && echo 1 || echo 0) sem_reuse=$(setting sem_reuse) vprot_fast=$(setting vprot_fast) avx2=$(setting avx2) hdr=$(setting hdr) retina=$(setting retina) cpu_limit=$(setting cpu_limit) upscale=$(setting upscale) staging_cap=$(staging_cap_state) hidden_fps=$(hidden_fps_state) init_guard=$(init_guard_state) proxy=$(setting http_proxy)$([ -f "$SAFE_SESSION" ] && echo ' (안전하게 켬)')"
    # 굳은 게 아니라 충돌한 뒤 처리 중일 수도 있어요 (예전 Wine 설정의 오류 창, Unity나 넥슨의 충돌 보고)
    local ch s; s="$(head -1 "$PLAY_OPEN" 2>/dev/null)" || true
    if ch="$(crash_handler_running)"; then echo "주의: 충돌 처리기($ch)가 떠 있어요. 게임이 충돌한 뒤 처리 중일 수 있어요."
    elif [[ "$s" =~ ^[0-9]+$ ]] && ch="$(unity_crash_since "$s")"; then echo "주의: 이번 판에 $ch 기록이 있어요. 게임이 충돌한 뒤 처리 중일 수 있어요."; fi
    echo; echo "## 넥슨·게임 버전"; component_versions
    echo; echo "## 최근 실행"; launch_recent 6
    echo; echo "## 지금 상태"; stall_snapshot "$g"
    echo; echo "## 스레드 (CPU, 상태, 시간)"; ps -M -p "$g" 2>/dev/null | cut -c1-57
    echo; echo "## 게임 콜 스택 (sample 2초)"
    sample "$g" 2 2>/dev/null | sample_compact
    if [ -n "$ws" ]; then echo; echo "## wineserver 콜 스택 (sample 1초)"; sample "$ws" 1 2>/dev/null | sample_compact; fi
  } 2>/dev/null | sed -E "s#$HOME#~#g; s#/Users/[^/ ]+#/Users/*#g; s#([?&][A-Za-z_]+=)[^ &)]+#\1…#g" > "$f"
  keep_recent hang "$HANG_KEEP"
  echo "$f"
}
start_game_watcher() {
  local old; old="$(cat "$GAME_WATCH_PID" 2>/dev/null)" || true
  [ -n "$old" ] && kill -0 "$old" 2>/dev/null && return 0
  ( trap '' HUP; game_watch_loop ) </dev/null >/dev/null 2>&1 &
  echo $! > "$GAME_WATCH_PID"
}
stall_snapshot() { # <게임 pid>  명령줄(로그인 토큰)은 읽지 않고 숫자만 남겨요
  local g="$1" cpu thr mtl ws
  cpu="$(ps -o %cpu= -p "$g" 2>/dev/null | tr -d ' ')"
  thr="$(ps -M -p "$g" 2>/dev/null | cut -c1-57 | awk 'NR>1 {c=(NF>=8?$4:$2); if (c+0>5) {n++; s=s sprintf("%.0f ",c)}} END{printf "%d개 [%s]", n, s}')"
  mtl="$(ps -axo %cpu=,comm= | awk '/MTLCompilerService/ {s+=$1} END{printf "%.0f", s}')"
  ws="$(ps -axo %cpu=,comm= | awk '/WindowServer$/ {printf "%.0f", $1}')"
  echo "$(date '+%T')   게임 CPU ${cpu:-?}%, 바쁜 스레드 ${thr}, Metal 셰이더 컴파일러 ${mtl}%, WindowServer ${ws}%"
}
# plugmin.exe를 Wine으로 실행하되 15초 안에 안 끝나면 그만둬요. Wine이 바쁘거나 멈춰 있어도 감시가 같이 멈추지 않게.
# 지금 셸(과 앞으로 띄울 자식)을 백그라운드 우선순위로 내리거나(bg_self) 되돌려요(fg_self).
# 백그라운드 우선순위의 프로세스는 효율 코어에서만 돌아요. 고성능 코어가 4개뿐인 맥에서 게임이 쓸 코어를
# 런처의 잔일(프로세스 목록 훑기 등)이 건드리지 않게 하려는 거예요.
# (bash 3.2에는 하위 셸의 번호를 주는 변수가 없어서, 바로 띄운 sh의 부모 번호로 "지금 셸"을 가리켜요.)
# shellcheck disable=SC2016
bg_self() { sh -c 'taskpolicy -b -p "$PPID"' >/dev/null 2>&1 || true; }
# shellcheck disable=SC2016
fg_self() { sh -c 'taskpolicy -B -p "$PPID"' >/dev/null 2>&1 || true; }

plugmin_run() { # [인자...]  plugmin.exe가 출력한 것은 PLUGMIN_OUT에 준 파일에 남겨요 (안 주면 버려요)
  [ -f "$PLUGMIN" ] || return 1
  # Wine 프로그램은 보통 우선순위로 띄워요 (감시가 백그라운드로 돌아도, 여기서 뜨는 Wine과 wineserver는 느려지면 안 돼요).
  ( fg_self; w "$PLUGMIN" "$@" ) >"${PLUGMIN_OUT:-/dev/null}" 2>/dev/null &
  local p=$! i
  for i in $(seq 1 30); do kill -0 "$p" 2>/dev/null || { wait "$p"; return $?; }; sleep 0.5; done
  kill "$p" 2>/dev/null; return 124
}
# 게임시작 뒤 게임이 켜질 때까지 넥슨 플러그 창을 내려 둬요 (런처에서 게임으로 곧장 넘어가게). 그런데 로그인이 풀리면
# 넥슨 플러그가 로그인 창을 띄우고 사용자도 로그인하려고 창을 꺼내는데, 3초마다 다시 내려서 로그인할 수 없었어요
# (2026-12-04 제보). 그래서 이번 게임시작에서 한 번 내린 창이 다시 보이면 감시가 이번에는 더 숨기지 않아요.
# 새로 뜬 창(처음 뜬 창, 로그인 뒤 바뀐 창)은 내려요.
PLUG_SHOWN="$APP_HOME/.plug-shown"   # plugmin /list가 적은 넥슨 플러그 창 (감시가 잠깐 써요)
plug_hide_tick() { # <이번 게임시작에서 내린 창들(빈칸으로 나눔)>
  # 돌려주는 값: 0 새로 보인 창을 내렸어요 (내린 창을 출력해요), 1 보이는 창이 없어요, 2 내렸던 창이 다시 보여요
  local shown h
  rm -f "$PLUG_SHOWN"
  PLUGMIN_OUT="$PLUG_SHOWN" plugmin_run /list || true
  # 창 번호(16진수)로 시작하는 줄만 봐요 (Wine이 다른 말을 섞어도 창으로 세지 않게)
  shown="$(tr -d '\r' < "$PLUG_SHOWN" 2>/dev/null | awk '$1 ~ /^[0-9A-Fa-f]+$/ { print $1 }' | tr '\n' ' ')"
  rm -f "$PLUG_SHOWN"
  [ -n "${shown// /}" ] || return 1
  for h in $shown; do
    case " $1 " in *" $h "*) return 2 ;; esac
  done
  plugmin_run || return 1
  echo "$shown"
}
play_request_nohide() { # 지금 게임시작 요청은 넥슨 플러그를 더 숨기지 않아요 (기다리는 시간은 그대로)
  local req="" limit=""
  [ -f "$PLAY_REQUEST" ] || return 0
  read -r req limit _ < "$PLAY_REQUEST" 2>/dev/null || true
  [[ "$req" =~ ^[0-9]+$ ]] || return 0
  [[ "$limit" =~ ^[0-9]+$ ]] || limit=60
  echo "$req $limit 0" > "$PLAY_REQUEST"
}
# ---- 플레이 시간 ----
# 게임이 켜져 있던 시간을 이 맥에만 적어 둬요 (한 줄에 "<켠 시각> <끈 시각>", 어디에도 보내지 않아요).
PLAY_LOG="$APP_HOME/playtime.log"
PLAY_OPEN="$APP_HOME/.play-open"   # 지금 하는 판: 내용은 켠 시각, 고친 시각은 마지막으로 게임을 본 때
play_close() { # [끈 시각]  열려 있는 판을 기록으로 옮겨요. 시각을 안 주면 마지막으로 게임을 본 때로 닫아요
  [ -f "$PLAY_OPEN" ] || return 0
  local s e; s="$(head -1 "$PLAY_OPEN" 2>/dev/null)"; e="${1:-$(stat -f %m "$PLAY_OPEN" 2>/dev/null || echo 0)}"
  rm -f "$PLAY_OPEN"
  [[ "$s" =~ ^[0-9]+$ ]] && [[ "$e" =~ ^[0-9]+$ ]] && [ "$e" -gt "$s" ] && echo "$s $e" >> "$PLAY_LOG"
  return 0
}
play_seen() { # <지금>  게임이 켜져 있어요: 판을 열거나, 열린 판에 방금 봤다고 표시해요
  if [ -f "$PLAY_OPEN" ]; then touch "$PLAY_OPEN"; else echo "$1" > "$PLAY_OPEN"; fi
}
cmd_playtime() { # 앱이 쓰는 한 줄: total=<초> today=<초> week=<초> sessions=<판 수> last=<마지막으로 끈 시각>
  local now open=0 day
  now="$(date +%s)"; day="$(date -j -f '%Y-%m-%d %H:%M:%S' "$(date +%Y-%m-%d) 00:00:00" +%s 2>/dev/null || echo "$now")"
  # 지금 하는 판은 게임이 정말 떠 있을 때만 세요 (감시가 죽어서 남은 표시는 마지막으로 본 때까지만)
  if [ -f "$PLAY_OPEN" ]; then
    open="$(head -1 "$PLAY_OPEN" 2>/dev/null)"; [[ "$open" =~ ^[0-9]+$ ]] || open=0
    our_pgrep 'C:\\Nexon\\AzurPromilia\\AzurPromilia.exe' >/dev/null || now="$(stat -f %m "$PLAY_OPEN" 2>/dev/null || echo "$now")"
  fi
  { cat "$PLAY_LOG" 2>/dev/null || true; if [ "$open" -gt 0 ]; then echo "$open $now open"; fi; } | awk -v day="$day" '
    $1 ~ /^[0-9]+$/ && $2 ~ /^[0-9]+$/ && $2 > $1 {
      d = $2 - $1; total += d; n++
      if ($3 != "open" && $2 > last) last = $2
      s = ($1 > day) ? $1 : day;                 if ($2 > s) today += $2 - s
      s = ($1 > day - 518400) ? $1 : day - 518400; if ($2 > s) week += $2 - s
    }
    END { printf "total=%d today=%d week=%d sessions=%d last=%d\n", total, today, week, n, last }'
}

# ---- 게임 모드 강제로 켜기 (설정 game_mode_force) ----
# macOS는 게임이 전체 화면이면서 맨 앞 창일 때만 게임 모드를 켜요. 그 조건인데도 안 켜진다는 제보가 있어서
# (2026-12-04, M4 mini + 외장 모니터) Xcode에 든 gamepolicyctl로 게임이 켜져 있는 동안만 "항상 켜짐"으로 바꿔요.
# 원래 자동(auto)일 때만 바꾸고, 우리가 바꿨을 때만 게임이 꺼지면 자동으로 되돌려요.
# 사용자가 직접 켜 두거나 꺼 둔 정책은 건드리지 않아요.
GM_FORCED="$APP_HOME/.game-mode-forced"   # 우리가 바꿨다는 표시
gamepolicyctl_bin() { # 없으면 빈 줄
  local d p
  if [ -n "${AZUR_GAMEPOLICYCTL:-}" ]; then   # 테스트용
    [ -x "$AZUR_GAMEPOLICYCTL" ] && echo "$AZUR_GAMEPOLICYCTL"
    return 0
  fi
  d="$(xcode-select -p 2>/dev/null)" || true
  for p in "$d/usr/bin/gamepolicyctl" /Applications/Xcode.app/Contents/Developer/usr/bin/gamepolicyctl; do
    [ -x "$p" ] && { echo "$p"; return 0; }
  done
  return 0
}
game_mode_policy() { # auto | on | off | none(도구 없음)
  local b out; b="$(gamepolicyctl_bin)"
  [ -n "$b" ] || { echo none; return 0; }
  out="$("$b" game-mode status 2>/dev/null)" || true
  case "$out" in
    *"forced always on"*) echo on ;;
    *"forced"*"off"*) echo off ;;
    *) echo auto ;;
  esac
}
game_mode_force_begin() {
  [ "$(setting game_mode_force)" = 1 ] || return 0
  local b; b="$(gamepolicyctl_bin)"
  [ -n "$b" ] || return 0
  [ "$(game_mode_policy)" = auto ] || return 0
  "$b" game-mode set on >/dev/null 2>&1 && touch "$GM_FORCED"
  return 0
}
game_mode_force_end() {
  [ -f "$GM_FORCED" ] || return 0
  local b; b="$(gamepolicyctl_bin)"
  # 그 사이 사용자가 직접 꺼 뒀으면(off) 그대로 둬요
  if [ -n "$b" ] && [ "$(game_mode_policy)" = on ]; then "$b" game-mode set auto >/dev/null 2>&1 || true; fi
  rm -f "$GM_FORCED"
  return 0
}

# 게임이 굳은 채 꺼졌을 때(macOS의 강제 종료 창으로 게임만 끈 경우): 넥슨 플러그와 넥슨 시큐리티는 살아남아요.
# 그대로 게임시작을 누르면 살아 있는 넥슨 플러그에 실행을 넘겨서, 남은 것 위에 새로 켜지고 메뉴 막대 아이콘이
# 겹쳐요 (2026-12-04 베타 제보). 그래서 굳은 채 꺼졌으면 남은 것까지 바로 모두 꺼요. 다음 게임시작은 깨끗한 Wine에서 켜져요.
# 평소처럼 끈 게임은 건드리지 않아요 (기록이 15초 넘게 멈춘 채 꺼진 경우만).
game_ended_cleanup() { # <멈춘 채 꺼졌으면 1>  모두 껐으면 0을 돌려줘요
  [ "$1" = 1 ] || return 1
  echo "$(date '+%F %T') 게임이 멈춘 채 꺼져서 남은 넥슨 프로그램과 Wine까지 모두 껐어요" >> "$STALL_LOG"
  cmd_stop >/dev/null 2>&1 || true
  return 0
}
# 게임이 꺼진 때 정말 멈춰 있었는지: 감시가 "기록이 멈춤"을 본 적이 있어도, 평소처럼 끈 게임은 꺼지면서 기록을 남겨요
# (창 포커스가 바뀌었다는 줄 등, 2026-12-04 실측: 꺼지기 3~4초 전). 게임은 전투 중에도 기록이 15초쯤 조용할 때가 있어서,
# 그 끝에 평소처럼 끈 판까지 넥슨 플러그째 끄지 않게 꺼진 때 기록을 다시 봐요. 굳은 게임은 강제로 꺼져도 아무것도 못 써요.
ended_frozen() { # <감시가 기록이 멈춘 걸 봤으면 1> <꺼진 시각>  멈춘 채 꺼졌으면 0
  [ "$1" = 1 ] || return 1
  [ -f "$PLAYER_LOG" ] || return 0
  [ $(( $2 - $(stat -f %m "$PLAYER_LOG" 2>/dev/null || echo 0) )) -ge 15 ]
}

# ---- 넥슨 서버가 응답하지 않아 로딩에서 멈춤 ----
# 로그인 직후 게임은 넥슨 버전 서버에 패치 정보를 물어요. 이 요청이 "Connection Timed Out"으로 실패하면 다시 묻는데,
# 2026-12-04 20:30 실측에서는 세 번(시도마다 약 14초) 실패한 뒤 네 번째 시도가 답도 실패도 없이 끝나지 않았고, 게임은
# 로딩 화면에 머물렀어요 (40초 뒤 사용자가 끔. 바로 다음 판에서는 같은 요청이 곧바로 성공). 감시가 이 상태를 30초 넘게
# 보면 게임을 한 번 새로 켜요. 30분 안에 또 그러면 서버나 인터넷 문제라서 다시 켜지 않고 알리기만 해요.
# 서버가 답은 한 실패(점검 안내 같은 StatusCode가 있는 것)는 게임이 안내하니 건드리지 않아요.
NET_RESTART="$APP_HOME/.net-restart"   # 자동으로 새로 켠 시각
NET_RETRY_GAP=1800
net_stuck() { # <Player.log>  연결 실패 뒤로 서버 요청이 끝나지 않았거나 마지막 시도까지 실패했으면 0이고 "<서버 이름> <요청 기록 수>"를 출력해요
  awk '
    /\[NetSupport\] 请求开始 URL:/ { ev++; last = "start"; req = $0; next }
    /\[NetSupport\] 请求成功/ { ev++; last = "ok"; fails = 0; next }
    /Request Failed : StatusCode: 0,/ && /NetSupport/ { ev++; last = "fail"; fails++; next }
    /Request Failed : / && /NetSupport/ { ev++; last = "answered"; next }
    END {
      if (req == "" || fails == 0) exit 1
      if (last == "fail") {   # 마지막 시도까지 실패했는지
        if (!match(req, /attempt:[0-9]+\/[0-9]+/)) exit 1
        split(substr(req, RSTART + 8, RLENGTH - 8), n, "/")
        if (n[1] + 1 < n[2]) exit 1   # 아직 시도가 남았어요
      } else if (last != "start") exit 1
      host = "넥슨 서버"
      if (match(req, /https?:\/\/[A-Za-z0-9.-]+/)) { host = substr(req, RSTART, RLENGTH); sub(/^https?:\/\//, "", host) }
      print host, ev
    }' "$1" 2>/dev/null
}
# 감시가 3초마다 불러요: 켠 지 20초~10분 사이, 이번 게임이 쓴 기록에서 net_stuck이 본 상태가 30초 넘게 그대로면 0이고
# net_host에 서버 이름을 넣어요. 상태는 감시의 지역 변수(net_seen, net_since, net_done)에 두고, 게임마다 한 번만 0이에요.
net_tick() { # <게임 pid> <켠 시각> <지금> <Player.log>
  local st
  if [ "$net_done" != "$1" ] && [ $(( $3 - $2 )) -ge 20 ] && [ $(( $3 - $2 )) -le 600 ] \
    && [ "$(stat -f %m "$4" 2>/dev/null || echo 0)" -ge "$2" ] && st="$(net_stuck "$4")"; then
    if [ "$st" != "$net_seen" ]; then net_seen="$st"; net_since=$3; return 1; fi   # 요청이 움직이면 처음부터 세요
    [ $(( $3 - net_since )) -ge 30 ] || return 1
    net_done="$1"; net_host="${st% *}"
    return 0
  fi
  net_seen=""
  return 1
}
net_restart() { # <서버 이름> <켠 시각> <지금>  새로 켜야 하면 0 (적고 알려요), 30분 안에 또 그러면 알리기만 하고 1
  local last=0
  read -r last < "$NET_RESTART" 2>/dev/null || true
  [[ "$last" =~ ^[0-9]+$ ]] || last=0
  if [ $(( $3 - last )) -lt "$NET_RETRY_GAP" ]; then
    echo "$(date '+%F %T') 넥슨 서버($1)가 또 응답하지 않아 로딩에서 멈췄어요. 이번에는 다시 켜지 않았어요." >> "$STALL_LOG"
    osascript -e 'display notification "인터넷 연결을 확인하고 잠시 뒤에 게임을 다시 켜 주세요." with title "넥슨 서버가 계속 응답하지 않아요"' >/dev/null 2>&1
    return 1
  fi
  echo "$3" > "$NET_RESTART"
  echo "$(date '+%F %T') 넥슨 서버($1)가 응답하지 않아 게임이 로딩에서 멈췄어요. 게임을 새로 켜요." >> "$STALL_LOG"
  launch_note net $(( $3 - $2 )) "$1$([ -f "$SAFE_SESSION" ] && echo " $(safe_mark)")"
  osascript -e "display notification \"넥슨 서버($1)가 응답하지 않아 로딩에서 멈췄어요. 게임을 새로 켤게요.\" with title \"아주르 프로밀리아를 다시 켜요\"" >/dev/null 2>&1
  return 0
}

# ---- 게임이 굳었는지 ----
# 감시가 3초마다 불러요 (켠 지 90초 뒤부터). 게임 기록(Player.log)이 15초 넘게 그대로면 stalled=1이에요 (게임이 꺼질 때
# ended_frozen이 봐요). 그동안 게임 CPU도 15% 밑이면 low를 세고, 4번(12초) 이어지면 굳었다고 보고 진단을 남겨요.
# 상태는 감시의 지역 변수(stalled, low, hung, stall_noted)에 둬요.
# 기록만 조용하고 게임이 CPU를 쓰고 있으면 평소 플레이라서 stalls.log에 적지 않아요. 예전에는 기록이 15초 조용할 때마다
# "멈춤?"과 3초마다의 상태를 적었는데, 2026-11-26~12-05에 "멈춤?" 242번 중 굳은 판은 없었고 적은 상태 2,392줄 중
# 2,366줄이 게임 CPU 100% 이상이었어요 (진짜 문제를 찾기 어려웠어요). 굳는 게임은 CPU가 낮아진 때부터 적어요.
# 저사양 엔진은 게임 창이 안 보이는 동안 프레임을 낮춰요 (DXMT_HIDDEN_FPS). 그러면 가벼운 장면에서는 기록도 조용하고
# CPU도 15% 밑일 수 있어요. 낮춘 동안은 DXMT가 프레임을 낼 때 HIDDEN_BEAT를 1초마다 건드리니, 그 파일이 새것이면
# 게임 기록이 새것인 것처럼 봐요 (프레임이 멈추면 그 파일도 멈춰서 굳은 게임은 그대로 잡혀요).
stall_tick() { # <게임 pid> <지금> <Player.log>
  local g="$1" age beat quiet cpu diag off_note="" lite_off="" beat_note=""
  age=$(( $2 - $(stat -f %m "$3" 2>/dev/null || echo "$2") ))
  beat=$(( $2 - $(stat -f %m "$HIDDEN_BEAT" 2>/dev/null || echo 0) ))
  quiet="$age"
  if [ "$beat" -lt "$age" ]; then quiet="$beat"; beat_note=", 안 보여서 낮춘 프레임은 ${beat}초 전까지 나왔어요"; fi
  if [ "$quiet" -lt 15 ]; then
    if [ "$stalled" = 1 ]; then
      [ "$stall_noted" = 1 ] && echo "$(date '+%F %T') 다시 움직여요" >> "$STALL_LOG"
      stalled=0; low=0; stall_noted=0
      [ "$hung" = 1 ] && { hung=0; rm -f "$HANG_FLAG"; }
    fi
    return 0
  fi
  stalled=1
  cpu="$(ps -o %cpu= -p "$g" 2>/dev/null | tr -d ' ' | cut -d. -f1)"
  if [ "${cpu:-100}" -ge 15 ]; then low=0; return 0; fi
  low=$((low + 1))
  if [ "$stall_noted" = 0 ]; then
    echo "$(date '+%F %T') 멈춤? 게임 기록이 ${age}초째 그대로고 CPU도 ${cpu}%예요${beat_note}" >> "$STALL_LOG"
    stall_noted=1
  fi
  stall_snapshot "$g" >> "$STALL_LOG"
  # 굳음: 기록도 그대로고 CPU도 거의 안 써요 (3초마다 보니 4번 = 12초)
  if [ "$low" -lt 4 ] || [ "$hung" = 1 ]; then return 0; fi
  hung=1
  diag="$(hang_diagnose "$g" "기록 ${age}초째 그대로, CPU ${cpu}%${beat_note}")"
  echo "$g $diag" > "$HANG_FLAG"
  echo "$(date '+%F %T') 굳었어요. 진단: ${diag##*/}" >> "$STALL_LOG"
  # 세마포어 재사용(실험)을 켠 채 굳었으면 다음 실행부터 꺼요. 원인이 다른 데 있어도 안전한 쪽으로.
  # 안전하게 켠 판은 세마포어 재사용을 이미 빼고 켰으니, 그 판이 굳어도 설정은 건드리지 않아요.
  if [ "$(setting sem_reuse)" = 1 ] && [ ! -f "$SAFE_SESSION" ]; then
    cmd_set sem_reuse 0 >/dev/null 2>&1 && echo "$(date '+%F %T') ${diag##*/}" > "$SEM_AUTO_OFF"
    echo "$(date '+%F %T') 세마포어 재사용을 켠 채 굳어서 다음 실행부터 껐어요." >> "$STALL_LOG"
    echo "세마포어 재사용: 켠 채 굳어서 자동으로 껐어요 (다음 실행부터)" >> "$diag"
    off_note=" 세마포어 재사용은 다음부터 꺼 둘게요."
  fi
  vprot_fast_auto_off "$diag" 굳어서
  if test_engine_auto_off "$diag" 굳어서; then off_note="${off_note} 시험 엔진의 실험은 다음부터 꺼 둘게요."; fi
  # 저사양 엔진의 업로드 나눠 보내기(DXMT_STAGING_CAP_MB)도 켠 채 굳었으면 다음 실행부터 꺼요 (wine_launch가 0을 넘겨요).
  # 안전하게 켠 판은 이미 0을 넘겨 끈 채 돌았으니 그대로 둬요.
  if [ "$(engine_installed)" = lite ] && [ ! -f "$STAGING_AUTO_OFF" ] && [ ! -f "$SAFE_SESSION" ] && [ "${DXMT_STAGING_CAP_MB:-}" != 0 ]; then
    echo "$(date '+%F %T') ${diag##*/}" > "$STAGING_AUTO_OFF"
    echo "$(date '+%F %T') 저사양 엔진의 업로드 나눠 보내기를 켠 채 굳어서 다음 실행부터 껐어요." >> "$STALL_LOG"
    echo "업로드 나눠 보내기(저사양 엔진): 켠 채 굳어서 자동으로 껐어요 (다음 실행부터)" >> "$diag"
    lite_off="로딩 메모리 절약"
  fi
  # 저사양 엔진의 안 보일 때 프레임 낮추기(DXMT_HIDDEN_FPS)도 같아요. 프레임을 낮춘 동안은 HIDDEN_BEAT 덕분에
  # 여기까지 오지 않으니, 여기 왔다면 프레임이 정말 멈춘 거예요.
  if [ "$(engine_installed)" = lite ] && [ ! -f "$HIDDEN_AUTO_OFF" ] && [ ! -f "$SAFE_SESSION" ] && [ "${DXMT_HIDDEN_FPS:-}" != 0 ]; then
    echo "$(date '+%F %T') ${diag##*/}" > "$HIDDEN_AUTO_OFF"
    echo "$(date '+%F %T') 저사양 엔진의 안 보일 때 프레임 낮추기를 켠 채 굳어서 다음 실행부터 껐어요." >> "$STALL_LOG"
    echo "안 보일 때 프레임 낮추기(저사양 엔진): 켠 채 굳어서 자동으로 껐어요 (다음 실행부터)" >> "$diag"
    lite_off="${lite_off:+$lite_off, }안 보일 때 프레임 낮추기"
  fi
  # 저사양 엔진의 빠진 초기화 다시 하기(DXMT_INIT_GUARD)도 같아요. 다시 하는 횟수는 두 번까지이고 보낸 묶음을 기다리는
  # 것도 묶음 하나에 2초까지라 이것 때문에 굳을 길은 못 찾았지만, 원인이 다른 데 있어도 안전한 쪽으로 꺼요.
  if [ "$(engine_installed)" = lite ] && [ ! -f "$INIT_GUARD_AUTO_OFF" ] && [ ! -f "$SAFE_SESSION" ] && [ "${DXMT_INIT_GUARD:-}" != 0 ]; then
    echo "$(date '+%F %T') ${diag##*/}" > "$INIT_GUARD_AUTO_OFF"
    echo "$(date '+%F %T') 저사양 엔진의 빠진 초기화 다시 하기를 켠 채 굳어서 다음 실행부터 껐어요." >> "$STALL_LOG"
    echo "빠진 초기화 다시 하기(저사양 엔진): 켠 채 굳어서 자동으로 껐어요 (다음 실행부터)" >> "$diag"
    lite_off="${lite_off:+$lite_off, }빠진 초기화 다시 하기"
  fi
  if [ -n "$lite_off" ]; then off_note="${off_note} 저사양 엔진의 ${lite_off}도 다음부터 꺼 둘게요."; fi
  osascript -e "display notification \"⌃⌥⌘G를 누르면 게임만 끌 수 있어요. 맥을 다시 켤 필요 없어요.${off_note}\" with title \"아주르 프로밀리아가 멈춘 것 같아요\" sound name \"Funk\"" >/dev/null 2>&1
  return 0
}

game_watch_loop() {
  set +e +o pipefail
  local g last="" started=0 done_at="" now t req limit hide front focused=""
  local stalled=0 low=0 hung=0 stall_noted=0   # 게임이 굳었는지 (stall_tick)
  local plug_req="" plug_hidden="" shown=""   # 게임시작마다 내린 넥슨 플러그 창 (plug_hide_tick)
  local net_seen="" net_since=0 net_done="" net_host=""   # 넥슨 서버 응답이 없어 로딩에서 멈춤 (net_tick)
  local pl="$DRIVE_C/users/crossover/AppData/LocalLow/manjuu/AzurPromilia/Player.log"
  mkdir -p "$LOG_DIR"
  # 감시는 급하지 않아요. 3초마다 프로세스 목록을 훑는 일(코어의 2%쯤)을 효율 코어로 보내요.
  bg_self
  play_close   # 지난번 감시가 갑자기 끝나서 남은 판이 있으면 마지막으로 본 때로 닫아요
  sleep 4   # 넥슨 플러그 프로세스가 뜰 때까지
  local noted=""
  # 충돌 기록은 이번 감시 동안 덧붙는 것만 봐요. 5MB가 넘으면 새로 시작해요.
  if [ "$(crash_size)" -gt 5242880 ]; then mv -f "$CRASH_TXT" "$CRASH_TXT.old" 2>/dev/null; fi
  local crash_mark; crash_mark="$(crash_size)"
  local frames_mark=0   # 이번 판이 시작될 때 넥슨 플러그 기록의 크기 (프레임 기록은 여기서부터 골라요)
  while our_pgrep 'C:\\Nexon\\NexonPlug\\NexonPlug.exe' >/dev/null; do
    # 넥슨 플러그가 이 wineserver에서 돌았다고 적어 둬요 (plug_session_leftover가 봐요)
    if [ -z "$noted" ]; then wineserver_pid > "$PLUG_SERVER" 2>/dev/null || true; noted=1; fi
    g="$(our_pgrep 'C:\\Nexon\\AzurPromilia\\AzurPromilia.exe' | head -1)"
    now=$(date +%s)
    # 게임 바로 시작: 게임이 켜질 때까지 넥슨 플러그를 숨겨 둬요. 1분이 지나도 안 켜지면 다시 띄워요.
    if [ -f "$PLAY_REQUEST" ]; then
      req=0 limit=60 hide=1
      read -r req limit hide < "$PLAY_REQUEST" 2>/dev/null
      [[ "$req" =~ ^[0-9]+$ ]] || req=0; [[ "$limit" =~ ^[0-9]+$ ]] || limit=60
      if [ -n "$g" ]; then rm -f "$PLAY_REQUEST" "$LOGIN_NEEDED"; touch "$PLAY_OK"
      elif [ $((now - req)) -gt "$limit" ] && downloading_now; then
        # 게임을 받는 중이에요: 로그인 문제가 아니에요. 받는 상황을 볼 수 있게 넥슨 플러그를 다시 띄우고 기다림을 그만둬요.
        rm -f "$PLAY_REQUEST" "$LOGIN_NEEDED"
        [ "$hide" = 1 ] && plugmin_run /restore
      elif [ $((now - req)) -gt "$limit" ] && ! { [ $((now - req)) -le $((limit + 90)) ] && our_pgrep "$NGM_PATTERN" >/dev/null; }; then
        # 시간이 지났고 NGM도 게임을 켜고 있지 않아요: 로그인이나 점검 안내를 볼 수 있게 넥슨 플러그를 다시 띄우고,
        # 런처와 맥 알림으로 직접 로그인해 달라고 알려요. 다음에는 넥슨 플러그를 숨기지 않아요.
        # 다만 NGM이나 넥슨 플러그가 충돌해서 안 켜진 거면 로그인 문제가 아니에요: 진단을 남기고 런처가 보낼지 물어요.
        rm -f "$PLAY_REQUEST" "$PLAY_OK"
        [ "$hide" = 1 ] && plugmin_run /restore
        if play_failed_note "$req" "$now" "$crash_mark"; then
          osascript -e 'display notification "충돌한 곳을 기록해 뒀어요. 런처에서 진단을 보낼 수 있어요." with title "아주르 프로밀리아: 넥슨 프로그램이 충돌했어요"' >/dev/null 2>&1
        else
          echo "$now" > "$LOGIN_NEEDED"
          osascript -e 'display notification "넥슨 플러그 창에서 직접 로그인해 주세요. 로그인하면 게임이 켜져요." with title "아주르 프로밀리아: 로그인이 필요해요"' >/dev/null 2>&1
        fi
        crash_mark="$(crash_size)"
      elif [ "$hide" = 1 ] && [ -f "$PLUGMIN" ]; then
        [ "$req" = "$plug_req" ] || { plug_req="$req"; plug_hidden=""; }
        shown="$(plug_hide_tick "$plug_hidden")"
        case $? in
          0) plug_hidden="$plug_hidden $shown" ;;
          # 내렸던 창이 다시 보여요. NGM이 게임을 켜는 중이면 로그인 창이 아니니 내리고,
          # 아니면 로그인 창을 띄웠거나 사용자가 꺼낸 거라서 이번 게임시작에서는 더 숨기지 않아요.
          2) if our_pgrep "$NGM_PATTERN" >/dev/null; then plugmin_run; else play_request_nohide; fi ;;
        esac
      fi
    fi
    if [ -n "$g" ]; then
      play_seen "$now"
      [ -f "$LOGIN_NEEDED" ] && { rm -f "$LOGIN_NEEDED"; touch "$PLAY_OK"; }
      if [ "$g" != "$last" ] && { [ ! -d "$PLUG_SNAPSHOT" ] || [ $((now - $(stat -f %m "$PLUG_SNAPSHOT" 2>/dev/null || echo 0))) -gt 43200 ]; }; then
        plug_snapshot &   # 게임이 켜졌으니 지금 넥슨 플러그 파일은 잘 돌아가는 상태예요
      fi
      # 게임 파일 기준: 없거나 넥슨 패치로 목록 파일이 바뀌었으면 새로 적어요
      if [ "$g" != "$last" ] && { [ ! -f "$GAME_BASE" ] || [ "$(head -1 "$GAME_BASE")" != "# $(game_stamp)" ]; }; then
        game_baseline &
      fi
      if [ "$g" != "$last" ]; then last="$g"; started=$now; done_at=""; stalled=0; low=0; hung=0; stall_noted=0; focused=""; rm -f "$HANG_FLAG"; frames_mark="$(stat -f %z "$LOG_DIR/nexonplug.log" 2>/dev/null || echo 0)"; game_mode_force_begin; versions_note "게임 시작" & fi
      # 패드가 바로 먹게: 게임이 맥에서 앞에 있을 때만 Wine의 앞 창을 게임으로 (다른 앱으로 간 사용자는 건드리지 않아요)
      if [ -f "$PLUGMIN" ]; then
        for t in 20 40 70; do
          if [ $((now - started)) -ge $t ] && [[ "$focused" != *" $t"* ]]; then
            focused="$focused $t"
            # lsappinfo는 macOS 버전에 따라 "pid"=123 또는 pid = 123으로 써요
            front="$(lsappinfo info -only pid "$(lsappinfo front 2>/dev/null)" 2>/dev/null | grep -oE 'pid"? ?= ?[0-9]+' | grep -oE '[0-9]+$' | head -1)"
            [ "$front" = "$g" ] && plugmin_run /focusgame
          fi
        done
      fi
      if [ "$(setting minimize_plug)" = 1 ] && [ -f "$PLUGMIN" ]; then
        for t in 10 30 60; do
          if [ $((now - started)) -ge $t ] && [[ "$done_at" != *" $t"* ]]; then
            plugmin_run; done_at="$done_at $t"
          fi
        done
      fi
      # 넥슨 서버가 응답하지 않아 로딩에서 멈췄으면 남은 것까지 끄고 게임시작을 다시 해요. 새 감시가 이어받아요.
      if net_tick "$g" "$started" "$now" "$pl" && net_restart "$net_host" "$started" "$now"; then
        play_close "$now"
        rm -f "$GAME_WATCH_PID" "$HANG_FLAG"; fg_self
        AZUR_STOP_WHY=net cmd_stop >/dev/null 2>&1
        if [ -f "$SAFE_SESSION" ]; then cmd_play --safe >/dev/null 2>&1; else cmd_play >/dev/null 2>&1; fi
        exit 0
      fi
      if [ $((now - started)) -ge 90 ] && [ -f "$pl" ]; then stall_tick "$g" "$now" "$pl"; fi   # 로딩이 끝난 뒤부터
    elif [ -n "$last" ]; then
      if ended_frozen "$stalled" "$now"; then t=1; echo "$(date '+%F %T') 게임이 멈춘 채 꺼졌어요" >> "$STALL_LOG"; else t=0; fi
      game_ended_note "$started" "$now" "$hung" "$crash_mark"   # 이 판의 결과 (충돌이면 진단과 알림)
      frames_save "$started" "$frames_mark" "$last"   # 프레임 기록을 켰으면 이 판의 기록을 정리해요 ($last는 게임의 프로세스 번호)
      crash_mark="$(crash_size)"
      last=""; stalled=0; low=0; hung=0; stall_noted=0; rm -f "$HANG_FLAG"
      play_close "$now"
      game_mode_force_end
      if [ "$t" = 1 ]; then rm -f "$GAME_WATCH_PID"; fg_self; game_ended_cleanup 1; exit 0; fi
      case "$(setting after_game)" in
        restore) [ -f "$PLUGMIN" ] && plugmin_run /restore ;;
        quit) rm -f "$GAME_WATCH_PID"; fg_self; cmd_stop >/dev/null 2>&1; exit 0 ;;
      esac
    fi
    # 기록이 너무 커지지 않게 (1MB 넘으면 뒤쪽 절반만 남겨요)
    if [ -f "$STALL_LOG" ] && [ "$(stat -f %z "$STALL_LOG")" -gt 1048576 ]; then
      tail -c 524288 "$STALL_LOG" > "$STALL_LOG.tmp" && mv -f "$STALL_LOG.tmp" "$STALL_LOG"
    fi
    sleep 3
  done
  play_close   # 넥슨 플러그와 게임이 같이 꺼졌으면 마지막으로 본 때까지만 세요
  # 넥슨 플러그와 함께 꺼졌어요 (런처의 종료, 충돌, Wine이 통째로 꺼짐): 판의 결과를 적어요
  if [ -n "$last" ]; then
    game_ended_note "$started" "$(date +%s)" "$hung" "$crash_mark"
    frames_save "$started" "$frames_mark" "$last"
  elif [ -f "$PLAY_REQUEST" ] && ! stopped_by_launcher 0 "$(date +%s)" >/dev/null; then
    # 게임시작을 누르고 기다리는 중에 넥슨 플러그가 꺼졌어요
    req=""; read -r req _ < "$PLAY_REQUEST" 2>/dev/null
    [[ "$req" =~ ^[0-9]+$ ]] || req="$(date +%s)"
    rm -f "$PLAY_REQUEST"
    play_failed_note "$req" "$(date +%s)" "$crash_mark" "넥슨 플러그가 꺼짐" >/dev/null
  fi
  game_mode_force_end
  rm -f "$GAME_WATCH_PID" "$LOGIN_NEEDED" "$SAFE_SESSION"   # 넥슨 플러그가 꺼졌어요
}
# 런처의 "넥슨 플러그 보기": 최소화된 넥슨 플러그를 다시 띄워요 (앞으로 꺼내는 건 앱이 해요).
# 게임시작을 기다리는 중이면 이번에는 더 숨기지 않아요 (기다림과 "로그인이 필요해요" 안내는 그대로).
cmd_show_plug() { need_prefix; play_request_nohide; plugmin_run /restore || true; echo "넥슨 플러그를 띄웠어요."; }

# 게임 강제 종료 (런처의 ⌃⌥⌘G, "게임 끄기"): 멈춘 게임 때문에 맥을 다시 켜지 않게. 아직 진단이 없으면 먼저 남겨요.
# 런처는 연달아 눌러도 한 번만 부르지만, 터미널에서 부른 것이나 앱이 기다리다 그만둔 뒤 다시 누른 것은 겹칠 수 있어요
# (2026-12-04 17:09: 둘이 겹쳐서 게임을 두 번 sample로 붙잡았고 진단도 둘 남았어요). 진단하는 동안 이 셸의 번호를
# FORCE_QUIT_LOCK에 두고, 뒤에 온 강제 종료는 진단과 기록을 맡기고 바로 꺼요. 끄는 것은 절대 미루지 않아요.
FORCE_QUIT_LOCK="$APP_HOME/.force-quit"
force_quit_lock() { # 이 강제 종료가 진단을 맡으면 0, 다른 강제 종료가 아직 돌고 있으면 1
  local other=""
  ( set -o noclobber; echo "$$" > "$FORCE_QUIT_LOCK" ) 2>/dev/null && return 0
  read -r other < "$FORCE_QUIT_LOCK" 2>/dev/null || true
  # 10분이 지났으면 끝나지 못하고 남은 표시예요 (그사이 같은 번호를 다른 프로그램이 받았을 수도 있어서)
  if [[ "$other" =~ ^[0-9]+$ ]] && [ "$other" != "$$" ] && kill -0 "$other" 2>/dev/null \
    && [ $(( $(date +%s) - $(stat -f %m "$FORCE_QUIT_LOCK" 2>/dev/null || echo 0) )) -lt 600 ]; then
    return 1
  fi
  echo "$$" > "$FORCE_QUIT_LOCK"
  return 0
}
cmd_force_quit() {
  local g diag="" quiet
  g="$(our_pgrep 'C:\\Nexon\\AzurPromilia\\AzurPromilia.exe' | head -1)" || true
  if [ -n "$g" ] && ! force_quit_lock; then
    AZUR_STOP_WHY=force cmd_stop >/dev/null 2>&1
    echo "게임을 껐어요. 진단은 먼저 시작한 강제 종료가 남겨요."
    return 0
  fi
  if [ -n "$g" ]; then
    date +%s > "$FRAMES_CUT" 2>/dev/null || true   # 프레임 기록은 여기까지만 봐요 (진단의 sample이 게임을 붙잡아요)
    # 게임이 마지막으로 기록을 쓴 지 얼마나 됐는지 (굳어서 끈 건지, 잘 돌던 게임을 끈 건지 가를 때 봐요)
    quiet=$(( $(date +%s) - $(stat -f %m "$PLAYER_LOG" 2>/dev/null || date +%s) ))
    if [ -f "$HANG_FLAG" ]; then diag="$(cut -d' ' -f2- "$HANG_FLAG")"
    else diag="$(hang_diagnose "$g" "강제 종료 직전")"; fi
    echo "$(date '+%F %T') 강제 종료 (게임이 마지막으로 기록한 지 ${quiet}초). 진단: ${diag##*/}" >> "$STALL_LOG"
  fi
  if [ -n "$g" ]; then   # 실행 기록에 적어요 (게임 감시는 강제 종료한 판을 따로 적지 않아요)
    local s; s="$(head -1 "$PLAY_OPEN" 2>/dev/null)" || true
    [[ "$s" =~ ^[0-9]+$ ]] || s="$(date +%s)"
    launch_note forcequit $(( $(date +%s) - s )) "$([ -f "$HANG_FLAG" ] && echo 굳어서)$([ -f "$SAFE_SESSION" ] && echo " $(safe_mark)")"
  fi
  rm -f "$HANG_FLAG"
  AZUR_STOP_WHY=force cmd_stop >/dev/null 2>&1
  [ -n "$g" ] && rm -f "$FORCE_QUIT_LOCK"
  if [ -n "$g" ]; then echo "게임을 껐어요. 진단: ${diag##*/}"; else echo "켜진 게임이 없어서 Wine만 정리했어요."; fi
}
cmd_minimize_plug() { need_prefix; [ -f "$PLUGMIN" ] || die "plugmin.exe가 없어요 (mingw-w64로 빌드한 앱에 들어 있어요)."; w "$PLUGMIN" >/dev/null 2>&1 && echo "넥슨 플러그를 최소화했어요." || echo "최소화할 넥슨 플러그 창이 없어요."; }

on_battery() { pmset -g batt 2>/dev/null | head -1 | grep -q 'Battery Power'; }

# 주 화면의 주사율(Hz). 런처 앱이 AZUR_DISPLAY_HZ로 알려 주고, 터미널에서 돌 때는 직접 물어봐요. 모르면 0
# (MacBook Air와 대부분의 외장 모니터는 60, ProMotion 화면은 120이에요.)
display_hz() {
  local hz
  if [ -n "${AZUR_DISPLAY_HZ+x}" ]; then hz="$AZUR_DISPLAY_HZ"
  else
    hz="$(python3 -I -c '
import ctypes, ctypes.util
cg = ctypes.CDLL(ctypes.util.find_library("CoreGraphics"))
cg.CGMainDisplayID.restype = ctypes.c_uint32
cg.CGDisplayCopyDisplayMode.restype = ctypes.c_void_p
cg.CGDisplayCopyDisplayMode.argtypes = [ctypes.c_uint32]
cg.CGDisplayModeGetRefreshRate.restype = ctypes.c_double
cg.CGDisplayModeGetRefreshRate.argtypes = [ctypes.c_void_p]
mode = cg.CGDisplayCopyDisplayMode(cg.CGMainDisplayID())
print(int(round(cg.CGDisplayModeGetRefreshRate(mode))) if mode else 0)' 2>/dev/null || true)"
  fi
  if [[ "$hz" =~ ^[0-9]{2,3}$ ]] && [ "$hz" -ge 30 ] && [ "$hz" -le 480 ]; then echo "$hz"; else echo 0; fi
}
# 주 화면(메뉴 막대가 있는 화면)의 배율: Retina는 2, 일반 외장 모니터는 1. 런처 앱이 AZUR_DISPLAY_SCALE로 알려 주고,
# 터미널에서 돌 때는 직접 물어봐요 (화면 모드의 픽셀 너비 / 포인트 너비). 모르면 0
display_scale() {
  local s
  if [ -n "${AZUR_DISPLAY_SCALE+x}" ]; then s="$AZUR_DISPLAY_SCALE"
  else
    s="$(python3 -I -c '
import ctypes, ctypes.util
cg = ctypes.CDLL(ctypes.util.find_library("CoreGraphics"))
cg.CGMainDisplayID.restype = ctypes.c_uint32
cg.CGDisplayCopyDisplayMode.restype = ctypes.c_void_p
cg.CGDisplayCopyDisplayMode.argtypes = [ctypes.c_uint32]
for f in ("CGDisplayModeGetPixelWidth", "CGDisplayModeGetWidth"):
    getattr(cg, f).restype = ctypes.c_size_t
    getattr(cg, f).argtypes = [ctypes.c_void_p]
mode = cg.CGDisplayCopyDisplayMode(cg.CGMainDisplayID())
w = cg.CGDisplayModeGetWidth(mode) if mode else 0
print(int(round(cg.CGDisplayModeGetPixelWidth(mode) / w)) if w else 0)' 2>/dev/null || true)"
  fi
  if [[ "$s" =~ ^[1-4]$ ]]; then echo "$s"; else echo 0; fi
}
# 실제로 쓸 업스케일 배수 (안 쓰면 0). 업스케일은 게임 안 해상도가 아니라 게임 창 크기(포인트)에 배수를 곱해서 내보내요.
# 배율이 1배인 화면(일반 외장 모니터)은 창 크기가 곧 화면 픽셀이라, 켜면 화면보다 크게 그렸다가 다시 줄이기만 해요.
# 2026-12-04 베타 제보: Mac mini M4 + 4K 모니터(1배)에서 2배를 켜니 3840×2160을 7680×4320으로 키워서 프레임당 GPU 36ms,
# 36 FPS였어요. 1배 가상 모니터(1920×1080)에서도 2배가 3840×2160으로 나가는 걸 재현했어요.
# 그래서 주 화면이 1배면 설정이 켜져 있어도 쓰지 않아요. 배율을 모르면(0) 설정대로 해요.
upscale_factor() {
  [ "${AZUR_SAFE:-}" = 1 ] && { echo 0; return 0; }   # 안전하게 켜기 (play --safe)
  local u; u="$(setting upscale)"
  case "$u" in 1.5|2) ;; *) echo 0; return 0 ;; esac
  [ "$(display_scale)" = 1 ] && u=0
  echo "$u"
}
# fit_fps <목표 FPS> <화면 주사율>  목표를 넘지 않으면서 화면 갱신을 고르게 나누는 FPS.
# 60Hz 화면에서 40 FPS로 묶으면 한 프레임이 16ms, 33ms로 번갈아 보여서 끊겨 보여요. 그래서 60Hz에서는 30, 120Hz에서는 40을 써요.
# 주사율을 모르면 목표 그대로예요.
fit_fps() {
  local want="$1" hz="$2" n
  if ! [[ "$hz" =~ ^[0-9]+$ ]] || [ "$hz" -lt "$want" ]; then echo "$want"; return 0; fi
  n=$(( (hz + want - 1) / want ))   # 한 프레임을 화면 갱신 몇 번 동안 보여 줄지
  n=$(( hz / n ))
  if [ "$n" -lt 30 ]; then n=30; fi
  echo "$n"
}

wine_launch() { # <기록 파일> <Windows 프로그램> [인자...]  넥슨 플러그와 같은 환경으로 뒤에서 실행해요
  local log="$1"; shift
  local hud=0 dxmt_config="" safe="" frames=""
  [ "$(setting metal_hud)" = 1 ] && hud=1
  # 프레임 기록 (frames on): HUD가 보여야 기록이 남아서 함께 켜요. 기록은 이 Wine의 stderr($log)로 가요.
  if [ "$(setting frame_log)" = 1 ]; then hud=1; frames=1; fi
  # 안전하게 켜기 (play --safe): 실험 설정(AVX2, 세마포어 재사용, 코어 수 제한, HDR, 업스케일)을 이번만 빼요.
  # 엔진은 넥슨 플러그를 켜기 전에 기본 엔진으로 바꿔 뒀어요 (engine_wanted). 저장된 설정은 그대로예요. 게임이 연달아 꺼질 때 원인이 설정인지 넥슨 업데이트인지 가르려고 써요.
  [ "${AZUR_SAFE:-}" = 1 ] && safe=1
  if [ "$(setting custom_fps)" = 1 ]; then
    dxmt_config="d3d11.preferredMaxFrameRate=$(setting fps);"
  elif [ "$(setting battery_fps)" = 1 ] && on_battery; then
    # 배터리로 돌 때는 60 FPS로 묶어서 발열과 배터리 소모를 줄여요. 넥슨 플러그를 켤 때의 전원 상태로 정해져요.
    dxmt_config="d3d11.preferredMaxFrameRate=60;"
  elif [ "$(engine_installed)" = lite ]; then
    # 저사양 엔진: 화면이 보여 줄 수 있는 것보다 많이 그리지 않아요 (MacBook Air는 60Hz라 60이 끝이에요).
    # 가벼운 장면에서 남는 프레임을 그리느라 CPU와 GPU를 쓰지 않으니, 팬이 없는 맥이 덜 뜨거워져요.
    local hz; hz="$(display_hz)"
    if [ "$hz" -gt 0 ]; then dxmt_config="d3d11.preferredMaxFrameRate=$hz;"; fi
  fi
  # 업스케일 (DXMT의 MetalFX Spatial): 게임이 그린 화면(예: 1512×982)을 그 배수(2면 3024×1964)로 키워서 내보내요.
  # 게임이 그리는 픽셀 수는 그대로고, macOS가 흐리게 늘리던 것을 MetalFX가 또렷하게 키워요. 키우는 데 GPU를 더 써요:
  # M5 Pro에서 빈 시험 창(1280×720)으로 재니 프레임당 GPU 시간이 끔 0.2ms, 1.5배 1.3ms, 2배 3.4ms였어요 (2026-12-03,
  # 런타임 p9의 DXMT 0.80, 자동 HDR·주사율 상한과 함께 켜도 돌아요). 실제 게임과 GPU가 약한 맥에서는 아직 못 쟀어요.
  # DXMT는 환경 변수 DXMT_METALFX_SPATIAL_SWAPCHAIN=1 이 있어야 이 값을 읽어요. Retina 모드는 apply_settings가 꺼요.
  # 주 화면이 1배면 쓰지 않아요 (upscale_factor).
  local upscale="" factor; factor="$(upscale_factor)"
  case "$factor" in 1.5|2) upscale=1; dxmt_config="${dxmt_config}d3d11.metalSpatialUpscaleFactor=$factor;" ;; esac
  # 런타임 p4부터 Windows 프로그램을 각자 작은 앱 번들(게임 분류)로 실행해서 macOS 게임 모드를 받을 수 있어요.
  # 설정에서 끄면 예전처럼 실행해요.
  # 2026-12-04 시험 창으로 확인 (M5 Pro, macOS 27.0, gamepolicyctl 정책 auto): 전체 화면이고 맨 앞 창일 때만 켜져요.
  # 창 모드, 다른 앱이 앞 창일 때(HUD에 Composited), 앱 번들을 끈 경우에는 꺼져요. 보조 모니터가 있거나 업스케일로
  # 화면보다 크게 그리는 것은 상관없어요. (개발용 맥은 정책이 "항상 켜짐"이면 HUD가 늘 On으로 나오니 주의.)
  local no_bundle=""
  [ "$(setting game_mode)" = 1 ] || no_bundle=1
  # Rosetta가 CPU에 AVX/AVX2/FMA가 있다고 알려요. 게임의 Unity Burst 코드가 SSE2 대신 AVX2 버전으로 돌아서,
  # M5 Pro 필드에서 가만히 섰을 때 FPS 중간값이 64에서 67로 올랐어요. 인텔 맥에서는 아무 영향이 없어요.
  local avx=""
  [ "$(setting avx2)" = 1 ] && [ -z "$safe" ] && avx=1
  # 세마포어 재사용 (런타임 p9의 Wine 9번 패치): 게임 메인 스레드가 쓰지 않고 닫는 세마포어를 Wine이 다시 써서
  # 필드 FPS가 61에서 74로 올라요. 2026-11-29에 켠 채 한 번 굳은 일이 있어서 0.4.9~0.5.1은 기본으로 껐는데,
  # 0.5.2부터 다시 기본으로 켜고, 켠 채 게임이 굳으면 감시가 다음 실행부터 자동으로 꺼요(SEM_AUTO_OFF).
  # WINE_AZUR_SEMAPHORE_REUSE를 직접 주면 그 값이 이겨요.
  local semreuse=0
  [ "$(setting sem_reuse)" = 1 ] && [ -z "$safe" ] && semreuse=1
  # 메모리 장부 빠르게 (런타임 p13의 Wine 14번 패치): 게임 메인 스레드는 16~32MB를 1초에 1,150번쯤 잡았다 놓는데,
  # Wine은 그때마다 4KB에 1바이트인 장부를 한 칸씩 훑었어요. 한꺼번에 처리해서 시험 프로그램의 한 쌍이 41µs에서
  # 27µs가 됐어요. 실제 게임(M5 Pro 필드, 2026-12-05)에서는 commit이 9.6µs에서 4.3µs가 됐지만 프레임당 0.05ms라
  # FPS 차이는 없었어요. 그래서 실험 설정이고 기본은 꺼져 있어요. 켠 채 굳거나 충돌하면 감시가 다음 실행부터
  # 꺼요(VPROT_AUTO_OFF). WINE_AZUR_VPROT_FAST를 직접 주면 그 값이 이겨요.
  # p12까지의 런타임은 이 값을 읽지 않아요 (p12는 늘 켜짐, 그 전은 원래 Wine). p13부터는 1일 때만 켜요.
  local vprotfast=0
  [ "$(setting vprot_fast)" = 1 ] && [ -z "$safe" ] && vprotfast=1
  # 업로드 나눠 보내기 (DXMT 10번 패치, 저사양 엔진의 기본값 파일이 16MB로 켜요): 로딩 때 텍스처 업로드용 메모리가
  # 한꺼번에 불어나지 않게 해요. 켠 채 굳은 적이 있거나(STAGING_AUTO_OFF) 안전하게 켤 때는 0을 넘겨 꺼요.
  # DXMT_STAGING_CAP_MB를 직접 주면 그 값이 이겨요. 다른 엔진에서는 이 값이 없어서 원래대로 돌아요.
  local stagecap=""
  { [ -f "$STAGING_AUTO_OFF" ] || [ -n "$safe" ]; } && stagecap=0
  # 안 보일 때 프레임 낮추기 (DXMT 11번 패치, 저사양 엔진의 기본값 파일이 15로 켜요): 게임 창이 하나도 안 보이면
  # (최소화, 다른 창에 다 가려짐) 1초 뒤부터 30 FPS, 1분 뒤부터 15 FPS로 낮춰요. macOS는 안 보이는 창을 늦추지 않고
  # 프레임 상한도 그때는 안 들어요: 시험 창(M5 Pro, 60Hz, 상한 60, 프레임당 일 3ms)이 보일 때 60 FPS·코어의 26%,
  # 안 보이면 80초 내내 120 FPS·45%였고, 이 스위치를 켜면 30 FPS·15%, 1분 뒤부터 15 FPS·8%였어요. 안 보이는 앱의
  # 보통 타이머는 macOS가 30초쯤 뒤부터 늦춰서(최대 75ms) 패치는 안 늦는 타이머로 기다려요. 첫 1분을 덜 낮추는 건 가려 둔 채
  # 기다리는 로딩 때문이에요: 실제 게임 시작 기록(2026-12-05)의 프레임을 15 FPS에 맞춰 늘리면 필드 로딩 26초가
  # 많아야 44초, 30 FPS면 많아야 32초예요. 켠 채 굳은 적이 있거나(HIDDEN_AUTO_OFF) 안전하게 켤 때는 0을 넘겨 꺼요.
  # DXMT_HIDDEN_FPS를 직접 주면 그 값이 이겨요. 다른 엔진에서는 이 값이 없어서 원래대로 돌아요.
  # DXMT_HIDDEN_BEAT는 낮춘 동안 DXMT가 1초마다 건드릴 파일이에요 (stall_tick이 굳은 게임과 구별해요).
  local hiddenfps=""
  { [ -f "$HIDDEN_AUTO_OFF" ] || [ -n "$safe" ]; } && hiddenfps=0
  # 빠진 초기화 다시 하기 (DXMT 12번 패치, 저사양 엔진의 기본값 파일이 1로 켜요): DXMT는 텍스처나 버퍼를 초기화할
  # 자리를 못 잡으면 밀린 일을 GPU로 보낸 뒤 그 초기화를 건너뛰어요. 켜면 건너뛰지 않고 다시 하고, GPU에서 실패한
  # 업로드를 d3d11 기록에 남겨요. 켠 채 굳은 적이 있거나(INIT_GUARD_AUTO_OFF) 안전하게 켤 때는 0을 넘겨 꺼요.
  # DXMT_INIT_GUARD를 직접 주면 그 값이 이겨요. 다른 엔진에서는 이 값이 없어서 원래대로 돌아요.
  local initguard=""
  { [ -f "$INIT_GUARD_AUTO_OFF" ] || [ -n "$safe" ]; } && initguard=0
  # 시험 엔진의 실험(꾸러미의 share/wine/azur-engine.env, p13은 WINE_AZUR_QPC_USER=1): 안전하게 켤 때와, 켠 채 굳거나
  # 충돌해서 감시가 끈 뒤(TEST_AUTO_OFF)에는 그 파일을 읽지 않게 해요. AZUR_NO_ENGINE_DEFAULTS를 직접 주면 그 값이 이겨요.
  local nodefaults="${AZUR_NO_ENGINE_DEFAULTS:-}"
  if [ -z "$nodefaults" ] && [ "$(engine_installed)" = test ] && { [ -n "$safe" ] || [ -f "$TEST_AUTO_OFF" ]; }; then
    nodefaults=1
  fi
  # 게임에 알릴 CPU 코어 수 (CrossOver 소스의 WINENCPU: 실제보다 적게만 알릴 수 있어요). Unity와 PhysX는
  # 코어 수만큼 작업 스레드를 만드는데(M5 Pro에서 15개), 고성능 코어가 적은 맥에서는 스레드가 저효율 코어로
  # 밀려 메인 스레드가 기다릴 수 있어요. 0이면 건드리지 않아요. WINENCPU를 직접 주면 그 값이 이겨요.
  # 주의 (2026-12-04 확인): WINENCPU는 코어 수(NumberOfProcessors, 친화도 마스크, 코어 정보 표)만 줄이고,
  # "지금 도는 CPU 번호"(NtGetCurrentProcessorNumber, macOS에서는 pthread_cpu_number_np)는 실제 번호를 그대로 돌려줘요.
  # M5 Pro(15코어)에서 4로 줄이면 CPU 4개라고 알리면서 번호는 0~14가 나와요 (표본의 74%가 범위 밖).
  # 게임 엔진(UnityPlayer.dll)이 GetCurrentProcessorNumber를 쓰고, Mac mini M4에서 4개로 줄이면 높은 확률로 꺼진다는
  # 제보가 있어요. 런타임(ntdll)에서 번호도 맞춰 줄이기 전까지는 실험 기능이에요.
  local ncpu="${WINENCPU:-}"
  [ -z "$ncpu" ] && [ -z "$safe" ] && [ "$(setting cpu_limit)" -ge 2 ] && ncpu="$(setting cpu_limit)"
  # HDR (런타임 p8의 DXMT): 게임은 SDR로 그리고, DXMT가 맥의 HDR(EDR) 화면에 맞게 넓혀요.
  # 단계(hdr_peak 2/4/8)마다 밝은 부분의 최대 배수, 색 넓히기, 밝은 화면에서 흰색을 낮추는 한도가 함께 바뀌어요.
  local hdr="" hdr_peak="" hdr_sat="" hdr_pmin=""
  if [ "$(setting hdr)" = 1 ] && [ -z "$safe" ]; then
    hdr=1
    case "$(setting hdr_peak)" in
      2) hdr_peak=2; hdr_sat=1.05; hdr_pmin=0.9 ;;   # 은은하게
      8) hdr_peak=6; hdr_sat=1.2;  hdr_pmin=0.75 ;;  # 강하게
      *) hdr_peak=3; hdr_sat=1.1;  hdr_pmin=0.85 ;;  # 보통
    esac
  fi
  # HTTP 프록시: 넥슨 플러그 -> NGM -> 게임으로 이어지는 Wine 환경에만 넣어요. 런처 앱(소식, 업데이트, 런타임 받기)은
  # 이 환경을 쓰지 않아서 프록시를 거치지 않아요. 게임(Unity의 curl)과 Wine의 winhttp/wininet이 http_proxy를 읽어요.
  # 넥슨 플러그와 NGM도 같은 환경을 받아서 일부 통신은 함께 거칠 수 있어요. 실험 설정이 아니라 안전하게 켤 때도 넣어요.
  local proxy=""
  [ "$(setting http_proxy)" = 1 ] && proxy="$(setting http_proxy_host)"
  # 프레임 기록 요약에 적을 이번 실행의 성능 관련 값
  if [ -n "$frames" ]; then
    {
      echo "engine=$(engine_installed)"
      echo "cap=$(printf '%s' "$dxmt_config" | sed -nE 's/.*preferredMaxFrameRate=([0-9]+).*/\1/p')"
      echo "hz=$(display_hz)"
      echo "upscale=${upscale:+$factor}"
      echo "hdr=${hdr:+$hdr_peak}"
      echo "retina=$([ -n "$upscale" ] && echo 0 || setting retina)"
      echo "cpu=${ncpu:-0}"
      echo "sem=${WINE_AZUR_SEMAPHORE_REUSE:-$semreuse}"
      echo "test_off=${nodefaults:-0}"
      echo "avx2=${avx:-0}"
      echo "game_mode=$([ -z "$no_bundle" ] && echo 1 || echo 0)"
      echo "power=$(on_battery && echo battery || echo ac)"
      echo "safe=${safe:-0}"
    } > "$PLUG_ENV" 2>/dev/null || true
  else
    rm -f "$PLUG_ENV"
  fi
  # 넥슨 플러그 -> NGM -> 게임 순서로 켜지면서 이 환경 변수가 게임까지 이어져요.
  # shellcheck disable=SC2086
  hid_hz_once
  nohup env WINEPREFIX="$PREFIX" WINEDEBUG="${WINEDEBUG:--all}" WINEMSYNC=1 WINEESYNC=1 DXMT_LOG_PATH="$LOG_DIR" \
    DYLD_FALLBACK_LIBRARY_PATH="$WINE_DIR/lib:$WINE_DIR/lib/external:/usr/lib" DYLD_FALLBACK_FRAMEWORK_PATH="$WINE_DIR/lib/external" MTL_HUD_ENABLED="$hud" DXMT_CONFIG="$dxmt_config" DXMT_LOG_LEVEL="${DXMT_LOG_LEVEL:-error}" \
    ${no_bundle:+AZUR_NO_APP_BUNDLE=1} ${avx:+ROSETTA_ADVERTISE_AVX=1} ${ncpu:+WINENCPU=$ncpu} \
    ${upscale:+DXMT_METALFX_SPATIAL_SWAPCHAIN=1} ${frames:+MTL_HUD_LOG_ENABLED=1 DXMT_PACING_LOG=1} \
    WINE_AZUR_SEMAPHORE_REUSE="${WINE_AZUR_SEMAPHORE_REUSE:-$semreuse}" WINE_AZUR_VPROT_FAST="${WINE_AZUR_VPROT_FAST:-$vprotfast}" \
    ${stagecap:+DXMT_STAGING_CAP_MB=${DXMT_STAGING_CAP_MB:-$stagecap}} ${nodefaults:+AZUR_NO_ENGINE_DEFAULTS=$nodefaults} \
    ${hiddenfps:+DXMT_HIDDEN_FPS=${DXMT_HIDDEN_FPS:-$hiddenfps}} DXMT_HIDDEN_BEAT="$HIDDEN_BEAT" \
    ${initguard:+DXMT_INIT_GUARD=${DXMT_INIT_GUARD:-$initguard}} \
    ${hdr:+DXMT_AUTO_HDR=1 DXMT_AUTO_HDR_PEAK=$hdr_peak DXMT_AUTO_HDR_SATURATION=$hdr_sat DXMT_AUTO_HDR_PAPER_MIN=$hdr_pmin} \
    ${proxy:+http_proxy=http://$proxy https_proxy=http://$proxy HTTP_PROXY=http://$proxy HTTPS_PROXY=http://$proxy no_proxy=localhost,127.0.0.1 NO_PROXY=localhost,127.0.0.1} \
    "$WINE_DIR/bin/wine" "$@" >"$log" 2>&1 &
}

# 브라우저 로그인을 마친 Safari가 넘긴 링크를 Windows에서처럼 전해요.
# - ngm://       한국 넥슨 플러그의 브라우저 로그인. NGM.exe가 받아서 켜져 있는 넥슨 플러그에 넘겨요.
# - nexonplug:// 일본 쪽 로그인. NexonPlug.exe를 한 번 더 실행하면 켜져 있는 넥슨 플러그가 받아 가요.
# 링크에 로그인 토큰이 들어 있어서 화면에도 기록에도 남기지 않아요.
cmd_open_url() { # <ngm://... | nexonplug://...>
  local url="${1:-}"
  local ok='^([Nn][Gg][Mm]|[Nn][Ee][Xx][Oo][Nn][Pp][Ll][Uu][Gg]):[]A-Za-z0-9._~:/?#@!$&()*+,;=%[-]*$'
  # Windows 명령줄로 넘어가니 공백, 따옴표, 줄바꿈이 든 링크는 넘기지 않아요.
  [[ ${#url} -le 16384 && $url =~ $ok ]] || die "넥슨 링크가 아니거나 모양이 이상해서 넘기지 않았어요."
  need_prefix
  # 브라우저로 로그인하는 중이에요: 게임시작을 기다리며 넥슨 플러그를 숨겨 뒀으면 더 숨기지 않고, 결과를 넘긴 뒤 다시 띄워요.
  local waiting=""
  [ -f "$PLAY_REQUEST" ] && waiting=1
  play_request_nohide
  local to_ngm=""
  case "$url" in [Nn][Gg][Mm]:*) to_ngm=1 ;; esac
  # 로그인 결과는 켜져 있는 넥슨 플러그가 받아야 해요. 꺼져 있으면 먼저 켜요.
  if ! { [ "$(cmd_running)" = yes ] && running_in_prefix 'NexonPlug'; }; then
    plug_prepare
    if [ -z "$to_ngm" ]; then
      plug_launch "$LOG_DIR/nexonplug.log" "$url"
      echo "넥슨 플러그를 켜면서 로그인 결과를 넘겼어요."
      return
    fi
    plug_launch "$LOG_DIR/nexonplug.log"
  fi
  if [ -n "$to_ngm" ]; then
    [ -f "$DRIVE_C/ProgramData/Nexon/NGM/NGM.exe" ] || die "NGM이 없어요. 먼저 ./azurctl.sh install-ngm"
    wine_launch /dev/null "$NGM_EXE" "$url"
  else
    plug_launch /dev/null "$url"
    if [ -n "$waiting" ]; then plugmin_run /restore || true; fi
  fi
  echo "넥슨 플러그에 로그인 결과를 넘겼어요."
}

cmd_live() { # 앱과 메뉴 막대가 쓰는 한 줄 상태
  local plug=no game=no gcpu=0 gmem=0 g stage=none age=0 req=0
  our_pgrep 'C:\\Nexon\\NexonPlug\\NexonPlug.exe' >/dev/null && plug=yes
  g="$(our_pgrep 'C:\\Nexon\\AzurPromilia\\AzurPromilia.exe' | head -1)" || true
  if [ -n "$g" ]; then game=yes; gcpu="$(ps -o %cpu= -p "$g" 2>/dev/null | tr -d ' ' | cut -d. -f1)"
    gmem="$(ps -o rss= -p "$g" 2>/dev/null | awk '{printf "%d", $1/1024}')"   # 게임이 쓰는 메모리 (MB)
  elif [ -f "$PLAY_REQUEST" ]; then
    # 게임시작을 누른 뒤 게임이 켜지기 전: 넥슨 플러그가 로그인하는 중(login)이거나 NGM이 게임을 켜는 중(ngm).
    # 기다릴 시간이 지났는데 NGM도 안 떠 있으면 needlogin이에요 (감시가 멈췄어도 여기서 알아요).
    local lim=150
    read -r req lim _ < "$PLAY_REQUEST" 2>/dev/null || true
    [[ "$req" =~ ^[0-9]+$ ]] && age=$(( $(date +%s) - req ))
    [[ "$lim" =~ ^[0-9]+$ ]] || lim=150
    if our_pgrep "$NGM_PATTERN" >/dev/null && [ "$age" -le $((lim + 90)) ]; then stage=ngm
    elif downloading_now; then stage=none   # 게임을 받는 중 (런처는 다운로드 띠를 보여줘요)
    elif [ "$age" -gt "$lim" ]; then stage=needlogin
    else stage=login; fi
  elif [ -f "$LOGIN_NEEDED" ] && [ "$plug" = yes ] && ! downloading_now; then
    stage=needlogin
    read -r req < "$LOGIN_NEEDED" 2>/dev/null || true
    [[ "$req" =~ ^[0-9]+$ ]] && age=$(( $(date +%s) - req ))
  fi
  local hang=no first=no shaders=no semoff=no testoff=no
  [ -f "$SEM_AUTO_OFF" ] && [ "$(setting sem_reuse)" = 0 ] && semoff=yes
  [ -f "$TEST_AUTO_OFF" ] && [ "$(engine_installed)" = test ] && testoff=yes
  local vprotoff=no
  [ -f "$VPROT_AUTO_OFF" ] && [ "$(setting vprot_fast)" = 0 ] && vprotoff=yes
  [ -n "$g" ] && [ -f "$HANG_FLAG" ] && [ "$(cut -d' ' -f1 "$HANG_FLAG" 2>/dev/null)" = "$g" ] && hang=yes
  # first: 이 맥에서 게임이 아직 한 번도 안 켜졌어요 (넥슨 플러그, NGM, 게임 모두 처음이라 파일을 받느라 느려요)
  [ -f "$DRIVE_C/users/crossover/AppData/LocalLow/manjuu/AzurPromilia/Player-prev.log" ] || first=yes
  # shaders: 게임 중 Metal 셰이더 컴파일러가 바빠요 (처음 가는 곳에서 그래픽을 만드는 중이라 끊길 수 있어요)
  if [ -n "$g" ] && [ "$(ps -axo %cpu=,comm= | awk '/MTLCompilerService/ { s += $1 } END { printf "%d", s }')" -ge 40 ]; then shaders=yes; fi
  # crash: 보낼지 물어볼 충돌 진단 파일, trouble: 최근 두 판이 연달아 꺼짐 (launch_trouble), safe: 안전하게 켠 넥슨 플러그,
  # safe_engine: 그때 깔려 있던 엔진 (기본 엔진의 파일이 없으면 설정의 엔진 그대로예요)
  local crash=none crash_exe=none trouble=none twhat=none risky=none tat=0 safe=no safe_engine=none
  if [ -f "$CRASH_FLAG" ]; then
    read -r _ crash crash_exe < "$CRASH_FLAG" 2>/dev/null || true
    crash_exe="${crash_exe// /_}"
    if [ -z "$crash" ] || [ ! -f "$LOG_DIR/$crash" ]; then crash=none; crash_exe=none; fi
  fi
  read -r trouble twhat risky tat <<<"$(launch_trouble 2>/dev/null)" || true
  if [ -f "$SAFE_SESSION" ] && [ "$plug" = yes ]; then safe=yes; read -r _ safe_engine < "$SAFE_SESSION" 2>/dev/null || true; fi
  echo "running=$(cmd_running) plug=$plug game=$game game_cpu=${gcpu:-0} game_mem=${gmem:-0} battery=$(on_battery && echo yes || echo no) stage=$stage play_age=$age hang=$hang first=$first shaders=$shaders semoff=$semoff vprotoff=$vprotoff crash=${crash:-none} crash_exe=${crash_exe:-none} trouble=${trouble:-none} trouble_what=${twhat:-none} risky=${risky:-none} trouble_at=${tat:-0} safe=$safe safe_engine=${safe_engine:-none} testoff=$testoff"
}

cmd_running() { # 이 런처의 wineserver가 떠 있으면 yes, 서버 없이 Wine 프로세스만 남았으면 stale, 아니면 no
  if ps -axo command= | grep -F "$WINE_DIR/" | grep -q 'wineserver'; then echo yes
  elif [ -n "$(our_wine_pids)" ]; then echo stale
  else echo no; fi
}

cmd_game_direct() { # 런처 없이 게임 실행 파일만 켜 보는 테스트 (로그인은 안 돼요)
  need_prefix
  mkdir -p "$LOG_DIR"
  w 'C:\Nexon\AzurPromilia\AzurPromilia.exe' >"$LOG_DIR/game-direct.log" 2>&1 || true
}

# 이 런처의 Wine으로 돈 프로세스 번호. 실제 실행 파일 경로로 골라요: 런처의 wine 폴더 안이거나,
# 런타임 p4부터 쓰는 임시 앱 번들(winetemp-<이 런처 로더의 inode>-...)이면 우리 것이에요.
# CrossOver 같은 다른 Wine은 경로가 달라서 건드리지 않아요. (Wine 프로세스는 ps에 환경 변수가 안 보여요.)
our_wine_pids() { # [pid...]  번호를 주면 그중에서만 골라요
  local ino; ino="$(stat -f %i "$WINE_DIR/lib/wine/x86_64-unix/wine" 2>/dev/null || echo none)"
  python3 -I -c '
import ctypes, subprocess, sys
lib = ctypes.CDLL("/usr/lib/libproc.dylib")
buf = ctypes.create_string_buffer(4096)
wine_dir, tag = sys.argv[1] + "/", "/winetemp-%s-" % sys.argv[2]
pids = sys.argv[3:] or subprocess.run(["ps", "-axo", "pid="], capture_output=True, text=True).stdout.split()
for s in pids:
    if s.isdigit() and lib.proc_pidpath(int(s), buf, 4096) > 0:
        path = buf.value.decode("utf-8", "replace")
        if path.startswith(wine_dir) or tag in path:
            print(s)
' "$WINE_DIR" "$ino" "$@" 2>/dev/null || true
}
# pgrep -f 와 같지만 이 런처의 Wine으로 돈 프로세스만 찾아요. 다른 Wine(CrossOver, 시험용 Wine)에서
# 같은 게임이나 넥슨 플러그가 떠 있어도 우리 것으로 착각하지 않아요. 못 찾으면 실패(1)로 끝나요.
our_pgrep() { # <패턴>
  local found ours
  found="$(pgrep -f "$1" 2>/dev/null | tr '\n' ' ')" || true
  [ -n "${found// /}" ] || return 1
  # shellcheck disable=SC2086
  ours="$(our_wine_pids $found)"
  [ -n "$ours" ] || return 1
  printf '%s\n' "$ours"
}
cmd_stop() {
  # 런처가 끈 때를 적어 둬요. 게임 감시가 이 판을 충돌이나 "금방 꺼짐"으로 잘못 적지 않게 해요 (stopped_by_launcher).
  if [ -d "$APP_HOME" ]; then echo "$(date +%s) ${AZUR_STOP_WHY:-stop}" > "$STOP_MARK" 2>/dev/null || true; fi
  [ -d "$PREFIX" ] && wserver -k 2>/dev/null || true
  # wineserver가 먼저 죽어서 주인을 잃은 프로세스(예: CPU를 계속 쓰는 예전 넥슨 플러그)도 정리해요.
  local i pids=""
  for i in 1 2 3; do pids="$(our_wine_pids)"; [ -z "$pids" ] && break; sleep 1; done
  # shellcheck disable=SC2086
  [ -n "$pids" ] && kill -9 $pids 2>/dev/null
  rm -f "$PLUG_SERVER"
  game_mode_force_end
  echo "종료했어요."
}
cmd_winecfg() { need_prefix; w winecfg; }

# ---- 다운로드 상태 ----
# 게임 다운로드는 NGM이 해요. Wine에서는 가끔 중간에 멈추고 NGM이 꺼져서, 넥슨 플러그에서
# 이어받기를 다시 눌러야 해요. 런처 창이 이걸 알아채서 안내할 수 있게 상태를 한 줄로 알려줘요.
#   state=none|downloading|stalled|stopped|installed  game_gb=..  pieces=..
# 넥슨이 게임을 받는 중인지 (download-status가 크기가 늘 때마다 고쳐 쓰는 기록이 2분 반 안이고 NGM이 떠 있어요).
# 받는 동안에는 게임이 안 켜지는 게 정상이라 "로그인이 필요해요"로 보지 않아요.
downloading_now() {
  local stamp="$APP_HOME/.download-progress"
  [ -f "$stamp" ] && [ $(( $(date +%s) - $(stat -f %m "$stamp") )) -le 150 ] && our_pgrep 'NGM64\.exe' >/dev/null
}
cmd_download_status() {
  local game="$DRIVE_C/Nexon/AzurPromilia" pend="$DRIVE_C/Nexon/Download/2887/install"
  local gb pieces state ngm=no stamp="$APP_HOME/.download-progress"
  # 게임 중에는 폴더 크기를 재지 않아요 (85GB를 훑는 일이라 게임에 방해돼요).
  # 다른 곳과 같은 전체 경로로 찾아요. 이름만으로 찾으면 명령줄에 그 이름이 든 아무 프로세스(터미널 명령 등)에도 걸려요.
  if our_pgrep 'C:\\Nexon\\AzurPromilia\\AzurPromilia.exe' >/dev/null 2>&1; then echo "state=playing game_gb=0.0 pieces=none"; return 0; fi
  our_pgrep 'NGM64\.exe' >/dev/null && ngm=yes
  # 처음 설치할 때는 게임 폴더나 Download 폴더가 아직 없어요. 그때 실패로 끝나지 않게 || true (0.5.3.1까지는
  # 여기서 조용히 끝나서 런처가 "게임을 받는 중"을 못 띄웠어요).
  gb="$(du -sk "$game" 2>/dev/null | awk '{printf "%.1f", $1/1048576}')" || true; gb="${gb:-0.0}"
  pieces="$(ls "$pend" 2>/dev/null | tr '\n' ' ' | sed 's/ $//')" || true
  if [ "$ngm" = yes ]; then
    # 2분 넘게 크기가 그대로면 멈춘 것으로 봐요
    local now size last_size last_time
    now=$(date +%s); size="$(du -sk "$DRIVE_C/Nexon" 2>/dev/null | awk '{print $1}')"
    [ -f "$stamp" ] && read -r last_size last_time < "$stamp"
    # NGM은 게임을 켤 때도 잠깐 떠요. 직전 확인(5분 안)보다 크기가 늘었을 때만 받는 중으로 봐요.
    if [ -z "${last_time:-}" ] || [ $((now - last_time)) -gt 300 ]; then echo "$size $now" > "$stamp"; state=none
    elif [ "$last_size" != "$size" ]; then echo "$size $now" > "$stamp"; state=downloading
    elif [ $((now - last_time)) -gt 120 ]; then state=stalled
    else state=none; fi
    [ "$state" = none ] && [ -f "$game/AzurPromilia.exe" ] && [ -z "$pieces" ] && state=installed
  elif [ -n "$pieces" ]; then
    state=stopped
  elif [ -f "$game/AzurPromilia.exe" ]; then
    state=installed
  else
    state=none
  fi
  echo "state=$state game_gb=$gb pieces=${pieces:-none}"
}

# ---- 문제 보고 ----
# 상태와 로그 끝부분을 모아요. 로그인 토큰, 이메일, 맥 사용자 이름, 넥슨 회원 번호는 가려요.
redact() {
  # macOS sed는 \x27을 모르니 작은따옴표는 '\'' 로 넣어요.
  sed -E -e 's/(NP[0-9]+:auth:|passport:)[^ "'\''}]*/\1[가림]/g' \
         -e 's/-token:[^ ]*/-token:[가림]/g' \
         -e 's/([?&]token=)[^ &"'\'']*/\1[가림]/g' \
         -e 's/("[A-Za-z_]*([Tt]oken|[Tt]icket|[Ss]ession[Ii]d|[Pp]assport)"[[:space:]]*:[[:space:]]*")[^"]*/\1[가림]/g' \
         -e 's/(ias:gt:|NP[0-9]+:)[^ "}]*/\1[가림]/g' \
         -e 's/[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}/[이메일 가림]/g' \
         -e "s#$HOME#~#g" -e "s#/Users/$USER#~#g" \
         -e 's#/Users/[^/ "]+#/Users/*#g' \
         -e 's/([A-Za-z]:\\[Uu]sers\\)[^\\ "]+/\1*/g' \
         -e 's/(user_sn|UID|uid)([":= ]+)[0-9]{5,}/\1\2[가림]/g'
}
cmd_report() {
  {
    set +e +o pipefail   # 보고서는 일부 항목이 비어도 끝까지 만들어요 (이 블록은 파이프라인이라 따로 실행돼요)
    echo "### 아주르 프로밀리아 런처 문제 보고"
    echo "- 런처 버전: ${AZUR_APP_VERSION:-알 수 없음}"
    echo "- macOS: $(sw_vers -productVersion) ($(sw_vers -buildVersion))"
    echo "- 맥: $(sysctl -n hw.model) / $(sysctl -n machdep.cpu.brand_string) / 메모리 $(( $(sysctl -n hw.memsize) / 1073741824 ))GB"
    echo "- 여유 공간: $(df -h "$HOME" | awk 'NR==2{print $4}')"
    echo "- 런타임: $(cat "$WINE_DIR/.azur-runtime" 2>/dev/null || echo 없음)$([ -f "$WINE_DIR/.azur-runtime-custom" ] && echo " · 직접 넣은 파일 $(cat "$WINE_DIR/.azur-runtime-custom")")"
    echo "- 엔진: $(engine_label)$([ "$(setting engine)" = "$(engine_installed)" ] || echo " · 고른 것: $(setting engine)")"
    echo "- Wine Mono: $(cat "$DRIVE_C/windows/.azur-mono" 2>/dev/null || echo 없음)  WebView2: $(webview2_version 2>/dev/null || echo 없음)"
    echo "- 실행 중: $(cmd_running)  다운로드: $(cmd_download_status 2>/dev/null)"
    echo "- 설정: $(cmd_settings 2>/dev/null | tr '\n' ' ')"
    echo
    echo '```'
    cmd_status 2>&1
    echo '```'
    # 게임이 멈출 때 다른 프로세스가 CPU를 잡아먹는지 보려고 넣어요 (프로그램 이름만, 인자는 빼요).
    echo; echo "#### CPU 사용 상위 프로세스"; echo '```'
    ps -Ao %cpu=,rss=,comm= -r 2>/dev/null | awk 'NR<=8 {n=$3; sub(/.*\//,"",n); printf "%5s%%  %6dMB  %s\n", $1, $2/1024, n}' || true
    echo "스왑: $(sysctl -n vm.swapusage 2>/dev/null)"
    echo '```'
    # 넥슨 패치 대응: 최근 실행 결과, 구성 요소 버전과 바뀐 기록, 최근 충돌 위치
    echo; echo "#### 최근 실행"; echo '```'; launch_recent 10; echo '```'
    echo; echo "#### 넥슨·게임 버전"; echo '```'; component_versions
    echo "-- 바뀐 기록 (마지막 5줄)"; tail -5 "$VERSIONS_LOG" 2>/dev/null; echo '```'
    if [ -s "$CRASH_TXT" ]; then
      echo; echo "#### 최근 충돌 (Wine 디버거: 프로그램, 예외, 위치. 마지막 3개)"; echo '```'
      crash_read summary 0 | tail -3; echo '```'
    fi
    local fr; fr="$(ls -1t "$LOG_DIR"/frames-*.txt 2>/dev/null | head -1)" || true
    if [ -n "$fr" ]; then
      echo; echo "#### 프레임 기록 (가장 최근, 10초마다 표는 빼요)"; echo '```'; sed '/^## 10초마다/,$d' "$fr"; echo '```'
    fi
    local f
    for f in "$LOG_DIR/setup.log" "$LOG_DIR/nexonplug.log" "$LOG_DIR/nexonplug-prev.log" "$STALL_LOG" "$LOG_DIR/plug-restored.log" \
             "$DRIVE_C/ProgramData/Nexon/NGM/NGM.log" \
             "$DRIVE_C/users/crossover/AppData/Roaming/Nexon/nxDownloader/config/service.log"; do
      [ -f "$f" ] || continue
      echo; echo "#### $(basename "$f") (마지막 30줄)"; echo '```'
      # 프레임 기록을 켜면 넥슨 플러그 기록에 HUD 줄이 1초마다 쌓여서 빼고 봐요
      tr -d '\r' < "$f" | grep -v 'VK_\|^\s*$\|metal-HUD:\|libMTLHud' | tail -30 | cut -c1-240 || true
      echo '```'
    done
    local pl; pl="$(find "$DRIVE_C/users" -path '*manjuu/AzurPromilia/Player.log' -print -quit 2>/dev/null || true)"
    if [ -n "$pl" ]; then
      echo; echo "#### 게임 로그 오류 (마지막 25개)"; echo '```'
      grep -E 'Exception|\[Error\]|error|Crash' "$pl" | tail -25 | cut -c1-240 || true
      echo '```'
    fi
  } | redact
}

# ---- 지우기 ----
#   uninstall --keep-game  런처 데이터는 지우고 받은 게임은 남겨요 (다시 준비할 때 그대로 써요)
#   uninstall --all        게임까지 모두 지워요
KEEP_DIR="$APP_HOME/kept-game"
# 셰이더 캐시: DXMT(shaders_*.db)와 Metal(com.apple.metal)이 macOS 사용자 캐시 폴더의 dxmt/<실행 파일 이름>에 둬요.
# 런처 데이터 폴더 밖이라(설치 위치를 옮겨도 내장 디스크에 있어요) 모두 지울 때 따로 지워요. 다른 게임의 캐시는 건드리지 않아요.
shader_cache_dirs() {
  local c="${AZUR_USER_CACHE_DIR:-$(getconf DARWIN_USER_CACHE_DIR 2>/dev/null || true)}"
  [ -n "$c" ] || return 0
  printf '%s\n' "${c%/}/dxmt/AzurPromilia.exe" "${c%/}/dxmt/NexonPlug.exe"
}
cmd_uninstall() {
  local mode="${1:-}"
  [ "$mode" = --keep-game ] || [ "$mode" = --all ] || die "사용법: uninstall --keep-game | --all"
  [ -d "$PREFIX" ] && wserver -k 2>/dev/null || true
  sleep 1
  if [ "$mode" = --keep-game ] && [ -f "$DRIVE_C/Nexon/AzurPromilia/AzurPromilia.exe" ]; then
    mkdir -p "$KEEP_DIR"; rm -rf "$KEEP_DIR/AzurPromilia"
    game_install_key "$PREFIX/system.reg" > "$KEEP_DIR/install-key.txt"
    cp "$DRIVE_C/ProgramData/Nexon/NGM/2887.dat" "$KEEP_DIR/2887.dat" 2>/dev/null || true
    mv "$DRIVE_C/Nexon/AzurPromilia" "$KEEP_DIR/AzurPromilia"
  fi
  local item
  for item in "$APP_HOME"/* "$APP_HOME"/.[!.]*; do
    [ -e "$item" ] || continue
    [ "$mode" = --keep-game ] && [ "$item" = "$KEEP_DIR" ] && continue
    rm -rf "$item"
  done
  if [ "$mode" = --all ]; then
    [ -L "$APP_HOME" ] && rmdir "$(home_real)" 2>/dev/null   # 다른 디스크로 옮겨 둔 빈 폴더
    rm -rf "$APP_HOME"
    local d
    while IFS= read -r d; do
      case "$d" in */dxmt/AzurPromilia.exe|*/dxmt/NexonPlug.exe) [ -d "$d" ] && rm -rf "$d" ;; esac
    done < <(shader_cache_dirs)
  fi
  echo "지웠어요.$([ "$mode" = --keep-game ] && [ -d "$KEEP_DIR/AzurPromilia" ] && echo " 게임은 남겨 뒀어요. 다시 준비하면 그대로 써요.")"
}

restore_kept_game() {
  [ -f "$KEEP_DIR/AzurPromilia/AzurPromilia.exe" ] || return 0
  [ -e "$DRIVE_C/Nexon/AzurPromilia" ] && [ -n "$(ls -A "$DRIVE_C/Nexon/AzurPromilia" 2>/dev/null)" ] && return 0
  local key; key="$(cat "$KEEP_DIR/install-key.txt" 2>/dev/null)"
  if [ -z "$key" ]; then
    warn "남겨 둔 게임의 설치 기록이 없어서 그대로 둬요: $KEEP_DIR (넥슨 플러그에서 새로 설치하면 폴더를 비우고 받아요)"
    return 0
  fi
  register_game_install "$key" "$KEEP_DIR/2887.dat"   # 기록 먼저 (실패하면 게임은 그대로 남아요)
  rmdir "$DRIVE_C/Nexon/AzurPromilia" 2>/dev/null || true
  mkdir -p "$DRIVE_C/Nexon"
  mv "$KEEP_DIR/AzurPromilia" "$DRIVE_C/Nexon/AzurPromilia"
  rm -rf "$KEEP_DIR"
  echo "남겨 둔 게임을 다시 연결했어요. 넥슨 플러그에서 바로 게임시작을 누르면 돼요."
}

cmd_status() {
  printf '%-14s %s\n' "앱 폴더" "$APP_HOME"
  printf '%-14s %s\n' "Wine" "$([ -x "$WINE_DIR/bin/wine" ] && w --version 2>/dev/null || echo 없음)"
  printf '%-14s %s\n' "DXMT" "$([ -f "$WINE_DIR/lib/wine/x86_64-unix/winemetal.so" ] && echo 설치됨 || echo 없음)"
  printf '%-14s %s\n' "엔진" "$(engine_label)"
  printf '%-14s %s\n' "Wine 환경" "$([ -d "$DRIVE_C" ] && echo 있음 || echo 없음)"
  printf '%-14s %s\n' "WebView2" "$([ -d "$DRIVE_C/Program Files (x86)/Microsoft/EdgeWebView/Application" ] && echo 있음 || echo 없음)"
  printf '%-14s %s\n' "넥슨 플러그" "$([ -f "$DRIVE_C/Nexon/NexonPlug/NexonPlug.exe" ] && echo 있음 || echo 없음)"
  printf '%-14s %s\n' "NGM" "$([ -f "$DRIVE_C/ProgramData/Nexon/NGM/NGM64.exe" ] && echo 있음 || echo 없음)"
  printf '%-14s %s\n' "게임" "$([ -f "$DRIVE_C/Nexon/AzurPromilia/AzurPromilia.exe" ] && echo 있음 || echo 없음)"
}

cmd_status_code() { # 앱이 쓰는 한 단어 상태: ready | setup
  if runtime_current \
     && [ -f "$DRIVE_C/Nexon/NexonPlug/NexonPlug.exe" ] && [ -f "$DRIVE_C/ProgramData/Nexon/NGM/NGM64.exe" ]; then
    echo ready
  else
    echo setup
  fi
}

# 이 맥에 이미 있는 재료를 찾아요 (다운로드를 줄이려고): CrossOver "Azur Promilia" 보틀의 WebView2 런타임과
# 이미 받은 게임. 찾은 것은 SRC_WV2(폴더)와 SRC_BOTTLE(보틀 이름)에 넣고, 없으면 비워 둬요.
detect_sources() {
  local b="$HOME/Library/Application Support/CrossOver/Bottles/Azur Promilia/drive_c"
  SRC_WV2="" SRC_BOTTLE=""
  [ -d "$b/Program Files (x86)/Microsoft/EdgeWebView/Application" ] && SRC_WV2="$b/Program Files (x86)/Microsoft/EdgeWebView"
  [ -f "$b/Nexon/AzurPromilia/AzurPromilia.exe" ] && SRC_BOTTLE="Azur Promilia"
  return 0
}
# 찾은 재료를 setup 옵션으로 출력해요 (사람이 보고 복사해 쓰는 용도. 공백이 든 경로는 \로 감싸요).
# 런처는 이 출력을 셸로 다시 읽지 않고 `setup --auto-sources`를 써요.
cmd_detect_sources() {
  local out=""
  detect_sources
  [ -n "$SRC_WV2" ] && out+="--webview2-from $(printf '%q' "$SRC_WV2") "
  [ -n "$SRC_BOTTLE" ] && out+="--import-crossover $(printf '%q' "$SRC_BOTTLE") "
  echo "$out"
}

ngm_present() { local f; for f in NGM.exe NGM64.exe SIG.exe; do [ -s "$DRIVE_C/ProgramData/Nexon/NGM/$f" ] || return 1; done; }
cmd_setup_plan() { # 앱의 준비 화면이 쓰는 목록: 처음인지(fresh=1|0)와 받아야 할 것 (runtime mono webview2 plug ngm)
  local need=""
  [ -d "$DRIVE_C/windows" ] && echo "fresh=0" || echo "fresh=1"
  if ! runtime_current; then
    local c="$APP_HOME/cache/$RUNTIME_NAME.tar.xz"
    { [ -f "$c" ] && [ "$(sha_of "$c")" = "$RUNTIME_SHA256" ]; } || need+="runtime "
  fi
  { [ -d "$DRIVE_C/windows" ] && mono_current; } || need+="mono "
  { [ -d "$DRIVE_C/windows" ] && [ -n "$(webview2_version 2>/dev/null)" ]; } || { detect_sources; [ -n "$SRC_WV2" ]; } || need+="webview2 "
  [ -f "$PLUG_DIR/NexonPlug.exe" ] || need+="plug "
  ngm_present || need+="ngm "
  echo "need=${need% }"
}
cmd_setup() { # [--runtime-from TAR.XZ] [--webview2-from DIR] [--import-crossover BOTTLE] [--auto-sources]
  local runtime_from="" wv2_from="" import_bottle="" auto=0
  while [ $# -gt 0 ]; do
    case "$1" in
      --runtime-from) runtime_from="$2"; shift 2 ;;
      --webview2-from) wv2_from="$2"; shift 2 ;;
      --import-crossover) import_bottle="$2"; shift 2 ;;
      --auto-sources) auto=1; shift ;;   # CrossOver 보틀에 있는 것을 직접 찾아 써요 (직접 준 옵션이 먼저예요)
      *) die "알 수 없는 옵션: $1" ;;
    esac
  done
  if [ "$auto" = 1 ]; then
    detect_sources
    [ -n "$wv2_from" ] || wv2_from="$SRC_WV2"
    [ -n "$import_bottle" ] || import_bottle="$SRC_BOTTLE"
  fi
  command -v python3 >/dev/null || die "python3가 필요해요. 터미널에서 xcode-select --install"
  prefetch_start
  if ! runtime_current; then
    say "1/6 Wine + DXMT 런타임 (약 296MB)"
    [ -d "$PREFIX" ] && wserver -k 2>/dev/null || true   # 예전 Wine이 돌고 있으면 먼저 종료
    if [ -n "$runtime_from" ]; then cmd_install_runtime --from "$runtime_from"; else cmd_install_runtime; fi
  fi
  say "2/6 Wine 환경 준비"; cmd_init_prefix; mono_current || cmd_install_mono
  if [ -z "$(webview2_version)" ]; then
    say "3/6 WebView2 런타임 (넥슨 플러그 화면용)"
    if [ -n "$wv2_from" ]; then cmd_install_webview2 --from "$wv2_from"; else cmd_install_webview2; fi
  fi
  # 이미 있으면 다시 받지 않아요 (런타임만 바뀐 업데이트 등). 지워진 파일은 넥슨 플러그를 켤 때 되살려요.
  if [ -f "$PLUG_DIR/NexonPlug.exe" ]; then say "4/6 넥슨 플러그 (이미 있어요)"; else say "4/6 넥슨 플러그 설치"; cmd_install_plug; fi
  if ngm_present; then say "5/6 NGM (이미 있어요)"; else say "5/6 NGM 설치"; cmd_install_ngm; fi
  say "6/6 호환 설정"; cmd_configure; cmd_install_fonts
  restore_kept_game
  if [ -n "$import_bottle" ] && [ ! -e "$DRIVE_C/Nexon/AzurPromilia" ]; then
    say "CrossOver에 받아 둔 게임 가져오기"; cmd_import_crossover "$import_bottle"
  fi
  wserver -w 2>/dev/null || true
  rm -rf "$PREFETCH_DIR"
  say "준비 완료. ./azurctl.sh plug 로 넥슨 플러그를 켜세요."
}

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
dir="$1" app="$2" ver="$3" pid="$4" relaunch="$5" label="${6:-}"
parent="$(dirname "$app")"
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
  # 옛 런처는 지우고, 지우지 못하면 휴지통으로 (숨은 옛 앱이 남아 링크 열기를 가로채지 않게)
  rm -rf "$stage_old" 2>/dev/null || mv "$stage_old" "$HOME/.Trash/Azur Promilia Launcher $ver 이전.app" 2>/dev/null
  rm -rf "$dir/new"; result "ok $ver"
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
  rm -rf "$UPDATE_DIR"; mkdir -p "$UPDATE_DIR"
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

  # 마무리 스크립트: 런처가 꺼지길 기다렸다가(최대 60초) 바꾸고, 결과를 남기고, 다시 열어요.
  write_update_finisher "$UPDATE_DIR"

  if [ -z "$wait_pid" ]; then
    bash "$UPDATE_DIR/finish.sh" "$UPDATE_DIR" "$app" "$ver" "" 0 >/dev/null
    grep -q '^ok ' "$UPDATE_DIR/result" || die "$(cut -d' ' -f2- "$UPDATE_DIR/result" 2>/dev/null)"
    rm -f "$UPDATE_DIR/result"
    say "v$ver 으로 바꿨어요: $app"
    return 0
  fi
  [ "${AZUR_UPDATE_NO_RELAUNCH:-0}" = 1 ] && relaunch=0
  label="$LAUNCHER_ID.self-update.$(date +%s).$$"
  python3 -I - "$UPDATE_DIR/finish.plist" "$label" "$UPDATE_DIR/finish.log" \
      "$UPDATE_DIR" "$app" "$ver" "$wait_pid" "$relaunch" <<'PLIST' || die "업데이트 마무리 작업을 만들지 못했어요."
import plistlib, sys
plist, label, log, *args = sys.argv[1:]
with open(plist, "wb") as f:
    plistlib.dump({"Label": label, "ProgramArguments": ["/bin/bash", args[0] + "/finish.sh", *args, label],
                   "StandardOutPath": log, "StandardErrorPath": log, "RunAtLoad": True,
                   "ProcessType": "Interactive", "LimitLoadToSessionType": "Aqua"}, f)
PLIST
  launchctl bootstrap "gui/$(id -u)" "$UPDATE_DIR/finish.plist" || die "업데이트 마무리 작업을 시작하지 못했어요."
  echo "self-update: ready v$ver"
}

# ---- Wine 프로그램은 런처 밖에서 켜요 ----
# 앱(런처)이 띄운 프로세스는 앱의 launchd 영역(pid/<런처>)을 물려받아요. 게임의 Metal 셰이더 컴파일러
# (MTLCompilerService)도 그 영역에서 떠서, 런처를 끄거나 업데이트하면 launchd가 영역을 정리하며 그것까지 죽여요.
# 그러면 게임이 멈추고 곧 wineserver도 꺼져서 넥슨 플러그까지 멈춰요. 그래서 Windows 프로그램을 켜는 명령은
# 사용자 GUI 영역(gui/<uid>)의 일회용 launchd 작업으로 다시 실행해요. 작업이 끝나도 Wine은 launchd 아래에 남고,
# 런처를 꺼도 게임은 그대로예요. AZUR_NO_DETACH=1이면 예전처럼 바로 실행해요.
RUN_DIR="$APP_HOME/.run"
run_detached() { # <명령> [인자...]  끝날 때까지 기다렸다가 출력과 종료 코드를 그대로 돌려줘요. 못 하면 125
  local label plist out rcf st rc
  label="local.azur-promilia-launcher.$1.$(date +%s).$$"
  mkdir -p "$RUN_DIR" || return 125
  find "$RUN_DIR" -type f -mtime +1 -delete 2>/dev/null || true   # 지난 작업이 남긴 파일
  plist="$RUN_DIR/$label.plist"; out="$RUN_DIR/$label.out"; rcf="$RUN_DIR/$label.rc"
  python3 -I - "$plist" "$label" "$out" "$rcf" "$SCRIPT_DIR/$(basename "$0")" "$@" <<'PLIST' || return 125
import os, plistlib, sys
plist, label, out, rcf, script, *args = sys.argv[1:]
env = {"AZUR_DETACHED": "1", "AZUR_RC_FILE": rcf, "PATH": os.environ.get("PATH") or "/usr/bin:/bin:/usr/sbin:/sbin"}
for k in ("TMPDIR", "LANG", "LC_ALL", "LC_CTYPE", "WINEDEBUG", "DXMT_LOG_LEVEL", "DXMT_PACING_LOG", "DXMT_MIN_FRAME_LATENCY", "AZUR_APP_VERSION",
          "WINE_COREAUDIO_FOLLOW_DEFAULT", "WINE_AZUR_SEMAPHORE_REUSE", "WINENCPU", "AZUR_DISPLAY_HZ", "AZUR_DISPLAY_SCALE",
          "WINE_AZUR_HID_MAX_HZ", "WINE_AZUR_STATS", "WINE_AZUR_VPROT_FAST", "DXMT_STAGING_CAP_MB", "DXMT_HIDDEN_FPS", "DXMT_INIT_GUARD",
          "WINE_AZUR_QPC_USER", "AZUR_NO_ENGINE_DEFAULTS"):
    if os.environ.get(k):
        env[k] = os.environ[k]
with open(plist, "wb") as f:
    plistlib.dump({"Label": label, "ProgramArguments": ["/bin/bash", script, *args],
                   "EnvironmentVariables": env, "StandardOutPath": out, "StandardErrorPath": out,
                   "RunAtLoad": True, "AbandonProcessGroup": True,   # 작업이 끝나도 Wine 프로세스는 남겨요
                   "ProcessType": "Interactive", "LimitLoadToSessionType": "Aqua"}, f)
PLIST
  launchctl bootstrap "gui/$(id -u)" "$plist" 2>/dev/null || { rm -f "$plist"; return 125; }
  while [ ! -f "$rcf" ]; do
    st="$(launchctl print "gui/$(id -u)/$label" 2>/dev/null | awk -F' = ' '$1 ~ /^[[:space:]]*state$/ {print $2; exit}')"
    [ -z "$st" ] && break                                  # 작업이 사라졌어요
    [ "$st" = "not running" ] && [ -e "$out" ] && break     # 종료 코드를 못 남기고 끝났어요
    sleep 0.3
  done
  rc="$(cat "$rcf" 2>/dev/null)"; [[ "$rc" =~ ^[0-9]+$ ]] || rc=1
  cat "$out" 2>/dev/null
  launchctl bootout "gui/$(id -u)/$label" 2>/dev/null || true
  rm -f "$plist" "$out" "$rcf"
  return "$rc"
}

# 테스트(tests/azurctl.bats)는 AZUR_LIB_ONLY=1 로 함수만 불러와요. 명령은 실행하지 않아요.
[ "${AZUR_LIB_ONLY:-0}" = 1 ] && return 0
sub="${1:-status}"; shift || true
# 설치 위치를 외장 드라이브로 옮겼는데 그 드라이브가 빠져 있어요
if home_missing; then
  case "$sub" in
    status-code) echo nodrive; exit 0 ;;
    home-info) ;;
    live) echo "plug=no game=no stage=none"; exit 0 ;;
    *) die "설치 위치($(readlink "$APP_HOME"))가 연결되어 있지 않아요. 그 드라이브를 연결해 주세요." ;;
  esac
fi
if [ -n "${AZUR_RC_FILE:-}" ]; then
  # launchd 작업 안: 끝날 때 종료 코드를 남겨요 (run_detached가 기다려요).
  trap 'echo $? > "$AZUR_RC_FILE"' EXIT
elif [ -z "${AZUR_DETACHED:-}" ] && [ "${AZUR_NO_DETACH:-0}" != 1 ]; then
  case "$sub" in
    plug|play|open-url|game-direct|winecfg)
      rc=0; run_detached "$sub" "$@" || rc=$?
      [ "$rc" != 125 ] && exit "$rc"
      warn "launchd 작업으로 실행하지 못해서 바로 실행해요 (런처를 끄면 게임도 멈출 수 있어요)." ;;
  esac
fi
case "$sub" in
  setup|install-runtime|init-prefix|install-webview2|install-plug|install-ngm|configure|link-game|import-crossover|plug|game-direct|stop|status|status-code|detect-sources|winecfg|settings|get|set|running|install-fonts|install-mono|download-status|report|uninstall|apply-settings|open-url|minimize-plug|play|live|playtime|verify-runtime|repair-runtime|self-update|force-quit|show-plug|check-files|recommend|wine-terminal|home-info|move-home|setup-plan|engine|engine-plan|gptk-import|versions|crash-seen|frames)
    "cmd_${sub//-/_}" "$@" ;;
  *) sed -n '2,25p' "$0"; exit 1 ;;
esac
