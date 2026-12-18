#!/usr/bin/env python3
"""
index_samples.py

Writes samples/<pack>/index.json: a pre-built listing of a sample pack,
grouped by source recording.

Why this exists
---------------
Two reasons, both about not doing this work at performance time.

1. Sonic Pi's sample loader lists a directory with
   `Dir.chdir(path) { Dir.glob(...) }` -- a *process-global* chdir under a
   mutex, run lazily the first time a directory is referenced. Doing that
   over a 4096-file pack because someone tapped a pack name mid-set is
   exactly the kind of work the audio thread should never wait behind.

2. `osc_send` is UDP, so one dropdown payload caps at ~64KB. A flat list of
   the FMA pack's 4096 one-shots is ~245KB of JSON and would simply fail to
   send. Grouping by source recording turns that into ~128 items of ~32
   clips -- two lists that each fit comfortably.

Library of Congress packs name files
    [item_name]_[item_id]_[sequence]_[timestamp].wav
e.g. Beach_fma-178536_001_00-00-17.wav
     Off-the-record-interview-with-Abe-Somer-1986-07-31_jsmith000001_001_00-34-33.wav
     12th-Street-rag_00694040_001_00-00-30.wav
so clips are grouped on item_name + item_id. Anything that does not match
falls back to one "(ungrouped)" item per folder, so arbitrary sample folders
still index.

Usage:
    scripts/index_samples.py                # every pack under samples/
    scripts/index_samples.py loc-fma        # one pack
    scripts/index_samples.py --samples-dir /Volumes/Audio/packs loc-fma
"""

import argparse
import json
import re
import sys
from collections import OrderedDict
from datetime import datetime, timezone
from pathlib import Path

AUDIO_EXT = {".wav", ".wave", ".aif", ".aiff", ".flac", ".mp3", ".ogg", ".oga"}

# Folders that hold metadata rather than audio.
SKIP_DIRS = {"attributions", "__macosx", ".git"}

# Beach_fma-178536_001_00-00-17.wav ->
#   name "Beach", id "fma-178536", seq "001", ts "00-00-17"
#
# The item id is whatever the collection uses, so it is matched as any run
# without an underscore. Every pattern narrower than that has failed on a pack
# it was not written against: "fma-178536", "jukebox-31525", "jsmith000001",
# then bare digits -- Edison's "00694040", Tony Schwartz's "378587" -- and
# MusicBox, which mixes letters-then-six-digits ids with 10- and 14-digit
# ones, so a narrow pattern half-grouped it. A failed match is silent: the file falls into
# "(ungrouped)". All 11 packs in sample_packs.json were checked against this
# pattern by reading the file list out of each zip: every .wav matches.
#
# Only the id's shape is loose. The three trailing fields are anchored to the
# end, so name is always "everything before the last three underscores" and
# there is exactly one valid parse, however many hyphens or dates the name
# itself carries.
LOC_RE = re.compile(
    r"^(?P<name>.+)_(?P<id>[^_]+)_(?P<seq>\d+)_(?P<ts>\d{2}-\d{2}-\d{2})$"
)


def pretty_time(ts):
    """'00-03-37' -> '3:37'; '01-02-03' -> '1:02:03'."""
    try:
        h, m, s = (int(p) for p in ts.split("-"))
    except ValueError:
        return ts
    if h:
        return "%d:%02d:%02d" % (h, m, s)
    return "%d:%02d" % (m, s)


def parse_clip(stem):
    """Return (item_id, item_label, clip_label) for a file stem."""
    m = LOC_RE.match(stem)
    if not m:
        return None, None, stem
    name, ident, seq, ts = m.group("name", "id", "seq", "ts")
    item_id = "%s_%s" % (name, ident)
    item_label = name.replace("-", " ").replace("_", " ").strip()
    clip_label = "%s @ %s" % (seq, pretty_time(ts))
    return item_id, item_label, clip_label


def strip_shared_prefix(items):
    """Drop a leading phrase that every item label in a folder shares.

    The Joe Smith collection titles all 191 of its recordings "Off the record
    interview with <someone>". In a 242px pane that is thirty identical
    characters before the only part that identifies the row, and the name is
    what gets clipped. Nothing is lost: the full title stays in the item's id,
    which is what attribution and config refs resolve against.

    Whole words only, and only when at least one word survives on every label,
    so a shared prefix can never empty a row. Returns the phrase removed, or ""
    -- the FMA pack shares nothing and is left exactly as it was.
    """
    if len(items) < 2:
        return ""
    split = [i["label"].split() for i in items]
    n = 0
    for k in range(len(split[0])):
        tok = split[0][k]
        # len > k + 1 keeps at least one word on every label.
        if all(len(w) > k + 1 and w[k] == tok for w in split):
            n = k + 1
        else:
            break
    # One shared word is usually coincidence; two or more is a house style.
    if n < 2:
        return ""
    for item, words in zip(items, split):
        item["label"] = " ".join(words[n:])
    return " ".join(split[0][:n])


def index_folder(folder):
    """Group one folder's audio files into items. Returns a list of items."""
    files = sorted(
        p for p in folder.iterdir()
        if p.is_file() and p.suffix.lower() in AUDIO_EXT
    )
    items = OrderedDict()
    for p in files:
        item_id, item_label, clip_label = parse_clip(p.stem)
        if item_id is None:
            item_id, item_label = "(ungrouped)", "(ungrouped)"
        entry = items.setdefault(item_id, {"id": item_id, "label": item_label, "clips": []})
        # [label, filename] -- Sonic Pi rebuilds the ref as pack/folder/filename
        entry["clips"].append([clip_label, p.name])
    out = list(items.values())
    prefix = strip_shared_prefix(out)
    return out, len(files), prefix


def index_pack(pack_dir):
    """Build the index dict for one pack directory."""
    folders = OrderedDict()
    total = 0

    # Audio sitting directly in the pack root is indexed under "".
    root_items, root_count, root_prefix = index_folder(pack_dir)
    if root_count:
        folders[""] = {"count": root_count, "items": root_items}
        if root_prefix:
            folders[""]["label_prefix"] = root_prefix
        total += root_count

    for sub in sorted(p for p in pack_dir.iterdir() if p.is_dir()):
        if sub.name.lower() in SKIP_DIRS:
            continue
        items, count, prefix = index_folder(sub)
        if not count:
            continue
        folders[sub.name] = {"count": count, "items": items}
        if prefix:
            # Recorded for anyone wondering where the words went.
            folders[sub.name]["label_prefix"] = prefix
        total += count

    return {
        "pack": pack_dir.name,
        "generated": datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
        "total": total,
        "folders": folders,
    }


def write_index(pack_dir, dry_run=False, out_dir=None):
    index = index_pack(pack_dir)
    if index["total"] == 0:
        print("  %-24s no audio files found, skipped" % pack_dir.name)
        return None

    # Default is inside the pack, so the index travels with it and any project
    # pointing at the pack finds it at <pack>/index.json. --out-dir covers the
    # case where the pack is read-only (a share, a mounted image, or a symlink
    # into a tree you cannot write).
    target_dir = Path(out_dir) / pack_dir.name if out_dir else pack_dir
    if out_dir and not dry_run:
        target_dir.mkdir(parents=True, exist_ok=True)
    out = target_dir / "index.json"
    text = json.dumps(index, indent=1) + "\n"
    if not dry_run:
        try:
            # A pack reached through a symlink is written to the real location.
            out.write_text(text, encoding="utf-8")
        except OSError as e:
            sys.exit("could not write %s: %s\n"
                     "The pack directory is not writable. Re-run with "
                     "--out-dir <somewhere writable>." % (out, e))

    parts = ", ".join(
        "%s: %d clips in %d items" % (name or "(root)", f["count"], len(f["items"]))
        for name, f in index["folders"].items()
    )
    print("  %-24s %s  [%.0fKB]" % (pack_dir.name, parts, len(text) / 1024.0))
    return index


def main():
    ap = argparse.ArgumentParser(description=__doc__,
                                 formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("packs", nargs="*", help="pack ids; default is every pack found")
    ap.add_argument("--samples-dir", default=None,
                    help="samples root (default: <repo>/samples)")
    ap.add_argument("--out-dir", default=None,
                    help="write indexes here instead of inside each pack "
                         "(for read-only packs); creates <out-dir>/<pack>/index.json")
    ap.add_argument("--dry-run", action="store_true", help="report without writing")
    args = ap.parse_args()

    root = Path(args.samples_dir) if args.samples_dir \
        else Path(__file__).resolve().parent.parent / "samples"
    if not root.is_dir():
        sys.exit("no samples directory at %s" % root)

    if args.packs:
        dirs = [root / p for p in args.packs]
        missing = [d for d in dirs if not d.is_dir()]
        if missing:
            sys.exit("not found: %s" % ", ".join(str(d) for d in missing))
    else:
        dirs = sorted(p for p in root.iterdir() if p.is_dir())
    if not dirs:
        sys.exit("no packs found under %s" % root)

    print("indexing %d pack(s) under %s%s"
          % (len(dirs), root, " (dry run)" if args.dry_run else ""))
    for d in dirs:
        write_index(d, dry_run=args.dry_run, out_dir=args.out_dir)


if __name__ == "__main__":
    main()
