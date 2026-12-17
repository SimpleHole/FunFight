from pathlib import Path
from tempfile import TemporaryDirectory
from unittest import TestCase

from friends import Friends


class FriendsTest(TestCase):
    def test_requests_and_friendship_survive_server_restart(self):
        with TemporaryDirectory() as directory:
            path = Path(directory) / "friends.sqlite3"
            alice_key, bob_key = "a" * 64, "b" * 64
            social = Friends(path)
            alice = social.identify(alice_key, "Alice")
            bob = social.identify(bob_key, "Bob")
            self.assertEqual(social.request(alice, bob), "sent")
            self.assertEqual(social.request(alice, bob), "pending")
            self.assertEqual(social.request(bob, alice), "incoming")
            self.assertEqual(social.answer(alice, bob, True), "no_request")
            social.db.close()

            social = Friends(path)
            self.assertEqual(social.identify(bob_key, "Bob II"), bob)
            self.assertEqual(social.contacts(bob), [(alice, "Alice", alice, 0, 1)])
            social.seen(bob, [alice])
            self.assertEqual(social.contacts(bob), [(alice, "Alice", alice, 0, 0)])
            self.assertEqual(social.answer(bob, alice, True), "accepted")
            social.db.close()

            social = Friends(path)
            self.assertEqual(social.contacts(alice), [(bob, "Bob II", alice, 1, 0)])
            self.assertEqual(social.contacts(bob), [(alice, "Alice", alice, 1, 0)])
            self.assertEqual(social.can_invite(alice, bob), "friend_offline")
            self.assertEqual(social.request(bob, alice), "already_friends")
            social.db.close()

    def test_leaderboard_and_personal_place(self):
        with TemporaryDirectory() as directory:
            path = Path(directory) / "scores.db"
            social = Friends(path)
            ids = [social.identify(f"{i:064x}", str(i)) for i in range(102)]
            self.assertEqual(social.record_result(ids[0], ids[0]), {})
            self.assertEqual(social.leaderboard(ids[0]), {"rows": [], "own": {}})
            for player in ids[1:]:
                social.record_result(player, ids[0])
            social.db.close()
            social = Friends(path)
            board = social.leaderboard(ids[0])
            self.assertEqual(len(board["rows"]), 100)
            self.assertEqual(board["own"]["place"], 102)
            self.assertEqual(board["own"]["losses"], 101)
            self.assertEqual(board["rows"][0]["points"], 1025)
            self.assertEqual(board["own"]["points"], 1000 - 101 * 25)
            changes = social.record_result(ids[0], ids[1])
            self.assertEqual((changes[ids[0]]["delta"], changes[ids[1]]["delta"]), (25, -25))
            own = social.leaderboard(ids[1])["own"]
            self.assertEqual((own["streak"], own["best"]), (0, 1))
            self.assertEqual(own["points"], 1000)
            social.db.close()
