#!/usr/bin/env -S uv run --script
# /// script
# requires-python = ">=3.10"
# dependencies = ["fugashi", "unidic-lite"]
# ///
"""Phase 10.5: replay early prefixes of long words in document order.

  uv run scripts/eval_long_predict.py --personal ~/.skk-jisyo posts/202?/*.org

Only aggregate results are printed. The simulated dictionary lives in memory.
"""
import argparse
import re
import sys
import time
from collections import Counter, defaultdict
from dataclasses import dataclass
from math import ceil
from pathlib import Path
from statistics import median
from typing import NamedTuple

sys.path.insert(0, str(Path(__file__).resolve().parent))
from eval_support import bunsetsu_runs, content_word  # noqa: E402
from eval_predict import CONTEXT, keys  # noqa: E402
from eval_support import (HIRAGANA_ONLY, KANJI, ROOT, Server, clean_lines,  # noqa: E402
                         load_jisyo, scorable, to_hiragana, word_kana)

KATA = re.compile("[ァ-ヺ][ァ-ヺー]*")
DATE = re.compile(r"^#\+date:\s*(\S+)", re.I | re.M)


@dataclass(frozen=True)
class Word:
    kana: str
    text: str
    kind: str
    left: str


class Trial(NamedTuple):
    dictionary: str
    occurrence: int
    word: Word
    prior: str
    prefix: str
    ranks: list[int]
    ms: float


GATES = ("local", "last10", "skip")


def extract(line, previous, tagger):
    """Keep mixed compounds intact. Count each span at most once."""
    spans = []
    for run in bunsetsu_runs(line, tagger):
        for part in run:
            words = content_word(part)
            if words:
                start, end = words[0][0], words[-1][1]
                if KANJI.search(line[start:end]):
                    kana = "".join(w[2] for w in words)
                    kind = "compound" if len(words) > 1 else "single"
                    spans.append((start, end, kana, kind))
    for m in KATA.finditer(line):
        if not any(a < m.end() and b > m.start() for a, b, *_ in spans):
            spans.append((m.start(), m.end(), to_hiragana(m.group()), "kata"))
    for start, end, kana, kind in sorted(spans):
        yield Word(kana, line[start:end], kind, (previous + line[:start])[-CONTEXT:])


def corpus(files):
    import fugashi

    tagger = fugashi.Tagger()
    documents = []
    cost = 0
    for path in files:
        text = Path(path).read_text(encoding="utf-8")
        date = DATE.search(text)
        words = []
        previous = ""
        for line in clean_lines(text):
            # Estimate typing cost across all prose, counting unknowns and
            # non-Japanese text literally. Ignore conversion and mode keys.
            cost += len(line)
            for token in tagger(line):
                kana = word_kana(token)
                if kana and not token.surface.isascii():
                    cost += keys(kana) - len(token.surface)
            words.extend(extract(line, previous, tagger))
            previous = (previous + line)[-CONTEXT:]
        documents.append((date[1] if date else "", path, words))
    return [words for _, _, words in sorted(documents, key=lambda d: d[:2])], cost


def prefixes(kana):
    """Test only boundaries reachable without splitting a digraph."""
    for n in range(1, min(len(kana), 4)):
        if kana[n] not in "ゃゅょぁぃぅぇぉ" and kana[n-1] != "っ" and keys(kana[n:]) >= 5:
            yield kana[:n]


class Index:
    def __init__(self, pairs):
        self.by_prefix = defaultdict(dict)
        for pair in pairs:
            self.add(pair)

    def add(self, pair):
        for p in prefixes(pair[0]):
            self.by_prefix[p][pair] = None

    def candidates(self, p, history):
        pool = self.by_prefix.get(p, {})
        return sorted(pool, key=lambda pair: history.get(pair, -1), reverse=True)


def unique(pairs):
    seen = set()
    for pair in pairs:
        if pair[1] not in seen:
            yield pair
            seen.add(pair[1])


def rerank(server, left, candidates, cache):
    """Score the first four distinct texts under their own complete readings."""
    heads = candidates[:4]
    if len(heads) < 2:
        return heads, 0
    scores = []
    elapsed = 0
    for i, pair in enumerate(heads):
        if pair not in cache:
            start = time.perf_counter()
            z = server.score(pair[0], left, "", [pair[1]])[0]
            cache[pair] = (z, 1000 * (time.perf_counter() - start))
        z, ms = cache[pair]
        scores.append((z if z is not None else float("-inf")) - 0.5 * i)
        elapsed += ms
    order = sorted(range(len(heads)), key=scores.__getitem__, reverse=True)
    return [heads[i] for i in order], elapsed


def position(pairs, text):
    return next((i for i, pair in enumerate(pairs, 1) if pair[1] == text), 0)


def replay(documents, personal, server):
    compounds = {(w.kana, w.text) for doc in documents for w in doc if w.kind == "compound"}
    extra = sorted(compounds - set(personal))
    print(f"{len(compounds)} distinct compounds, {len(extra)} simulated additions", flush=True)
    indices = {"actual": Index(personal), "virtual": Index(personal + extra)}
    history = {}
    rows = []
    short = Counter()
    i = 0
    for doc in documents:
        local = set()
        for w in doc:
            i += 1
            target = (w.kana, w.text)
            prior = "local" if target in local else "past" if target in history else "new"
            cache = {}
            ps = list(prefixes(w.kana))

            # Apply these gates only at one kana. For longer prefixes
            # all policies revert to the complete recency order.
            def allowed(pair, gate):
                if gate == "local":
                    return pair in local
                if gate == "last10":
                    return i - history.get(pair, -10) <= 10
                return False

            for name, index in indices.items():
                if not ps:
                    short[name, "all"] += 1
                    matches = index.by_prefix.get(w.kana[:1], {})
                    short[name, "shown"] += bool(matches)
                    for gate in GATES:
                        short[name, gate] += any(allowed(pair, gate) for pair in matches)
                for p in ps:
                    base = list(unique(index.candidates(p, {})))
                    recent = list(unique(index.candidates(p, history)))
                    model, ms = rerank(server, w.left, recent, cache)
                    ranks = [position(pool, w.text) for pool in (base, recent, model)]
                    for gate in GATES:
                        filtered = recent if len(p) > 1 else [
                            pair for pair in recent if allowed(pair, gate)]
                        ranks.append(position(filtered, w.text))
                    rows.append(Trial(name, i, w, prior, p, ranks, ms))
                if w.kind == "kata":
                    index.add(target)
            history[target] = i
            local.add(target)
        print(f"{i} words replayed", file=sys.stderr)
    return rows, short


def savings(rows, method, limit=3):
    """Accept the first visible hit once per word, paying one TAB per rank."""
    saved = {}
    for _, i, word, _, p, ranks, _ in rows:
        rank = ranks[method]
        if 0 < rank <= limit and i not in saved:
            saved[i] = keys(word.kana[len(p):]) - rank
    return saved


def report(rows, short, cost):
    if not rows:
        sys.exit("No eligible prefixes")
    print(f"Estimated prose keys: {cost}")
    for name in ("actual", "virtual"):
        sample = [r for r in rows if r.dictionary == name]
        times = sorted(r.ms for r in sample if r.ms)
        print(f"\n{name}: {len(sample)} trials, {len({r.occurrence for r in sample})} words")
        print(f"Short words with first-kana matches: {short[name, 'shown']}/{short[name, 'all']}")
        for m, gate in enumerate(GATES, 3):
            print(f"One-kana {gate}: {short[name, gate]} short matches,"
                  f" {sum(savings(sample, m).values())} total keys saved with recency")
        if times:
            print(f"{len(times)} scored, median {median(times):.1f} ms,"
                  f" p95 {times[ceil(.95 * len(times))-1]:.1f} ms")
        print("subset          N  pool      order 1/3     recent 1/3       zenz 1/3")
        subsets = {"all": sample}
        for r in sample:
            for label in (r.word.kind, r.prior, f"prefix {len(r.prefix)}"):
                subsets.setdefault(label, []).append(r)
        for label, group in subsets.items():
            n = len(group)
            pool = sum(bool(r.ranks[0]) for r in group)
            line = f"{label:12} {n:4} {pool/n:5.1%}"
            for ranks in zip(*(r.ranks[:3] for r in group)):
                line += f"  {ranks.count(1)/n:6.1%}/{sum(0 < x <= 3 for x in ranks)/n:6.1%}"
            print(line)
        for m, method in enumerate(("order", "recent", "zenz")):
            saved = savings(sample, m)
            first = sum(savings(sample, m, 1).values())
            print(f"{method}: {len(saved)} hits, {sum(saved.values())} keys"
                  f" ({sum(saved.values())/cost:.2%}), top-1 only {first}")
            by_kind = Counter()
            for _, i, w, *_ in sample:
                if i in saved:
                    by_kind[w.kind] += saved.pop(i)
            print(f"  By kind: {dict(by_kind)}")
        for limit in (1, 3):
            changes = Counter((0 < r.ranks[1] <= limit, 0 < r.ranks[2] <= limit)
                              for r in sample)
            print(f"zenz vs recent top-{limit}: +{changes[False, True]} -{changes[True, False]}")


def main():
    parser = argparse.ArgumentParser(description=__doc__,
                                     formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--personal", required=True)
    parser.add_argument("--server", default=ROOT / "build/zenz-server")
    parser.add_argument("--model", default=ROOT / "models/zenz-v3.2-small-Q5_K_M.gguf")
    parser.add_argument("files", nargs="+")
    args = parser.parse_args()
    documents, cost = corpus(args.files)
    personal = [(k, w) for k, words in load_jisyo(args.personal).items()
                if HIRAGANA_ONLY.fullmatch(k) for w in words if scorable(w)]
    server = Server(args.server, args.model)
    try:
        rows, short = replay(documents, personal, server)
    finally:
        server.proc.stdin.close()
        server.proc.wait()
    report(rows, short, cost)


if __name__ == "__main__":
    main()
