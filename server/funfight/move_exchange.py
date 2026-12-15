"""FunFight metadata catalog and one-request WebSocket protocol."""

import asyncio
import hashlib
import hmac
import secrets
import json
from pathlib import Path
import re
import shutil
import sqlite3
import time
import unicodedata

from websockets.exceptions import ConnectionClosed

from move_storage import RelayError, CHUNK_SIZE, CLIP_SIZE, MoveRelay, valid_rotations, DANCE_SIZE

PAGE_SIZE = 10
DISK_RESERVE = 512 * 1024**2
DATABASE_LIMIT = 160 * 1024**2
MAX_MOVES = 5000
MAX_AUTHOR_MOVES = 100
ID = re.compile(r"[0-9a-f]{32}")
DIGEST = re.compile(r"[0-9a-f]{64}")
CURSOR = re.compile(r"([0-9]{1,16}):([0-9a-f]{32})")


class RequestError(Exception):
    pass


def text_field(value, limit, required=True):
    if not isinstance(value, str) or len(value) > limit:
        raise RequestError("invalid")
    value = unicodedata.normalize("NFC", value.strip())
    if (required and not value) or any(unicodedata.category(c) in ("Cc", "Cf", "Cs") for c in value):
        raise RequestError("invalid")
    return value


def identifier(value, pattern):
    if not isinstance(value, str) or not pattern.fullmatch(value):
        raise RequestError("invalid")
    return value


class MoveExchange:
    def __init__(self, database):
        self.relay = MoveRelay()
        self.receipt_key = secrets.token_bytes(32)
        self.path = Path(database)
        self.busy = set()
        self._check_disk()
        self.db = sqlite3.connect(self.path, timeout=.15)
        self.db.row_factory = sqlite3.Row
        page_size = self.db.execute("PRAGMA page_size").fetchone()[0]
        self.db.execute(f"PRAGMA max_page_count={DATABASE_LIMIT // page_size}")
        self.db.execute("PRAGMA cache_size=-512")
        self.db.execute("PRAGMA temp_store=MEMORY")
        self.db.executescript("""
            CREATE TABLE IF NOT EXISTS shared_moves (
              id TEXT PRIMARY KEY, author_id TEXT NOT NULL, name TEXT NOT NULL,
              kind TEXT NOT NULL, author TEXT NOT NULL, status TEXT NOT NULL,
              published_at INTEGER NOT NULL DEFAULT 0, size INTEGER NOT NULL,
              checksum TEXT NOT NULL UNIQUE
            );
            CREATE TABLE IF NOT EXISTS clips (id TEXT PRIMARY KEY, data BLOB NOT NULL);
            CREATE TABLE IF NOT EXISTS reactions (
                player TEXT, action TEXT, target TEXT, created INTEGER NOT NULL,
                PRIMARY KEY(player, action, target)
            ) WITHOUT ROWID;
            CREATE INDEX IF NOT EXISTS by_target ON reactions(target, action, created);
            CREATE INDEX IF NOT EXISTS moves_page ON shared_moves(published_at DESC, id DESC)
              WHERE status = 'public';
            CREATE INDEX IF NOT EXISTS moves_kind_page ON shared_moves(kind, published_at DESC, id DESC)
              WHERE status = 'public';
            CREATE INDEX IF NOT EXISTS moves_owner ON shared_moves(author_id, status);
            CREATE VIRTUAL TABLE IF NOT EXISTS moves_search USING fts5(
              name, author, tokenize='trigram case_sensitive 1'
            );
        """)

    def _check_disk(self):
        if self.path != Path(":memory:") and shutil.disk_usage(self.path.parent).free < DISK_RESERVE:
            raise RequestError("disk")

    @staticmethod
    def author_id(token):
        return hashlib.sha256(bytes.fromhex(identifier(token, DIGEST))).hexdigest()

    def receipt(self, player, move_id, checksum):
        # A preview can be saved later, but a listing alone cannot confirm a download.
        return hmac.digest(self.receipt_key, (player + move_id + checksum).encode(), "sha256").hex()

    def react(self, player, action, request):
        target = identifier(request.get("id"), DIGEST if action == "follow" else ID)
        enabled = request.get("enabled", True)
        if type(enabled) is not bool or (action == "download" and not enabled):
            raise RequestError("invalid")
        if enabled:
            field = "author_id" if action == "follow" else "id"
            row = self.db.execute(f"""SELECT author_id, checksum FROM shared_moves
                WHERE {field}=? AND status='public' LIMIT 1""", (target,)).fetchone()
            if not row or row["author_id"] == player:
                raise RequestError("missing")
            if action == "download":
                receipt = identifier(request.get("receipt"), DIGEST)
                if not hmac.compare_digest(receipt, self.receipt(player, target, row["checksum"])):
                    raise RequestError("asset")
            self._check_disk()
        with self.db:
            if enabled:
                self.db.execute("INSERT OR IGNORE INTO reactions VALUES (?,?,?,?)",
                                (player, action, target, int(time.time())))
            else:
                self.db.execute("DELETE FROM reactions WHERE player=? AND action=? AND target=?",
                                (player, action, target))
        return {"enabled": enabled}

    def creator(self, player, owner):
        row = self.db.execute("""SELECT author FROM shared_moves WHERE author_id=? AND status='public'
            ORDER BY published_at DESC LIMIT 1""", (owner,)).fetchone()
        if not row:
            return {}
        result = dict(self.db.execute("""SELECT count(*) AS publications,
            coalesce(sum(likes),0) AS likes, coalesce(sum(downloads),0) AS downloads
            FROM (SELECT m.id, count(*) FILTER(WHERE action='like') AS likes,
                count(*) FILTER(WHERE action='download') AS downloads
                FROM shared_moves m LEFT JOIN reactions ON target=m.id
                WHERE author_id=? AND status='public' GROUP BY m.id)""", (owner,)).fetchone())
        followers, following = self.db.execute("""SELECT count(*), max(player=?)
            FROM reactions WHERE target=? AND action='follow'""", (player, owner)).fetchone()
        return dict(result, name=row[0], followers=followers, following=bool(following))

    def dance_author(self, digest):
        row = self.db.execute("SELECT author FROM shared_moves WHERE checksum=? AND kind='victory'",
                              (digest,)).fetchone()
        return row[0] if row else ""

    def page(self, author, request):
        query = text_field(request.get("q", ""), 64, False).casefold()
        kind = request.get("kind")
        direction = request.get("direction", "next")
        if kind not in ("", "attack", "block", "victory") or direction not in ("next", "previous"):
            raise RequestError("invalid")
        cursor = request.get("cursor", "")
        conditions = ["m.status = 'public'", "m.author_id <> ?"]
        args = [author]
        feed = request.get("feed", "new")
        if feed not in ("new", "week", "all", "following", "favorites"):
            raise RequestError("invalid")
        owner = request.get("creator", "")
        meta = {}
        if owner:
            identifier(owner, DIGEST)
            conditions.append("m.author_id=?")
            args.append(owner)
            meta["creator"] = self.creator(author, owner)
        if feed in ("following", "favorites"):
            field, action = ("author_id", "follow") if feed == "following" else ("id", "favorite")
            conditions.append(f"m.{field} IN (SELECT target FROM reactions WHERE player=? AND action=?)")
            args.extend((author, action))
        if not request.get("community") and not kind:
            conditions.append("m.kind!='victory'")
        if kind:
            conditions.append("m.kind = ?")
            args.append(kind)
        if query:
            if len(query) >= 3:
                conditions.append("m.rowid IN (SELECT rowid FROM moves_search WHERE moves_search MATCH ?)")
                args.append('"' + query.replace('"', '""') + '"')
            else:
                conditions.append("""m.rowid IN (SELECT rowid FROM moves_search
                                      WHERE instr(name, ?) OR instr(author, ?))""")
                args.extend((query, query))
        where = " AND ".join(conditions)
        rank = {"week": "week", "all": "likes+downloads"}.get(feed, "published_at")
        backwards = bool(cursor) and direction == "previous"
        order = "ASC" if backwards else "DESC"
        recent = rank == "published_at"
        seek = ""
        if cursor != "":
            if not isinstance(cursor, str) or (match := CURSOR.fullmatch(cursor)) is None:
                raise RequestError("invalid")
            comparison = ">" if backwards else "<"
            if recent:
                where += f" AND (m.published_at,m.id) {comparison} (?,?)"
            else:
                seek = f"WHERE (score,id) {comparison} (?,?)"
            args.extend((int(match[1]), match[2]))
        # Newest-first feeds only need reaction counts for the visible page.
        candidates = f"SELECT m.id,m.published_at FROM shared_moves m WHERE {where}"
        if recent:
            candidates += f" ORDER BY m.published_at {order},m.id {order} LIMIT {PAGE_SIZE + 1}"
        sql = f"""WITH stats AS (
            SELECT m.id, m.published_at,
                count(*) FILTER(WHERE action='like') likes,
                count(*) FILTER(WHERE action='download') downloads,
                count(*) FILTER(WHERE action IN ('like','download') AND created>=?) week,
                max(action='like' AND player=?) liked,
                max(action='favorite' AND player=?) favorite
            FROM ({candidates}) m LEFT JOIN reactions ON target=m.id
            GROUP BY m.id
        ), ranked AS (SELECT *, {rank} score FROM stats)
        SELECT * FROM ranked {seek} ORDER BY score {order}, id {order} LIMIT ?"""
        rows = self.db.execute(sql, (int(time.time()) - 604800, author, author, *args, PAGE_SIZE + 1)).fetchall()
        if not rows and cursor:
            return self.page(author, {**request, "cursor": "", "direction": "next"}) | {"reset": True}
        page = rows[:PAGE_SIZE]
        if backwards:
            page.reverse()
        more = len(rows) > PAGE_SIZE
        has_previous, has_next = (more, True) if backwards else (bool(cursor), more)
        moves = []
        for stat in page:
            row = self.db.execute("""SELECT id,name,kind,author,size,checksum,author_id AS creator,
                EXISTS(SELECT 1 FROM clips WHERE id=m.id) AS stored FROM shared_moves m WHERE id=?""",
                                  (stat["id"],)).fetchone()
            item = dict(row)
            item["online"] = bool(item.pop("stored")) or item["creator"] in self.relay.sources
            item.update(likes=stat["likes"], downloads=stat["downloads"], week=stat["week"],
                        liked=bool(stat["liked"]), favorite=bool(stat["favorite"]))
            moves.append(item)

        def link(row):
            return f"{row['score']}:{row['id']}"

        return dict(meta, moves=moves, previous=link(page[0]) if has_previous else "",
                    next=link(page[-1]) if has_next else "")

    def draw(self, kind):
        rows = self.db.execute("""SELECT checksum, data FROM shared_moves JOIN clips USING(id)
            WHERE status='public' AND kind=? AND id IN (
                SELECT id FROM shared_moves JOIN clips USING(id)
                WHERE status='public' AND kind=? ORDER BY random() LIMIT 4)""", (kind, kind))
        return {digest: data for digest, data in rows if len(data) == CLIP_SIZE
                and hashlib.sha256(data).hexdigest() == digest and valid_rotations(data)}

    def _record(self, move_id):
        return self.db.execute("SELECT rowid, * FROM shared_moves WHERE id = ?", (move_id,)).fetchone()

    def _owned(self, move_id, author):
        row = self._record(move_id)
        if row is not None and row["author_id"] != author:
            raise RequestError("owner")
        return row

    async def publish(self, author, move_id, row, request):
        name = text_field(request.get("name"), 64)
        nickname = text_field(request.get("author"), 32)
        kind = request.get("kind")
        checksum = identifier(request.get("checksum"), DIGEST)
        size = DANCE_SIZE if kind == "victory" else CLIP_SIZE
        if kind not in ("attack", "block", "victory") or request.get("size") != size:
            raise RequestError("invalid")
        if row is not None and row["checksum"] != checksum:
            raise RequestError("changed")
        if row is not None and row["status"] == "public":
            if not self.db.execute("SELECT 1 FROM clips WHERE id=?", (move_id,)).fetchone():
                data = await self.relay.validate(author, move_id, checksum, size)
                with self.db:
                    self.db.execute("INSERT OR IGNORE INTO clips VALUES (?,?)", (move_id, data))
            return {"published": True}
        self._check_publication_limits(author, checksum, row)
        data = await self.relay.validate(author, move_id, checksum, size)
        self._check_disk()
        with self.db:
            # Another author can finish publishing the same content while we stream it.
            self._check_publication_limits(author, checksum, row)
            values = (name, kind, nickname, time.time_ns() // 1000)
            if row is None:
                insert = self.db.execute("""INSERT INTO shared_moves
                    (name, kind, author, published_at, id, author_id, status, size, checksum)
                    VALUES (?, ?, ?, ?, ?, ?, 'public', ?, ?)""",
                                         (*values, move_id, author, size, checksum))
                row_id = insert.lastrowid
            else:
                self.db.execute("""UPDATE shared_moves SET name = ?, kind = ?, author = ?,
                    published_at = ?, status = 'public' WHERE id = ?""", (*values, move_id))
                row_id = row["rowid"]
            self.db.execute("INSERT INTO clips VALUES (?,?)", (move_id, data))
            self.db.execute("INSERT INTO moves_search(rowid, name, author) VALUES (?, ?, ?)",
                            (row_id, name.casefold(), nickname.casefold()))
        return {"published": True}

    def _check_publication_limits(self, author, checksum, row):
        if row is not None:
            return
        if self.db.execute("SELECT 1 FROM shared_moves WHERE checksum = ?", (checksum,)).fetchone():
            raise RequestError("duplicate")
        count = self.db.execute("SELECT count(*) FROM shared_moves WHERE author_id = ?", (author,)).fetchone()[0]
        if count >= MAX_AUTHOR_MOVES or self.db.execute("SELECT count(*) FROM shared_moves").fetchone()[0] >= MAX_MOVES:
            raise RequestError("quota")

    async def close_move(self, row):
        if row is not None and row["status"] == "public":
            with self.db:
                self.db.execute("DELETE FROM clips WHERE id=?", (row["id"],))
                self.db.execute("DELETE FROM moves_search WHERE rowid = ?", (row["rowid"],))
                self.db.execute("UPDATE shared_moves SET status = 'closed' WHERE id = ?", (row["id"],))
        if row is not None:
            await self.relay.drain(row["id"])
        return {"published": False}

    async def backfill(self, author):
        rows = self.db.execute("""SELECT id, checksum, size FROM shared_moves
            WHERE status='public' AND author_id=? AND id NOT IN (SELECT id FROM clips)""",
                               (author,)).fetchall()
        for move_id, checksum, size in rows:
            try:
                self._check_disk()
                data = await self.relay.validate(author, move_id, checksum, size)
                with self.db:
                    self.db.execute("""INSERT OR IGNORE INTO clips SELECT id, ? FROM shared_moves
                        WHERE id=? AND status='public' AND checksum=?""", (data, move_id, checksum))
            except (RelayError, RequestError, sqlite3.Error, OSError, ConnectionClosed):
                continue

    async def dispatch(self, request, socket):
        if not isinstance(request, dict):
            raise RequestError("invalid")
        author = self.author_id(request.get("key"))
        action = request.get("action")
        if action == "host":
            await self.relay.host(author, socket, self.backfill)
            return None
        if action == "page":
            return self.page(author, request)
        if action in ("like", "follow", "favorite", "download"):
            return self.react(author, action, request)
        if action == "own" and request.get("community"):
            stats = {row[0]: list(row[1:]) for row in self.db.execute("""
                SELECT m.id, count(*) FILTER(WHERE action='like'), count(*) FILTER(WHERE action='download')
                FROM shared_moves m LEFT JOIN reactions ON target=m.id
                WHERE author_id=? AND status='public' GROUP BY m.id""", (author,))}
            return {"ids": list(stats), "stats": stats, "creator": self.creator(author, author)}
        if action == "own":
            return {"ids": [row[0] for row in self.db.execute(
                "SELECT id FROM shared_moves WHERE author_id = ? AND status = 'public'", (author,))]}
        move_id = identifier(request.get("id"), ID)
        if action == "asset":
            row = self._record(move_id)
            if row is None or row["status"] != "public" or row["checksum"] != request.get("checksum"):
                raise RequestError("missing")
            done = {"done": True}
            if request.get("community"):
                done["receipt"] = self.receipt(author, move_id, row["checksum"])
            stored = self.db.execute("SELECT data FROM clips WHERE id=?", (move_id,)).fetchone()
            if stored:
                data = stored[0]
                if len(data) != row["size"] or hashlib.sha256(data).hexdigest() != row["checksum"]:
                    raise RequestError("asset")
                for offset in range(0, len(data), CHUNK_SIZE):
                    await asyncio.wait_for(socket.send(data[offset:offset + CHUNK_SIZE]), 2)
                return done
            if row["kind"] == "victory":
                raise RequestError("offline")
            if await self.relay.deliver(socket, row["author_id"], move_id, row["checksum"]):
                return done
            return None
        if action not in ("publish", "close"):
            raise RequestError("invalid")
        if move_id in self.busy:
            raise RequestError("busy")
        self._check_disk()
        self.busy.add(move_id)
        try:
            row = self._owned(move_id, author)
            if action == "close":
                return await self.close_move(row)
            return await self.publish(author, move_id, row, request)
        finally:
            self.busy.remove(move_id)


async def serve_request(exchange, socket):
    try:
        raw = await asyncio.wait_for(socket.recv(), timeout=4)
        try:
            if not isinstance(raw, str) or len(raw.encode("utf-8")) > 2048:
                raise RequestError("invalid")
            if exchange is None:
                raise RequestError("unavailable")
            result = await exchange.dispatch(json.loads(raw), socket)
        except (RequestError, RelayError) as error:
            result = {"error": str(error)}
        except (ValueError, RecursionError):
            result = {"error": "invalid"}
        except OSError:
            result = {"error": "database"}
        except sqlite3.Error:
            result = {"error": "database"}
        if result is not None:
            await socket.send(json.dumps(result, ensure_ascii=False, separators=(",", ":")))
            # Leave time for clients to read queued frames before the WebSocket closes.
            await asyncio.wait_for(socket.wait_closed(), 1)
    except (ConnectionClosed, TimeoutError):
        pass
