#!/usr/bin/env -S uv run --script
# /// script
# requires-python = ">=3.10"
# dependencies = ["fugashi", "unidic-lite"]
# ///
"""Replay incomplete okuri-nashi readings from the Phase 5 word corpus.

  uv run scripts/eval_predict.py --personal ~/.skk-jisyo \\
      --large /usr/share/skk/SKK-JISYO.L posts/*.org

No context, dictionary entries or per-example results are written to disk.
"""
import argparse
import sys
import time
from collections import defaultdict
from math import ceil
from pathlib import Path
from statistics import median

sys.path.insert(0, str(Path(__file__).resolve().parent))
from eval_support import extract_text, trim_left  # noqa: E402
from eval_support import HIRAGANA_ONLY, ROOT, Server, load_jisyo, scorable  # noqa: E402

READINGS = 4
FORMS = 6
CONTEXT = 12


def index_prefixes(dicts, wanted):
    """Index only the requested prefixes, preserving file order."""
    index = defaultdict(list)
    for dictionary in dicts:
        for key in dictionary:
            if HIRAGANA_ONLY.fullmatch(key):
                for n in range(2, len(key) + 1):
                    prefix = key[:n]
                    if prefix in wanted and len(index[prefix]) < 100:
                        index[prefix].append((key, dictionary[key]))
    return index


def pool(entries, dicts):
    """Take distinct readings in retrieval order, merging their spellings."""
    groups = {}
    for key, _ in entries:
        if key in groups:
            continue
        forms = list(dict.fromkeys(w for d in dicts for w in d.get(key, []) if scorable(w)))
        if forms:
            groups[key] = forms[:FORMS]
        if len(groups) == READINGS:
            break
    return groups


def prefixes(kana):
    """Hide one to five kana, leaving at least two visible."""
    return [kana[:-cut] for cut in range(1, min(5, len(kana) - 2) + 1)]


def collect(args):
    import fugashi

    tagger = fugashi.Tagger()
    words = [x for path in args.files for x in extract_text(path, tagger, 40)]
    dicts = [load_jisyo(path) for path in (args.personal, args.large) if path]
    index = index_prefixes(dicts, {p for x in words for p in prefixes(x["kana"])})
    pools = {p: pool(entries, dicts) for p, entries in index.items()}
    server = Server(args.server, args.model)
    try:
        return len(words), replay(server, words, index, pools)
    finally:
        server.proc.stdin.close()
        server.proc.wait()


def replay(server, words, index, pools):
    """Reuse neutral scores globally and contextual scores within one word.

    Each reading always has the same spellings, whatever the prefix.
    """
    neutral = {}
    rows = []
    print(f"{len(words)} words, {len(pools)} matching prefixes", file=sys.stderr)
    for i, word in enumerate(words):
        left = trim_left(word["left"], CONTEXT)
        scores = {}
        for prefix in prefixes(word["kana"]):
            groups = pools.get(prefix, {})
            for key, forms in groups.items():
                if key not in scores:
                    if key not in neutral:
                        neutral[key] = server.score(key, "", "", forms)
                    start = time.perf_counter()
                    z = server.score(key, left, "", forms)
                    ms = 1000 * (time.perf_counter() - start)
                    scores[key] = (z, neutral[key], ms)
            rows.append((i, word, prefix, index[prefix], groups,
                         {key: scores[key] for key in groups}))
        if (i + 1) % 100 == 0:
            print(f"{i+1}/{len(words)} words", file=sys.stderr)
    return rows


def orders(entries, groups, scores):
    """Compare rankings of the same pool with a pre-henkan-like reference."""
    original = [w for _, words in entries for w in words if scorable(w)]
    yield "file order", original
    pairs = [(i, j, w, scores[key][0][j], scores[key][1][j])
             for i, (key, words) in enumerate(groups.items()) for j, w in enumerate(words)]
    # Give each reading a chance before showing more spellings of any one.
    yield "round robin", [p[2] for p in sorted(pairs, key=lambda p: p[1])]
    yield "rank only", [p[2] for p in sorted(pairs, key=lambda p: p[0] + p[1])]

    # The same rank prior is used for all three model variants. Cross-reading
    # comparisons are heuristic: z conditions on a complete reading.
    def ranked(model, limit=READINGS, penalty=1):
        def value(pair):
            i, j, _, z, z0 = pair
            if z is None or z0 is None:
                return float("-inf")
            return model(z, z0) - penalty * i - j
        return [p[2] for p in sorted(pairs, key=value, reverse=True) if p[0] < limit]

    yield "neutral", ranked(lambda z, z0: z0)
    yield "context", ranked(lambda z, z0: z)
    yield "adjusted", ranked(lambda z, z0: z - 0.5 * z0)
    # Promote one winner without dropping later dictionary candidates.
    for limit in (1, 2):
        yield f"promote/{limit}", ranked(lambda z, z0: z, limit)[:1] + original
    yield "promote/2 half", ranked(lambda z, z0: z, 2, 0.5)[:1] + original


def keys(suffix):
    """Approximate romaji cost, counting a final n as one key before SPC."""
    return sum(1 if c in "あいうえおんっーゃゅょ" else 2 for c in suffix)


def rank(words, gold):
    """One-based rank after deduplicating displayed strings."""
    return next((i for i, w in enumerate(dict.fromkeys(words), 1) if w == gold), None)


def savings(sample, readings):
    """Count the earliest usable top-1 hit per word. TAB replaces SPC."""
    best = defaultdict(int)
    for i, suffix, r in sample:
        # Ignore boundaries inside a digraph or after a geminate consonant.
        if r == 1 and suffix[0] not in "ゃゅょぁぃぅぇぉ" and readings[i][-len(suffix)-1] != "っ":
            best[i] = max(best[i], keys(suffix))
    return sum(best.values())


def report(total, rows):
    if not rows:
        sys.exit("No words with at least three kana")
    results = defaultdict(list)
    latency = defaultdict(list)
    readings = {i: word["kana"] for i, word, *_ in rows}
    for i, word, prefix, entries, groups, scores in rows:
        suffix = word["kana"][len(prefix):]
        gold = word["gold"][0]
        for method, words in orders(entries, groups, scores):
            results[method].append((i, suffix, rank(words, gold)))
        if scores:
            for limit in (2, READINGS):
                latency[limit].append(sum(s[2] for s in list(scores.values())[:limit]))
    print(f"{total} words, {len(readings)} eligible, {len(rows)} prefix trials")
    print("method          trials   top1   top5    any   saved/word")
    for cut in range(6):
        print(f"Missing {cut or '1-5'} kana")
        for method, trials in results.items():
            sample = [(i, s, r) for i, s, r in trials if not cut or len(s) == cut]
            if not sample:
                continue
            n = len(sample)
            one = sum(r == 1 for _, _, r in sample)
            five = sum(r is not None and r <= 5 for _, _, r in sample)
            any_rank = sum(r is not None for _, _, r in sample)
            print(f"{method:14} {n:7} {one/n:6.1%} {five/n:6.1%} {any_rank/n:6.1%}"
                  f" {savings(sample, readings)/total:10.3f}")
    for method, sample in results.items():
        pairs = [(a == 1, b == 1) for (_, _, a), (_, _, b) in
                 zip(results["file order"], sample)]
        print(f"{method} vs file order: +{pairs.count((False, True))} -{pairs.count((True, False))}")
    for limit, times in latency.items():
        print(f"Up to {limit} readings, {len(times)} nonempty trials: median {median(times):.1f} ms,"
              f" p95 {sorted(times)[ceil(.95*len(times))-1]:.1f} ms")


def main():
    parser = argparse.ArgumentParser(description=__doc__,
                                     formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--server", default=ROOT / "build/zenz-server")
    parser.add_argument("--model", default=ROOT / "models/zenz-v3.2-small-Q5_K_M.gguf")
    parser.add_argument("--personal")
    parser.add_argument("--large", required=True)
    parser.add_argument("files", nargs="+")
    report(*collect(parser.parse_args()))


if __name__ == "__main__":
    main()
