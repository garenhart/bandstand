#!/usr/bin/env python3
"""Checks for scripts/index_samples.py: the file-name rule, the shared-prefix
strip, and every installed pack's index.json against its files on disk."""
import json
import os
import sys
from pathlib import Path

sys.dont_write_bytecode = True
ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "scripts"))
import index_samples as ix  # noqa: E402

passes = fails = skips = 0


def check(label, got, want):
    global passes, fails
    ok = got == want
    passes, fails = passes + ok, fails + (not ok)
    print("%s %-66s %s" % ("pass" if ok else "FAIL", label, "" if ok else "got %r want %r" % (got, want)))


def section(title):
    print("\n== %s ==" % title)


section("every item-id shape found across the 11 packs' zips groups")
# One real file name per shape, from reading each pack's zip directory; the
# 14-digit and letter MusicBox ids are synthetic in the measured shape. Every
# pattern narrower than "anything without an underscore" failed on some pack.
for label, stem, item in (
    ("FMA (letters-hyphen-digits)", "Beach_fma-178536_001_00-00-17", "Beach_fma-178536"),
    ("Jukebox", "A-good-man-is-hard-to-find_jukebox-31525_001_00-00-00", "A-good-man-is-hard-to-find_jukebox-31525"),
    ("Joe Smith (letters straight into digits)",
     "Off-the-record-interview-with-Abe-Somer-1986-07-31_jsmith000001_001_00-34-33",
     "Off-the-record-interview-with-Abe-Somer-1986-07-31_jsmith000001"),
    ("Edison (8 bare digits)", "12th-Street-rag_00694040_001_00-00-30", "12th-Street-rag_00694040"),
    ("Tony Schwartz (6 bare digits)", "Abe-Lincoln-1962_378587_001_00-06-47", "Abe-Lincoln-1962_378587"),
    ("MusicBox (10 digits)", "1-Miss-Maxwell-2-Miss-Gordon-3Island-Boy-4-Saint-Anns-Reel_2012041908_001_00-08-14",
     "1-Miss-Maxwell-2-Miss-Gordon-3Island-Boy-4-Saint-Anns-Reel_2012041908"),
    ("MusicBox (14 digits)", "Reel_20120419081234_002_00-00-05", "Reel_20120419081234"),
    ("MusicBox (letters then 6 digits)", "Reel_abc123456_003_00-01-05", "Reel_abc123456"),
):
    check("groups: %s" % label, ix.parse_clip(stem)[0], item)
check("a hyphenated title is not split early",
      ix.parse_clip("Off-the-record-interview-with-Abe-Somer-1986-07-31_jsmith000001_001_00-34-33")[1],
      "Off the record interview with Abe Somer 1986 07 31")
check("a digit-ended title stays in the name", ix.parse_clip("Abe-Lincoln-1962_378587_001_00-06-47")[1], "Abe Lincoln 1962")
check("an underscore in a title still splits at the last three fields",
      ix.parse_clip("Side_A_00694040_001_00-00-30")[0], "Side_A_00694040")
check("clip label is seq @ time", ix.parse_clip("Beach_fma-178536_001_00-03-37")[2], "001 @ 3:37")
check("hours are kept when non-zero", ix.parse_clip("x_a-1_002_01-06-15")[2], "002 @ 1:06:15")

section("files that are not LOC clips still index, ungrouped")
for stem in ("kick", "my_sample_01", "a_b_001", "x_fma-1_001_99"):
    check("unmatched: %r" % stem, ix.parse_clip(stem)[0], None)
check("an unmatched file keeps its name as the clip label", ix.parse_clip("kick")[2], "kick")

section("a shared leading phrase is stripped, but only when it is real")


def items(*labels):
    return [{"id": l, "label": l, "clips": []} for l in labels]


it = items("Off the record interview with Abe", "Off the record interview with Al")
check("returns the phrase removed", ix.strip_shared_prefix(it), "Off the record interview with")
check("labels keep what identifies them", [i["label"] for i in it], ["Abe", "Al"])
check("ids are left alone", it[0]["id"], "Off the record interview with Abe")
it = items("Beach", "Trystan", "Sunrise")
check("nothing shared: no change", (ix.strip_shared_prefix(it), [i["label"] for i in it]),
      ("", ["Beach", "Trystan", "Sunrise"]))
check("a single shared word is left alone", ix.strip_shared_prefix(items("The Beach", "The Trystan")), "")
check("a lone item is never stripped", ix.strip_shared_prefix(items("Only one item here")), "")
it = items("Live at the Roxy", "Live at the Roxy 1978")
check("a label that would be emptied limits the strip", ix.strip_shared_prefix(it), "Live at the")
check("and every label keeps a word", all(i["label"].strip() for i in it), True)
it = items("A B C", "A B C")
ix.strip_shared_prefix(it)
check("identical labels are not emptied", all(i["label"].strip() for i in it), True)

section("every installed pack's index matches its files")
samples = Path(os.environ.get("BANDSTAND_SAMPLES") or ROOT / "samples")
packs = sorted(p for p in samples.iterdir() if (p / "index.json").is_file()) if samples.is_dir() else []
if not packs:
    skips += 1
    print("skip no sample packs installed -- fetch one with scripts/fetch_pack.py")
for pack in packs:
    stored = json.loads((pack / "index.json").read_text())
    fresh = json.loads(json.dumps(ix.index_pack(pack)))
    check("%s: re-indexing now gives the stored index (else re-run the indexer)" % pack.name,
          fresh["folders"] == stored["folders"], True)
    have_credits = {f.stem for f in (pack / "attributions").iterdir()} if (pack / "attributions").is_dir() else None
    for name, folder in stored["folders"].items():
        tag = "%s/%s" % (pack.name, name)
        its = folder["items"]
        wavs = [p for p in (pack / name).iterdir() if p.is_file() and p.suffix.lower() in ix.AUDIO_EXT]
        check("%s: count matches the audio files on disk" % tag, folder["count"], len(wavs))
        check("%s: clips add up to the count" % tag, sum(len(i["clips"]) for i in its), folder["count"])
        check("%s: no (ungrouped) bucket" % tag, any(i["id"] == "(ungrouped)" for i in its), False)
        # Labels may repeat -- distinct recordings share titles, and the panes
        # number them -- so the id is the invariant.
        check("%s: ids are unique" % tag, len({i["id"] for i in its}), len(its))
        check("%s: every label is non-empty" % tag, all(i["label"].strip() for i in its), True)
        if folder.get("label_prefix"):
            check("%s: the recorded prefix is gone from every label" % tag,
                  any(i["label"].startswith(folder["label_prefix"]) for i in its), False)
        if have_credits is not None:
            check("%s: every recording has an attribution file" % tag,
                  [i["id"] for i in its if i["id"] not in have_credits][:3], [])

print("\n%d passed, %d failed%s" % (passes, fails, ", %d skipped" % skips if skips else ""))
sys.exit(1 if fails else 0)
