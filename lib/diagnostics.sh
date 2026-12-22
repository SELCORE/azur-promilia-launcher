# shellcheck shell=bash disable=SC2034  # 여기서 정한 변수는 azurctl.sh와 다른 lib 파일이 써요
# azurctl.sh가 불러와요 (혼자 실행하지 않아요): 충돌·굳음 진단, 실행 기록, 넥슨·게임 구성 요소 버전.
# 변수와 도우미 함수(say, die, w, setting 등)는 azurctl.sh에 있어요.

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

# ---- 시스템 멈춤 기록 ----
# 게임만이 아니라 맥 화면 전체가 멈추면(이슈 #10) 원인은 macOS의 시스템 보고서에 남아요. 그 파일에는 다른 앱 이름과
# 기기 식별자가 들어 있어서, 종류·시각·멈춘 이유만 한 줄로 뽑아요. 파일 이름(컴퓨터 이름이 들기도 해요)은 쓰지 않아요.
# - WindowServer-*.ips: bug_type 409이거나 termination이 WATCHDOG이면 응답이 없어 macOS가 끈 것, 아니면 충돌
# - WindowServer_*.userspace_watchdog_timeout.spin: 같은 일의 글 보고서. 짝이 되는 .ips가 없을 때만 봐요
# - panic-*.panic, Kernel*.panic: 커널 패닉 (맥이 다시 켜져요). 시각은 다시 켜진 뒤일 수 있어요
# - gpuEvent-*.ips: GPU 작업이 멈춰 macOS가 GPU를 되살린 것. 다른 앱의 이름은 "다른 앱"으로 적어요
# 폴더는 관리자 계정만 읽을 수 있어요. macOS가 보낸 파일은 Retired 폴더로 옮겨서 거기도 봐요.
SYSREPORT_DIR="${AZUR_SYSREPORT_DIR:-/Library/Logs/DiagnosticReports}"
system_reports() { # [며칠]  최근 시스템 멈춤을 한 줄씩. 게임을 켠 동안이거나 끝난 직후면 "← 게임 중"
  python3 -I - "$SYSREPORT_DIR" "${1:-7}" "$PLAY_LOG" "$PLAY_OPEN" <<'PY'
import json, os, re, sys, time
from datetime import datetime
root, days, play_log, play_open = sys.argv[1], int(sys.argv[2]), sys.argv[3], sys.argv[4]
now = time.time()
since = now - days * 86400
MAX_LINES, MAX_BYTES = 12, 16 << 20
LIMIT = {"ws": 20, "spin": 20, "panic": 10, "gpu": 300}   # 종류마다 새 것부터 이만큼만 읽어요
OURS = ("azurpromilia.exe", "nexonplug.exe", "ngm.exe", "ngm64.exe", "wine", "wine64", "wine-preloader",
        "wine64-preloader", "wineserver", "windowserver")   # 이 이름과 똑같을 때만 적고, 나머지는 "다른 앱"이에요

def kind_of(n):
    if n.startswith("WindowServer-") and n.endswith(".ips"): return "ws"
    if n.startswith("WindowServer_") and n.endswith(".userspace_watchdog_timeout.spin"): return "spin"
    if n.startswith(("panic-", "Kernel-", "Kernel_")) and n.endswith(".panic"): return "panic"
    if n.startswith("gpuEvent-") and n.endswith(".ips"): return "gpu"
    return None

def name_time(n):
    m = re.search(r"(\d{4}-\d\d-\d\d)-(\d{6})", n)
    try:
        return time.mktime(time.strptime(m.group(1) + m.group(2), "%Y-%m-%d%H%M%S")) if m else None
    except (ValueError, OverflowError):
        return None

def stamp(s):   # "2026-12-15 00:18:49.1234 +0900"
    m = re.match(r"(\d{4}-\d\d-\d\d \d\d:\d\d:\d\d)(?:\.\d+)? ([+-]\d{4})", s) if isinstance(s, str) else None
    try:
        return datetime.strptime(m.group(1) + " " + m.group(2), "%Y-%m-%d %H:%M:%S %z").timestamp() if m else None
    except (ValueError, OverflowError):
        return None

def clean(s, n=160):   # 공개 이슈에 붙는 글이라 앱·디스크·컴퓨터 이름이 될 만한 것을 자르기 전에 가려요
    s = s[:1000].encode("utf-8", "replace").decode("utf-8")   # 빈칸 없이 아주 긴 줄에서 아래 정규식이 느려지지 않게
    s = re.sub(r"(?i)\b[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}\b", "[식별자]", s)
    s = re.sub(r"\S+@[\w-]+\.[A-Za-z]{2,}\b(?!:\d)", "[이메일]", s)
    s = re.sub(r"/(?:Users|Volumes|Applications)/[^\n]*", "[경로]", s)
    s = re.sub(r"[\w.-]+\.local\b", "[컴퓨터]", s)
    s = re.sub(r"\b(pid:? *\d+)(?:: *[^,\n]+| *\([^)\n]*\))", r"\1", s)
    s = re.sub(r"\bproc \S+:(\d+)", r"proc \1", s)
    s = re.sub(r"(?:[^\s:,()\[\]]+ ){0,4}[^\s:,()\[\]]*(?:\([^)\n]*\))? ?\[(\d{2,})\]", r"[\1]", s)
    s = re.sub(r"0x[0-9a-fA-F]+", "0x…", s)
    s = re.sub(r"[\x00-\x1f\x7f`]+", " ", s)   # 줄바꿈과 ```는 이슈 본문을 깨뜨려요
    s = re.sub(r"\s+", " ", s).strip()
    return s if len(s) <= n else s[:n] + "…"

def obj(v): return v if isinstance(v, dict) else {}
def texts(v): return [x for x in v if isinstance(x, str)] if isinstance(v, list) else []

def watchdog(lines):
    """감시에 걸린 까닭: (응답 없던 초, 글)"""
    text = "\n".join(lines)
    m = re.search(r"(\d+) seconds since last succes+ful checkin", text)
    sec = int(m.group(1)) if m else None
    m = re.search(r"unresponsive [^\n:]{1,60}: *[^\n]+|is_alive_func [^\n]+|Display \d+ not ready", text)
    return sec, clean(m.group(0)) if m else ""

def read(path):
    with open(path, "rb") as f:
        raw = f.read(MAX_BYTES).decode("utf-8", "replace")
    head, _, rest = raw.partition("\n")
    def load(s):
        try:
            return obj(json.loads(s))
        except (ValueError, RecursionError):
            return {}
    return load(head), load(rest), raw

def parse(kind, path, named):
    if kind == "spin":
        with open(path, "rb") as f:
            raw = f.read(16384).decode("utf-8", "replace")
        m = re.search(r"(?m)^Reason:\s*(.+)$", raw)
        sec, why = watchdog([re.sub(r"(?<=[a-z)]) ?(?=unresponsive |is_alive_func )", "\n", m.group(1))] if m else [])
        m = re.search(r"(?m)^Date/Time:\s*(.+)$", raw)
        t = stamp(m.group(1)) if m else None
        return {"what": "watchdog", "t": t or named, "sec": sec, "why": why, "spin": True}
    head, body, raw = read(path)
    if kind != "panic" and not head and not body:   # 깨진 파일을 충돌로 잘못 세지 않게
        raise ValueError(path)
    t = stamp(body.get("captureTime")) or stamp(head.get("timestamp")) or named
    if kind == "ws":
        term, exc = obj(body.get("termination")), obj(body.get("exception"))
        e = {"t": t, "sec": None}
        if str(head.get("bug_type")) == "409" or term.get("namespace") == "WATCHDOG":
            e["what"] = "watchdog"
            e["sec"], e["why"] = watchdog(texts(term.get("details")) or texts(term.get("reasons")))
        elif not body:
            raise ValueError(path)   # 본문을 못 읽으면 강제 종료인지 충돌인지 몰라요
        else:
            e["what"] = "crash"
            e["why"] = clean(" · ".join(str(x) for x in (exc.get("type"), exc.get("signal"), term.get("indicator")) if x))
        return e
    if kind == "gpu":
        a, p = obj(body.get("analysis")), body.get("process_name")
        p = p if isinstance(p, str) else ""
        who = p if p.lower() in OURS else "다른 앱" if p else "?"
        return {"what": "gpu", "t": t, "who": who, "why": clean(str(a.get("restart_reason_desc") or "?"), 60)}
    s = body.get("panicString") or body.get("macOSPanicString")
    if not isinstance(s, str):
        m = re.search(r"panic\(cpu[^\n]*", raw)   # JSON이 아니거나 잘린 파일
        s = m.group(0).split("\\n")[0].replace("\\/", "/") if m else "?"
    lines = s.split("\n")
    why = re.sub(r"^panic\(cpu[^)]*\): *", "", lines[0])
    if "DCP" in why and len(lines) > 1 and not re.match(r"Debugger |Panicked |Memory ID|service:", lines[1]):   # 화면 칩의 패닉은 까닭이 둘째 줄에 있어요
        why += " " + lines[1]
    why = clean(why)
    m = re.search(r"Kernel Extensions in backtrace:\n((?:[ \t]+.*\n?)+)", s)
    if m and re.search(r"(?m)^\s+com\.apple\.(?:AGX|iokit\.IOGPU)", m.group(1)):
        why += " · GPU 드라이버가 관련된 듯"
    return {"what": "panic", "t": t, "why": why}

def plays():   # 게임이 켜져 있던 동안 [(시작, 끝)]. 맥째로 멈추면 launches.log에는 안 남아서 플레이 시간 기록을 봐요
    out, num = [], re.compile(r"[0-9]{1,12}")
    try:
        with open(play_log, errors="replace") as f:
            for l in f:
                p = l.split()
                if len(p) >= 2 and num.fullmatch(p[0]) and num.fullmatch(p[1]): out.append((int(p[0]), int(p[1])))
    except OSError:
        pass
    try:
        with open(play_open, errors="replace") as f:
            s = f.readline().strip()
        if num.fullmatch(s): out.append((int(s), os.path.getmtime(play_open)))   # 고친 시각이 마지막으로 게임을 본 때예요
    except OSError:
        pass
    return out

files, opened = {}, False
for d in (root, os.path.join(root, "Retired")):
    try:
        names = os.listdir(d)
    except FileNotFoundError:
        continue
    except OSError:
        if d == root:
            print("(읽을 수 없어요. 관리자 계정에서만 볼 수 있는 폴더예요)")
            sys.exit(0)
        continue
    opened = True
    for n in names:
        k, t = kind_of(n), name_time(n)
        # 시각을 모르면 파일 시각으로. 이름과 안쪽 시각이 조금 달라서 하루 넉넉히 골라요
        if k and n not in files:
            p = os.path.join(d, n)
            if not os.path.isfile(p): continue
            if t is None:
                try: t = os.path.getmtime(p)
                except OSError: continue
            if t >= since - 86400:
                files[n] = (k, t, p)
if not opened:
    print("(시스템 보고서 폴더가 없어요)")
    sys.exit(0)

events, unread, skipped = [], 0, 0
for k in LIMIT:
    # 새 것부터. GPU는 파일 이름이 게임이나 넥슨 플러그인 것 먼저 (다른 앱이 잇달아 남겨도 묻히지 않게)
    mine = sorted((v for v in files.values() if v[0] == k),
                  key=lambda v: (k == "gpu" and not os.path.basename(v[2])[9:].lower().startswith(OURS[:4]), -v[1]))
    skipped += max(0, len(mine) - LIMIT[k])
    for _, t, p in mine[:LIMIT[k]]:
        e = None
        for q in (p, os.path.join(root, "Retired", os.path.basename(p))):   # 읽는 사이에 옮겨졌을 수 있어요
            try:
                e = parse(k, q, t)
                break
            except FileNotFoundError:
                continue
            except Exception:
                break
        if e is None:
            unread += 1
        elif e["t"] >= since and not (k == "spin" and any(
                o["what"] == "watchdog" and "spin" not in o and abs(o["t"] - e["t"]) <= 20 for o in events)):
            events.append(e)

events.sort(key=lambda e: e["t"])
groups = []
for e in events:   # 한 번 멈추면 같은 보고서가 잇달아 나와요 (WindowServer는 40~50초마다, GPU는 몇 초에 여러 개)
    gap = {"watchdog": 120, "gpu": 60}.get(e["what"], 0)
    g = next((g for g in reversed(groups) if g["what"] == e["what"] and g.get("who") == e.get("who")), None)
    if gap and g and e["t"] - g["last"] <= gap:
        g["n"] += 1
        g["last"] = e["t"]
        if e.get("sec"): g["sec"] = max(g["sec"] or 0, e["sec"])
        if e["why"] and e["why"] not in g["whys"]: g["whys"].append(e["why"])
    else:
        groups.append(dict(e, n=1, last=e["t"], whys=[e["why"]] if e["why"] else []))

LABEL = {"watchdog": "화면 처리(WindowServer)가 응답하지 않아 macOS가 끔", "crash": "화면 처리(WindowServer) 충돌",
         "panic": "커널 패닉", "gpu": "GPU 멈춤 복구"}
ran = plays()
# 다 못 적으면 다른 앱의 GPU 복구부터 빼고, 시각 순서로 적어요
keep = sorted(groups, key=lambda g: (g["what"] == "gpu", g.get("who") in ("다른 앱", "?"), -g["t"]))[:MAX_LINES]
for g in sorted(keep, key=lambda g: g["t"]):
    bits = [time.strftime("%m-%d %H:%M:%S", time.localtime(g["t"])), LABEL[g["what"]] + (" (%s)" % g["who"] if "who" in g else "")]
    if g["n"] > 1: bits.append("%d번" % g["n"])
    if g.get("sec"): bits.append("%d초 무응답" % g["sec"])
    bits += [" / ".join(g["whys"][:3])] if g["whys"] else []
    after = 600 if g["what"] == "panic" else 120   # 패닉 보고서의 시각은 맥이 다시 켜진 뒤일 수 있어요
    if any(a <= g["last"] and g["t"] <= b + after for a, b in ran): bits.append("← 게임 중이거나 끝난 직후")
    print("  ".join(bits))
if not groups and not unread: print("(최근 %d일 동안 없어요)" % days)
if len(groups) > MAX_LINES: print("(그 밖에 %d건은 뺐어요)" % (len(groups) - MAX_LINES))
if skipped: print("(보고서가 많아 %d개는 읽지 않았어요)" % skipped)
if unread: print("(읽지 못한 보고서 %d개)" % unread)
PY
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
# 들여쓰기를 깊이 숫자로 바꿔요 ("깊이 샘플수 함수"). 스레드 머리줄과 다른 부분은 그대로 두고, Binary Images부터는 버려요.
# sample은 Wine의 시스템 호출 입구(__wine_syscall_dispatcher)에서 거슬러 올라가지 못하고 같은 줄을 되풀이하다가
# 깊이 512에서 멈춰요 (이슈 #4: 스레드마다 같은 줄 507번, 파일 5MB). 그래서 바로 아래 깊이로 이어지는 같은 줄은
# 한 줄로 접고 몇 번이었는지 적어요. 맨 앞에는 스레드마다 가장 많이 머문 경로의 끝(지금 기다리는 곳)을 모아 둬요.
sample_compact() {
  awk 'function flush() { if (rn) { line[++n] = sprintf("%4d %s", rd, rt) (rn > 1 ? sprintf("   (같은 줄 %d번, 깊이 %d~%d)", rn, rd, rd + rn - 1) : ""); rn = 0 } }
    function endthread() { if (th != "") { k = th " | " (leaf == "" ? "?" : leaf); if (!(k in cnt)) ord[++nk] = k; cnt[k]++ } th = "" }
    function out() { flush(); endthread()
      if (nk) { print "스레드별 지금 머무는 곳 (가장 많이 머문 경로의 끝, 같은 것은 묶어요):"
        for (i = 1; i <= nk; i++) printf "%5d× %s\n", cnt[ord[i]], ord[i]; print "" }
      for (i = 1; i <= n; i++) print line[i]; n = 0; nk = 0; split("", cnt); split("", ord) }
    /^Binary Images:/ { if (cg) out(); exit }
    /^Call graph:/ { cg = 1; n = 0; line[++n] = "Call graph: (줄 앞 숫자는 함수 깊이예요)"; next }
    cg && /^(Total number in stack|Sort by top of stack)/ { out(); cg = 0 }
    cg && match($0, /^    [+!:| ]+/) {
      d = (RLENGTH - 4) / 2; t = substr($0, RLENGTH + 1)
      if (rn && t == rt && d == rd + rn) { rn++ } else { flush(); rd = d; rt = t; rn = 1 }
      if (onpath && d == last + 1) { last = d; f = t; sub(/^[0-9]+ /, "", f); sub(/  \[0x[0-9a-f]+\]$/, "", f); if (f !~ /^\?\?\?/) leaf = f } else onpath = 0
      next }
    cg && /^    [0-9]+ Thread_/ { flush(); endthread(); th = $0; sub(/^ +[0-9]+ Thread_[0-9]+:? */, "", th); if (th == "") th = "(이름 없음)"; leaf = ""; onpath = 1; last = 0; line[++n] = $0; next }
    cg { flush(); line[++n] = $0; next }
    { print }
    END { if (cg) out() }'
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
# 감시 번호 파일: "<pid> <표> <시작 시각>". 예전에는 pid만 적어서, 감시가 정리 없이 끝난 뒤(재부팅, 로그아웃, 강제 종료)
# 그 번호를 다른 프로세스가 쓰게 되면 감시가 영영 안 켜졌고 "게임이 끝나면"도 안 먹었어요 (0.6.6.2까지).
# 이제 시작 시각까지 같아야 살아 있는 감시로 봐요. 표는 감시가 자기 파일만 지우게 하려고 둬요 (watch_release).
# 시작 시각은 언어와 시간대를 고정해서 읽어요 (한국어 맥에서는 "2026년 12월 ..."처럼 나와서, 앱과 launchd 작업의 환경이 다르면
# 같은 감시도 다른 프로세스로 보여요).
watch_started_at() { LC_ALL=C TZ=UTC ps -o lstart= -p "$1" 2>/dev/null | tr -s ' ' '_'; }
watch_file() { # 번호 파일의 "<pid> <표> <시작 시각>"을 출력해요 (없으면 아무것도 안 해요. 없는 파일을 < 로 읽으면 오류 문구가 나와요)
  [ -f "$GAME_WATCH_PID" ] && cat "$GAME_WATCH_PID" 2>/dev/null; return 0
}
watcher_alive() { # 번호 파일의 감시가 아직 돌면 0
  local pid="" tok="" st=""
  read -r pid tok st <<<"$(watch_file)"
  [[ "$pid" =~ ^[0-9]+$ ]] && kill -0 "$pid" 2>/dev/null || return 1
  if [ -n "$st" ]; then [ "$(watch_started_at "$pid")" = "$st" ]
  else case "$(ps -o comm= -p "$pid" 2>/dev/null)" in *bash) return 0 ;; *) return 1 ;; esac; fi   # 예전 모양 (pid만): 감시는 bash예요
}
# 감시를 띄우는 곳이 여럿이에요 (넥슨 플러그를 켤 때, watch_heal). 동시에 와도 하나만 띄우게 잠가요.
# 꺼진 프로세스가 남긴 잠금(10초 넘게 그대로)은 치워요.
watch_lock() {
  local tries=0
  until mkdir "$GAME_WATCH_PID.lock" 2>/dev/null; do
    tries=$((tries + 1))
    if [ "$tries" -gt 40 ] || [ $(( $(date +%s) - $(stat -f %m "$GAME_WATCH_PID.lock" 2>/dev/null || date +%s) )) -gt 10 ]; then
      rmdir "$GAME_WATCH_PID.lock" 2>/dev/null || true; tries=0
    fi
    sleep 0.25
  done
}
start_game_watcher() {
  mkdir -p "$APP_HOME" 2>/dev/null || true
  watch_lock
  if watcher_alive; then rmdir "$GAME_WATCH_PID.lock" 2>/dev/null; return 0; fi
  local tok p; tok="$$.$RANDOM.$(date +%s)"
  ( trap '' HUP; AZUR_WATCH_TOKEN="$tok" game_watch_loop ) </dev/null >/dev/null 2>&1 &
  p=$!
  echo "$p $tok $(watch_started_at "$p")" > "$GAME_WATCH_PID.tmp" && mv -f "$GAME_WATCH_PID.tmp" "$GAME_WATCH_PID"
  rmdir "$GAME_WATCH_PID.lock" 2>/dev/null
  return 0
}
watch_release() { # 감시가 끝날 때: 번호 파일이 아직 이 감시 것이면 지워요 (그사이 새 감시가 적었으면 그대로 둬요)
  local pid="" tok=""
  read -r pid tok _ <<<"$(watch_file)"
  [ -n "$pid" ] || return 0
  if [ -z "$tok" ] || [ "$tok" = "${AZUR_WATCH_TOKEN:-}" ]; then rm -f "$GAME_WATCH_PID"; fi
  return 0
}
watch_stop() { # 감시를 끝내고 번호 파일을 지워요 (안전하게 켜기처럼 새 감시가 꼭 필요할 때)
  local pid=""
  read -r pid _ <<<"$(watch_file)"
  if watcher_alive; then kill "$pid" 2>/dev/null || true; fi
  rm -f "$GAME_WATCH_PID"
}
# 넥슨 플러그나 게임이 도는데 감시가 없으면 다시 띄워요. 감시는 런처가 넥슨 플러그를 켤 때만 시작되는데, 넥슨 플러그가 스스로
# 다시 켜지거나 Wine 안에서 켜지면(넥슨 링크, NGM) 감시 없이 돌아서 "게임이 끝나면"이 안 먹었어요. 상태 확인(live)이 불러요.
# live는 앱 안에서 돌아서 감시를 바로 띄우면 앱을 끌 때 같이 죽어요. 그래서 넥슨 플러그처럼 런처 밖(launchd)에서 띄우는
# watch-start 명령으로 넘겨요. 15초에 한 번까지만 해요 (live는 몇 초마다, 앱과 메뉴 막대가 따로 불러요).
WATCH_HEAL="$APP_HOME/.watch-heal"
watch_heal() {
  [ "${AZUR_LIB_ONLY:-0}" = 1 ] && return 0   # 테스트처럼 함수만 불러왔을 때는 명령을 띄우지 않아요
  watcher_alive && return 0
  [ -f "$WATCH_HEAL" ] && [ $(( $(date +%s) - $(stat -f %m "$WATCH_HEAL" 2>/dev/null || echo 0) )) -lt 15 ] && return 0
  # 동시에 불린 live 둘이 함께 띄우지 않게: 잠금 디렉터리를 먼저 만든 쪽만 띄워요
  mkdir "$WATCH_HEAL.lock" 2>/dev/null || { [ $(( $(date +%s) - $(stat -f %m "$WATCH_HEAL.lock" 2>/dev/null || echo 0) )) -gt 15 ] && rmdir "$WATCH_HEAL.lock" 2>/dev/null; return 0; }
  touch "$WATCH_HEAL" 2>/dev/null
  rmdir "$WATCH_HEAL.lock" 2>/dev/null
  ( "$SCRIPT_DIR/$(basename "$0")" watch-start ) </dev/null >/dev/null 2>&1 &
  return 0
}
cmd_watch_start() { need_prefix; start_game_watcher; }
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
