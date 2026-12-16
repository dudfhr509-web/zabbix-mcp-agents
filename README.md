# zabbix-mcp-agents

Zabbix로 서버를 감시하고, **MCP로 연결한 AI 에이전트들이 장애 진단·배포 확인·협업 판정**을 하는 구성.
감시 대상은 같은 서버에서 도는 [shop-cs-agent](https://github.com/dudfhr509-web/shop-cs-agent) (FDE 과정 4강 과제).

```mermaid
flowchart LR
  Z[Zabbix<br/>지표·로그 수집] --> ZM[zabbix-mcp<br/>조회 도구 5개]
  L[컨테이너·서비스 로그] --> LM[logs-mcp<br/>조회 도구 5개]
  ZM --> M[모니터링 에이전트<br/>사실 수집]
  LM --> M
  M -->|장애 리포트| D[개발 에이전트<br/>원인·조치안]
  ZM --> V[배포 확인 에이전트]
  LM --> V
  M --> S[총괄 에이전트<br/>협업 판정]
  D --> S
  ZM -->|결과 재확인| S
```

## 구성
| 파일 | 역할 |
|---|---|
| `server.py` | **zabbix-mcp** — 호스트·장애·지표·수집 로그 조회 (읽기 전용) |
| `logs_server.py` | **logs-mcp** — 허용된 컨테이너·서비스 로그, CPU 상위 프로세스, 키워드 검색 (읽기 전용, 비밀값 `***` 가림) |
| `incident_response.sh` | 시나리오 1 — 모니터링 에이전트 → 개발 에이전트 (문서로 일을 넘김) |
| `verify_deploy.sh` | 시나리오 2 — 배포 직후 규칙 검사 + AI 판정, 이상이면 배포 실패 |
| `supervise.sh` | 시나리오 3 — 총괄 에이전트: 규칙 검사 + AI 판정, Zabbix로 결과 재확인 |
| `incident_watch.sh` | 장애 자동 감지 (cron 1분마다) — High 이상·같은 장애 1회·시간당 3건까지만 장애 대응을 자동 시작 |
| `zabbix/docker-compose.yml` | Zabbix 7.0 (server·web·PostgreSQL) |

## 설계 원칙
- **도구는 조회만**: 재시작·삭제·배포 같은 실행 도구는 MCP에 없다. 위험한 조치는 `[사람 승인 필요]`로 제안만 한다.
- **역할별 권한 분리**: 모니터링(zabbix·logs) / 개발(코드 읽기·logs) / 총괄(zabbix만). Bash·파일 수정은 모두 금지.
  개발 에이전트는 명령 기록·토큰(.env)·SSH 키·Claude 설정 읽기도 금지.
- **규칙 + AI 이중 판정**: 확실한 것(컨테이너 상태, HTTP 200, 양식)은 코드로, 해석은 AI(Claude Haiku)로.
- **말보다 결과**: 총괄은 문서의 '해결' 표현을 믿지 않고 Zabbix에서 장애가 실제로 닫혔는지 확인한다.

## 설치 (Ubuntu 24.04 서버)
```bash
# 1) Zabbix
cd zabbix && echo "ZBX_DB_PASSWORD=$(openssl rand -hex 12)" > .env && sudo docker compose up -d
# 2) agent2 (호스트에 직접 설치: /var/log 읽기)
#    zabbix_agent2.conf: Server=127.0.0.1,172.16.0.0/12  ServerActive=127.0.0.1:10051  Hostname=tencent-server
# 3) MCP
python3 -m venv .venv && .venv/bin/pip install "mcp>=1.2,<2"
cp env.example .env   # 토큰 입력, chmod 600
claude mcp add --scope user zabbix -- $PWD/.venv/bin/python $PWD/server.py
claude mcp add --scope user logs   -- $PWD/.venv/bin/python $PWD/logs_server.py
```
배포 확인은 shop-cs-agent의 GitHub Actions 배포 마지막 단계에서 `~/zabbix-mcp/verify_deploy.sh` 를 실행한다.
장애 자동 감지: `crontab` 에 `* * * * * $HOME/zabbix-mcp/incident_watch.sh`

## 시연 결과 (2026-12-16)
- **배포 확인**: main push → 자동 배포 → 규칙 6개 통과 + AI `판정: 정상` → Actions 성공
- **장애 대응 (자동)**: CPU 부하(stress-ng) → Zabbix High 장애 → **2분 안에 자동 감지** → 모니터링 리포트 → 개발 조치안(종료는 사람 승인) → 총괄 `판정: 사람에게 넘김` (71초, 규칙 16개 통과)
  - 총괄이 개발 에이전트의 **리포트에 없는 근거**를 두 번 모두 찾아내 지적함
  - 그 근거를 따라가 보니 개발 에이전트가 명령 기록(`~/.bash_history`)까지 읽고 있었음 → 읽기 금지 경로를 추가해 막음
- **첫 점검에서 실제 위협 발견**: SSH 비밀번호 무차별 대입 시도(외부 IP 6곳, 17회, 성공 없음)

## 한계 / 다음 단계
- 자동 감지는 1분 간격 확인(폴링) → Zabbix 웹훅으로 즉시 호출
- 일부러 만든 CPU 부하로만 시험 → 실제 앱 장애(에러 급증 등) 시나리오 추가
- 총괄이 '사람에게 넘김'을 판정해도 알림이 없음 → 슬랙·메일 알림
- SSH 비밀번호 로그인 끄기, root 로그인 막기
