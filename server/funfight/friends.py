"""Persistent friends and requests, with live presence and lobby invitations."""

import asyncio
from collections import Counter
import hashlib
import json
import re
import sqlite3
from time import monotonic

from websockets.exceptions import ConnectionClosed


KEY = re.compile(r"[a-f0-9]{64}")
PLAYER_ID = re.compile(r"[A-F0-9]{16}")
RELATION_LIMIT = 64
RATING_DELTA = 25


class Friends:
    def __init__(self, path):
        self.db = sqlite3.connect(path, isolation_level=None)
        self.db.executescript("""
            PRAGMA foreign_keys = ON;
            PRAGMA max_page_count = 8192;
            CREATE TABLE IF NOT EXISTS players (
                id TEXT PRIMARY KEY, digest TEXT NOT NULL UNIQUE, name TEXT NOT NULL
            );
            CREATE TABLE IF NOT EXISTS ratings (
                id TEXT PRIMARY KEY REFERENCES players(id),
                points INTEGER NOT NULL DEFAULT 1000,
                wins INTEGER NOT NULL DEFAULT 0,
                losses INTEGER NOT NULL DEFAULT 0,
                streak INTEGER NOT NULL DEFAULT 0,
                best INTEGER NOT NULL DEFAULT 0
            );
            CREATE INDEX IF NOT EXISTS standings ON ratings(points DESC, wins DESC, id);
            CREATE TABLE IF NOT EXISTS relationships (
                low TEXT NOT NULL REFERENCES players(id),
                high TEXT NOT NULL REFERENCES players(id),
                sender TEXT NOT NULL REFERENCES players(id),
                accepted INTEGER NOT NULL DEFAULT 0,
                unread INTEGER NOT NULL DEFAULT 1,
                PRIMARY KEY (low, high)
            );
            CREATE INDEX IF NOT EXISTS relationships_high ON relationships(high);
        """)
        self.sessions = {}
        self.invites = {}
        self.connections = Counter()

    def identify(self, key, name):
        if not isinstance(key, str) or not KEY.fullmatch(key) or not isinstance(name, str):
            return ""
        name = " ".join(name.split())
        if not 1 <= len(name) <= 32 or not name.isprintable():
            return ""
        digest = hashlib.sha256(key.encode("ascii")).hexdigest()
        player = digest[:16].upper()
        stored = self.db.execute("SELECT digest, name FROM players WHERE id=?", (player,)).fetchone()
        if stored is None:
            self.db.execute("INSERT INTO players VALUES(?,?,?)", (player, digest, name))
        elif stored[0] != digest:
            return ""
        elif stored[1] != name:
            self.db.execute("UPDATE players SET name=? WHERE id=?", (name, player))
            self._notify_contacts(player)
        return player

    def record_result(self, winner, loser):
        if not winner or not loser or winner == loser:
            return {}
        self.db.execute("BEGIN IMMEDIATE")
        try:
            self.db.executemany("INSERT OR IGNORE INTO ratings(id) VALUES(?)", [(winner,), (loser,)])
            scores = dict(self.db.execute("SELECT id, points FROM ratings WHERE id IN (?,?)",
                                          (winner, loser)))
            delta = RATING_DELTA
            self.db.execute("""UPDATE ratings SET points=points+?, wins=wins+1,
                streak=streak+1, best=max(best, streak+1) WHERE id=?""", (delta, winner))
            self.db.execute("""UPDATE ratings SET points=points-?, losses=losses+1,
                streak=0 WHERE id=?""", (delta, loser))
            self.db.commit()
        except sqlite3.Error:
            self.db.rollback()
            raise
        return {winner: dict(points=scores[winner]+delta, delta=delta),
                loser: dict(points=scores[loser]-delta, delta=-delta)}

    def leaderboard(self, player):
        cursor = self.db.execute("""SELECT r.id, p.name, points, wins, losses, streak, best
            FROM ratings r JOIN players p ON p.id=r.id
            ORDER BY points DESC, wins DESC, r.id LIMIT 100""")
        fields = [field[0] for field in cursor.description]
        rows = [dict(zip(fields, row), place=i) for i, row in enumerate(cursor, 1)]
        own = next((row for row in rows if row["id"] == player), None)
        if own is None:
            row = self.db.execute("""SELECT r.id, p.name, points, wins, losses, streak, best,
                1 + (SELECT count(*) FROM ratings x WHERE
                    (x.points, x.wins, x.id < r.id) > (r.points, r.wins, 0))
                FROM ratings r JOIN players p ON p.id=r.id WHERE r.id=?""", (player,)).fetchone()
            own = dict(zip(fields + ["place"], row)) if row else {}
        return dict(rows=rows, own=own)

    def contacts(self, player):
        return self.db.execute("""
            SELECT p.id, p.name, r.sender, r.accepted, r.unread FROM relationships r
            JOIN players p ON p.id = CASE WHEN r.low = ? THEN r.high ELSE r.low END
            WHERE r.low = ? OR r.high = ? ORDER BY p.name COLLATE NOCASE, p.id
        """, (player, player, player)).fetchall()

    def publish(self, *players):
        for player in set(players):
            peers = self.sessions.get(player)
            if not peers:
                continue
            friends, incoming, outgoing = [], [], []
            for other, name, sender, accepted, unread in self.contacts(player):
                if accepted:
                    friends.append({"id": other, "name": name, "online": bool(self.sessions.get(other))})
                elif sender == player:
                    outgoing.append(other)
                else:
                    incoming.append({"id": other, "name": name, "unread": bool(unread)})
            invites = []
            for sender, (code, mode) in self.invites.get(player, {}).items():
                name = self.db.execute("SELECT name FROM players WHERE id=?", (sender,)).fetchone()[0]
                invites.append({"id": sender, "name": name, "code": code, "mode": mode})
            data = json.dumps({
                "t": "friends", "ratings": True, "id": player, "friends": friends,
                "incoming": incoming, "outgoing": outgoing, "invites": invites,
            }, separators=(",", ":"))
            for peer in peers:
                peer.offer_snapshot(data)

    def _notify_contacts(self, player):
        self.publish(player, *(contact[0] for contact in self.contacts(player)))

    def request(self, sender, recipient):
        if not self.valid_id(recipient) or sender == recipient:
            return "invalid_id"
        if self.db.execute("SELECT 1 FROM players WHERE id=?", (recipient,)).fetchone() is None:
            return "unknown_id"
        pair = tuple(sorted((sender, recipient)))
        row = self.db.execute(
            "SELECT sender, accepted FROM relationships WHERE low=? AND high=?", pair
        ).fetchone()
        if row is not None:
            if row[1]:
                return "already_friends"
            return "pending" if row[0] == sender else "incoming"
        if any(len(self.contacts(player)) >= RELATION_LIMIT for player in pair):
            return "friend_limit"
        self.db.execute("INSERT INTO relationships (low, high, sender) VALUES(?,?,?)", (*pair, sender))
        self.publish(*pair)
        return "sent"

    def answer(self, player, sender, accepted):
        if not self.valid_id(sender) or type(accepted) is not bool:
            return "invalid_id"
        pair = tuple(sorted((player, sender)))
        statement = "UPDATE relationships SET accepted=1, unread=0" if accepted else "DELETE FROM relationships"
        changed = self.db.execute(
            statement + " WHERE low=? AND high=? AND sender=? AND sender<>? AND accepted=0",
            (*pair, sender, player),
        ).rowcount
        if not changed:
            return "no_request"
        self.publish(*pair)
        return "accepted" if accepted else "declined"

    def seen(self, player, senders):
        if not isinstance(senders, list) or len(senders) > RELATION_LIMIT or not all(map(self.valid_id, senders)):
            return "invalid_id"
        changed = 0
        for sender in set(senders) - {player}:
            changed += self.db.execute("""
                UPDATE relationships SET unread=0 WHERE low=? AND high=? AND sender=? AND accepted=0 AND unread=1
            """, (*sorted((player, sender)), sender)).rowcount
        if changed:
            self.publish(player)
        return None

    @staticmethod
    def valid_id(value):
        return isinstance(value, str) and PLAYER_ID.fullmatch(value) is not None

    def can_invite(self, sender, recipient):
        if not sender or not self.valid_id(recipient) or sender == recipient:
            return "friend_required"
        if not self.db.execute(
            "SELECT 1 FROM relationships WHERE low=? AND high=? AND accepted=1",
            tuple(sorted((sender, recipient))),
        ).fetchone():
            return "friend_required"
        return None if self.sessions.get(recipient) else "friend_offline"

    def invite(self, sender, recipient, code, mode="classic"):
        self.invites.setdefault(recipient, {})[sender] = (code, mode)
        self.publish(recipient)

    def cancel_invite(self, sender, recipient, code):
        invites = self.invites.get(recipient)
        if invites and invites.get(sender, (None,))[0] == code:
            del invites[sender]
            if not invites:
                del self.invites[recipient]
            self.publish(recipient)

    async def serve(self, peer):
        socket = peer.socket
        player = ""
        key = ""
        auth_deadline = monotonic() + 5
        try:
            while True:
                raw = await asyncio.wait_for(socket.recv(), 12 if player else auth_deadline - monotonic())
                now = monotonic()
                peer.available = min(12.0, peer.available + (now - peer.last_message) * 5) - 1
                peer.last_message = now
                if not isinstance(raw, str) or len(raw) > 4096 or peer.available < 0:
                    break
                message = json.loads(raw)
                if not isinstance(message, dict):
                    break
                action = message.get("t")
                if action == "ping":
                    stamp = message.get("stamp")
                    if type(stamp) is not int or not 0 <= stamp <= 2**53:
                        break
                    peer.send("pong", stamp=stamp)
                    continue
                if not player:
                    if action != "auth":
                        break
                    key = message.get("key")
                    player = self.identify(key, message.get("name"))
                    if not player:
                        break
                    peers = self.sessions.setdefault(player, set())
                    peers.add(peer)
                    self._notify_contacts(player)
                    continue
                target = message.get("id")
                if action == "leaderboard":
                    peer.send("leaderboard", **self.leaderboard(player))
                    continue
                if action == "request":
                    result = self.request(player, target)
                elif action == "answer":
                    result = self.answer(player, target, message.get("accept"))
                elif action == "seen":
                    result = self.seen(player, message.get("ids"))
                elif action == "name":
                    result = None if self.identify(key, message.get("name")) == player else "invalid_id"
                else:
                    break
                if result:
                    peer.send("friend_feedback", action=action, id=target if self.valid_id(target) else "", code=result)
        except (ConnectionClosed, TimeoutError, ValueError, RecursionError, sqlite3.Error):
            pass
        finally:
            if player:
                peers = self.sessions[player]
                peers.discard(peer)
                if not peers:
                    del self.sessions[player]
                    try:
                        self._notify_contacts(player)
                    except sqlite3.Error:
                        pass
            await socket.close()
