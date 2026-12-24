#!/usr/bin/env python3
"""Stand-in Jira + ADO for looking at the Jira screens: `python3 scripts/demo-fake-server.py 20123 [ok|ado401|slow]` (slow: 40 issues, 0.3 s per ADO call),
then `FOCUS_DEMO=1 FOCUS_FAKE=http://127.0.0.1:20123 FOCUS_PAGE=jira FOCUS_SHEET=import swift run`
(FOCUS_SHEET=import starts a scan; writing creates every issue but DEMO-3. FOCUS_SHEET=history opens the work item history, or FOCUS_PAGE=sources FOCUS_SHEET=mappings for the mappings opened up; add `-appPresence dock` if the saved presence is menu-bar only)."""
import json, sys, time
from http.server import BaseHTTPRequestHandler, HTTPServer
MODE = sys.argv[2] if len(sys.argv) > 2 else "ok"
def issue(i, key, summary, status, kind="Task", parent=None, sub=False):
    f = {"summary": summary, "description": {"type":"doc","content":[{"type":"paragraph","content":[{"type":"text","text":"Mô tả "+summary}]}]},
         "priority": {"name": "High"}, "status": {"name": status}, "issuetype": {"name": kind, "subtask": sub},
         "created": "2026-12-14T09:00:00.000+0700", "duedate": "2026-12-24", "timeoriginalestimate": 7200, "timespent": 3600, "timeestimate": 3600,
         "customfield_10020": [{"state": "active"}]}
    if parent: f["parent"] = {"id": str(parent[0]), "key": parent[1]}
    return {"id": str(i), "key": key, "fields": f}
ISSUES = [issue(1, "DEMO-1", "Màn hình ghép cặp", "In Progress", "Story"),
          issue(2, "DEMO-2", "Gắn cha cho sub-task", "Done", "Sub-task", (1, "DEMO-1"), True),
          issue(3, "DEMO-3", "Chưa map trạng thái", "Waiting for QA", "Task"),
          issue(4, "DEMO-4", "Item đã xong trên ADO", "In Progress", "Task")]
if MODE == "slow":
    ISSUES += [issue(i, f"DEMO-{i}", f"Issue mẫu {i}", "To Do") for i in range(5, 41)]
class H(BaseHTTPRequestHandler):
    made = 0
    def log_message(self, *a): pass
    def send(self, code, body):
        b = json.dumps(body).encode() if not isinstance(body, bytes) else body
        self.send_response(code); self.send_header("Content-Type", "application/json"); self.send_header("Content-Length", str(len(b))); self.end_headers(); self.wfile.write(b)
    def do_GET(self): self.route("GET")
    def do_POST(self): self.route("POST")
    def do_PATCH(self): self.route("PATCH")
    def route(self, m):
        n = int(self.headers.get("Content-Length") or 0); body = self.rfile.read(n) if n else b""
        p = self.path
        ado = "_apis" in p
        if ado and MODE == "ado401":
            return self.send(401, b"")
        if ado and MODE == "slow": time.sleep(0.3)
        if "api/3/field" in p: return self.send(200, [{"id": "customfield_10020", "schema": {"custom": "com.pyxis.greenhopper.jira:gh-sprint"}}])
        if "search/jql" in p: return self.send(200, {"issues": ISSUES, "isLast": True})
        if "api/3/myself" in p: return self.send(200, {"displayName": "Quan Demo"})
        if "api/3/issuetype" in p: return self.send(200, [{"name": n} for n in ["Story", "Task", "Bug", "Sub-task", "Epic"]])
        if "api/3/status" in p: return self.send(200, [{"name": n} for n in ["To Do", "In Progress", "In Review", "Waiting for QA", "Done"]])
        if "api/3/priority" in p: return self.send(200, [{"name": n} for n in ["Highest", "High", "Medium", "Low", "Lowest"]])
        if "connectionData" in p: return self.send(200, {"authenticatedUser": {"id": "u1", "properties": {"Account": {"$value": "demo@example.com"}}}})
        if "classificationnodes" in p: return self.send(200, {})
        if "wiql" in p:
            q = json.loads(body or b"{}").get("query", "")
            if "DEMO-4 - 4" in q: return self.send(200, {"workItems": [{"id": 4004}]})
            return self.send(200, {"workItems": []})
        if "workitemtypes" in p and "states" in p: return self.send(200, {"value": [{"name": n} for n in (["To Do", "In Progress", "Done"] if "Task" in p else ["New", "In Progress", "Verify Test", "Done"])]})
        if "workitemtypes" in p: return self.send(200, {"value": [{"name": n} for n in ["Product Backlog Item", "Task", "Bug", "Feature"]]})
        if m == "POST" and "/workitems/" in p and ("$" in p or "%24" in p):
            if b"DEMO-3" in body: return self.send(400, {"message": "TF401320: Rule Error for field State"})
            H.made += 1
            return self.send(200, {"id": 5000 + H.made, "rev": 1, "fields": {}})
        if m == "PATCH": return self.send(200, {"id": int(p.split("workitems/")[1].split("?")[0]), "rev": 2, "fields": {}})
        if "workitems/4004" in p or "ids=4004" in p:
            it = {"id": 4004, "rev": 7, "fields": {"System.Title": "DEMO-4 Item đã xong trên ADO", "System.WorkItemType": "Task", "System.State": "Done", "System.AreaPath": "Demo\\Team", "System.IterationPath": "Demo\\Weekly\\Sprint 80", "Microsoft.VSTS.Common.Priority": 2}}
            return self.send(200, it if "workitems/4004" in p else {"value": [it]})
        if "revisions" in p: return self.send(200, {"value": [
            {"rev": 1, "fields": {"System.ChangedDate": "2026-12-14T02:00:00.000Z", "System.ChangedBy": {"displayName": "Quan Demo"}}},
            {"rev": 2, "fields": {"System.ChangedDate": "2026-12-15T03:30:00.000Z", "System.ChangedBy": {"displayName": "Người khác"}}}]})
        self.send(404, b"not found")
HTTPServer(("127.0.0.1", int(sys.argv[1])), H).serve_forever()
