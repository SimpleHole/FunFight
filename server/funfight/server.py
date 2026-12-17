"""FunFight WebSocket matchmaking and authoritative simulation."""

import argparse
import asyncio
from collections import Counter, deque
import hashlib
from http import HTTPStatus
import json
import logging
from pathlib import Path
import re
import secrets
import signal
import sqlite3
from time import monotonic

from websockets.asyncio.server import serve
from websockets.exceptions import ConnectionClosed

from combat import Bout, ROUND_TICKS, TICK_RATE
from friends import Friends
from move_exchange import MoveExchange, RequestError, serve_request
from move_storage import CLIP_SIZE, DANCE_SIZE, valid_rotations

LIMIT = 64
CONNECTION_LIMIT_PER_IP = 12
RECONNECT_SECONDS = 12
WINS_TO_MATCH = 2
PICK_TICKS = 15 * TICK_RATE
ROUND_BREAK_TICKS = 2 * TICK_RATE
ASSET_SIZE = CLIP_SIZE
VICTORY_SIZE = DANCE_SIZE
DIGEST = re.compile(r"[a-f0-9]{64}")
INVITE = re.compile(r"[A-F0-9]{8}")
TOKEN = re.compile(r"[A-Za-z0-9_-]{43}")


def valid_asset(data):
    if len(data) != ASSET_SIZE:
        return False
    # Fixed little-endian signed quaternion components. No transforms, files or scripts.
    return valid_rotations(data)


def encode(message):
    return json.dumps(message, separators=(",", ":"))


class Player:
    def __init__(self, peer):
        self.partner = None
        self.agreed = False
        self.advanced = False
        self.share = False
        self.mode = "classic"
        self.ranked = False
        self.victory_sent = False
        self.dance_author = ""
        self.id = secrets.token_hex(16)
        self.peer = peer
        self.match = None
        self.token = ""
        self.loadout = None
        self.missing = None
        self.ready = False
        self.lost_at = 0.0
        self.last_input = 0.0
        self.social_id = ""
        self.invited_id = ""
        self.invite_code = ""


class Peer:
    def __init__(self, socket, ip, now):
        self.socket = socket
        self.ip = ip
        self.player = Player(self)
        self.messages = deque()
        self.snapshot = None
        self.wake = asyncio.Event()
        self.last_seen = self.last_message = now
        self.available = 24.0
        self.next_intent = 0.0

    def send(self, kind, **values):
        self.enqueue(encode({"t": kind, **values}))

    def enqueue(self, data):
        if len(self.messages) >= 16:
            self.socket.transport.abort()
            return
        self.messages.append(data)
        self.wake.set()

    def offer_snapshot(self, data):
        self.snapshot = data
        self.wake.set()

    async def write(self):
        try:
            while True:
                await self.wake.wait()
                self.wake.clear()
                while self.messages:
                    await asyncio.wait_for(self.socket.send(self.messages.popleft()), 2)
                if self.snapshot is not None:
                    data, self.snapshot = self.snapshot, None
                    await asyncio.wait_for(self.socket.send(data), 2)
        except (TimeoutError, ConnectionClosed):
            self.socket.transport.abort()


class Match:
    def __init__(self, players, now, exchange=None):
        self.ranked = False
        self.exchange = exchange
        self.mode = players[0].mode if players else "classic"
        self.advanced = self.mode in ("trial", "random") and all(p.advanced for p in players)
        self.goal = 3 if self.mode == "evolution" else WINS_TO_MATCH
        self.offers = []
        self.picker = -1
        self.selection_due = False
        self.pick_ticks = 0
        self.deal = []
        self.public = {}
        self.players = players
        self.loading_deadline = now + 45
        self.assets = {}
        self.uploads = [set(), set()]
        self.bout = None
        self.round_number = 1
        self.wins = [0, 0]
        self.round_winner = -1
        self.round_decider = ""
        self.break_ticks = 0

    def start_round(self, rules):
        self.bout = Bout(rules, self.mode == "trial" and not self.advanced, self.advanced)
        if self.mode == "evolution":
            if not self.deal:
                self.deal = [["s0", "", "s2", ""] for _ in self.players]
            self.bout.clock = -4 * TICK_RATE
            held = {key for hand in self.deal for key in hand}
            self.public = {k: v for k, v in self.public.items() if k in held}
            for p in self.players:
                self.send_deal(p.peer)
            return
        self.deal = [p.loadout["moves"] for p in self.players]
        if self.mode != "random":
            return
        self.bout.clock = -5 * TICK_RATE
        self.public.clear()
        self.deal = [[], []]
        for offset, kind in ((0, "attack"), (2, "block")):
            pool = {f"s{offset}", f"s{offset+1}"}
            for p in self.players:
                if p.share:
                    pool.update(filter(None, p.loadout["moves"][offset:offset+2]))
            try:
                available = self.exchange.draw(kind) if self.exchange else {}
            except sqlite3.Error:
                available = {}
            pool.update(available)
            for hand in self.deal:
                hand.extend(secrets.SystemRandom().sample(sorted(pool), 2))
                self.public.update({key: available[key] for key in hand if key in available})
        for p in self.players:
            self.send_deal(p.peer)

    def send_deal(self, peer):
        if self.mode in ("random", "evolution"):
            peer.send("deal", slots=self.deal, ids=list(self.public), round=self.round_number)
            for key, data in self.public.items():
                peer.enqueue(bytes.fromhex(key) + data)

            if self.offers:
                self.send_options(peer)

    def begin_selection(self):
        # Only combat slots and public combat clips participate. Keep enough built-in
        # alternatives for two full, disjoint hands even with an empty catalog.
        held = {key for hand in self.deal for key in hand}
        pool, data = {}, {}
        for offset, kind, styles in ((0, "attack", (0, 1, 4, 5, 6, 7)),
                                     (2, "block", (2, 3, 8, 9, 10, 11))):
            try:
                available = self.exchange.draw(kind) if self.exchange else {}
            except sqlite3.Error:
                available = {}
            data.update(available)
            ids = set(available) | {f"s{i}" for i in styles}
            for player in self.players:
                if player.share:
                    ids.update(filter(None, player.loadout["moves"][offset:offset + 2]))
            for key in ids - held:
                pool.setdefault(key, offset)
        rng = secrets.SystemRandom()
        # Both players fill the same category so every offer is playable for
        # either turn. Only offer replacements once all four slots are full.
        empty = [off for off in (0, 2) if not self.deal[0][off + 1]]
        if empty:
            category = rng.choice(empty)
            choices = rng.sample([k for k in pool if pool[k] == category], 3)
        else:
            choices = [rng.choice([k for k in pool if pool[k] == off]) for off in (0, 2)]
            choices.append(rng.choice([k for k in pool if k not in choices]))
            rng.shuffle(choices)
        self.offers = [{"id": k, "base": pool[k]} for k in choices]
        self.public.update({k: data[k] for k in choices if k in data})
        self.picker = 1 - self.round_winner
        self.pick_ticks = PICK_TICKS
        for p in self.players:
            self.send_deal(p.peer)

    def send_options(self, peer):
        peer.send("options", choices=self.offers, picker=self.picker,
                  seconds=(self.pick_ticks + TICK_RATE - 1) // TICK_RATE,
                  round=self.round_number)

    def destinations(self, offer):
        base = offer["base"]
        slots = [base, base + 1]
        return [i for i in slots if not self.deal[self.picker][i]] or slots

    def pick(self, side, number, key, slot):
        if (side != self.picker or not self.offers or number != self.round_number
                or type(slot) is not int or not all(p.peer for p in self.players)):
            return
        offer = next((item for item in self.offers if item["id"] == key), None)
        if not offer or slot not in self.destinations(offer):
            return
        self.deal[side][slot] = key
        self.offers.remove(offer)
        if side == self.round_winner:
            self.offers.clear()
            self.picker = -1
            self.pick_ticks = 0
            self.break_ticks = 1
        else:
            self.picker = self.round_winner
            self.pick_ticks = PICK_TICKS
        for p in self.players:
            self.send_options(p.peer)

    def advance(self, rules):
        if self.offers:
            self.pick_ticks -= 1
            if self.pick_ticks <= 0:
                offer = secrets.choice(self.offers)
                self.pick(self.picker, self.round_number, offer["id"], self.destinations(offer)[0])
            return None
        if self.break_ticks:
            self.bout.contact_frame = False
            self.break_ticks -= 1
            if self.break_ticks == 0 and self.selection_due:
                self.selection_due = False
                self.begin_selection()
            elif self.break_ticks == 0:
                self.round_number += 1
                self.start_round(rules)
                self.round_winner = -1
                self.round_decider = ""
            return None
        self.bout.tick()
        if not self.bout.finished():
            return None
        self.round_winner, self.round_decider = self.bout.outcome()
        self.wins[self.round_winner] += 1
        if self.wins[self.round_winner] == self.goal:
            return self.round_winner
        self.selection_due = self.mode == "evolution"
        self.break_ticks = ROUND_BREAK_TICKS
        return None

    def send(self, kind, **values):
        for player in self.players:
            if player.peer is not None:
                player.peer.send(kind, **values)

    def snapshot(self):
        return encode({
            "t": "state", "tick": self.bout.clock,
            "freeze": self.bout.freeze, "slow": self.bout.slow,
            "left": max(0, ROUND_TICKS - max(0, self.bout.clock)),
            "round": self.round_number, "wins": self.wins,
            "round_winner": self.round_winner, "decider": self.round_decider,
            "f": [f.status() for f in self.bout.fighters],
        })


class Game:
    def __init__(self, rules, catalog, exchange=None, friends=None):
        self.rules = rules
        self.catalog = catalog
        self.db = sqlite3.connect(":memory:", isolation_level=None)
        self.db.executescript("""
            CREATE TABLE waiting (
                player TEXT PRIMARY KEY, code TEXT UNIQUE,
                joined REAL NOT NULL, expires REAL NOT NULL
            );
            CREATE INDEX queue_order ON waiting (code, joined);
        """)
        self.waiting_players = {}
        self.peers = set()
        self.ip_counts = Counter()
        self.matches = set()
        self.tokens = {}
        self.exchange = exchange
        self.friends = friends
        self.library_connections = Counter()
        self.library_total = 0

    async def handshake(self, connection, request):
        if request.path == "/health":
            waiting = self.db.execute("SELECT count(*) FROM waiting").fetchone()[0]
            return connection.respond(HTTPStatus.OK, encode({
                "peers": len(self.peers), "waiting": waiting, "matches": len(self.matches),
                "tokens": len(self.tokens), "clip_bytes": sum(
                    len(data) for m in self.matches for data in m.assets.values()),
            }) + "\n")
        if request.path == "/library":
            return None
        if request.path == "/friends":
            if self.friends is None:
                return connection.respond(HTTPStatus.SERVICE_UNAVAILABLE, "Friends unavailable\n")
            return None
        if request.path != "/play":
            return connection.respond(HTTPStatus.NOT_FOUND, "Not found\n")
        if len(self.peers) >= LIMIT:
            return connection.respond(HTTPStatus.SERVICE_UNAVAILABLE, "Server busy\n")
        return None

    async def handler(self, socket):
        # The application binds to loopback; nginx overwrites this header.
        ip = socket.request.headers.get("X-Real-IP") or socket.remote_address[0]
        if socket.request.path == "/friends":
            await self.serve_friends(socket, ip)
            return
        if socket.request.path == "/library":
            if self.library_total >= 56 or self.library_connections[ip] >= 6:
                await socket.close(1013, "Server busy")
                return
            self.library_total += 1
            self.library_connections[ip] += 1
            try:
                await serve_request(self.exchange, socket)
            finally:
                self.library_total -= 1
                self.library_connections[ip] -= 1
                if not self.library_connections[ip]:
                    del self.library_connections[ip]
            return
        if len(self.peers) >= LIMIT or self.ip_counts[ip] >= CONNECTION_LIMIT_PER_IP:
            await socket.close(1013, "Server busy")
            return
        self.ip_counts[ip] += 1
        peer = Peer(socket, ip, monotonic())
        self.peers.add(peer)
        writer = asyncio.create_task(peer.write())
        peer.send("connected", v=self.catalog["protocol"], advanced=True, evolution=True,
                  ranked=self.friends is not None)
        try:
            async for raw in socket:
                now = monotonic()
                peer.available = min(24.0, peer.available + (now - peer.last_message) * 32)
                peer.last_message = now
                if peer.available < 1:
                    await socket.close(1008, "Rate limit")
                    break
                peer.available -= 1
                peer.last_seen = now
                if not self.receive(peer, raw, now):
                    await socket.close(1008, "Invalid request")
                    break
        except ConnectionClosed:
            pass
        finally:
            self.peers.discard(peer)
            self.ip_counts[ip] -= 1
            if not self.ip_counts[ip]:
                del self.ip_counts[ip]
            writer.cancel()
            self.disconnect(peer, monotonic())
            await asyncio.gather(writer, return_exceptions=True)

    async def serve_friends(self, socket, ip):
        friends = self.friends
        if friends is None or sum(friends.connections.values()) >= 128 or friends.connections[ip] >= 8:
            await socket.close(1013, "Server busy")
            return
        friends.connections[ip] += 1
        peer = Peer(socket, ip, monotonic())
        writer = asyncio.create_task(peer.write())
        peer.send("friends_connected")
        try:
            await friends.serve(peer)
        finally:
            writer.cancel()
            friends.connections[ip] -= 1
            if not friends.connections[ip]:
                del friends.connections[ip]
            await asyncio.gather(writer, return_exceptions=True)

    def receive(self, peer, raw, now):
        player = peer.player
        if player.peer is not peer:
            return False
        if isinstance(raw, bytes):
            return self.asset(player, raw)
        if len(raw) > 2048:
            return False
        try:
            message = json.loads(raw)
        except (ValueError, RecursionError):
            return False
        if not isinstance(message, dict):
            return False
        kind = message.get("t")
        if kind == "ping":
            stamp = message.get("stamp")
            if type(stamp) is not int or not 0 <= stamp <= 2**53:
                return False
            peer.send("pong", stamp=stamp)
            return True
        if kind in ("queue", "create", "join", "resume"):
            self.end_pair(player)
            if now < peer.next_intent:
                return False
            peer.next_intent = now + .5
            if kind == "resume":
                return self.resume(peer, message.get("token"), now)
            return self.matchmake(peer, kind, message, now)
        if kind == "rematch":
            other = player.partner
            if other is None:
                peer.send("declined")
            elif not player.agreed:
                player.agreed = True
                if other.agreed:
                    players = sorted((player, other), key=lambda p: p.side)
                    self.pair(players, now, replay=True)
                else:
                    other.peer.send("requested")
            return True
        if kind == "leave":
            self.end_pair(player)
            self.dequeue(player)
            if player.match is not None:
                self.forfeit(player, "left")
            peer.send("left")
            return True
        match = player.match
        if match is None:
            return kind in ("input", "want", "ready", "pick")
        if kind == "pick":
            if match.mode == "evolution" and type(message.get("round")) is int:
                match.pick(player.side, message["round"], message.get("id"), message.get("slot"))
            return True
        if kind == "input":
            axis, slot = message.get("axis"), message.get("slot")
            round_number = message.get("round")
            if (type(axis) is not int or axis not in (-1, 0, 1)
                    or type(slot) is not int or not -1 <= slot <= (10 if match.advanced else 3)
                    or type(round_number) is not int or not 1 <= round_number < 2 * match.goal):
                return False
            if (match.bout is not None and match.bout.clock >= 0 and not match.break_ticks and not match.offers
                    and round_number == match.round_number and all(p.peer is not None for p in match.players)):
                fighter = match.bout.fighters[match.players.index(player)]
                fighter.axis = axis
                player.last_input = now
                if slot >= 0 and fighter.request < 0 and not match.bout.slow:
                    base = self.rules["techniques"][slot]["slot"] if match.advanced else slot
                    if slot >= 8 or match.deal[player.side][base]:
                        fighter.request = slot
            return True
        if kind == "want":
            return self.request_assets(player, message.get("ids"))
        if kind == "ready" and match.bout is None and player.missing == set():
            player.ready = True
            if all(p.ready for p in match.players):
                match.assets.clear()
                match.send("start")
                match.start_round(self.rules)
            else:
                peer.send("ready")
            return True
        return False

    def verify_loadout(self, message):
        hero, version, moves = (message.get(k) for k in ("hero", "hero_version", "moves"))
        if type(message.get("v")) is not int or message["v"] != self.catalog["protocol"]:
            return False
        if not isinstance(hero, str) or hero not in self.catalog["hero_versions"]:
            return False
        if version != self.catalog["hero_versions"][hero] or not isinstance(moves, list) or len(moves) != 4:
            return False
        for i, move in enumerate(moves):
            standard = ("s0", "s1") if i < 2 else ("s2", "s3")
            if not isinstance(move, str) or move and move not in standard and not DIGEST.fullmatch(move):
                return False
        return True

    def matchmake(self, peer, kind, message, now):
        player = peer.player
        if player.match is not None or player.id in self.waiting_players:
            return False
        if not self.verify_loadout(message):
            peer.send("error", code="loadout")
            return True
        player.advanced = message.get("advanced") is True
        player.share = message.get("share") is True
        player.mode = message.get("mode", "classic")
        if player.mode not in ("classic", "random", "trial", "evolution"):
            return False
        player.ranked = kind == "queue" and player.mode == "classic" and message.get("ranked") is True
        player.evolution = message.get("evolution") is True
        if player.mode == "evolution" and not player.evolution:
            peer.send("error", code="evolution")
            return True
        player.social_id = ""
        if self.friends is not None and message.get("friend_key"):
            try:
                player.social_id = self.friends.identify(message.get("friend_key"), message.get("nickname"))
            except sqlite3.Error:
                logging.warning("Friends database unavailable for matchmaking")
        if player.ranked and not player.social_id:
            peer.send("error", code="ranked_unavailable")
            return True
        player.loadout = {k: message[k] for k in ("hero", "hero_version", "moves")}
        code = None
        other = None
        recipient = ""
        if kind == "join":
            code = message.get("code")
            if not isinstance(code, str) or not INVITE.fullmatch(code):
                peer.send("error", code="invalid_code")
                return True
            other = self.db.execute("SELECT player FROM waiting WHERE code=? AND expires>?",
                                    (code, now)).fetchone()
            if not other or self.waiting_players[other[0]].invited_id not in ("", player.social_id):
                peer.send("error", code="invalid_code")
                return True
        elif kind == "queue":
            for row in self.db.execute(
                "SELECT player FROM waiting WHERE code IS NULL AND expires>? ORDER BY joined", (now,)
            ):
                waiting = self.waiting_players[row[0]]
                if waiting.mode != player.mode or waiting.ranked != player.ranked:
                    continue
                if player.ranked and waiting.social_id == player.social_id:
                    continue
                other = row
                break
        elif kind == "create":
            if message.get("invite_id"):
                recipient = message["invite_id"]
                error = self.friends.can_invite(player.social_id, recipient) if self.friends else "friends_unavailable"
                if error:
                    peer.send("error", code=error)
                    return True
            code = secrets.token_hex(4).upper()
            while self.db.execute("SELECT 1 FROM waiting WHERE code=?", (code,)).fetchone():
                code = secrets.token_hex(4).upper()
        if other:
            opponent = self.waiting_players[other[0]]
            if opponent.mode == "evolution" and not player.evolution:
                peer.send("error", code="evolution")
                return True
            self.dequeue(opponent)
            if opponent.mode in ("random", "evolution"):
                for participant in (opponent, player):
                    if not participant.share:
                        participant.loadout["moves"] = ["s0", "s1", "s2", "s3"]
            self.pair([opponent, player], now, ranked=player.ranked)
        else:
            self.waiting_players[player.id] = player
            timeout = 180 if code else 120
            self.db.execute("INSERT INTO waiting VALUES(?,?,?,?)", (player.id, code, now, now + timeout))
            if recipient:
                player.invited_id, player.invite_code = recipient, code
                self.friends.invite(player.social_id, recipient, code, player.mode)
            peer.send("waiting", code=code or "", timeout=timeout)
        return True

    def pair(self, players, now, replay=False, ranked=False):
        match = Match(players, now, self.exchange)
        match.ranked = ranked
        self.matches.add(match)
        for side, fighter in enumerate(players):
            fighter.partner = None
            fighter.agreed = fighter.victory_sent = False
            if not replay:
                fighter.dance_author = ""
            fighter.mode = match.mode
            fighter.side = side
            fighter.match = match
            fighter.token = secrets.token_urlsafe(32)
            self.tokens[fighter.token] = fighter
            fighter.peer.send("restart" if replay else "paired", side=side, token=fighter.token,
                              mode=match.mode, advanced=match.advanced, players=[p.loadout for p in players])
        if replay:
            match.start_round(self.rules)

    @staticmethod
    def end_pair(player):
        other = player.partner
        if other:
            player.partner = other.partner = None
            player.loadout = other.loadout = None
            if other.peer:
                other.peer.send("declined")

    def dequeue(self, player):
        if self.waiting_players.pop(player.id, None) is not None:
            self.db.execute("DELETE FROM waiting WHERE player=?", (player.id,))
            if player.invited_id:
                self.friends.cancel_invite(player.social_id, player.invited_id, player.invite_code)
                player.invited_id = player.invite_code = ""

    def request_assets(self, player, ids):
        match = player.match
        if match.bout is not None or player.missing is not None or not isinstance(ids, list) or len(ids) > 4:
            return False
        side = match.players.index(player)
        opponent = match.players[1 - side]
        allowed = opponent.loadout["moves"]
        if any(not isinstance(i, str) or not DIGEST.fullmatch(i) or i not in allowed for i in ids):
            return False
        player.missing = set(ids)
        for asset_id in set(ids):
            if asset_id in match.assets:
                player.peer.enqueue(bytes.fromhex(asset_id) + match.assets[asset_id])
                player.missing.discard(asset_id)
            elif asset_id not in match.uploads[1 - side]:
                match.uploads[1 - side].add(asset_id)
                opponent.peer.send("upload", id=asset_id)
        return True

    def asset(self, player, raw):
        match = player.match
        if match is None:
            return False
        if len(raw) != ASSET_SIZE + 32 and raw.startswith(b"WIN"):
            if match.bout is not None or player.victory_sent:
                return True
            player.victory_sent = True
            data = raw[35:]
            if (len(data) == VICTORY_SIZE and 0 < int.from_bytes(data[:2], "little") <= 5000
                    and hashlib.sha256(data).digest() == raw[3:35] and valid_rotations(data[2:])):
                if self.exchange:
                    try:
                        player.dance_author = self.exchange.dance_author(raw[3:35].hex())
                    except sqlite3.Error:
                        logging.warning("Dance attribution unavailable")
                for p in match.players:
                    p.peer.enqueue(bytes([player.side]) + raw[3:])
            return True
        if match.bout is not None or len(raw) != ASSET_SIZE + 32:
            return False
        side = match.players.index(player)
        asset_id, data = raw[:32].hex(), raw[32:]
        if asset_id not in match.uploads[side] or hashlib.sha256(data).hexdigest() != asset_id or not valid_asset(data):
            return False
        match.uploads[side].remove(asset_id)
        match.assets[asset_id] = data
        opponent = match.players[1 - side]
        opponent.missing.remove(asset_id)
        opponent.peer.enqueue(raw)
        return True

    def disconnect(self, peer, now):
        player = peer.player
        if player.peer is not peer:
            return
        self.dequeue(player)
        self.end_pair(player)
        player.peer = None
        if player.match is not None:
            match = player.match
            if match.bout is None:
                self.finish(match, -1, "load_disconnect")
            else:
                player.lost_at = now
                for fighter in match.bout.fighters:
                    fighter.axis, fighter.request = 0, -1
                for other in match.players:
                    if other.peer is not None:
                        other.peer.snapshot = None
                match.send("paused", seconds=RECONNECT_SECONDS)

    def resume(self, peer, token, now):
        if not isinstance(token, str) or not TOKEN.fullmatch(token):
            return False
        player = self.tokens.get(token)
        if player is None or player.match.bout is None or (
            player.lost_at and now - player.lost_at >= RECONNECT_SECONDS
        ):
            peer.send("error", code="resume_expired")
            return True
        old = player.peer
        peer.player = player
        player.peer = peer
        player.lost_at = 0
        if old is not None:
            old.socket.transport.abort()
        match = player.match
        if all(p.peer is not None for p in match.players):
            match.send("resumed")
        else:
            remaining = RECONNECT_SECONDS - max(now - p.lost_at for p in match.players if p.peer is None)
            peer.send("paused", seconds=max(0, round(remaining)))
        match.send_deal(peer)
        peer.offer_snapshot(match.snapshot())
        return True

    def forfeit(self, player, reason):
        match = player.match
        if match.bout is None:
            self.finish(match, -1, "load_disconnect")
        else:
            opponent = 1 - match.players.index(player)
            self.finish(match, opponent if match.players[opponent].peer is not None else -1, reason)

    def finish(self, match, winner, reason):
        changes = {}
        if match.ranked and self.friends and winner in (0, 1) and match.bout is not None:
            try:
                changes = self.friends.record_result(match.players[winner].social_id,
                                                     match.players[1-winner].social_id)
            except sqlite3.Error:
                logging.exception("Could not save duel ratings")
        terminal = match.snapshot() if match.bout is not None else None
        for side, player in enumerate(match.players):
            self.tokens.pop(player.token, None)
            player.match = player.missing = None
            if reason == "fight":
                player.partner = match.players[1 - side]
            else:
                player.loadout = None
            player.ready = False
            player.token = ""
            if player.peer is not None:
                player.peer.snapshot = None
                if terminal is not None:
                    player.peer.enqueue(terminal)
                opponent = match.players[1 - side].social_id
                player.peer.send("result", winner=winner, reason=reason,
                                 rating=changes.get(player.social_id, {}),
                                 dance_author=match.players[winner].dance_author if reason == "fight" else "",
                                 opponent=opponent if terminal is not None and opponent != player.social_id else "")
        match.assets.clear()
        self.matches.remove(match)

    def step(self, now):
        for match in tuple(self.matches):
            if match.bout is None:
                if now >= match.loading_deadline:
                    self.finish(match, -1, "load_timeout")
                continue
            if not all(p.peer is not None for p in match.players):
                for player in match.players:
                    if player.lost_at and now - player.lost_at >= RECONNECT_SECONDS:
                        self.forfeit(player, "disconnected")
                        break
                continue
            for player, fighter in zip(match.players, match.bout.fighters):
                if now - player.last_input > .65:
                    fighter.axis, fighter.request = 0, -1
            winner = match.advance(self.rules)
            if match.offers:
                if match.pick_ticks % TICK_RATE == 0 and match.pick_ticks < PICK_TICKS:
                    for p in match.players:
                        match.send_options(p.peer)
                continue
            snapshot_tick = match.break_ticks or match.bout.clock
            if winner is not None:
                self.finish(match, winner, "fight")
            elif match.bout.contact_frame:
                frame = match.snapshot()
                for player in match.players:
                    player.peer.snapshot = None
                    player.peer.enqueue(frame)
            elif (match.bout.freeze + match.bout.slow or snapshot_tick) % 2 == 0:
                frame = match.snapshot()
                for player in match.players:
                    player.peer.offer_snapshot(frame)

    def sweep(self, now):
        for (player_id,) in self.db.execute("SELECT player FROM waiting WHERE expires<=?", (now,)).fetchall():
            player = self.waiting_players[player_id]
            self.dequeue(player)
            player.peer.send("error", code="waiting_timeout")
        for peer in tuple(self.peers):
            if now - peer.last_seen > 6:
                peer.socket.transport.abort()

    async def run(self):
        interval = 1 / TICK_RATE
        target = cleanup = monotonic()
        while True:
            await asyncio.sleep(max(0, target - monotonic()))
            now = monotonic()
            for _ in range(4):
                if target > now:
                    break
                self.step(now)
                target += interval
            target = max(target, now - interval)
            if now >= cleanup:
                self.sweep(now)
                cleanup = now + 1


async def main():
    default_root = Path(__file__).resolve().parents[2] / "game"
    parser = argparse.ArgumentParser()
    parser.add_argument("--port", type=int, default=18765)
    parser.add_argument("--rules", type=Path, default=default_root / "combat/rules.json")
    parser.add_argument("--catalog", type=Path, default=default_root / "online/catalog.json")
    parser.add_argument("--moves-db", type=Path)
    parser.add_argument("--friends-db", type=Path)
    args = parser.parse_args()
    exchange = None
    try:
        if args.moves_db is not None:
            exchange = MoveExchange(args.moves_db)
    except (RequestError, ValueError, OSError, sqlite3.Error):
        logging.error("Move exchange unavailable: check SQLite and disk space")
    friends = None
    try:
        if args.friends_db is not None:
            friends = Friends(args.friends_db)
    except (OSError, sqlite3.Error):
        logging.error("Friends unavailable: check SQLite and disk space")
    game = Game(json.loads(args.rules.read_bytes()), json.loads(args.catalog.read_bytes()), exchange, friends)
    stop = asyncio.Event()
    for sig in (signal.SIGINT, signal.SIGTERM):
        asyncio.get_running_loop().add_signal_handler(sig, stop.set)
    async with serve(game.handler, "127.0.0.1", args.port, origins=[None],
                     process_request=game.handshake, compression=None, server_header=None,
                     open_timeout=3, close_timeout=1, max_size=VICTORY_SIZE + 35, max_queue=4,
                     write_limit=32768, ping_interval=None, backlog=64):
        logging.info("FunFight listening on loopback port %s", args.port)
        simulation = asyncio.create_task(game.run())
        shutdown = asyncio.create_task(stop.wait())
        tasks = [simulation, shutdown]
        try:
            await asyncio.wait(tasks, return_when=asyncio.FIRST_COMPLETED)
            for task in tasks:
                if task.done():
                    task.result()
        finally:
            for task in tasks:
                task.cancel()
            await asyncio.gather(*tasks, return_exceptions=True)


if __name__ == "__main__":
    logging.basicConfig(level=logging.INFO, format="%(levelname)s %(message)s")
    main_logger = logging.getLogger("websockets.server")
    main_logger.setLevel(logging.CRITICAL)
    asyncio.run(main())
