"""Corpus helpers adapted from skk-zenz (MIT) for the offline experiments."""
import json
import re
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2] / "skk-zenz"
KANJI = re.compile(r"[㐀-鿿豈-﫿々〆ヶ]")
HIRAGANA_ONLY = re.compile(r"^[ぁ-ゖー]+$")
JAPANESE_ONLY = re.compile(r"^[ぁ-ゖァ-ヺー㐀-鿿豈-﫿々〆ヶ]+$")


def to_hiragana(s):
    return "".join(chr(ord(c) - 0x60) if "ァ" <= c <= "ヶ" else c for c in s)


# ---------------------------------------------------------------- text


def clean_lines(text):
    """Yield prose lines of an Org or Markdown document, markup removed."""
    in_block = False
    in_front = False
    for i, line in enumerate(text.splitlines()):
        s = line.strip()
        low = s.lower()
        if i == 0 and s == "---":
            in_front = True
            continue
        if in_front:
            in_front = s != "---"
            continue
        if low.startswith(("#+begin_src", "#+begin_example", "```")) and not in_block:
            in_block = True
            continue
        if in_block:
            if low.startswith(("#+end_src", "#+end_example", "```")):
                in_block = False
            continue
        if not s or s.startswith(("#+", "|", ":")) or low.startswith("#+"):
            continue
        s = re.sub(r"^\*+\s+", "", s)          # Org headings
        s = re.sub(r"^#+\s+", "", s)           # Markdown headings
        s = re.sub(r"^(?:[-+*]|\d+[.)])\s+", "", s)
        s = re.sub(r"\[\[[^\]]*\]\[([^\]]*)\]\]", r"\1", s)
        s = re.sub(r"\[\[[^\]]*\]\]", "", s)
        s = re.sub(r"\[([^\]]*)\]\([^)]*\)", r"\1", s)
        s = re.sub(r"https?://\S+", "", s)
        s = re.sub(r"(?<!\w)[=~`*/+_]([^=~`*/+_]+)[=~`*/+_](?!\w)", r"\1", s)
        if s:
            yield s


# ---------------------------------------------------------------- dictionaries


def load_jisyo(path):
    """Return {key: [candidate, ...]} with annotations and okuri blocks removed."""
    raw = Path(path).expanduser().read_bytes()
    try:
        text = raw.decode("utf-8")
    except UnicodeDecodeError:
        text = raw.decode("euc_jis_2004")
    entries = {}
    for line in text.splitlines():
        line = line.rstrip("\r")
        if not line or line.startswith(";"):
            continue
        key, sep, rest = line.partition(" /")
        if not sep:
            continue
        rest = re.sub(r"\[[^\]]*\]/", "", rest)
        words = []
        for w in rest.split("/"):
            w = w.split(";", 1)[0] if not w.startswith("(") else w
            if w and w not in words:
                words.append(w)
        if words:
            entries[key] = words
    return entries


def word_kana(w):
    kana = getattr(w.feature, "kana", None)
    return to_hiragana(kana) if kana and kana != "*" else None


class Server:
    def __init__(self, program, model, args=()):
        cmd = [program] + (["--model", model] if model else []) + list(args)
        self.proc = subprocess.Popen(cmd, stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                     text=True, encoding="utf-8", bufsize=1)
        hello = json.loads(self.proc.stdout.readline())
        if hello.get("protocol") != 2:
            sys.exit(f"unsupported server: {hello}")
        self.next_id = 0

    def request(self, req):
        self.next_id += 1
        req = {"id": self.next_id, **req}
        self.proc.stdin.write(json.dumps(req, ensure_ascii=False) + "\n")
        resp = json.loads(self.proc.stdout.readline())
        if "error" in resp:
            raise RuntimeError(resp["error"])
        return resp

    def score(self, kana, left, right, texts):
        return self.request({"op": "score", "kana": kana, "left": left, "right": right,
                             "candidates": texts})["scores"]


def scorable(word):
    return not word.startswith("(") and "#" not in word


# Parts of speech that join the preceding bunsetsu.
ATTACHED = ("助詞", "助動詞", "接尾辞")
# Parts of speech allowed in a "word" instance.
WORD_POS = ("名詞", "代名詞", "接頭辞", "接尾辞", "形状詞")


# ---------------------------------------------------------------- extraction


def bunsetsu_runs(line, tagger):
    """Yield runs of bunsetsu in `line`, split at symbols and non-Japanese
    words.  A bunsetsu is a list of words (start, end, reading, pos1)."""
    run = []
    pos = 0
    for w in tagger(line):
        start = line.find(w.surface, pos)
        if start < 0:
            break
        end = start + len(w.surface)
        kana = word_kana(w)
        pos1 = w.feature.pos1
        pos = end
        word = (start, end, kana, pos1)
        if run and run[-1][-1][1] != start:
            yield run
            run = []
        if not JAPANESE_ONLY.match(w.surface) or pos1 in ("補助記号", "記号", "空白") \
           or not kana or not HIRAGANA_ONLY.match(kana):
            if run:
                yield run
            run = []
            continue
        dependent = pos1 in ATTACHED or (pos1 in ("動詞", "形容詞")
                                         and w.feature.pos2 == "非自立可能")
        if not run:
            # Words left over from a dropped bunsetsu, as in "Emacsを".
            if not dependent:
                run.append([word])
            continue
        prev = run[-1][-1][3]
        if dependent or prev == "接頭辞" or (pos1 == "名詞" and prev == "名詞"):
            run[-1].append(word)
        else:
            run.append([word])
    if run:
        yield run


def content_word(bunsetsu):
    """Return the leading words of `bunsetsu` that SKK converts as one
    okuri-nashi reading (nouns with prefixes and suffixes), or None."""
    words = []
    for w in bunsetsu:
        if w[3] in ("助詞", "助動詞") or (words and w[3] in ("動詞", "形容詞")):
            break
        words.append(w)
    if not words or any(w[3] not in WORD_POS for w in words):
        return None
    return words


def extract_text(path, tagger, left_chars):
    doc = ""
    for line in clean_lines(Path(path).read_text(encoding="utf-8")):
        if doc:
            doc += "\n"
        base = len(doc)
        doc += line

        for run in bunsetsu_runs(line, tagger):
            for b in run:
                words = content_word(b)
                if not words:
                    continue
                start, end = words[0][0], words[-1][1]
                if KANJI.search(line[start:end]):
                    yield {"kana": "".join(w[2] for w in words),
                           "gold": [line[start:end]],
                           "left": doc[max(0, base + start - left_chars):base + start]}


def trim_left(left, chars):
    left = left.replace("\n", "")
    return left[-chars:] if chars > 0 else ""
