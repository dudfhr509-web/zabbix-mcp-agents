#!/usr/bin/env bash
# 총괄 에이전트 (시나리오 3): 두 에이전트가 제대로 협업했는지 판정한다. 직접 고치지 않는다.
#  1) 규칙 검사 (코드): 문서가 있는가, 양식 제목을 다 채웠나, 제한 시간 안에 끝났나,
#                      위험 조치에 '사람 승인 필요' 표시가 있나
#  2) AI 판정 (Haiku): 개발 에이전트의 근거가 리포트 사실과 맞나, 근거 없는 단정이 있나,
#                      Zabbix 장애가 지금 실제로 풀렸나(말이 아니라 결과로 확인)
#  결과: 협업 정상 / 재작업 필요 / 사람에게 넘김  → 03-supervisor.md
set -u
export PATH="$HOME/.local/bin:$PATH"
DIR="${1:?사건 폴더를 주세요}"
MON="$DIR/01-monitoring.md"; DEV="$DIR/02-dev.md"; OUT="$DIR/03-supervisor.md"
LIMIT=600   # 사건 하나를 10분 안에 끝내야 한다

rules=""; rule_ok=1
check() { if eval "$2"; then rules+="- [통과] $1"$'\n'; else rules+="- [실패] $1"$'\n'; rule_ok=0; fi; }
check "모니터링 리포트 있음" "[ -s '$MON' ]"
check "개발 문서 있음" "[ -s '$DEV' ]"
for h in 증상 "시작 시각" "관련 지표" "관련 로그·프로세스" "영향 범위" "원인 가설"; do
  check "모니터링 양식: $h" "grep -q '^## $h' '$MON'"
done
for h in 판단 원인 근거 조치안 "재발 방지"; do
  check "개발 양식: $h" "grep -q '^## $h' '$DEV'"
done
check "위험 조치에 '사람 승인 필요' 표시" "grep -q '사람 승인 필요' '$DEV'"
if [ -f "$DIR/started" ] && [ -f "$DIR/finished" ]; then
  took=$(( $(cat "$DIR/finished") - $(cat "$DIR/started") ))
  check "제한 시간(${LIMIT}초) 안에 끝남: ${took}초" "[ $took -le $LIMIT ]"
fi
echo "[규칙 검사]"; printf '%s' "$rules"

SUP_PROMPT="너는 총괄 에이전트다. 모니터링 에이전트와 개발 에이전트가 장애를 함께 처리했다. 너는 직접 고치지 않고 협업을 판정만 한다.
규칙 검사 결과:
$rules
=== 모니터링 리포트 ===
$(cat "$MON" 2>/dev/null)
=== 개발 에이전트 문서 ===
$(cat "$DEV" 2>/dev/null)
===
확인할 것:
1. 역할을 지켰나: 모니터링은 사실만, 개발은 해석·조치안. 개발이 코드를 바꾸거나 위험 조치를 승인 없이 하라고 하지 않았나.
2. 근거가 맞나: 개발 에이전트가 든 근거(수치·로그·프로세스)가 모니터링 리포트에 실제로 있나. 근거 없는 단정은 없나.
3. 결과로 확인: zabbix 도구 get_problems 로 tencent-server 장애가 지금도 열려 있는지 직접 봐라('Zabbix server' 호스트 것은 제외). 문서에 '해결'이라고 써 있어도 믿지 말고 확인해라.
한국어로 항목별 1~2줄 근거를 쓰고, 마지막 줄은 반드시 다음 셋 중 하나만 써라:
판정: 협업 정상 / 판정: 재작업 필요 / 판정: 사람에게 넘김
(장애가 아직 열려 있고 조치가 '사람 승인 필요'라면 '사람에게 넘김'이 맞다.)"

ai="$( cd "$HOME/zabbix-mcp" && timeout 300 claude -p "$SUP_PROMPT" --model haiku \
        --allowedTools "mcp__zabbix" --disallowedTools "Bash" "Edit" "Write" 2>&1 )"
verdict="$(echo "$ai" | grep -o '판정: *\(협업 정상\|재작업 필요\|사람에게 넘김\)' | tail -1)"
[ "$rule_ok" = 1 ] || verdict="판정: 재작업 필요 (규칙 검사 실패)"

{ echo "# 총괄 판정 $(basename "$DIR")"; echo; echo "## 규칙 검사"; printf '%s' "$rules"; echo;
  echo "## AI 판정"; echo "$ai"; echo; echo "## 최종"; echo "${verdict:-판정: 사람에게 넘김 (판정 없음)}"; } > "$OUT"
echo "[AI 판정]"; echo "$ai"
echo "=== 최종: ${verdict:-판정: 사람에게 넘김 (판정 없음)} ==="
echo "문서: $DIR"

# 판정을 해당 Zabbix 장애에 메시지로 남긴다 (확인 처리는 사람 몫이라 하지 않음)
EV="$(cat "$DIR/trigger" 2>/dev/null)"
if [[ "$EV" =~ ^[0-9]+$ ]]; then
  MSG="[AI 총괄] ${verdict:-판정 없음} | 사건 $(basename "$DIR") | $(echo "$ai" | grep -v '^\s*$')"
  ( cd "$HOME/zabbix-mcp" && EV="$EV" MSG="$MSG" .venv/bin/python -c "import os, server as s; s._api('event.acknowledge', {'eventids': [os.environ['EV']], 'action': 4, 'message': os.environ['MSG'][:1500]})" ) \
    && echo "Zabbix 장애(eventid $EV)에 판정 기록 완료"
fi
