#!/usr/bin/env python3
"""Lightweight async message backend for QDSoulsMessages (Phase 2).

Zero third-party dependencies: uses Python stdlib HTTP server + SQLite (WAL).
Intentionally never exposes raw good_count / poor_count in any response.
"""

from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import hashlib
import json
import math
import os
import random
import re
import secrets
import sqlite3
import threading
import time
import urllib.parse

HOST = os.environ.get("QD_HOST", "127.0.0.1")
PORT = int(os.environ.get("QD_PORT", "8787"))
BASE_DIR = os.path.dirname(os.path.abspath(__file__))
DB_PATH = os.environ.get("QD_DB_PATH", os.path.join(BASE_DIR, "data", "messages.db"))
LEXICON_PATH = os.environ.get(
    "QD_LEXICON_PATH",
    os.path.join(BASE_DIR, "lexicon_v1.json"),
)

MAX_OWN_MESSAGES = 15
MAX_BODY_BYTES = 16384
PLAYER_ID_RE = re.compile(r"^[A-Za-z0-9_-]{16,64}$")
PLAYER_TOKEN_RE = re.compile(r"^[A-Za-z0-9_-]{32,128}$")
MSG_ID_RE = re.compile(r"^[A-Za-z0-9_-]{6,64}$")
DENSITY_CAPS = {"minimal": 16, "sparse": 24, "standard": 48, "rich": 72, "dense": 96}


def load_lexicon(path):
    with open(path, "r", encoding="utf-8") as f:
        data = json.load(f)
    templates = {}
    for t in data.get("templates", []):
        tid = int(t["id"])
        txt = t.get("zh-Hans") or t.get("en") or ""
        templates[tid] = ("{}" in txt)
    conjs = {int(c["id"]) for c in data.get("conjunctions", [])}
    words = set()
    for cat in data.get("categories", []):
        for w in cat.get("words", []):
            words.add(int(w["id"]))
    return int(data.get("version", 2)), templates, conjs, words


LEXICON_VERSION, LEX_TEMPLATES, LEX_CONJS, LEX_WORDS = load_lexicon(LEXICON_PATH)

DB_LOCK = threading.Lock()
RATE_LOCK = threading.Lock()
RATE_BUCKETS = {}


def get_conn():
    os.makedirs(os.path.dirname(os.path.abspath(DB_PATH)), exist_ok=True)
    conn = sqlite3.connect(DB_PATH, check_same_thread=False, timeout=10.0)
    conn.row_factory = sqlite3.Row
    conn.execute("PRAGMA journal_mode=WAL;")
    conn.execute("PRAGMA synchronous=NORMAL;")
    conn.execute("PRAGMA busy_timeout=5000;")
    return conn


CONN = get_conn()


def init_db():
    with DB_LOCK:
        with CONN:
            CONN.executescript(
                """
                CREATE TABLE IF NOT EXISTS players (
                    player_id TEXT PRIMARY KEY,
                    token_hash TEXT NOT NULL,
                    created_at INTEGER NOT NULL
                );
                CREATE TABLE IF NOT EXISTS messages (
                    id TEXT PRIMARY KEY,
                    player_id TEXT NOT NULL,
                    map TEXT NOT NULL,
                    sublevel TEXT NOT NULL,
                    cell_x INTEGER NOT NULL,
                    cell_y INTEGER NOT NULL,
                    cell TEXT NOT NULL,
                    pos_x REAL NOT NULL,
                    pos_y REAL NOT NULL,
                    pos_z REAL NOT NULL,
                    normal_x REAL NOT NULL,
                    normal_y REAL NOT NULL,
                    normal_z REAL NOT NULL,
                    yaw REAL NOT NULL,
                    t1 INTEGER NOT NULL,
                    w1 INTEGER NOT NULL,
                    conj INTEGER NOT NULL,
                    t2 INTEGER NOT NULL,
                    w2 INTEGER NOT NULL,
                    protected INTEGER NOT NULL DEFAULT 0,
                    good_count INTEGER NOT NULL DEFAULT 0,
                    poor_count INTEGER NOT NULL DEFAULT 0,
                    created_at INTEGER NOT NULL
                );
                CREATE INDEX IF NOT EXISTS idx_messages_map_cell
                    ON messages(map, cell_x, cell_y);
                CREATE INDEX IF NOT EXISTS idx_messages_player
                    ON messages(player_id, created_at);
                CREATE TABLE IF NOT EXISTS votes (
                    message_id TEXT NOT NULL,
                    player_id TEXT NOT NULL,
                    vote INTEGER NOT NULL,
                    updated_at INTEGER NOT NULL,
                    PRIMARY KEY (message_id, player_id)
                );
                """
            )


def hash_token(token):
    return hashlib.sha256(token.encode("utf-8")).hexdigest()


def check_rate(key, window_sec, max_hits):
    now = time.monotonic()
    with RATE_LOCK:
        dq = RATE_BUCKETS.get(key)
        if dq is None:
            dq = []
            RATE_BUCKETS[key] = dq
        cutoff = now - window_sec
        while dq and dq[0] < cutoff:
            dq.pop(0)
        if len(dq) >= max_hits:
            return False
        dq.append(now)
        if len(RATE_BUCKETS) > 10000:
            stale = [k for k, v in RATE_BUCKETS.items() if not v or v[-1] < now - 3600]
            for k in stale:
                RATE_BUCKETS.pop(k, None)
        return True


def wilson_lower(good, total, z=1.645):
    if total <= 0:
        return 0.0
    p = good / total
    z2 = z * z
    denom = 1.0 + z2 / total
    centre = p + z2 / (2.0 * total)
    margin = z * math.sqrt((p * (1.0 - p) + z2 / (4.0 * total)) / total)
    return (centre - margin) / denom


def compute_tier(good, poor):
    total = good + poor
    if good >= 3 and wilson_lower(good, total) >= 0.55:
        return "featured"
    return "normal"


def serialize_message(row, caller_id, my_vote=0, tier_override=None):
    is_mine = (row["player_id"] == caller_id)
    tier = tier_override or compute_tier(int(row["good_count"]), int(row["poor_count"]))
    return {
        "id": row["id"],
        "is_mine": is_mine,
        "tier": tier,
        "my_vote": int(my_vote or 0),
        "map": row["map"],
        "sublevel": row["sublevel"],
        "cell": row["cell"],
        "pos": {
            "x": float(row["pos_x"]),
            "y": float(row["pos_y"]),
            "z": float(row["pos_z"]),
        },
        "normal": {
            "x": float(row["normal_x"]),
            "y": float(row["normal_y"]),
            "z": float(row["normal_z"]),
        },
        "yaw": float(row["yaw"]),
        "t1": int(row["t1"]),
        "w1": int(row["w1"]),
        "conj": int(row["conj"]),
        "t2": int(row["t2"]),
        "w2": int(row["w2"]),
        "protected": bool(row["protected"]) if is_mine else False,
        "created_at": int(row["created_at"]),
    }


def validate_lexicon_fields(body):
    try:
        t1 = int(body.get("t1"))
        w1 = int(body.get("w1", 0))
        conj = int(body.get("conj", 0))
        t2 = int(body.get("t2", 0))
        w2 = int(body.get("w2", 0))
    except (TypeError, ValueError):
        return None, "invalid_lexicon_types"

    if t1 not in LEX_TEMPLATES:
        return None, "invalid_t1"
    if LEX_TEMPLATES[t1]:
        if w1 not in LEX_WORDS:
            return None, "invalid_w1"
    else:
        if w1 != 0 and w1 not in LEX_WORDS:
            return None, "invalid_w1"
        w1 = 0

    if conj == 0:
        if t2 != 0 or w2 != 0:
            return None, "unexpected_second_clause"
    else:
        if conj not in LEX_CONJS:
            return None, "invalid_conj"
        if t2 not in LEX_TEMPLATES:
            return None, "invalid_t2"
        if LEX_TEMPLATES[t2]:
            if w2 not in LEX_WORDS:
                return None, "invalid_w2"
        else:
            if w2 != 0 and w2 not in LEX_WORDS:
                return None, "invalid_w2"
            w2 = 0

    return (t1, w1, conj, t2, w2), None


def validate_vec3(obj, name):
    if not isinstance(obj, dict):
        return None, f"invalid_{name}"
    try:
        x = float(obj["x"])
        y = float(obj["y"])
        z = float(obj["z"])
    except (KeyError, TypeError, ValueError):
        return None, f"invalid_{name}"
    if not (math.isfinite(x) and math.isfinite(y) and math.isfinite(z)):
        return None, f"nonfinite_{name}"
    return (x, y, z), None


class RequestHandler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, format, *args):
        # Suppress noisy per-request stderr spam; errors still print explicitly.
        pass

    def send_json(self, status, payload):
        if isinstance(payload, dict) and "max_own_messages" not in payload:
            payload["max_own_messages"] = MAX_OWN_MESSAGES
        raw = json.dumps(payload, ensure_ascii=False, separators=(",", ":")).encode("utf-8")
        self.send_response(status)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Content-Length", str(len(raw)))
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        self.wfile.write(raw)

    def read_json_body(self):
        try:
            length = int(self.headers.get("Content-Length", "0"))
        except ValueError:
            return None, "invalid_content_length"
        if length <= 0 or length > MAX_BODY_BYTES:
            return None, "invalid_body_size"
        raw = self.rfile.read(length)
        try:
            data = json.loads(raw.decode("utf-8"))
        except Exception:
            return None, "invalid_json"
        if not isinstance(data, dict):
            return None, "body_must_be_object"
        return data, None

    def client_ip(self):
        fwd = self.headers.get("X-Real-IP") or self.headers.get("X-Forwarded-For")
        if fwd:
            return fwd.split(",")[0].strip()
        return self.client_address[0]

    def authenticate(self):
        pid = (self.headers.get("X-QD-Player-Id") or "").strip()
        tok = (self.headers.get("X-QD-Player-Token") or "").strip()
        if not PLAYER_ID_RE.match(pid) or not PLAYER_TOKEN_RE.match(tok):
            self.send_json(401, {"ok": False, "error": "missing_or_invalid_credentials"})
            return None
        tok_h = hash_token(tok)
        now = int(time.time())
        with DB_LOCK:
            row = CONN.execute(
                "SELECT token_hash FROM players WHERE player_id = ?", (pid,)
            ).fetchone()
            if row is None:
                with CONN:
                    CONN.execute(
                        "INSERT INTO players (player_id, token_hash, created_at) VALUES (?, ?, ?)",
                        (pid, tok_h, now),
                    )
            elif not secrets.compare_digest(row["token_hash"], tok_h):
                self.send_json(401, {"ok": False, "error": "invalid_token"})
                return None
        return pid

    def do_GET(self):
        parsed = urllib.parse.urlparse(self.path)
        path = parsed.path

        if path == "/api/v1/health":
            self.send_json(
                200,
                {
                    "ok": True,
                    "service": "qd-souls-messages",
                    "lexicon_version": LEXICON_VERSION,
                },
            )
            return

        pid = self.authenticate()
        if not pid:
            return

        ip = self.client_ip()
        if not check_rate(f"r:{pid}", 60, 120) or not check_rate(f"rip:{ip}", 60, 240):
            self.send_json(429, {"ok": False, "error": "rate_limited"})
            return

        if path == "/api/v1/messages/mine":
            with DB_LOCK:
                rows = CONN.execute(
                    """
                    SELECT m.*, COALESCE(v.vote, 0) AS my_vote
                    FROM messages m
                    LEFT JOIN votes v ON v.message_id = m.id AND v.player_id = ?
                    WHERE m.player_id = ?
                    ORDER BY m.created_at DESC
                    LIMIT ?
                    """,
                    (pid, pid, MAX_OWN_MESSAGES),
                ).fetchall()
            items = [serialize_message(r, pid, r["my_vote"]) for r in rows]
            self.send_json(200, {"ok": True, "messages": items})
            return

        if path == "/api/v1/messages":
            qs = urllib.parse.parse_qs(parsed.query)
            map_name = (qs.get("map", ["Ruins_Level_00"])[0] or "Ruins_Level_00").strip()[:64]
            try:
                cx = int(qs.get("cx", ["0"])[0])
                cy = int(qs.get("cy", ["0"])[0])
            except ValueError:
                self.send_json(400, {"ok": False, "error": "invalid_cell"})
                return
            density = qs.get("density", ["standard"])[0]
            if density not in DENSITY_CAPS:
                density = "standard"
            filter_low = qs.get("filter_low", ["0"])[0] in ("1", "true", "True")
            mode = qs.get("mode", ["all"])[0]

            with DB_LOCK:
                rows = CONN.execute(
                    """
                    SELECT m.*, COALESCE(v.vote, 0) AS my_vote
                    FROM messages m
                    LEFT JOIN votes v ON v.message_id = m.id AND v.player_id = ?
                    WHERE m.map = ?
                      AND m.cell_x BETWEEN ? AND ?
                      AND m.cell_y BETWEEN ? AND ?
                    """,
                    (pid, map_name, cx - 1, cx + 1, cy - 1, cy + 1),
                ).fetchall()

            own_list = []
            others = []
            now = int(time.time())
            for r in rows:
                if r["player_id"] == pid:
                    own_list.append(serialize_message(r, pid, r["my_vote"]))
                    continue
                if mode == "mine_only":
                    continue
                good = int(r["good_count"])
                poor = int(r["poor_count"])
                total = good + poor
                is_low = total >= 10 and (good / total) < 0.15
                if is_low:
                    if filter_low or random.random() >= 0.05:
                        continue
                score = wilson_lower(good, total)
                tier = compute_tier(good, poor)
                age = max(0, now - int(r["created_at"]))
                others.append((r, tier, score, total, age))

            own_list.sort(key=lambda m: m["created_at"], reverse=True)

            cap = DENSITY_CAPS[density]
            picked = []
            picked_ids = set()

            if others:
                feat_target = max(1, int(round(cap * 0.50)))
                fresh_target = max(1, int(round(cap * 0.30)))

                feat_candidates = [x for x in others if x[1] == "featured"]
                if not feat_candidates:
                    feat_candidates = sorted(others, key=lambda x: (x[2], x[0]["created_at"]), reverse=True)
                else:
                    feat_candidates.sort(key=lambda x: (x[2], x[0]["created_at"]), reverse=True)

                for item in feat_candidates[:feat_target]:
                    picked.append(item)
                    picked_ids.add(item[0]["id"])

                fresh_candidates = [
                    x for x in others
                    if x[0]["id"] not in picked_ids and x[4] <= 72 * 3600 and x[3] < 5
                ]
                random.shuffle(fresh_candidates)
                for item in fresh_candidates[:fresh_target]:
                    picked.append(item)
                    picked_ids.add(item[0]["id"])

                rem_slots = max(0, cap - len(picked))
                if rem_slots > 0:
                    rest = [x for x in others if x[0]["id"] not in picked_ids]
                    random.shuffle(rest)
                    for item in rest[:rem_slots]:
                        picked.append(item)
                        picked_ids.add(item[0]["id"])

            out_others = [serialize_message(r, pid, r["my_vote"], tier_override=tier) for (r, tier, _, _, _) in picked]
            self.send_json(200, {"ok": True, "messages": own_list + out_others})
            return

        self.send_json(404, {"ok": False, "error": "not_found"})

    def do_POST(self):
        parsed = urllib.parse.urlparse(self.path)
        path = parsed.path

        pid = self.authenticate()
        if not pid:
            return
        ip = self.client_ip()

        if path == "/api/v1/messages":
            if (
                not check_rate(f"w5:{pid}", 5, 1)
                or not check_rate(f"w1h:{pid}", 3600, 40)
                or not check_rate(f"wip:{ip}", 3600, 120)
            ):
                self.send_json(429, {"ok": False, "error": "rate_limited"})
                return

            body, berr = self.read_json_body()
            if berr:
                self.send_json(400, {"ok": False, "error": berr})
                return

            lex_vals, lerr = validate_lexicon_fields(body)
            if lerr:
                self.send_json(400, {"ok": False, "error": lerr})
                return
            t1, w1, conj, t2, w2 = lex_vals

            pos_v, perr = validate_vec3(body.get("pos"), "pos")
            if perr:
                self.send_json(400, {"ok": False, "error": perr})
                return
            norm_v, nerr = validate_vec3(body.get("normal") or {"x": 0.0, "y": 0.0, "z": 1.0}, "normal")
            if nerr:
                self.send_json(400, {"ok": False, "error": nerr})
                return
            try:
                yaw = float(body.get("yaw", 0.0))
                if not math.isfinite(yaw):
                    raise ValueError()
            except (TypeError, ValueError):
                self.send_json(400, {"ok": False, "error": "invalid_yaw"})
                return

            map_name = str(body.get("map") or "Ruins_Level_00").strip()[:64]
            sublevel = str(body.get("sublevel") or "Unknown").strip()[:96]
            px, py, pz = pos_v
            nx, ny, nz = norm_v
            cx = int(math.floor(px / 4000.0))
            cy = int(math.floor(py / 4000.0))
            cell = f"{cx}_{cy}"

            now = int(time.time())
            msg_id = f"msg_{now}_{secrets.token_hex(4)}"

            with DB_LOCK:
                own_rows = CONN.execute(
                    "SELECT id, protected, created_at FROM messages WHERE player_id = ? ORDER BY created_at ASC",
                    (pid,),
                ).fetchall()
                if len(own_rows) >= MAX_OWN_MESSAGES:
                    victim = next((r for r in own_rows if int(r["protected"]) == 0), None)
                    if victim is None:
                        self.send_json(409, {"ok": False, "error": "limit_all_protected"})
                        return
                    with CONN:
                        CONN.execute("DELETE FROM votes WHERE message_id = ?", (victim["id"],))
                        CONN.execute("DELETE FROM messages WHERE id = ?", (victim["id"],))

                with CONN:
                    CONN.execute(
                        """
                        INSERT INTO messages (
                            id, player_id, map, sublevel, cell_x, cell_y, cell,
                            pos_x, pos_y, pos_z, normal_x, normal_y, normal_z, yaw,
                            t1, w1, conj, t2, w2, protected, good_count, poor_count, created_at
                        ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, 0, 0, 0, ?)
                        """,
                        (
                            msg_id, pid, map_name, sublevel, cx, cy, cell,
                            px, py, pz, nx, ny, nz, yaw,
                            t1, w1, conj, t2, w2, now,
                        ),
                    )
                row = CONN.execute("SELECT * FROM messages WHERE id = ?", (msg_id,)).fetchone()

            self.send_json(201, {"ok": True, "message": serialize_message(row, pid, 0)})
            return

        m_vote = re.match(r"^/api/v1/messages/([A-Za-z0-9_-]{6,64})/vote$", path)
        if m_vote:
            msg_id = m_vote.group(1)
            if not check_rate(f"v:{pid}", 60, 60) or not check_rate(f"vip:{ip}", 60, 120):
                self.send_json(429, {"ok": False, "error": "rate_limited"})
                return

            body, berr = self.read_json_body()
            if berr:
                self.send_json(400, {"ok": False, "error": berr})
                return
            try:
                vote_val = int(body.get("vote"))
            except (TypeError, ValueError):
                vote_val = 0
            if vote_val not in (1, -1):
                self.send_json(400, {"ok": False, "error": "invalid_vote"})
                return

            now = int(time.time())
            with DB_LOCK:
                msg_row = CONN.execute(
                    "SELECT id, player_id FROM messages WHERE id = ?", (msg_id,)
                ).fetchone()
                if msg_row is None:
                    self.send_json(404, {"ok": False, "error": "message_not_found"})
                    return
                if msg_row["player_id"] == pid:
                    self.send_json(403, {"ok": False, "error": "cannot_vote_own"})
                    return
                cur_v = CONN.execute(
                    "SELECT vote FROM votes WHERE message_id = ? AND player_id = ?",
                    (msg_id, pid),
                ).fetchone()
                if cur_v is not None and int(cur_v["vote"]) == vote_val:
                    self.send_json(200, {"ok": True, "id": msg_id, "my_vote": vote_val, "changed": False})
                    return

                with CONN:
                    CONN.execute(
                        """
                        INSERT INTO votes (message_id, player_id, vote, updated_at)
                        VALUES (?, ?, ?, ?)
                        ON CONFLICT(message_id, player_id)
                        DO UPDATE SET vote = excluded.vote, updated_at = excluded.updated_at
                        """,
                        (msg_id, pid, vote_val, now),
                    )
                    counts = CONN.execute(
                        """
                        SELECT
                            COALESCE(SUM(CASE WHEN vote = 1 THEN 1 ELSE 0 END), 0) AS g,
                            COALESCE(SUM(CASE WHEN vote = -1 THEN 1 ELSE 0 END), 0) AS p
                        FROM votes WHERE message_id = ?
                        """,
                        (msg_id,),
                    ).fetchone()
                    CONN.execute(
                        "UPDATE messages SET good_count = ?, poor_count = ? WHERE id = ?",
                        (int(counts["g"]), int(counts["p"]), msg_id),
                    )

            self.send_json(200, {"ok": True, "id": msg_id, "my_vote": vote_val, "changed": True})
            return

        self.send_json(404, {"ok": False, "error": "not_found"})

    def do_DELETE(self):
        parsed = urllib.parse.urlparse(self.path)
        m_del = re.match(r"^/api/v1/messages/([A-Za-z0-9_-]{6,64})$", parsed.path)
        if not m_del:
            self.send_json(404, {"ok": False, "error": "not_found"})
            return

        pid = self.authenticate()
        if not pid:
            return
        if not check_rate(f"d:{pid}", 60, 60):
            self.send_json(429, {"ok": False, "error": "rate_limited"})
            return

        msg_id = m_del.group(1)
        with DB_LOCK:
            row = CONN.execute(
                "SELECT player_id FROM messages WHERE id = ?", (msg_id,)
            ).fetchone()
            if row is None or row["player_id"] != pid:
                self.send_json(404, {"ok": False, "error": "message_not_found"})
                return
            with CONN:
                CONN.execute("DELETE FROM votes WHERE message_id = ?", (msg_id,))
                CONN.execute("DELETE FROM messages WHERE id = ? AND player_id = ?", (msg_id, pid))

        self.send_json(200, {"ok": True, "id": msg_id})

    def do_PATCH(self):
        parsed = urllib.parse.urlparse(self.path)
        m_prot = re.match(r"^/api/v1/messages/([A-Za-z0-9_-]{6,64})/protect$", parsed.path)
        if not m_prot:
            self.send_json(404, {"ok": False, "error": "not_found"})
            return

        pid = self.authenticate()
        if not pid:
            return
        if not check_rate(f"p:{pid}", 60, 60):
            self.send_json(429, {"ok": False, "error": "rate_limited"})
            return

        msg_id = m_prot.group(1)
        with DB_LOCK:
            row = CONN.execute(
                "SELECT player_id, protected FROM messages WHERE id = ?", (msg_id,)
            ).fetchone()
            if row is None or row["player_id"] != pid:
                self.send_json(404, {"ok": False, "error": "message_not_found"})
                return
            new_val = 0 if int(row["protected"]) else 1
            with CONN:
                CONN.execute(
                    "UPDATE messages SET protected = ? WHERE id = ? AND player_id = ?",
                    (new_val, msg_id, pid),
                )

        self.send_json(200, {"ok": True, "id": msg_id, "protected": bool(new_val)})


def main():
    init_db()
    server = ThreadingHTTPServer((HOST, PORT), RequestHandler)
    print(f"[qd-souls-messages] Listening on http://{HOST}:{PORT} db={DB_PATH} lexicon_v={LEXICON_VERSION}")
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass
    finally:
        server.server_close()


if __name__ == "__main__":
    main()
