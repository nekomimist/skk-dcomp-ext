"""Model-free checks for mixed long-word prediction."""
import sys
import unittest
from contextlib import redirect_stderr, redirect_stdout
from io import StringIO
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "scripts"))
import eval_long_predict as predict  # noqa: E402


class FakeServer:
    def score(self, kana, left, right, texts):
        return [0 if texts[0] == "メリット" else -2]


class LongPredictionTest(unittest.TestCase):
    def test_prefix_budget(self):
        self.assertEqual(list(predict.prefixes("てま")), [])
        self.assertEqual(list(predict.prefixes("めりっと")), ["め"])
        self.assertEqual(list(predict.prefixes("たんごへんかん")), ["た", "たん", "たんご"])
        self.assertNotIn("き", predict.prefixes("きゃくせきすう"))

    def test_replay(self):
        kata = predict.Word("めりっと", "メリット", "kata", "")
        compound = predict.Word("めいしへんかん", "名詞変換", "compound", "")
        personal = [("めいしろく", "名士録")]
        with redirect_stdout(StringIO()), redirect_stderr(StringIO()):
            rows, _ = predict.replay([[kata, kata], [compound, kata]], personal, FakeServer())
        actual = [r for r in rows if r.dictionary == "actual" and r.prefix == "め"]
        virtual = [r for r in rows if r.dictionary == "virtual" and r.prefix == "め"]
        self.assertEqual([r.prior for r in actual], ["new", "local", "new", "past"])
        self.assertEqual(actual[0].ranks[:3], [0, 0, 0])
        self.assertEqual(actual[1].ranks[:3], [2, 1, 1])
        self.assertEqual(actual[2].ranks[:3], [0, 0, 0])
        self.assertEqual(virtual[2].ranks[0], 2)
        self.assertEqual(virtual[3].ranks[:3], [3, 2, 1])
        self.assertEqual(actual[1].ranks[3:], [1, 1, 0])
        self.assertEqual(actual[3].ranks[3:], [0, 1, 0])
        self.assertEqual(len(personal), 1)

    def test_first_acceptance(self):
        w = predict.Word("たんごへんかん", "単語変換", "compound", "")
        rows = [("actual", 1, w, "new", p, [rank], 0)
                for p, rank in [("た", 4), ("たん", 2), ("たんご", 1)]]
        self.assertEqual(predict.savings(rows, 0), {1: predict.keys("ごへんかん") - 2})


if __name__ == "__main__":
    unittest.main()
