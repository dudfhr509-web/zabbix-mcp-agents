"""zabbix-mcp: Zabbix 정보를 AI 에이전트에게 '조회 전용' 도구로 제공하는 MCP 서버."""
import json, os, time, urllib.request
from datetime import datetime, timedelta, timezone
from pathlib import Path
from mcp.server.fastmcp import FastMCP

KST = timezone(timedelta(hours=9))
SEVERITY = ["미분류", "정보", "경고", "보통", "높음", "재해"]

env = Path(__file__).with_name(".env")
if env.exists():
    for line in env.read_text(encoding="utf-8").splitlines():
        line = line.strip()
        if line and not line.startswith("#") and "=" in line:
            k, v = line.split("=", 1)
            os.environ.setdefault(k.strip(), v.strip())
URL = os.environ.get("ZABBIX_URL", "http://127.0.0.1:8080/api_jsonrpc.php")
TOKEN = os.environ.get("ZABBIX_TOKEN", "")
mcp = FastMCP("zabbix")

def _api(method, params):
    if not TOKEN:
        raise RuntimeError("ZABBIX_TOKEN이 없습니다. ~/zabbix-mcp/.env 를 확인하세요.")
    body = json.dumps({"jsonrpc": "2.0", "method": method, "params": params, "id": 1}).encode()
    req = urllib.request.Request(URL, data=body, headers={
        "Content-Type": "application/json-rpc", "Authorization": f"Bearer {TOKEN}"})
    with urllib.request.urlopen(req, timeout=10) as r:
        data = json.loads(r.read())
    if "error" in data:
        raise RuntimeError(f"Zabbix API 오류: {data['error'].get('data') or data['error']}")
    return data["result"]

def _ts(clock):
    return datetime.fromtimestamp(int(clock), KST).strftime("%Y-%m-%d %H:%M:%S")

def _hostid(host):
    hosts = _api("host.get", {"output": ["hostid"], "filter": {"host": [host]}})
    if not hosts:
        raise RuntimeError(f"호스트 '{host}'를 찾을 수 없습니다.")
    return hosts[0]["hostid"]

@mcp.tool()
def list_hosts() -> list[dict]:
    """Zabbix가 감시 중인 서버(호스트) 목록과 에이전트 연결 상태."""
    avail = {"0": "알 수 없음", "1": "연결됨", "2": "연결 안 됨"}
    return [{"host": h["host"], "감시": "켜짐" if h["status"] == "0" else "꺼짐",
             "에이전트": avail.get(h.get("active_available", "0"), "알 수 없음")}
            for h in _api("host.get", {"output": ["host", "status", "active_available"]})]

@mcp.tool()
def get_problems(min_severity: int = 0, limit: int = 20) -> list[dict]:
    """지금 열려 있는(해결 안 된) 장애 목록. min_severity: 0=전부 … 5=재해만."""
    problems = _api("problem.get", {"output": ["eventid", "name", "severity", "clock", "acknowledged"],
        "severities": list(range(min_severity, 6)), "sortfield": ["eventid"],
        "sortorder": "DESC", "limit": limit})
    if not problems:
        return []
    events = _api("event.get", {"output": ["eventid"], "eventids": [p["eventid"] for p in problems],
                                "selectHosts": ["host"]})
    host_of = {e["eventid"]: ", ".join(h["host"] for h in e.get("hosts", [])) for e in events}
    return [{"eventid": p["eventid"], "host": host_of.get(p["eventid"], ""), "장애": p["name"],
             "심각도": SEVERITY[int(p["severity"])], "시작": _ts(p["clock"]),
             "확인됨": p["acknowledged"] == "1"} for p in problems]

@mcp.tool()
def get_host_overview(host: str = "tencent-server") -> list[dict]:
    """서버의 핵심 지표(CPU·메모리·디스크·부하·가동 시간)의 최신 값."""
    items = _api("item.get", {"output": ["name", "lastvalue", "units", "lastclock"],
        "hostids": [_hostid(host)], "searchByAny": True, "sortfield": "name",
        "search": {"name": ["CPU utilization", "Memory utilization", "Available memory",
                            "Space utilization", "Load average", "uptime", "Number of processes"]}})
    return [{"지표": i["name"], "값": f"{i['lastvalue']} {i['units']}".strip(),
             "확인 시각": _ts(i["lastclock"]) if i["lastclock"] != "0" else "아직 없음"} for i in items]

@mcp.tool()
def get_metric_history(host: str, item_name: str, minutes: int = 60, limit: int = 60) -> dict:
    """특정 지표의 최근 기록. item_name 예: 'CPU utilization' (이름 일부만 써도 됨)."""
    items = _api("item.get", {"output": ["itemid", "name", "value_type", "units"],
        "hostids": [_hostid(host)], "search": {"name": item_name}, "limit": 1})
    if not items:
        raise RuntimeError(f"'{item_name}' 지표를 찾을 수 없습니다.")
    it = items[0]
    hist = _api("history.get", {"output": "extend", "itemids": [it["itemid"]],
        "history": int(it["value_type"]), "time_from": int(time.time()) - minutes * 60,
        "sortfield": "clock", "sortorder": "DESC", "limit": limit})
    return {"지표": it["name"], "단위": it["units"],
            "기록": [{"시각": _ts(h["clock"]), "값": h["value"]} for h in hist]}

@mcp.tool()
def get_recent_logs(host: str = "tencent-server", minutes: int = 60, limit: int = 50) -> list[dict]:
    """Zabbix가 수집한 로그 항목(예: syslog 오류 로그)의 최근 줄들."""
    items = _api("item.get", {"output": ["itemid", "name"], "hostids": [_hostid(host)],
                              "filter": {"value_type": "2"}})
    if not items:
        return []
    names = {i["itemid"]: i["name"] for i in items}
    hist = _api("history.get", {"output": "extend", "itemids": list(names), "history": 2,
        "time_from": int(time.time()) - minutes * 60, "sortfield": "clock",
        "sortorder": "DESC", "limit": limit})
    return [{"항목": names.get(h["itemid"], ""), "시각": _ts(h["clock"]), "내용": h["value"]} for h in hist]

if __name__ == "__main__":
    mcp.run()
