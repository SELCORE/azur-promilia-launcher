# shellcheck shell=bash disable=SC2034  # 여기서 정한 변수는 azurctl.sh와 다른 lib 파일이 써요
# azurctl.sh가 불러와요 (혼자 실행하지 않아요): 엔진 꾸러미 받기·바꾸기와 GPTK(D3DMetal) 가져오기.
# 변수와 도우미 함수(say, die, w, setting 등)는 azurctl.sh에 있어요.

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
# p16은 p13r2에서 32비트 ntdll.dll 하나만 바꿨어요 (Wine 16번). 꾸러미에는 그 파일이 없어서, p13r2에 맞춰 만든 꾸러미를
# 그대로 쓰고 받는 곳도 p13r2-engines 릴리스 그대로예요.
ENGINE_BASE="azur-runtime-cx26.3.0-dxmt0.80-p16"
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
    safe_rm "$tmp"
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
  safe_rm "$tmp"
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
  safe_rm "$tmp"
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
