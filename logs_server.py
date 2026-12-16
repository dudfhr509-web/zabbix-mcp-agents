"""logs-mcp: 장애 진단에 필요한 서버 로그를 '조회 전용'으로 제공하는 MCP 서버.
- 허용 목록에 있는 컨테이너·서비스 로그만 읽는다 (재시작·삭제 같은 쓰기 명령 없음).
- 로그에 섞인 토큰·비밀번호·키는 *** 로 가려서 돌려준다.
"""
import re, subprocess
from mcp.server.fastmcp import FastMCP

CONTAINERS = {
    "backend": "shop-cs-agent-backend-1", "agent": "shop-cs-agent-agent-1",
    "frontend": "shop-cs-agent-frontend-1", "zabbix-server": "zabbix-zabbix-server-1",
    "zabbix-web": "zabbix-zabbix-web-1", "zabbix-db": "zabbix-postgres-1",
}
UNITS = {"zabbix-agent2": "zabbix-agent2", "docker": "docker", "ssh": "ssh"}
MAX_LINES, MAX_CHARS = 300, 20000
SECRET = re.compile(
    r"(?i)((?:api[_-]?key|token|secret|password|passwd|authorization)[\"']?\s*[:=]\s*[\"']?(?:Bearer\s+)?)[^\s\"',}]+"
    r"|(Bearer\s+)[A-Za-z0-9._\-]+|\bsk-[A-Za-z0-9_\-]{10,}")

mcp = FastMCP("logs")


def _mask(text: str) -> str:
    return SECRET.sub(lambda m: (m.group(1) or m.group(2) or "") + "***", text)


def _run(cmd: list[str]) -> str:
    r = subprocess.run(cmd, capture_output=True, text=True, timeout=20)
    out = (r.stdout or "") + (r.stderr or "")
    if r.returncode != 0 and not out.strip():
        raise RuntimeError(f"로그를 읽지 못했습니다 (코드 {r.returncode}).")
    return out


def _clip(text: str, keyword: str | None) -> str:
    lines = text.splitlines()
    if keyword:
        k = keyword.lower()
        lines = [l for l in lines if k in l.lower()]
    text = _mask("\n".join(lines[-MAX_LINES:]))
    return text[-MAX_CHARS:] if text else "(해당 로그 없음)"


@mcp.tool()
def list_log_sources() -> dict:
    """읽을 수 있는 로그 목록(컨테이너·서비스)과 컨테이너 실행 상태."""
    ps = _run(["docker", "ps", "-a", "--format", "{{.Names}}\t{{.Status}}"])
    status = dict(l.split("\t", 1) for l in ps.splitlines() if "\t" in l)
    return {"컨테이너": {k: f"{v} ({status.get(v, '없음')})" for k, v in CONTAINERS.items()},
            "서비스": list(UNITS)}


@mcp.tool()
def get_container_logs(name: str, minutes: int = 30, keyword: str | None = None) -> str:
    """컨테이너 로그. name: backend, agent, frontend, zabbix-server, zabbix-web, zabbix-db.
    keyword를 주면 그 단어가 들어간 줄만(대소문자 무시)."""
    if name not in CONTAINERS:
        raise ValueError(f"허용되지 않은 이름입니다. 가능: {', '.join(CONTAINERS)}")
    out = _run(["docker", "logs", "--timestamps", "--since", f"{int(minutes)}m",
                "--tail", "2000", CONTAINERS[name]])
    return _clip(out, keyword)


@mcp.tool()
def get_service_logs(unit: str, minutes: int = 30, keyword: str | None = None) -> str:
    """서버 서비스 로그(journalctl). unit: zabbix-agent2, docker, ssh."""
    if unit not in UNITS:
        raise ValueError(f"허용되지 않은 서비스입니다. 가능: {', '.join(UNITS)}")
    out = _run(["journalctl", "-u", UNITS[unit], "--since", f"-{int(minutes)}min",
                "--no-pager", "-o", "short-iso", "-n", "2000"])
    return _clip(out, keyword)


@mcp.tool()
def get_top_processes(limit: int = 10) -> str:
    """CPU를 많이 쓰는 프로세스 목록(ps). 읽기 전용. 장애 원인 프로세스를 찾을 때 쓴다."""
    out = _run(["ps", "-eo", "pid,user,%cpu,%mem,etime,comm,args", "--sort=-%cpu"])
    lines = out.splitlines()[: max(2, min(int(limit), 30)) + 1]
    return _mask("\n".join(l[:200] for l in lines))


@mcp.tool()
def search_logs(keyword: str, minutes: int = 60) -> dict:
    """모든 허용 컨테이너 로그에서 keyword가 들어간 줄을 찾는다 (예: error, 500, timeout)."""
    result = {}
    for name in CONTAINERS:
        try:
            text = get_container_logs(name, minutes, keyword)
        except Exception as e:
            text = f"(읽기 실패: {e})"
        if text != "(해당 로그 없음)":
            result[name] = text[-4000:]
    return result or {"결과": f"최근 {minutes}분 동안 '{keyword}'가 들어간 로그 없음"}


if __name__ == "__main__":
    mcp.run()
