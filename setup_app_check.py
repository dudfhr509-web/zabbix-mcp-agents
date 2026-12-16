"""실제 앱 장애 감지 설정: 쇼핑몰 API 응답 코드 항목 + 5xx 트리거(High)를 tencent-server 에 추가한다.
서버에서: PYTHONPATH=~/zabbix-mcp ~/zabbix-mcp/.venv/bin/python setup_app_check.py  (이미 있으면 그대로 둠)"""
import server as s

hid = s._hostid("tencent-server")
key = r'web.page.regexp[127.0.0.1,/api/health,80,"HTTP/1.1 ([0-9]+)",,\1]'
ex = s._api("item.get", {"hostids": [hid], "filter": {"key_": key}, "output": ["itemid"]})
iid = ex[0]["itemid"] if ex else s._api("item.create", {
    "hostid": hid, "name": "shop API status code", "key_": key,
    "type": 7, "value_type": 3, "delay": "30s", "timeout": "15s"})["itemids"][0]  # 백엔드 다운 시 502가 3초 넘게 걸려 timeout 15s
print("item", iid)
name = "[앱] 쇼핑몰 API 오류 응답 (5xx)"
tx = s._api("trigger.get", {"hostids": [hid], "filter": {"description": name}, "output": ["triggerid"]})
tid = tx[0]["triggerid"] if tx else s._api("trigger.create", {
    "description": name, "expression": f"last(/tencent-server/{key})>=500", "priority": 4})["triggerids"][0]
print("trigger", tid)
