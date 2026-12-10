# shellcheck shell=bash disable=SC2034  # 여기서 정한 변수는 azurctl.sh와 다른 lib 파일이 써요
# azurctl.sh가 불러와요 (혼자 실행하지 않아요): 저장 공간 정리.
# 변수와 도우미 함수(say, die, safe_rm, engine_spec 등)는 azurctl.sh와 lib/engine.sh에 있어요.

# 지워도 되는 것만 골라요. 지금 쓰는 런타임·엔진 꾸러미, 최근 진단, 지금 엔진의 셰이더 캐시, 게임, 설정은 건드리지 않아요.
#   cleanup              항목마다 한 줄: "item <이름> <바이트> <설명>" (앱이 읽어요), 마지막 줄 "total <바이트>"
#   cleanup --apply [이름...]   그 항목(안 주면 모두)을 지워요
CLEAN_LOG_DAYS=7

clean_paths() { # <항목 이름>  그 항목에서 지울 경로를 한 줄에 하나씩
  local f e keep=""
  case "$1" in
    runtime)   # 지금 런타임이 아닌 런타임 압축 (런타임을 업데이트하면 옛 것이 남아요)
      for f in "$APP_HOME"/cache/azur-runtime-*.tar.xz; do
        [ -e "$f" ] && [ "$f" != "$APP_HOME/cache/$RUNTIME_NAME.tar.xz" ] && echo "$f"
      done ;;
    engines)   # 지금 런타임에 맞는 엔진 꾸러미가 아닌 것 (받아 둔 것과 engine-packages에 직접 넣어 둔 것)
      # 직접 넣어 둔 꾸러미도 이름이 지금 엔진의 꾸러미와 다르면 지금 런타임에서는 쓸 수 없어요 (체크섬이 맞아야 깔아요).
      for e in lite test dxmt d3dmetal; do engine_spec "$e" 2>/dev/null && keep="$keep|$(basename "$E_FILE")"; done
      for f in "$APP_HOME"/cache/azur-engine-overlay-*.tar.xz "$ENGINE_LOCAL_DIR"/azur-engine-overlay-*.tar.xz; do
        [ -e "$f" ] || continue
        case "$keep|" in *"|$(basename "$f")|"*) ;; *) echo "$f" ;; esac
      done ;;
    logs)      # 며칠 지난 굳음·충돌 진단과 프레임 기록 (최근 것은 문제 보고에 쓰니 남겨요)
      find "$LOG_DIR" -maxdepth 1 -type f \( -name 'hang-*.txt' -o -name 'crash-*.txt' -o -name 'frames-*' \) \
        -mtime +"$CLEAN_LOG_DAYS" 2>/dev/null ;;
    shaders)   # DXMT 셰이더 캐시 가운데 가장 최근에 쓴 버전이 아닌 것 (DXMT 버전마다 따로 쌓여요)
      local d newest
      while IFS= read -r d; do
        [ -d "$d" ] || continue
        # shellcheck disable=SC2012  # 이름은 shaders_<숫자>.db* 모양이에요
        newest="$(ls -1t "$d"/shaders_*.db 2>/dev/null | head -1)"
        [ -n "$newest" ] || continue
        for f in "$d"/shaders_*.db*; do
          [ -e "$f" ] || continue
          case "$f" in "$newest"|"$newest"-*) ;; *) echo "$f" ;; esac
        done
      done < <(shader_cache_dirs)
      ;;
    leftovers) # 예전 런처가 남긴 업데이트 폴더, Mono를 바꿀 때 남은 것
      [ -d "$APP_HOME/.update" ] && echo "$APP_HOME/.update"
      for f in "$APP_HOME"/.mono-keep-*; do [ -e "$f" ] && echo "$f"; done
      ;;
  esac
  return 0
}

clean_label() {
  case "$1" in
    runtime) echo "지금 쓰지 않는 옛 런타임 압축" ;;
    engines) echo "지금 런타임에 맞지 않는 옛 엔진 꾸러미" ;;
    logs) echo "${CLEAN_LOG_DAYS}일 지난 굳음·충돌 진단과 프레임 기록" ;;
    shaders) echo "지금 엔진이 쓰지 않는 옛 DXMT 셰이더 캐시" ;;
    leftovers) echo "예전 런처가 남긴 임시 폴더" ;;
  esac
}

clean_bytes() { # 경로들(표준 입력)의 크기 합 (바이트)
  local p n=0 k
  while IFS= read -r p; do
    [ -e "$p" ] || continue
    k="$(du -sk "$p" 2>/dev/null | awk '{print $1}')"
    n=$((n + ${k:-0} * 1024))
  done
  echo "$n"
}

CLEAN_ITEMS="runtime engines logs shaders leftovers"
cmd_cleanup() {
  local apply=0 items="" i b total=0 p
  if [ "${1:-}" = --apply ]; then apply=1; shift; items="$*"; fi
  [ -n "$items" ] || items="$CLEAN_ITEMS"
  for i in $items; do
    case " $CLEAN_ITEMS " in *" $i "*) ;; *) die "모르는 항목이에요: $i" ;; esac
  done
  if [ "$apply" = 1 ]; then
    [ "$(cmd_running)" = no ] || die "넥슨 플러그나 게임이 켜져 있어요. 모두 종료한 뒤 정리해 주세요."
    for i in $items; do
      b="$(clean_paths "$i" | clean_bytes)"
      while IFS= read -r p; do
        [ -n "$p" ] || continue
        if [ -d "$p" ]; then safe_rm "$p"; else rm -f "$p"; fi
      done < <(clean_paths "$i")
      total=$((total + b))
    done
    echo "정리했어요: $(clean_human "$total")"
    return 0
  fi
  for i in $items; do
    [ -n "$(clean_paths "$i")" ] || continue
    b="$(clean_paths "$i" | clean_bytes)"
    echo "item $i $b $(clean_label "$i")"
    total=$((total + b))
  done
  echo "total $total"
}

clean_human() { awk -v b="$1" 'BEGIN { if (b >= 1073741824) printf "%.1fGB", b / 1073741824; else printf "%.0fMB", b / 1048576 }'; }
