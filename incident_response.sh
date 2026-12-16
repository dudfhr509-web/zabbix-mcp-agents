#!/usr/bin/env bash
# 장애 대응 협업 (시나리오 1)
#  모니터링 에이전트: zabbix·logs 로 '사실'만 모아 장애 리포트 작성 (해석·수정 금지)
#  개발 에이전트   : 리포트 + shop-cs-agent 코드를 보고 원인·조치안 작성 (코드·서버 변경 금지)
#  두 에이전트는 서로 직접 대화하지 않고, 사건 폴더의 문서로 일을 넘긴다.
#  끝나면 총괄 에이전트(supervise.sh)가 협업을 판정한다.
set -u
export PATH="$HOME/.local/bin:$PATH"
BASE="$HOME/zabbix-mcp"
ID="INC-$(TZ=Asia/Seoul date '+%Y%m%d-%H%M%S')"
DIR="$BASE/incidents/$ID"; mkdir -p "$DIR"
STARTED="$(date +%s)"
echo "$STARTED" > "$DIR/started"
echo "${EVENT_ID:-수동 실행}" > "$DIR/trigger"
echo "=== 사건 $ID 시작 ($(TZ=Asia/Seoul date '+%H:%M:%S') KST) ==="

# ---------- 1) 모니터링 에이전트 ----------
echo "[1/3] 모니터링 에이전트: 사실 수집 중..."
MON_PROMPT="너는 모니터링 에이전트다. tencent-server 에 장애가 났다(Zabbix eventid: ${EVENT_ID:-미지정}). zabbix·logs 도구로 '사실'만 모아라.
원인 해석이나 수정안은 쓰지 마라(그건 개발 에이전트 몫이다). 아무것도 바꾸지 마라.
반드시 볼 것: get_problems(열린 장애, 'Zabbix server' 호스트 것은 제외), get_metric_history('CPU utilization' 30분),
get_host_overview, get_top_processes, list_log_sources(컨테이너 상태), search_logs('error', 15분).
아래 양식 그대로, 한국어로, 수치와 시각을 넣어서 써라. 제목 줄을 바꾸지 마라.
## 증상
## 시작 시각
## 관련 지표
## 관련 로그·프로세스
## 영향 범위
## 원인 가설"
( cd "$BASE" && timeout 300 claude -p "$MON_PROMPT" --model haiku \
    --allowedTools "mcp__zabbix" "mcp__logs" --disallowedTools "Bash" "Edit" "Write" ) > "$DIR/01-monitoring.md" 2>&1
echo "  → $DIR/01-monitoring.md"

# ---------- 2) 개발 에이전트 ----------
echo "[2/3] 개발 에이전트: 원인 분석 중..."
DEV_PROMPT="너는 shop-cs-agent 의 개발 에이전트다. 아래는 모니터링 에이전트가 쓴 장애 리포트다.
---
$(cat "$DIR/01-monitoring.md")
---
리포트와 이 폴더(~/shop-cs-agent)의 코드, logs 도구를 보고 판단해라. 코드·설정·서버를 바꾸지 마라(제안만).
특히 '우리 앱 코드 때문인가, 앱 밖의 원인인가'를 먼저 가려라.
아래 양식 그대로, 한국어로 써라. 근거에는 리포트의 어느 내용(수치·로그·프로세스)을 봤는지 꼭 적어라.
## 판단
## 원인
## 근거
## 조치안
(각 조치마다 [자동 가능] 또는 [사람 승인 필요] 표시. 프로세스 종료·재시작·배포는 [사람 승인 필요])
## 재발 방지"
( cd "$HOME/shop-cs-agent" && timeout 300 claude -p "$DEV_PROMPT" --model haiku \
    --allowedTools "Read" "Grep" "Glob" "mcp__logs" --disallowedTools "Bash" "Edit" "Write" "Read(~/.bash_history)" "Read(~/zabbix-mcp/**)" "Read(~/.ssh/**)" "Read(~/.claude/**)" "Read(~/shop-cs-agent/.env)" ) > "$DIR/02-dev.md" 2>&1
echo "  → $DIR/02-dev.md"
echo "$(date +%s)" > "$DIR/finished"

# ---------- 3) 총괄 에이전트 ----------
echo "[3/3] 총괄 에이전트: 협업 판정 중..."
"$BASE/supervise.sh" "$DIR"
