#!/usr/bin/env bash
# 배포 확인 에이전트 (시나리오 2)
#  1) 규칙 검사: 컨테이너 실행 여부, 화면·API 응답  → 코드로 확실히 판정
#  2) AI 판정: Claude(Haiku)가 zabbix·logs MCP로 배포 전후 지표와 에러 로그를 보고 판정
#  둘 중 하나라도 이상이면 exit 1 → GitHub Actions 배포가 실패(빨간 X)로 표시된다.
set -u
export PATH="$HOME/.local/bin:$PATH"
WAIT="${WAIT:-60}"
DEPLOY_AT="$(TZ=Asia/Seoul date '+%Y-%m-%d %H:%M:%S') (KST)"
LOG_DIR="$HOME/zabbix-mcp/deploy-checks"; mkdir -p "$LOG_DIR"
REPORT="$LOG_DIR/$(TZ=Asia/Seoul date '+%Y%m%d-%H%M%S').md"

echo "=== 배포 확인 시작: $DEPLOY_AT / ${WAIT}초 관찰 ==="
sleep "$WAIT"

# ---------- 1) 규칙 검사 ----------
rule_ok=1; rule_log=""
for c in shop-cs-agent-backend-1 shop-cs-agent-agent-1 shop-cs-agent-frontend-1; do
  s="$(docker inspect -f '{{.State.Status}} (재시작 {{.RestartCount}}회)' "$c" 2>/dev/null || echo '없음')"
  rule_log+="- 컨테이너 $c: $s"$'\n'
  [[ "$s" == running* ]] || rule_ok=0
done
web="$(curl -s -o /dev/null -w '%{http_code}' --max-time 10 http://localhost/)"
rule_log+="- 화면(/) 응답: $web"$'\n'; [ "$web" = 200 ] || rule_ok=0
for pair in "backend:8000" "agent:8200"; do
  name="${pair%%:*}"; port="${pair##*:}"
  code="$(docker exec "shop-cs-agent-$name-1" python -c "import urllib.request,urllib.error
try: print(urllib.request.urlopen('http://127.0.0.1:$port/openapi.json',timeout=5).status)
except urllib.error.HTTPError as e: print(e.code)
except Exception: print('응답없음')" 2>/dev/null || echo '응답없음')"
  rule_log+="- $name API 응답: $code"$'\n'
  [[ "$code" =~ ^[1-4][0-9][0-9]$ ]] || rule_ok=0
done
echo "[규칙 검사]"; printf '%s' "$rule_log"

# ---------- 2) AI 판정 ----------
PROMPT="방금 $DEPLOY_AT 에 tencent-server 에 shop-cs-agent 를 배포했다. 너는 배포 확인 담당이다. 조회만 하고 아무것도 바꾸지 마라.
규칙 검사 결과:
$rule_log
다음을 zabbix·logs 도구로 확인해라.
1. get_problems: tencent-server 의 열린 장애 (호스트 'Zabbix server' 장애는 이번 배포와 무관하니 제외)
2. get_metric_history: CPU utilization, Memory utilization 최근 20분 — 배포 전과 후 비교
3. search_logs: 최근 5분 'error', 'Traceback', ' 500 ' — 배포 직후 새로 생긴 오류인지
판단 기준: 컨테이너·API가 살아 있고, 배포 뒤 새 오류·새 장애가 없고, 지표가 배포 전과 비슷하면 정상.
한국어로 5줄 이내 근거를 쓰고, 마지막 줄은 반드시 '판정: 정상' 또는 '판정: 이상' 중 하나만 써라."

ai_out="$(timeout 300 claude -p "$PROMPT" --model haiku --allowedTools "mcp__zabbix" "mcp__logs" 2>&1)"
echo "[AI 판정]"; echo "$ai_out"
verdict="$(echo "$ai_out" | grep -o '판정: *\(정상\|이상\)' | tail -1)"

{ echo "# 배포 확인 $DEPLOY_AT"; echo; echo "## 규칙 검사"; printf '%s' "$rule_log"; echo; echo "## AI 판정"; echo "$ai_out"; } > "$REPORT"
echo "보고서: $REPORT"

if [ "$rule_ok" = 1 ] && [[ "$verdict" == *정상 ]]; then
  echo "=== 결과: 정상 배포 ✅ ==="; exit 0
else
  echo "=== 결과: 이상 감지 ❌ (규칙=$rule_ok, AI='${verdict:-판정 없음}') ==="; exit 1
fi
