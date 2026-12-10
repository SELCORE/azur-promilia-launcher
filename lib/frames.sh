# shellcheck shell=bash disable=SC2034  # 여기서 정한 변수는 azurctl.sh와 다른 lib 파일이 써요
# azurctl.sh가 불러와요 (혼자 실행하지 않아요): 프레임 기록 (끊김과 FPS 상한 재기).
# 변수와 도우미 함수(say, die, w, setting 등)는 azurctl.sh에 있어요.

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
