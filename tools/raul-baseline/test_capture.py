import json
from pathlib import Path
import tempfile
import unittest
import capture


class CaptureValidation(unittest.TestCase):
    def test_matched_serve_and_walk(self):
        names = capture.expected(354)
        self.assertEqual(len(names), 185)
        self.assertLess(capture.expected(352), names)
        for name in ["night-bot-replay--24", "day-player-recorded-0", "day-walk-3"]:
            self.assertIn(name, names)

    def test_identity_and_partial_runs(self):
        with tempfile.TemporaryDirectory() as path:
            folder = Path(path)
            names = sorted(capture.expected(352))
            self.assertEqual(len(names), 129)
            report = dict(schema=1, build="352", revision="tested", source="iPhone",
                          captures=names, performance=[
                              dict(venue=v, footprintBytes=[12345678], callbackIntervalsMS=[16.6],
                                   p95MS=16.6, touchToSubmissionMS=[]) for v in capture.VENUES])
            def write():
                (folder / "report.json").write_text(json.dumps(report))

            write()
            for name in names:
                # A 1x2 PNG header and trailer are enough to exercise the transport checks.
                (folder / (name + ".png")).write_bytes(bytes.fromhex(
                    "89504e470d0a1a0a0000000d4948445200000001000000020000000049454e44ae426082"))
            capture.verify(folder, 352, "tested")
            with self.assertRaises(RuntimeError):
                capture.verify(folder, 353, "tested")
            with self.assertRaises(RuntimeError):
                capture.verify(folder, 352, "wrong")
            report["source"] = "simulator"
            write()
            with self.assertRaises(RuntimeError):
                capture.verify(folder, 352, "tested")
            report["source"] = "iPhone"
            (folder / "kit.png").write_bytes(b"bad")
            write()
            with self.assertRaises((OSError, RuntimeError)):
                capture.verify(folder, 352, "tested")
            report["captures"].pop()
            write()
            with self.assertRaises(RuntimeError):
                capture.verify(folder, 352, "tested")

    def test_named_player_and_legacy_manifest(self):
        self.assertEqual(capture.expected(378) - capture.expected(377), {"lobby-autograph"})
        self.assertEqual(len(capture.expected(378)), 186)
        for player in capture.PLAYERS:
            rival = "Sara" if player in ("Raul", "Nico", "Remy", "Luca") else "Raul"
            report = dict(schema=2, player=player, rival=rival)
            capture.verify_subject(report, 378, player)
            with self.assertRaises(RuntimeError):
                capture.verify_subject(report, 378, rival)
            with self.assertRaises(RuntimeError):
                capture.verify_subject(dict(report, rival=player), 378, player)
        with self.assertRaises(RuntimeError):
            capture.verify_subject(dict(schema=1), 377, "Sara")
