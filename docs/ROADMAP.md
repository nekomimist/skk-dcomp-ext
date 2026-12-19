# Roadmap

## Interactive prototype

- [x] Show up to three spellings using DDSKK's multiple-candidate display.
- [x] Keep one-kana predictions local and use the personal dictionary and
      dictionary history for longer prefixes.
- [x] Find katakana in the current buffer in both directions. For two
      or more kana, fall back to other buffers selected by dabbrev when
      no eligible local katakana matches. Keep no katakana history.
- [ ] Compare buffer search against the historical Phase 10.5 replay,
      which simulated katakana history across posts.
- [ ] Measure acceptance, corrections, and display stability during editing.

## Experiments inherited from skk-zenz

The section numbers below follow the original skk-zenz roadmap.
Only the historical benchmarks use Python, fugashi, UniDic and zenz.
Run the commands from this repository with a built skk-zenz checkout
next to it, or pass `--server PATH --model PATH` to each script.
The model was zenz v3.2 small Q5_K_M. The original corpus and personal
dictionary are private inputs. Substitute local posts and dictionaries.
The runtime package does not call the model.

## Phase 10: Offline prefix prediction

- [x] Replay incomplete okuri-nashi readings and compare dictionary and
      model rankings (`scripts/eval_predict.py`).
- [ ] Measure acceptance, display stability and actual keystrokes in an
      interactive trial before enabling predictions by default.

Run with a built server and the Phase 5 model:

```sh
uv run scripts/eval_predict.py --personal ~/.skk-jisyo \
    --large ~/.emacs.d/etc/SKK-JISYO.utf8.L posts/202?/*.org
python3 tests/test_eval_predict.py
```

Use the 12 Phase 5 posts and their 1,163 word occurrences. Hide the
last 1 to 5 kana, leaving at least two. This gives 2,206 prefix trials
from 942 occurrences. Count a hit by exact displayed text, deduplicated,
including misses with no candidates in the denominator. Longer readings
contribute more trials. No method sees the target length or hidden suffix
when generating candidates. Exact matches for the input remain eligible.

File order approximates `skk-pre-henkan`: scan the personal dictionary
and then the large dictionary for up to 100 matching entries in total.
Restrict keys to kana and exclude forms the evaluator cannot score.
For the other methods take the first four distinct readings and up to six
distinct spellings per reading from the merged dictionaries. Round robin
shows each reading's first spelling before any second spelling.
For zero-based reading and spelling ranks i and j, use a prior of −i − j.
Add the log probability of the spelling given its **full** reading with
either no context (z0) or up to 12 characters on the left (z). Adjusted
uses z − 0.5 z0 plus the same prior. Comparing across readings is a
heuristic because the model does not score the probability of the reading
itself given the prefix.

| Method | Top-1 | Top-5 | Estimated keys saved per word |
|---|---:|---:|---:|
| File order | 33.9% | 51.5% | 0.768 |
| Round robin | 33.9% | 50.8% | 0.768 |
| Neutral | 33.8% | 51.3% | 0.767 |
| Context | 35.4% | 51.5% | 0.812 |
| Adjusted | 35.0% | 51.1% | 0.792 |
| Promote from first reading | 34.0% | 51.5% | 0.769 |
| Promote from first two readings | 35.4% | 51.8% | 0.810 |
| Same, half reading penalty | 35.8% | 51.8% | 0.820 |

Promotion moves only the contextual winner to the front of the original
list. The two-reading variant fixed 37 top-1 misses and broke 3. Using
z − 0.5 i − j instead fixed 45 and broke 3, but this weight was explored
on the same corpus. Validate it on new material before choosing a default.
Estimated savings take the earliest usable top-1 hit once per word, assume
TAB replaces SPC and approximate romaji length. Even with immediate
acceptance the extra savings over file order were only 61 keys across
1,163 words for the half-penalty variant.

| Hidden kana | Trials | File order top-1 | Promote two, half penalty top-1 | Gold in four-reading pool |
|---|---:|---:|---:|---:|
| 1 | 942 | 57.2% | 60.0% | 74.6% |
| 2 | 647 | 24.7% | 26.9% | 48.4% |
| 3 | 305 | 10.2% | 10.5% | 28.5% |
| 4 | 189 | 7.4% | 7.9% | 16.4% |
| 5 | 123 | 2.4% | 2.4% | 3.3% |

With zenz v3.2 small Q5_K_M and four threads, the estimated median / p95
for the 1,816 nonempty trials was 56 / 67 ms for up to two readings and
112 / 129 ms for up to four. These are sums of timed sequential contextual
requests, reusing timings for identical groups within a word. They exclude
startup, neutral scores, lookup, debounce and display.

The benefit is small and concentrated in the last two kana. For an
interactive trial keep dictionary results available immediately and test
asynchronous promotion from two readings. For longer completions improve
retrieval first. Only 1,138 trials had the target in the four-reading
pool, versus 1,480 in the file-order list. This single-author replay
uses a static personal dictionary that can include the evaluated words.
It does not measure distraction, acceptance or completed-reading behavior.

## Phase 10.5: Early completion of long words

- [x] Compare a real personal dictionary with simulated compound
      registration, including competing katakana history.
- [x] Estimate the cost of showing long candidates during short words.

```sh
uv run scripts/eval_long_predict.py --personal ~/.skk-jisyo posts/202?/*.org
python3 -m unittest discover -s tests -p 'test_eval*.py'
```

Replay the 12 Phase 5 posts in Org date order. Use the Phase 5 noun
extraction for words containing kanji and count multi-token spans as
compounds. Add standalone katakana runs without overlapping those spans.
Test one to three typed kana, avoiding splits before small vowels and
small ya/yu/yo or after small tsu. Require at least five estimated romaji
keys left for both the target and each candidate. This gives 906 trials
from 519 occurrences (240 compounds, 166 other kanji words, 113 katakana).
Keep misses in the denominator. Longer words have more eligible prefixes.

The actual index starts with the personal dictionary. The virtual one
also appends the 167 missing compounds out of 189 distinct reading/text
pairs in the entire corpus, sorted by reading and text. This deliberately
assumes advance registration, including future vocabulary. Both append
katakana after first use, carrying them across posts. No automatic
registration of other missing words. Compare insertion order, most recent
use first (ties in insertion order), and reranking the first four distinct
recent-order texts by z − 0.5 × zero-based rank. Use the candidate's full
reading and up to 12 characters on the left for z. History updates after
each occurrence, regardless of whether it was predicted.

| Dictionary | Ranking | Top-1 | Top-3 | Words accepted | Keys saved | Prose reduction |
|---|---|---:|---:|---:|---:|---:|
| Actual | Insertion | 11.3% | 18.9% | 142 | 576 | 1.60% |
| Actual | Recency | 19.3% | 24.8% | 180 | 785 | 2.19% |
| Actual | Recency + zenz | 19.0% | 25.2% | 182 | 788 | 2.19% |
| Virtual | Insertion | 24.2% | 42.5% | 271 | 1,454 | 4.05% |
| Virtual | Recency | 33.9% | 50.8% | 317 | 1,729 | 4.82% |
| Virtual | Recency + zenz | 33.8% | 51.7% | 324 | 1,757 | 4.89% |

Assume the first top-three hit per occurrence is accepted, paying one TAB
per rank. The denominator is 35,907 estimated keys across cleaned prose,
using token readings and literal lengths for ASCII and unknowns. Omit
mode switches, conversion, registration, reading the menu and waiting.
These are potential savings on one author's writing, not measured typing
speed. The personal dictionary may already reflect the posts.

With virtual registration and recency, top-three rates were 31.2%, 64.6%
and 77.7% at one, two and three kana respectively (different subsets).
Same-post repeats reached 96.7% across prefixes, compared to 34.2% for
first uses. Compounds saved 1,182 keys and katakana saved 225. With the
actual dictionary these counts were 176 and 244. Reranking added just
3 keys with actual and 28 with virtual registration. Estimated median /
p95 scoring cost was 104 / 116 ms and 110 / 128 ms respectively for
trials with at least two candidates (zenz v3.2 small Q5_K_M, four
threads). Sum sequential single-text calls, reusing timings within each
occurrence. This excludes display and lookup costs.

| One-kana policy | Actual short matches | Actual keys saved | Virtual short matches | Virtual keys saved |
|---|---:|---:|---:|---:|
| All candidates | 882 | 785 | 884 | 1,729 |
| Same post only | 181 | 600 | 310 | 1,579 |
| Previous ten occurrences only | 44 | 485 | 78 | 1,447 |
| Wait for two kana | 0 | 350 | 0 | 1,293 |

Short matches count how often the first kana of the 893 ineligible words
matched any long candidate. This approximates unwanted suggestions and
does not simulate DDSKK display timing. All four policies use unrestricted
recency at two and three kana. Try limiting the first kana to same-buffer
history before adding model latency to the interactive path.
