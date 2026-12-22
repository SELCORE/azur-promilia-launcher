# shellcheck shell=bash disable=SC2034  # 여기서 정한 변수는 azurctl.sh와 다른 lib 파일이 써요
# azurctl.sh가 불러와요 (혼자 실행하지 않아요): 게임 감시 (굳음 판단, 감시 루프).
# 변수와 도우미 함수(say, die, w, setting 등)는 azurctl.sh에 있어요.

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

PLUG_MISS_MAX=4   # 게임이 없을 때 넥슨 플러그가 이만큼 연달아(3초마다) 안 보이면 감시를 끝내요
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
  # 감시가 없던 사이 다시 띄운 감시(watch_heal)면 게임이 이미 돌 수 있어요. 그때는 열린 판을 이어받아요
  # (닫고 새로 열면 한 판이 둘로 나뉘고, 금방 끈 판(early)으로 잘못 적혀요).
  local adopt="" ws="" cur_ws
  if [ -f "$PLAY_OPEN" ] && our_pgrep 'C:\\Nexon\\AzurPromilia\\AzurPromilia.exe' >/dev/null; then
    adopt="$(head -1 "$PLAY_OPEN" 2>/dev/null)"; [[ "$adopt" =~ ^[0-9]+$ ]] || adopt=""
  fi
  [ -n "$adopt" ] || play_close   # 지난번 감시가 갑자기 끝나서 남은 판이 있으면 마지막으로 본 때로 닫아요
  sleep 4   # 넥슨 플러그 프로세스가 뜰 때까지
  local noted=""
  # 충돌 기록은 이번 감시 동안 덧붙는 것만 봐요. 5MB가 넘으면 새로 시작해요.
  if [ "$(crash_size)" -gt 5242880 ]; then mv -f "$CRASH_TXT" "$CRASH_TXT.old" 2>/dev/null; fi
  local crash_mark; crash_mark="$(crash_size)"
  local frames_mark=0   # 이번 판이 시작될 때 넥슨 플러그 기록의 크기 (프레임 기록은 여기서부터 골라요)
  # 넥슨 플러그가 한 번 안 보였다고 바로 끝내지 않아요. 예전에는 3초마다 한 번 확인에서 못 찾으면 감시가 끝나서, 넥슨 플러그가
  # 스스로 다시 켜지거나 잠깐 넘겨주는 사이에 감시가 사라지고 그 뒤 "게임이 끝나면"(Wine 끄기)이 안 먹었어요 (0.6.6.2까지).
  # 이제 Wine이 떠 있는 동안은 넥슨 플러그가 안 보여도 게임을 계속 보고, 게임이 끝나면 "게임이 끝나면"도 그대로 해요.
  # 게임도 넥슨 플러그도 PLUG_MISS_MAX번(약 12초) 연달아 안 보이거나 Wine이 꺼지면 끝나요.
  local plug_miss=0 plug_up=""
  while :; do
    plug_up=""; our_pgrep 'C:\\Nexon\\NexonPlug\\NexonPlug.exe' >/dev/null && plug_up=1
    if [ -n "$plug_up" ]; then
      plug_miss=0
      cur_ws="$(wineserver_pid)"
      # 감시가 도는 사이 Wine이 꺼졌다 새로 켜졌어요 (끄고 바로 게임시작). 지난 Wine의 판은 정리하고 새 Wine을 처음부터 봐요.
      # 그대로 두면 새 넥슨 플러그를 지난 판의 상태로 보고 "게임이 끝나면"을 새 세션에 해 버려요.
      if [ -n "$noted" ] && [ -n "$cur_ws" ] && [ "$cur_ws" != "$ws" ]; then
        if [ -n "$last" ]; then
          game_ended_note "$started" "$(stat -f %m "$PLAY_OPEN" 2>/dev/null || date +%s)" "$hung" "$crash_mark"
          frames_save "$started" "$frames_mark" "$last"
        fi
        play_close; game_mode_force_end; rm -f "$HANG_FLAG"
        last=""; noted=""; stalled=0; low=0; hung=0; stall_noted=0; plug_req=""; plug_hidden=""; adopt=""
        net_seen=""; net_since=0; net_done=""; net_host=""; crash_mark="$(crash_size)"
      fi
      # 넥슨 플러그가 이 wineserver에서 돌았다고 적어 둬요 (plug_session_leftover가 봐요)
      if [ -z "$noted" ]; then ws="$cur_ws"; echo "$ws" > "$PLUG_SERVER" 2>/dev/null || true; noted=1; fi
    elif [ "$(cmd_running)" = no ]; then
      break   # Wine이 통째로 꺼졌어요 (런처의 종료 등)
    fi
    g="$(our_pgrep 'C:\\Nexon\\AzurPromilia\\AzurPromilia.exe' | head -1)"
    if [ -n "$g" ] || [ -n "$last" ]; then
      plug_miss=0
    elif [ -z "$plug_up" ]; then
      plug_miss=$((plug_miss + 1))
      [ "$plug_miss" -ge "$PLUG_MISS_MAX" ] && break
      sleep 3; continue
    fi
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
      if [ "$g" != "$last" ]; then last="$g"; started=$now; [ -n "$adopt" ] && { started="$adopt"; adopt=""; }; done_at=""; stalled=0; low=0; hung=0; stall_noted=0; focused=""; rm -f "$HANG_FLAG"; frames_mark="$(stat -f %z "$LOG_DIR/nexonplug.log" 2>/dev/null || echo 0)"; game_mode_force_begin; versions_note "게임 시작" & fi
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
        rm -f "$HANG_FLAG"; fg_self
        AZUR_STOP_WHY=net cmd_stop >/dev/null 2>&1
        watch_release   # 새 게임시작이 새 감시를 띄울 수 있게 (이 감시는 곧 끝나요)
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
      if [ "$t" = 1 ]; then fg_self; game_ended_cleanup 1; watch_release; exit 0; fi
      case "$(setting after_game)" in
        restore) [ -f "$PLUGMIN" ] && plugmin_run /restore ;;
        quit) fg_self; cmd_stop >/dev/null 2>&1; watch_release; exit 0 ;;   # 번호 파일은 다 끈 뒤에 지워요 (그사이 watch_heal이 감시를 또 띄우지 않게)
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
  watch_release; rm -f "$LOGIN_NEEDED" "$SAFE_SESSION"   # 넥슨 플러그가 꺼졌어요
}
