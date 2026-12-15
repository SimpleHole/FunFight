import asyncio
import hashlib
import json
from math import cos, sin
from pathlib import Path
from struct import pack
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import patch

from websockets.asyncio.client import connect
from websockets.asyncio.server import serve
from websockets.exceptions import ConnectionClosed

from move_exchange import MoveExchange
from move_storage import CHUNK_SIZE, CLIP_SIZE
from server import Game
from test_online import CATALOG, RULES

AUTHOR = "11" * 32
OTHER = "22" * 32
READER = "33" * 32


def clip(index):
    angle = index / 30
    return pack("<4h", round(32767 * sin(angle)), 0, 0, round(32767 * cos(angle))) * (CLIP_SIZE // 8)


class ExchangeTest(unittest.IsolatedAsyncioTestCase):
    async def asyncSetUp(self):
        self.directory = TemporaryDirectory()
        self.path = Path(self.directory.name) / "moves.sqlite3"
        self.exchange = MoveExchange(self.path)
        self.game = Game(RULES, CATALOG, self.exchange)
        self.server = await serve(self.game.handler, "127.0.0.1", 0,
                                  process_request=self.game.handshake, compression=None)
        self.url = f"ws://127.0.0.1:{self.server.sockets[0].getsockname()[1]}/library"
        self.hosts = []

    async def asyncTearDown(self):
        for socket, task in self.hosts:
            await socket.close()
            await task
        self.server.close()
        await self.server.wait_closed()
        self.exchange.db.close()
        self.game.db.close()
        self.directory.cleanup()

    async def open(self, key, action, **fields):
        socket = await connect(self.url)
        await socket.send(json.dumps({"action": action, "key": key, **fields}))
        return socket

    async def command(self, key, action, **fields):
        socket = await self.open(key, action, **fields)
        try:
            return json.loads(await asyncio.wait_for(socket.recv(), 3))
        finally:
            await socket.close()

    async def host(self, key, clips, pause=None, requested=None):
        socket = await self.open(key, "host")
        self.assertEqual(json.loads(await socket.recv()), {"hosting": True})

        async def answer():
            try:
                async for raw in socket:
                    request = json.loads(raw)
                    data = clips.get(request["id"], b"")
                    at = request["offset"]
                    if at == 0 and requested:
                        requested.set()
                    if pause:
                        await pause.wait()
                    await socket.send(pack("<I", request["sequence"]) + data[at:at + CHUNK_SIZE])
            except ConnectionClosed:
                pass

        self.hosts.append((socket, asyncio.create_task(answer())))
        return socket

    @staticmethod
    def metadata(index, *, data=None):
        return {"id": f"{index:032x}", "name": f"Хук {index}", "kind": "attack" if index % 2 else "block",
                "author": "ЁЖик", "size": CLIP_SIZE, "checksum": hashlib.sha256(data or clip(index)).hexdigest()}

    async def page(self, key=READER, direction="next", cursor="", kind="", q=""):
        return await self.command(key, "page", direction=direction, cursor=cursor, kind=kind, q=q)

    async def receive_clip(self, socket):
        blocks = []
        while True:
            raw = await asyncio.wait_for(socket.recv(), 3)
            if isinstance(raw, str):
                return b"".join(blocks), json.loads(raw)
            self.assertLessEqual(len(raw), CHUNK_SIZE)
            blocks.append(raw)

    async def test_publication_pagination_search_and_restart(self):
        originals = {self.metadata(i)["id"]: clip(i) for i in range(1, 14)}
        await self.host(AUTHOR, originals)
        for i in range(1, 14):
            self.assertEqual(await self.command(AUTHOR, "publish", **self.metadata(i)), {"published": True})
        first = await self.page()
        second = await self.page(direction="next", cursor=first["next"])
        reverse = await self.page(direction="previous", cursor=second["previous"])
        self.assertEqual(len(first["moves"]), 10)
        self.assertEqual(len(second["moves"]), 3)
        self.assertEqual(reverse["moves"], first["moves"])
        self.assertEqual((await self.page(AUTHOR))["moves"], [])
        self.assertEqual((await self.page(kind="attack", q="ёжИ"))["moves"][0]["author"], "ЁЖик")
        self.assertEqual(len((await self.page(q="ё"))["moves"]), 10)
        self.assertEqual(len((await self.page(q="К 13"))["moves"]), 1)
        self.assertEqual((await self.page(q='" OR'))["moves"], [])
        self.assertEqual(list(Path(self.directory.name).iterdir()), [self.path])
        reopened = MoveExchange(self.path)
        try:
            saved_page = reopened.page(reopened.author_id(READER), {"kind": ""})
            self.assertEqual([item["id"] for item in saved_page["moves"]], [item["id"] for item in first["moves"]])
            self.assertTrue(all(item["online"] for item in saved_page["moves"]))
        finally:
            reopened.db.close()

    async def test_legacy_clip_migrates_on_reconnect(self):
        move = self.metadata(1)
        originals = {move["id"]: clip(1)}
        host = await self.host(AUTHOR, originals)
        self.assertEqual(await self.command(AUTHOR, "publish", **move), {"published": True})
        await host.close()
        with self.exchange.db:
            self.exchange.db.execute("DELETE FROM clips")
        async with asyncio.timeout(2):
            while self.exchange.relay.sources:
                await asyncio.sleep(.01)
            host = await self.host(AUTHOR, originals)
            while not self.exchange.draw("attack"):
                await asyncio.sleep(.01)
        await host.close()
        self.assertEqual(self.exchange.draw("attack"), {move["checksum"]: clip(1)})
        await self.command(AUTHOR, "close", id=move["id"])
        self.assertEqual(self.exchange.draw("attack"), {})

    async def test_close_during_two_downloads_and_reject_duplicate(self):
        move = self.metadata(1)
        fields = {"id": move["id"], "checksum": move["checksum"]}
        originals = {move["id"]: clip(1)}
        gate = asyncio.Event()
        gate.set()
        requested = asyncio.Event()
        await self.host(AUTHOR, originals, pause=gate, requested=requested)
        self.assertEqual(await self.command(AUTHOR, "publish", **move), {"published": True})
        self.assertEqual(await self.command(OTHER, "close", id=move["id"]), {"error": "owner"})
        self.assertEqual(await self.command(OTHER, "publish", **dict(move, id="f" * 32)), {"error": "duplicate"})

        # Reproduce a pre-migration publication with metadata only.
        with self.exchange.db:
            self.exchange.db.execute("DELETE FROM clips")
        requested.clear()
        gate.clear()
        first = await self.open(OTHER, "asset", **fields)
        second = await self.open(READER, "asset", **fields)
        try:
            await requested.wait()
            async with asyncio.timeout(2):
                while self.exchange.relay.queued < 2:
                    await asyncio.sleep(.01)
            closing = asyncio.create_task(self.command(AUTHOR, "close", id=move["id"]))
            async with asyncio.timeout(2):
                while not self.exchange.db.execute("SELECT status FROM shared_moves").fetchone()[0] == "closed":
                    await asyncio.sleep(.01)
            self.assertFalse(closing.done())
            self.assertEqual((await self.page())["moves"], [])
            gate.set()
            for link in (first, second):
                data, response = await self.receive_clip(link)
                self.assertEqual((data, response), (clip(1), {"done": True}))
            self.assertEqual(await closing, {"published": False})
            self.assertEqual(await self.command(OTHER, "asset", **fields), {"error": "missing"})
            self.assertEqual(await self.command(AUTHOR, "publish", **move), {"published": True})
        finally:
            gate.set()
            await first.close()
            await second.close()

    async def test_source_disconnect_disk_reserve_and_invalid_motion(self):
        move = self.metadata(2)
        gate = asyncio.Event()
        gate.set()
        requested = asyncio.Event()
        host = await self.host(AUTHOR, {move["id"]: clip(2)}, pause=gate, requested=requested)
        with patch("move_exchange.shutil.disk_usage", return_value=type("Disk", (), {"free": 0})()):
            self.assertEqual(await self.command(AUTHOR, "publish", **move), {"error": "disk"})
        self.assertEqual(await self.command(AUTHOR, "publish", **move), {"published": True})

        await host.close()
        self.assertEqual(self.exchange.draw("block"), {move["checksum"]: clip(2)})
        socket = await self.open(READER, "asset", id=move["id"], checksum=move["checksum"])
        try:
            self.assertEqual(await self.receive_clip(socket), (clip(2), {"done": True}))
        finally:
            gate.set()
            await socket.close()
        self.assertFalse(self.exchange.relay.active)
        self.assertEqual(self.exchange.relay.queued, 0)
        self.assertTrue((await self.page())["moves"][0]["online"])

        bad = bytes(CLIP_SIZE)
        invalid = self.metadata(5, data=bad)
        await self.host(OTHER, {invalid["id"]: bad})
        self.assertEqual(await self.command(OTHER, "publish", **invalid), {"error": "asset"})
        self.assertEqual(len((await self.page())["moves"]), 1)
        self.assertEqual(list(Path(self.directory.name).iterdir()), [self.path])

    async def test_reader_cancel_releases_relay_without_dropping_author(self):
        move = self.metadata(3)
        asset = {"id": move["id"], "checksum": move["checksum"]}
        gate = asyncio.Event()
        gate.set()
        requested = asyncio.Event()
        await self.host(AUTHOR, {move["id"]: clip(3)}, pause=gate, requested=requested)
        self.assertEqual(await self.command(AUTHOR, "publish", **move), {"published": True})
        with self.exchange.db:
            self.exchange.db.execute("DELETE FROM clips")
        gate.clear()
        requested.clear()
        viewer = await self.open(READER, "asset", **asset)
        try:
            await asyncio.wait_for(requested.wait(), 2)
            await viewer.close()
            async with asyncio.timeout(1):
                while self.exchange.relay.queued:
                    await asyncio.sleep(.01)
            self.assertFalse(self.exchange.relay.active)
        finally:
            gate.set()
        self.assertTrue((await self.page())["moves"][0]["online"])
        viewer = await self.open(READER, "asset", **asset)
        try:
            self.assertEqual(await self.receive_clip(viewer), (clip(3), {"done": True}))
        finally:
            await viewer.close()

    async def test_community_and_victory(self):
        dance = pack("<H", 3400) + clip(1)[:8] * (151 * 77)
        item = dict(self.metadata(7, data=dance), kind="victory", size=len(dance))
        normal = self.metadata(8)
        await self.host(AUTHOR, {item["id"]: dance, normal["id"]: clip(8)})
        for move in [item, normal]:
            self.assertTrue((await self.command(AUTHOR, "publish", **move))["published"])
        owner = self.exchange.author_id(AUTHOR)
        self.assertEqual(self.exchange.dance_author(item["checksum"]), item["author"])
        self.assertEqual(len((await self.page())["moves"]), 1)
        asset = dict(id=item["id"], checksum=item["checksum"])
        self.assertIn("error", await self.command(READER, "download", **asset))
        body, done = await self.receive_clip(await self.open(READER, "asset", community=True, **asset))
        self.assertEqual(body, dance)
        asset["receipt"] = done["receipt"]
        self.assertIn("error", await self.command(OTHER, "download", **asset))

        async def feed(name):
            return (await self.command(READER, "page", community=True, kind="", feed=name))["moves"]
        self.assertEqual((await feed("new"))[0]["downloads"], 0)
        self.assertEqual(await feed("following"), [])
        await self.command(READER, "follow", id=owner)
        self.assertEqual(len(await feed("following")), 2)
        await self.command(READER, "favorite", **asset)
        self.assertEqual(len(await feed("favorites")), 1)
        self.assertIn("error", await self.command(AUTHOR, "like", **asset))
        for _ in range(2):
            for action in ("like", "download"):
                await self.command(READER, action, **asset)
        self.assertEqual((await feed("week"))[0]["week"], 2)
        with patch("move_exchange.time.time", return_value=2100000000):
            self.assertEqual((await feed("week"))[0]["week"], 0)
            top = (await feed("all"))[0]
            self.assertEqual((top["id"], top["likes"], top["downloads"]), (item["id"], 1, 1))
        info = (await self.command(READER, "page", kind="victory", creator=owner))["creator"]
        self.assertEqual((info["likes"], info["downloads"], info["followers"]), (1, 1, 1))
        await self.command(READER, "like", enabled=False, **asset)
        self.assertEqual((await feed("favorites"))[0]["likes"], 0)
        await self.command(AUTHOR, "close", id=item["id"])
        self.assertEqual(await feed("favorites"), [])
        self.assertIn("error", await self.command(OTHER, "publish", **dict(item, id="a"*32)))
