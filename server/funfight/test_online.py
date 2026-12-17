import asyncio
import gc
import hashlib
import json
from pathlib import Path
from struct import pack
import unittest
from unittest.mock import patch
import weakref

from websockets.asyncio.client import connect
from websockets.asyncio.server import serve
from websockets.exceptions import ConnectionClosed

from combat import COUNTDOWN_TICKS, ROUND_TICKS, Bout
from server import Peer, PICK_TICKS, ASSET_SIZE, ROUND_BREAK_TICKS, Game, Match, valid_asset

ROOT = Path(__file__).resolve().parents[2] / "game"
RULES = json.loads((ROOT / "combat/rules.json").read_bytes())
CATALOG = json.loads((ROOT / "online/catalog.json").read_bytes())
CLIP = pack("<4h", 16384, 16384, 16384, 16384) * (ASSET_SIZE // 8)
CLIP_ID = hashlib.sha256(CLIP).hexdigest()


class CombatTest(unittest.TestCase):
    def test_evolution(self):
        peers = [Peer(None, "local", 0) for _ in range(2)]
        players = [p.player for p in peers]
        for i, player in enumerate(players):
            player.mode, player.side, player.share = "evolution", i, True
            player.loadout = {"moves": ["s0", "", "s2", ""], "victory": "dance"}
        match = Match(players, 0)
        match.start_round(RULES)
        self.assertEqual(match.deal, [["s0", "", "s2", ""]] * 2)
        for number, winner in enumerate([0, 1, 0, 1, 1], 1):
            for peer in peers:
                peer.messages.clear()
            self.assertEqual(match.round_number, number)
            match.bout.fighters[1-winner].health = 0
            result = match.advance(RULES)
            if number == 5:
                self.assertEqual((result, match.wins), (1, [2, 3]))
                break
            self.assertIsNone(result)
            for _ in range(ROUND_BREAK_TICKS):
                match.advance(RULES)
            self.assertEqual(match.picker, 1-winner)
            self.assertEqual(len(set(o["id"] for o in match.offers)), 3)
            self.assertNotIn("dance", [o["id"] for o in match.offers])
            offer = match.offers[0]
            slot = offer["base"] + int(number <= 2)
            if number <= 2:
                self.assertFalse(match.deal[1-winner][slot])
                self.assertEqual(match.destinations(offer), [slot])
            else:
                self.assertTrue(all(all(hand) for hand in match.deal))
                self.assertEqual(len(match.destinations(offer)), 2)
            match.pick(winner, number, offer["id"], slot)
            match.pick(1-winner, number-1, offer["id"], slot)
            match.pick(1-winner, number, offer["id"], slot ^ 2)
            self.assertEqual(len(match.offers), 3)
            match.pick(1-winner, number, offer["id"], slot)
            self.assertEqual(match.deal[1-winner][slot], offer["id"])
            self.assertEqual(len(match.offers), 2)
            match.pick(winner, number, offer["id"], 1)
            self.assertEqual(len(match.offers), 2)
            for _ in range(PICK_TICKS + 1):
                match.advance(RULES)
            self.assertFalse(match.offers)
        replay = Match(players, 10)
        replay.start_round(RULES)
        self.assertEqual(replay.deal, [["s0", "", "s2", ""]] * 2)
        self.assertEqual(replay.wins, [0, 0])

    def test_contact_block_collision_and_round_clock(self):
        bout = Bout(RULES)
        left, right = bout.fighters
        left.axis = right.axis = 1
        for _ in range(COUNTDOWN_TICKS):
            bout.tick()
        self.assertAlmostEqual(right.x - left.x, 3.1)
        for _ in range(120):
            bout.tick()
        self.assertAlmostEqual(right.x - left.x, bout.separation)
        contact_positions = (left.x, right.x)
        for left_axis, right_axis in ((1, 0), (0, 1)):
            left.axis, right.axis = left_axis, right_axis
            for _ in range(12):
                bout.tick()
            self.assertAlmostEqual(left.x, contact_positions[0])
            self.assertAlmostEqual(right.x, contact_positions[1])
        left.axis = right.axis = 0
        left.request, right.request = 0, 2
        for _ in range(60):
            bout.tick()
        self.assertEqual(right.health, 100)
        self.assertTrue(right.blocked)
        for _ in range(4):
            left.request = 1
            for _ in range(48):
                bout.tick()
        self.assertEqual(right.health, 0)
        self.assertTrue(bout.finished())
        self.assertEqual(bout.outcome(), (0, ""))

    def test_equal_health_has_a_round_winner(self):
        bout = Bout(RULES)
        bout.clock = ROUND_TICKS - 1
        bout.tick()
        self.assertTrue(bout.finished())
        with patch("combat.randbelow", return_value=1):
            self.assertEqual(bout.outcome(), (1, "lot"))
        left, right = bout.fighters
        left.first_hit_tick, right.first_hit_tick = 14, 30
        self.assertEqual(bout.outcome(), (0, "first_hit"))
        left.health = right.health = 0
        left.first_hit_tick, right.first_hit_tick = 30, 14
        self.assertTrue(bout.finished())
        self.assertEqual(bout.outcome(), (1, "first_hit"))

    def test_two_wins_for_sweep_or_deciding_round(self):
        for order in ((0, 0), (1, 0, 1)):
            with self.subTest(order=order):
                match = Match([], 0)
                match.bout = Bout(RULES)
                for i, winner in enumerate(order, 1):
                    self.assertEqual(match.round_number, i)
                    match.bout.fighters[1 - winner].health = 75
                    match.bout.clock = ROUND_TICKS - 1
                    expected = winner if i == len(order) else None
                    self.assertEqual(match.advance(RULES), expected)
                    frame = json.loads(match.snapshot())
                    self.assertEqual(frame["round_winner"], winner)
                    self.assertEqual(sum(frame["wins"]), i)
                    if expected is None:
                        self.assertEqual(match.break_ticks, ROUND_BREAK_TICKS)
                        for _ in range(ROUND_BREAK_TICKS):
                            self.assertIsNone(match.advance(RULES))
                        self.assertEqual(match.bout.clock, -COUNTDOWN_TICKS)
                        self.assertEqual([f.health for f in match.bout.fighters], [100, 100])
                    else:
                        self.assertEqual(match.wins[winner], 2)
                        self.assertEqual(match.break_ticks, 0)

    def test_buffer_misses_and_trade(self):
        bout = Bout(RULES)
        bout.clock = 0
        a, b = bout.fighters
        a.request = 0
        for _ in range(40):
            bout.tick()
        self.assertEqual(a.misses, 1)
        a.request = 1
        bout.tick()
        self.assertEqual(a.request, -1)
        a.request = 2
        for _ in range(8):
            bout.tick()
        self.assertEqual((a.slot, a.request), (2, -1))
        for _ in range(48):
            bout.tick()
        self.assertEqual(a.slot, -1)
        a.x, b.x = -.4, .4
        a.request = b.request = 0
        for _ in range(48):
            bout.tick()
        self.assertEqual((a.health, b.health, a.misses, b.misses), (75, 75, 1, 0))

    def test_trial_parry_and_heavy(self):
        bout = Bout(RULES, trial=True)
        bout.clock = 0
        a, b = bout.fighters
        a.x, b.x = -.4, .4
        a.request = 0
        for _ in range(6):
            bout.tick()
        b.request = 3
        for _ in range(18):
            bout.tick()
        self.assertTrue(b.blocked)
        self.assertEqual(a.slot, -1)
        for _ in range(30):
            bout.tick()
        a.request = 1
        for _ in range(30):
            bout.tick()
        self.assertEqual(b.health, 65)
        self.assertGreater(a.duration, 48)

    def test_arsenal_damage_and_hitstop(self):
        for cmd, amount, ticks, delay in [(0,8,21,40), (1,14,33,65), (4,24,57,100),
                                          (5,10,30,40), (6,18,66,100), (7,30,78,100)]:
            with self.subTest(cmd=cmd):
                bout = Bout(RULES, advanced=True)
                bout.clock = 0
                a,b = bout.fighters
                a.x,b.x = -.45,.45
                a.request = cmd
                for _ in range(ticks):
                    bout.tick()
                    if bout.contact_frame:
                        break
                self.assertEqual((a.duration,b.health,b.stop_ms), (ticks,100-amount,delay))
                now = (bout.clock, a.elapsed, b.elapsed)
                for _ in range(round(delay*.06)):
                    bout.tick()
                    self.assertEqual((bout.clock, a.elapsed, b.elapsed), now)
                bout.tick()
                self.assertEqual(bout.clock,now[0]+1)

    def test_guards_counters_and_evade(self):
        for cmd, defense, result in [(0,2,"block"), (5,2,"hit"), (5,3,"block"),
                                     (4,3,"hit"), (6,2,"break"), (0,8,"parry"), (0,9,"")]:
            with self.subTest(cmd=cmd, defense=defense):
                bout = Bout(RULES, advanced=True)
                bout.clock = 0
                a,b = bout.fighters
                a.x,b.x = -.36,.36
                a.request = cmd
                for _ in range(4):
                    bout.tick()
                b.request = defense
                for _ in range(22):
                    bout.tick()
                    if bout.contact_frame:
                        break
                self.assertEqual(b.impact,result)
                if result=="break":
                    self.assertEqual((b.guard,b.stunned,b.health), (0,True,100))
                if result=="parry":
                    self.assertTrue(a.stunned)
                    self.assertEqual(b.stop_ms,120)
                if defense==9:
                    self.assertGreater(b.x,.36)
                    self.assertEqual(b.health,100)

    def test_energy_dash_and_ko(self):
        bout = Bout(RULES, advanced=True)
        bout.clock = 0
        a,b = bout.fighters
        a.energy = 0
        a.request = 7
        bout.tick()
        self.assertEqual(a.command,-1)
        a.request = 10
        for _ in range(15):
            bout.tick()
        self.assertGreater(a.x,-.2)
        a.x,b.x = -.35,.35
        a.energy = 50
        a.request = 7
        b.health = 30
        bout.tick()
        self.assertLess(a.energy,1)
        for _ in range(24):
            bout.tick()
        self.assertEqual((b.health,b.stop_ms), (0,180))
        self.assertFalse(bout.finished())
        for _ in range(41):
            bout.tick()
        self.assertTrue(bout.finished())

    def test_asset_layout(self):
        self.assertTrue(valid_asset(CLIP))
        self.assertFalse(valid_asset(bytes(ASSET_SIZE)))
        self.assertFalse(valid_asset(CLIP + b" "))


class OnlineTest(unittest.IsolatedAsyncioTestCase):
    async def asyncSetUp(self):
        self.game = Game(RULES, CATALOG)
        self.server = await serve(
            self.game.handler, "127.0.0.1", 0, process_request=self.game.handshake,
            ping_interval=None, compression=None, max_size=ASSET_SIZE + 32, close_timeout=.2,
        )
        self.clients = []
        self.worker = asyncio.create_task(self.game.run())
        self.port = self.server.sockets[0].getsockname()[1]

    async def asyncTearDown(self):
        await asyncio.gather(*(c.close() for c in self.clients))
        self.server.close()
        await self.server.wait_closed()
        self.worker.cancel()
        await asyncio.gather(self.worker, return_exceptions=True)
        self.game.db.close()

    async def client(self, port=None):
        ws = await connect(f"ws://127.0.0.1:{port or self.port}/play", ping_interval=None, close_timeout=.2)
        self.clients.append(ws)
        await self.until(ws, "connected")
        return ws

    async def send(self, ws, kind, **args):
        await ws.send(json.dumps({"t": kind, **args}))

    async def until(self, ws, kind, timeout=5, check=lambda _: True):
        async with asyncio.timeout(timeout):
            while True:
                raw = await ws.recv()
                if kind == "binary" and isinstance(raw, bytes):
                    return raw
                if isinstance(raw, str):
                    message = json.loads(raw)
                    if message["t"] == kind and check(message):
                        return message

    async def find(self, ws, kind, hero="gorn/Gorn.glb", moves=None, **extra):
        await self.send(ws, kind, v=CATALOG["protocol"], hero=hero,
                        hero_version=CATALOG["hero_versions"][hero],
                        moves=moves if moves is not None else ["s0", "s1", "s2", "s3"], **extra)

    async def ready(self, ws, ids=()):
        await self.send(ws, "want", ids=list(ids))
        await self.send(ws, "ready")

    async def test_ranked_queue_is_separate_and_only_it_changes_scores(self):
        from friends import Friends
        self.game.friends = Friends(":memory:")
        self.addCleanup(self.game.friends.db.close)
        for kind, ranked in (("create", False), ("queue", False), ("queue", True)):
            if ranked:
                casual = await self.client()
                await self.find(casual, "queue", friend_key="c"*64, nickname="В")
                await self.until(casual, "waiting")
            a, b = await self.client(), await self.client()
            await self.find(a, kind, ranked=ranked, friend_key="a"*64, nickname="А")
            code = (await self.until(a, "waiting"))["code"]
            await self.find(b, "join" if code else "queue", ranked=ranked,
                            code=code, friend_key="b"*64, nickname="Б")
            await self.until(a, "paired")
            await self.until(b, "paired")
            await self.ready(a)
            await self.ready(b)
            await self.until(a, "state")
            await self.send(b, "leave")
            result = await self.until(a, "result")
            self.assertEqual(result["rating"], {"points": 1025, "delta": 25} if ranked else {})
        async with connect(f"ws://127.0.0.1:{self.port}/friends") as ws:
            await self.send(ws, "auth", key="b"*64, name="Б")
            await self.until(ws, "friends")
            await self.send(ws, "leaderboard")
            board = await self.until(ws, "leaderboard")
            self.assertEqual(board["own"]["points"], 975)
            self.assertEqual(len(board["rows"]), 2)
            self.assertEqual(board["rows"][0]["name"], "А")

    async def test_evolution_resume_selection(self):
        a, b = await self.client(), await self.client()
        await self.find(a, "create", mode="evolution", evolution=True)
        code = (await self.until(a, "waiting"))["code"]
        await self.find(b, "join", code=code, evolution=True)
        await self.until(a, "paired")
        token = (await self.until(b, "paired"))["token"]
        await self.ready(a)
        await self.ready(b)
        await self.until(a, "deal")
        match = next(iter(self.game.matches))
        match.bout.fighters[1].health = 0
        await self.until(a, "state", check=lambda m: m["round_winner"] == 0)
        match.break_ticks = 1
        choices = (await self.until(b, "options"))["choices"]
        await b.close()
        await self.until(a, "paused")
        remaining = match.pick_ticks
        await asyncio.sleep(.07)
        self.assertEqual(match.pick_ticks, remaining)
        c = await self.client()
        await self.send(c, "resume", token=token)
        restored = await self.until(c, "options")
        self.assertEqual(restored["choices"], choices)
        self.assertEqual(restored["picker"], 1)
        await self.send(c, "pick", round=1, id=choices[0]["id"], slot=choices[0]["base"] + 1)
        second = await self.until(a, "options", check=lambda m: m["picker"] == 0)
        self.assertEqual(second["choices"], choices[1:])
        match.pick_ticks = 1
        hand = await self.until(c, "deal", check=lambda m: m["round"] == 2)
        self.assertIn(choices[0]["id"], hand["slots"][1])
        self.assertNotIn(choices[0]["id"], hand["slots"][0])

    async def test_random_public_clips_and_optional_victory(self):
        a, b = await self.client(), await self.client()
        class Catalog:
            def draw(self, kind):
                return {CLIP_ID: CLIP} if kind == "attack" else {}
        self.game.exchange = Catalog()
        await self.find(a, "queue", mode="random", moves=["a" * 64, "", "", ""])
        await self.until(a, "waiting")
        await self.find(b, "queue", mode="random")
        for ws in (a, b):
            pair = await self.until(ws, "paired")
            self.assertNotIn("a" * 64, pair["players"][0]["moves"])
        await a.send(b"WIN" + bytes(35))
        with patch("server.secrets.SystemRandom.sample", side_effect=lambda pool, count: pool[:count]):
            await self.ready(a)
            await self.ready(b)
            for ws in (a, b):
                deal = await self.until(ws, "deal")
                self.assertEqual(deal["ids"], [CLIP_ID])
                self.assertEqual(await self.until(ws, "binary"), bytes.fromhex(CLIP_ID) + CLIP)
                self.assertIn(CLIP_ID, deal["slots"][0][:2])
                self.assertNotIn(CLIP_ID, deal["slots"][0][2:])
        await b.send(b"WIN" + bytes(35))
        await self.until(b, "state")

    async def test_random_rematch_and_decline(self):
        a, b = await self.client(), await self.client()
        await self.find(a, "create", mode="random")
        await self.find(b, "join", code=(await self.until(a, "waiting"))["code"])
        for ws in (a, b):
            self.assertEqual((await self.until(ws, "paired"))["mode"], "random")
            await self.ready(ws)
        deal = await self.until(a, "deal")
        self.assertEqual(deal, await self.until(b, "deal"))
        for hand in deal["slots"]:
            self.assertEqual(set(hand[:2]), {"s0", "s1"})
            self.assertEqual(set(hand[2:]), {"s2", "s3"})
        match = next(iter(self.game.matches))
        self.assertLess(match.bout.clock, -280)
        self.game.finish(match, 0, "fight")
        for ws in (a, b):
            await self.until(ws, "result")
        await self.send(a, "rematch")
        await self.until(b, "requested")
        await self.send(b, "rematch")
        for ws in (a, b):
            await self.until(ws, "restart")
            self.assertEqual((await self.until(ws, "deal"))["round"], 1)
        new = next(iter(self.game.matches))
        self.assertIsNot(new, match)
        self.assertEqual(new.wins, [0, 0])
        self.game.finish(new, 1, "fight")
        await self.send(b, "rematch")
        await self.until(a, "requested")
        await a.close()
        await self.until(b, "declined")
        self.assertFalse(self.game.matches or self.game.tokens)

    async def test_parallel_private_queue_clips_reconnect_and_release(self):
        a, b, c, d = [await self.client() for _ in range(4)]
        await self.find(a, "queue", moves=[CLIP_ID, "s1", "s2", "s3"])
        self.assertEqual((await self.until(a, "waiting"))["code"], "")
        await self.find(c, "create")
        code = (await self.until(c, "waiting"))["code"]
        await self.find(b, "queue", "frog_veteran/Veteran.glb")
        await self.find(d, "join", "frog_veteran/Veteran.glb", code=code)
        paired = await self.until(a, "paired")
        self.assertEqual([p["hero"] for p in paired["players"]], ["gorn/Gorn.glb", "frog_veteran/Veteran.glb"])
        await self.until(b, "paired")
        private = await self.until(c, "paired")
        await self.until(d, "paired")
        self.assertEqual(self.game.db.execute("SELECT count(*) FROM waiting").fetchone()[0], 0)
        self.assertEqual(len(self.game.matches), 2)

        await self.ready(a)
        await self.send(b, "want", ids=[CLIP_ID])
        self.assertEqual((await self.until(a, "upload"))["id"], CLIP_ID)
        await a.send(bytes.fromhex(CLIP_ID) + CLIP)
        self.assertEqual(await self.until(b, "binary"), bytes.fromhex(CLIP_ID) + CLIP)
        await self.send(b, "ready")
        await self.ready(c)
        await self.ready(d)
        for ws in (a, b, c, d):
            await self.until(ws, "start")
        self.assertFalse(any(m.assets for m in self.game.matches))
        released = [weakref.ref(obj) for match in self.game.matches for obj in (match, match.bout)]
        await self.send(a, "input", axis=0, slot=0, round=1, health=0, winner=1)
        state = await self.until(a, "state")
        self.assertEqual([f[3] for f in state["f"]], [100, 100])

        await c.close()
        self.assertEqual((await self.until(d, "paused"))["seconds"], 12)
        intruder = await self.client()
        await self.send(intruder, "resume", token="x" * 43)
        self.assertEqual((await self.until(intruder, "error"))["code"], "resume_expired")
        resumed = await self.client()
        await self.send(resumed, "resume", token=private["token"])
        await self.until(d, "resumed")
        await self.until(resumed, "resumed")
        await self.send(d, "leave")
        self.assertEqual((await self.until(resumed, "result"))["reason"], "left")
        self.assertEqual(len(self.game.matches), 1)
        match = next(iter(self.game.matches))
        match.bout.fighters[1].health = 75
        match.bout.clock = ROUND_TICKS - 1
        first = await self.until(a, "state", check=lambda state: state["wins"] == [1, 0])
        self.assertEqual(first["round_winner"], 0)
        self.assertEqual(first["round"], 1)
        match.break_ticks = 1
        fresh = await self.until(b, "state", check=lambda state: state["round"] == 2)
        self.assertEqual([f[3] for f in fresh["f"]], [100, 100])
        self.assertEqual(fresh["wins"], [1, 0])
        match.bout.clock = 0
        await self.send(a, "input", axis=1, slot=0, round=1)
        stale = await self.until(a, "state", check=lambda state: state["round"] == 2 and state["tick"] > 2)
        self.assertEqual(stale["f"][0][0:2], [-1.55, 0])
        self.assertEqual(stale["f"][0][5], -1)
        match.bout.fighters[1].health = 75
        match.bout.clock = ROUND_TICKS - 1
        self.assertEqual((await self.until(a, "result"))["winner"], 0)
        self.assertEqual((await self.until(b, "result"))["reason"], "fight")
        self.assertFalse(self.game.matches or self.game.tokens or self.game.waiting_players)
        del match
        gc.collect()
        self.assertTrue(all(reference() is None for reference in released))
        after = await self.client()
        await self.send(after, "resume", token=paired["token"])
        self.assertEqual((await self.until(after, "error"))["code"], "resume_expired")

    async def test_cancel_waiting_expiration_and_invalid_binary(self):
        a, b = await self.client(), await self.client()
        await self.find(a, "create")
        code = (await self.until(a, "waiting"))["code"]
        await self.send(a, "leave")
        await self.until(a, "left")
        await self.find(b, "join", code=code)
        self.assertEqual((await self.until(b, "error"))["code"], "invalid_code")
        await asyncio.sleep(.51)
        await self.find(a, "queue")
        await self.until(a, "waiting")
        self.game.db.execute("UPDATE waiting SET expires=0")
        self.assertEqual((await self.until(a, "error"))["code"], "waiting_timeout")
        await asyncio.sleep(.51)
        await self.find(a, "queue", moves=[CLIP_ID, "s1", "s2", "s3"])
        await self.until(a, "waiting")
        await self.find(b, "queue")
        await self.until(a, "paired")
        await self.until(b, "paired")
        await self.send(b, "want", ids=[CLIP_ID])
        await self.until(a, "upload")
        await a.send(bytes.fromhex(CLIP_ID) + bytes(ASSET_SIZE))
        self.assertEqual((await self.until(b, "result"))["reason"], "load_disconnect")
        with self.assertRaises(ConnectionClosed):
            await a.recv()
        self.assertFalse(self.game.matches or self.game.tokens or self.game.waiting_players)

    async def test_link_with_180_ms_rtt_and_disconnect_timeout(self):
        async def relay(src, dst):
            while data := await src.read(32768):
                await asyncio.sleep(.09)
                dst.write(data)
                await dst.drain()

        async def proxy(client_in, client_out):
            host_in, host_out = await asyncio.open_connection("127.0.0.1", self.port)
            workers = [asyncio.create_task(relay(client_in, host_out)),
                       asyncio.create_task(relay(host_in, client_out))]
            await asyncio.wait(workers, return_when=asyncio.FIRST_COMPLETED)
            for work in workers:
                work.cancel()
            await asyncio.gather(*workers, return_exceptions=True)
            host_out.close()
            client_out.close()
            await asyncio.gather(host_out.wait_closed(), client_out.wait_closed(), return_exceptions=True)

        listener = await asyncio.start_server(proxy, "127.0.0.1", 0)
        async with listener:
            a = await self.client(listener.sockets[0].getsockname()[1])
            b = await self.client()
            await self.find(a, "queue")
            await self.until(a, "waiting")
            await self.find(b, "queue")
            await self.until(a, "paired")
            await self.until(b, "paired")
            await self.ready(a)
            await self.ready(b)
            await self.until(a, "start")
            match = next(iter(self.game.matches))
            match.bout.clock = 0
            await self.send(a, "input", axis=1, slot=-1, round=1)
            async with asyncio.timeout(2):
                while (await self.until(a, "state"))["f"][0][0] < -1.45:
                    pass
            await a.close()
            await self.until(b, "paused")
            match.players[0].lost_at -= 12
            self.assertEqual((await self.until(b, "result"))["reason"], "disconnected")
            self.assertFalse(self.game.matches or self.game.tokens)


if __name__ == "__main__":
    unittest.main()
