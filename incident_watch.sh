#!/usr/bin/env bash
# 장애 자동 감지 → 장애 대응 에이전트 자동 호출 (cron 으로 1분마다 실행)
#  - tencent-server 의 심각도 High 이상, 아직 '확인' 안 된 장애만
#  - 같은 장애(eventid)는 한 번만, 1시간에 최대 3건 (사용량 보호)
#  - 이미 대응 중이면 건너뜀 (동시에 두 번 안 돎)
set -u
BASE="$HOME/zabbix-mcp"; STATE="$BASE/state"; mkdir -p "$STATE" "$BASE/incidents"
exec 9>"$STATE/watch.lock"; flock -n 9 || exit 0

ids="$(cd "$BASE" && .venv/bin/python -c "
import server
for p in server.get_problems(min_severity=4):
    if p['host'] == 'tencent-server' and not p['확인됨']:
        print(p['eventid'])
" 2>>"$STATE/watch.log")" || exit 0

for id in $ids; do
  grep -qx "$id" "$STATE/handled" 2>/dev/null && continue
  recent=$(find "$BASE/incidents" -maxdepth 1 -name 'INC-*' -mmin -60 | wc -l)
  if [ "$recent" -ge 3 ]; then
    echo "$(date '+%F %T') 1시간 한도(3건) 초과 → eventid=$id 건너뜀" >> "$STATE/watch.log"; continue
  fi
  echo "$id" >> "$STATE/handled"
  echo "$(date '+%F %T') eventid=$id 감지 → 자동 대응 시작" >> "$STATE/watch.log"
  EVENT_ID="$id" "$BASE/incident_response.sh" >> "$STATE/watch.log" 2>&1
  echo "$(date '+%F %T') eventid=$id 자동 대응 끝" >> "$STATE/watch.log"
done
