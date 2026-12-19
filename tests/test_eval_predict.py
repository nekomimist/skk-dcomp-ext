"""Model-free checks for the Phase 10 offline replay."""
import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "scripts"))
import eval_predict as predict  # noqa: E402


class PredictionTest(unittest.TestCase):
    def test_prefixes(self):
        self.assertEqual(predict.prefixes("かい"), [])
        self.assertEqual(predict.prefixes("かいとう"), ["かいと", "かい"])
        self.assertEqual(len(predict.prefixes("きかいがくしゅう")), 5)

    def test_pool(self):
        dictionaries = [{"かいと": ["垣内"], "かいr": ["帰"], "かいとう": ["回答"]},
                        {"かいとう": ["解答", "回答"], "かい": ["会"]}]
        entries = predict.index_prefixes(dictionaries, {"かい"})["かい"]
        self.assertEqual(predict.pool(entries, dictionaries),
                         {"かいと": ["垣内"], "かいとう": ["回答", "解答"], "かい": ["会"]})

    def test_rank(self):
        groups = {"かいと": ["垣内"], "かいとう": ["回答", "解答"]}
        scores = {"かいと": ([-10], [-2], 1), "かいとう": ([-5, 0], [0, -3], 1)}
        orders = dict(predict.orders(list(groups.items()), groups, scores))
        self.assertEqual(orders["file order"][0], "垣内")
        self.assertEqual(orders["neutral"][0], "回答")
        self.assertEqual(orders["context"][0], "解答")
        self.assertEqual(predict.rank(["回答", "回答", "解答"], "解答"), 2)

    def test_savings_count_each_word_once(self):
        trials = [(0, "とう", 1), (0, "う", 1), (1, "とう", None), (2, "ゅう", 1)]
        readings = {0: "かいとう", 1: "かいとう", 2: "けんきゅう"}
        self.assertEqual(predict.savings(trials, readings), 3)


if __name__ == "__main__":
    unittest.main()
