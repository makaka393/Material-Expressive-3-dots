#!/usr/bin/env python3
"""Google Tasks и Календарь для острова.

  google.py login   — вход через браузер (OAuth, loopback + PKCE), токен в ~/.config/glass/google-token.json
  google.py check   — проверить доступ: списки задач и календари
  google.py sync    — задачи и события (от прошлого месяца на 4 месяца вперёд) в ~/.cache/glass/google.json
  google.py add <список> <название> [ГГГГ-ММ-ДД]   — новая задача, потом sync
  google.py done <список> <id> | undo <список> <id> — отметить выполненной / вернуть, потом sync

Остров читает только кэш (Google.qml): скрипт пишет его целиком, файл меняется атомарно.
При ошибке пишется прежнее содержимое с полем error ("auth" — нужен вход заново, "net" — нет сети).

Клиент OAuth (тип «Desktop app») — ~/.config/glass/google-client.json, скачан из Google Cloud Console.
"""
import base64
import datetime
import hashlib
import http.server
import json
import os
import secrets
import subprocess
import sys
import time
import urllib.error
import urllib.parse
import urllib.request

CONF = os.path.expanduser("~/.config/glass")
CLIENT = os.path.join(CONF, "google-client.json")
TOKEN = os.path.join(CONF, "google-token.json")
CACHE = os.path.expanduser("~/.cache/glass/google.json")
TASKS = "https://tasks.googleapis.com/tasks/v1"
CAL = "https://www.googleapis.com/calendar/v3"
SCOPES = "https://www.googleapis.com/auth/tasks https://www.googleapis.com/auth/calendar.readonly"


def client():
    with open(CLIENT) as f:
        d = json.load(f)
    return d.get("installed") or d.get("web")


def post(url, data):
    req = urllib.request.Request(url, urllib.parse.urlencode(data).encode(),
                                 {"Content-Type": "application/x-www-form-urlencoded"})
    with urllib.request.urlopen(req, timeout=20) as r:
        return json.load(r)


def save(tok):
    tok["expires_at"] = time.time() + int(tok.get("expires_in", 3600)) - 60
    fd = os.open(TOKEN, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    with os.fdopen(fd, "w") as f:
        json.dump(tok, f)


def access_token():
    with open(TOKEN) as f:
        tok = json.load(f)
    if time.time() < tok.get("expires_at", 0):
        return tok["access_token"]
    c = client()
    new = post(c["token_uri"], {"client_id": c["client_id"], "client_secret": c["client_secret"],
                                "refresh_token": tok["refresh_token"], "grant_type": "refresh_token"})
    new.setdefault("refresh_token", tok["refresh_token"])
    save(new)
    return new["access_token"]


def api(url, method="GET", body=None):
    headers = {"Authorization": "Bearer " + access_token()}
    data = None
    if body is not None:
        data = json.dumps(body).encode()
        headers["Content-Type"] = "application/json"
    req = urllib.request.Request(url, data, headers, method=method)
    with urllib.request.urlopen(req, timeout=20) as r:
        raw = r.read()
        return json.loads(raw) if raw else {}


def q(params):
    return "?" + urllib.parse.urlencode(params)


def pages(url, params, key="items"):
    out, token = [], None
    while True:
        p = dict(params, **({"pageToken": token} if token else {}))
        d = api(url + q(p))
        out += d.get(key, [])
        token = d.get("nextPageToken")
        if not token:
            return out


def write_cache(d):
    os.makedirs(os.path.dirname(CACHE), exist_ok=True)
    tmp = CACHE + ".tmp"
    with open(tmp, "w") as f:
        json.dump(d, f, ensure_ascii=False)
    os.replace(tmp, CACHE)


def old_cache():
    try:
        with open(CACHE) as f:
            return json.load(f)
    except (OSError, ValueError):
        return {}


def fetch():
    lists = pages(TASKS + "/users/@me/lists", {"maxResults": 100})
    tasks = []
    for l in lists:
        for t in pages(TASKS + "/lists/%s/tasks" % l["id"],
                       {"maxResults": 100, "showCompleted": "false", "showHidden": "false"}):
            if not t.get("title", "").strip() or t.get("deleted"):
                continue
            tasks.append({"id": t["id"], "list": l["id"], "title": t["title"].strip(),
                          "notes": t.get("notes", ""), "due": (t.get("due") or "")[:10],
                          "pos": t.get("position", ""), "parent": t.get("parent", "")})
    today = datetime.date.today()
    lo = (today.replace(day=1) - datetime.timedelta(days=1)).replace(day=1)
    hi = (lo + datetime.timedelta(days=31 * 5)).replace(day=1)
    tz = datetime.datetime.now().astimezone().tzinfo
    t0 = datetime.datetime.combine(lo, datetime.time(), tz).isoformat()
    t1 = datetime.datetime.combine(hi, datetime.time(), tz).isoformat()
    events = []
    for c in pages(CAL + "/users/me/calendarList", {"maxResults": 250}):
        if not c.get("selected"):
            continue
        for e in pages(CAL + "/calendars/%s/events" % urllib.parse.quote(c["id"]),
                       {"timeMin": t0, "timeMax": t1, "singleEvents": "true", "orderBy": "startTime",
                        "maxResults": 250}):
            if e.get("status") == "cancelled":
                continue
            st, en = e.get("start", {}), e.get("end", {})
            events.append({"id": e["id"], "cal": c.get("summaryOverride") or c.get("summary", ""),
                           "title": e.get("summary", "").strip(), "color": c.get("backgroundColor", ""),
                           "allDay": "date" in st,
                           "start": st.get("date") or st.get("dateTime", ""),
                           "end": en.get("date") or en.get("dateTime", "")})
    # одно событие в двух календарях (своё и общее «Семья») — показываем раз
    seen, uniq = set(), []
    for e in sorted(events, key=lambda e: e["start"]):
        k = (e["title"], e["start"], e["end"])
        if k not in seen:
            seen.add(k)
            uniq.append(e)
    events = uniq
    return {"lists": [{"id": l["id"], "title": l["title"]} for l in lists], "tasks": tasks,
            "events": events, "synced": int(time.time()), "error": ""}


def sync():
    try:
        write_cache(fetch())
    except (OSError, ValueError, KeyError) as e:
        d = old_cache()
        auth = isinstance(e, (FileNotFoundError, KeyError)) or \
            (isinstance(e, urllib.error.HTTPError) and e.code in (400, 401, 403))
        d["error"] = "auth" if auth else "net"
        write_cache(d)
        print("sync:", e, file=sys.stderr)


def add():
    lst, title = sys.argv[2], sys.argv[3]
    body = {"title": title}
    if len(sys.argv) > 4 and sys.argv[4]:
        body["due"] = sys.argv[4] + "T00:00:00.000Z"
    api(TASKS + "/lists/%s/tasks" % lst, "POST", body)
    sync()


def status(done):
    lst, tid = sys.argv[2], sys.argv[3]
    body = {"status": "completed"} if done else {"status": "needsAction", "completed": None}
    api(TASKS + "/lists/%s/tasks/%s" % (lst, tid), "PATCH", body)
    sync()


def login():
    c = client()
    verifier = secrets.token_urlsafe(64)
    challenge = base64.urlsafe_b64encode(hashlib.sha256(verifier.encode()).digest()).rstrip(b"=").decode()
    state = secrets.token_urlsafe(16)
    got = {}

    class H(http.server.BaseHTTPRequestHandler):
        def do_GET(self):
            q = dict(urllib.parse.parse_qsl(urllib.parse.urlparse(self.path).query))
            if "code" not in q and "error" not in q:
                self.send_response(404); self.end_headers(); return
            if q.get("state") == state:
                got.update(q)
            self.send_response(200)
            self.send_header("Content-Type", "text/html; charset=utf-8")
            self.end_headers()
            ok = "code" in q and q.get("state") == state
            self.wfile.write(("<h2 style='font-family:sans-serif'>" + ("Готово, окно можно закрыть" if ok
                              else "Вход не удался — попробуй ещё раз по той же ссылке")
                              + "</h2>").encode())

        def log_message(self, *a):
            pass

    srv = http.server.HTTPServer(("127.0.0.1", 0), H)
    redirect = "http://127.0.0.1:%d" % srv.server_port
    url = c["auth_uri"] + "?" + urllib.parse.urlencode({
        "client_id": c["client_id"], "redirect_uri": redirect, "response_type": "code", "scope": SCOPES,
        "code_challenge": challenge, "code_challenge_method": "S256", "state": state,
        "access_type": "offline", "prompt": "consent"})
    print("Открываю браузер. Если не открылся:\n" + url, flush=True)
    subprocess.Popen(["xdg-open", url], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    srv.timeout = 300
    deadline = time.time() + 300
    # отказ (access_denied) не конец: по той же ссылке можно войти снова, пока не истекло время
    while "code" not in got and time.time() < deadline:
        srv.handle_request()
    if got.get("state") != state or "code" not in got:
        sys.exit("вход не удался: " + got.get("error", "нет ответа"))
    tok = post(c["token_uri"], {"client_id": c["client_id"], "client_secret": c["client_secret"],
                                "code": got["code"], "code_verifier": verifier,
                                "redirect_uri": redirect, "grant_type": "authorization_code"})
    if "refresh_token" not in tok:
        sys.exit("Google не выдал refresh_token")
    save(tok)
    print("вход выполнен")


def check():
    lists = api("https://tasks.googleapis.com/tasks/v1/users/@me/lists").get("items", [])
    cals = api("https://www.googleapis.com/calendar/v3/users/me/calendarList").get("items", [])
    print("списки задач:", ", ".join(l["title"] for l in lists) or "—")
    print("календари:", ", ".join(c.get("summaryOverride") or c["summary"] for c in cals) or "—")


if __name__ == "__main__":
    cmd = sys.argv[1] if len(sys.argv) > 1 else ""
    {"login": login, "check": check, "sync": sync, "add": add,
     "done": lambda: status(True), "undo": lambda: status(False)}.get(cmd, lambda: sys.exit(__doc__))()
