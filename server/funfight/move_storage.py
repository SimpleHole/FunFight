"""Streaming relay for clips held by the author's logged-in client."""

import asyncio
from contextlib import contextmanager
import hashlib
import json
from struct import iter_unpack, unpack_from

from websockets.exceptions import ConnectionClosed

CLIP_SIZE = 31 * 77 * 8
DANCE_SIZE = 151 * 77 * 8 + 2
CHUNK_SIZE = 4096


def valid_rotations(data):
    return all(32760**2 <= x*x + y*y + z*z + w*w <= 32774**2
               for x, y, z, w in iter_unpack("<4h", data))


class RelayError(Exception):
    pass


class Source:
    def __init__(self, socket):
        self.socket = socket
        self.lock = asyncio.Lock()
        self.sequence = 0
        self.pending = None
        self.cancelled_sequence = None

    async def receive(self):
        try:
            async for packet in self.socket:
                if not isinstance(packet, bytes) or not 4 <= len(packet) <= CHUNK_SIZE + 4:
                    await self.socket.close(1008, "Invalid clip block")
                    return
                sequence = unpack_from("<I", packet)[0]
                if sequence == self.cancelled_sequence:
                    self.cancelled_sequence = None
                    continue
                if self.pending is not None and sequence == self.sequence:
                    if self.pending.cancelled():
                        continue
                    if not self.pending.done():
                        self.pending.set_result(packet[4:])
                        continue
                await self.socket.close(1008, "Unexpected clip block")
                return
        finally:
            if self.pending is not None and not self.pending.done():
                self.pending.set_exception(RelayError("offline"))

    async def heartbeat(self):
        while True:
            await asyncio.sleep(20)
            try:
                pong = await self.socket.ping()
                await asyncio.wait_for(pong, 5)
            except (ConnectionClosed, TimeoutError):
                await self.socket.close(1001, "Source disconnected")
                return

    async def block(self, move_id, digest, offset):
        self.sequence = (self.sequence + 1) % 2**32
        self.pending = asyncio.get_running_loop().create_future()
        try:
            await asyncio.wait_for(self.socket.send(json.dumps({
                "id": move_id, "checksum": digest, "offset": offset, "sequence": self.sequence,
            })), 2)
            return await asyncio.wait_for(self.pending, 2)
        except (ConnectionClosed, TimeoutError):
            raise RelayError("offline") from None
        finally:
            if not self.pending.done():
                self.pending.cancel()
            if self.pending.cancelled():
                self.cancelled_sequence = self.sequence
            else:
                self.pending.exception()
            self.pending = None


class MoveRelay:
    def __init__(self):
        self.sources = {}
        self.queued = 0
        self.operations = asyncio.Semaphore(2)
        self.active = {}

    async def host(self, author, socket, backfill):
        if author in self.sources or len(self.sources) >= 32:
            raise RelayError("busy")
        source = Source(socket)
        self.sources[author] = source
        heartbeat = asyncio.create_task(source.heartbeat())
        migration = asyncio.create_task(backfill(author))
        try:
            await socket.send('{"hosting":true}')
            await source.receive()
        finally:
            del self.sources[author]
            heartbeat.cancel()
            migration.cancel()
            await asyncio.gather(heartbeat, migration, return_exceptions=True)

    @contextmanager
    def reserve(self, author, move_id):
        source = self.sources.get(author)
        if source is None:
            raise RelayError("offline")
        if self.queued >= 8:
            raise RelayError("busy")
        self.queued += 1
        if move_id not in self.active:
            self.active[move_id] = set()
        finished = asyncio.Event()
        self.active[move_id].add(finished)
        try:
            yield source
        finally:
            self.queued -= 1
            self.active[move_id].remove(finished)
            if not self.active[move_id]:
                del self.active[move_id]
            finished.set()

    async def _stream(self, source, move_id, digest, deliver=None, size=CLIP_SIZE):
        try:
            async with asyncio.timeout(12), source.lock, self.operations:
                checksum = hashlib.sha256()
                data = bytearray()
                for offset in range(0, size, CHUNK_SIZE):
                    chunk = await source.block(move_id, digest, offset)
                    if len(chunk) != min(CHUNK_SIZE, size - offset):
                        raise RelayError("asset")
                    if size == CLIP_SIZE and deliver is None and not valid_rotations(chunk):
                        raise RelayError("asset")
                    checksum.update(chunk)
                    data.extend(chunk)
                    if deliver is not None:
                        await asyncio.wait_for(deliver(chunk), 2)
                if checksum.hexdigest() != digest:
                    raise RelayError("asset")
                if size == DANCE_SIZE and not (0 < unpack_from("<H", data)[0] <= 5000
                                               and valid_rotations(data[2:])):
                    raise RelayError("asset")
                return bytes(data)
        except TimeoutError:
            raise RelayError("busy") from None

    async def validate(self, author, move_id, digest, size=CLIP_SIZE):
        with self.reserve(author, move_id) as source:
            return await self._stream(source, move_id, digest, size=size)

    async def drain(self, move_id):
        transfers = tuple(self.active.get(move_id, ()))
        if transfers:
            await asyncio.gather(*(transfer.wait() for transfer in transfers))

    async def deliver(self, socket, author, move_id, digest):
        with self.reserve(author, move_id) as source:
            transfer = asyncio.create_task(self._stream(source, move_id, digest, socket.send))
            disconnected = asyncio.create_task(socket.wait_closed())
            tasks = (transfer, disconnected)
            try:
                done, _ = await asyncio.wait(tasks, return_when=asyncio.FIRST_COMPLETED)
                if transfer in done:
                    transfer.result()
                    return True
                return False
            finally:
                for task in tasks:
                    task.cancel()
                await asyncio.gather(*tasks, return_exceptions=True)
