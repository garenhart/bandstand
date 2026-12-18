#!/usr/bin/env python3
"""
fetch_pack.py

Downloads a custom sample pack listed in sample_packs.json, unpacks it into
samples/<pack-id>/, and builds its index.

The audio is not in the repo -- it is hundreds of megabytes per pack and
gitignored. This script plus the manifest is what makes a checkout
reproducible: `scripts/fetch_pack.py <pack>` gets you a working setup.

Usage:
    scripts/fetch_pack.py --list                 # the manifest: pack ids, sizes, status
    scripts/fetch_pack.py <pack>                 # download, unpack, index
    scripts/fetch_pack.py <pack> --force         # replace an existing pack
    scripts/fetch_pack.py <pack> --keep-zip      # leave the .zip behind
    scripts/fetch_pack.py --samples-dir /Volumes/Audio/packs <pack>

Downloads resume: an interrupted transfer picks up where it stopped, via an
HTTP Range request against the partial .zip.

Stdlib only -- no pip install on a machine that is about to run a gig.
"""

import argparse
import http.client
import json
import os
import shutil
import subprocess
import sys
import tempfile
import time
import urllib.error
import urllib.request
import zipfile
from pathlib import Path

REPO = Path(__file__).resolve().parent.parent
MANIFEST = REPO / "sample_packs.json"


def human(n):
    for unit in ("B", "KB", "MB", "GB"):
        if abs(n) < 1024 or unit == "GB":
            return "%.1f%s" % (n, unit)
        n /= 1024.0


def load_manifest():
    if not MANIFEST.is_file():
        sys.exit("no manifest at %s" % MANIFEST)
    with open(MANIFEST, encoding="utf-8") as f:
        return json.load(f)["packs"]


def cmd_list(packs, samples_root):
    print("%-24s %9s  %-14s %s" % ("PACK", "SIZE", "RIGHTS", "STATUS"))
    for pid, p in packs.items():
        target = samples_root / pid
        if target.is_symlink():
            status = "symlink -> %s" % os.readlink(target)
        elif target.is_dir():
            indexed = "indexed" if (target / "index.json").is_file() else "NOT indexed"
            status = "installed, %s" % indexed
        else:
            status = "-"
        print("%-24s %9s  %-14s %s"
              % (pid, human(p["bytes"]), p.get("rights", "?"), status))
    print()
    print("rights 'unverified' means the collection's own use page has not been")
    print("read -- check it before relying on the pack for anything published.")


def download(url, dest, expected_bytes):
    """Stream url to dest, resuming a partial file if one is there."""
    have = dest.stat().st_size if dest.exists() else 0
    if have and have == expected_bytes:
        print("  already downloaded (%s)" % human(have))
        return
    if have > expected_bytes:
        print("  partial file is larger than expected, starting over")
        dest.unlink()
        have = 0

    req = urllib.request.Request(url, headers={"User-Agent": "bandstand-fetch-pack/1"})
    mode = "wb"
    if have:
        req.add_header("Range", "bytes=%d-" % have)
        mode = "ab"
        print("  resuming at %s" % human(have))

    try:
        resp = urllib.request.urlopen(req, timeout=60)
    except urllib.error.HTTPError as e:
        if e.code == 416:  # range not satisfiable -- the file is already whole
            print("  already complete")
            return
        sys.exit("  download failed: HTTP %s %s" % (e.code, e.reason))
    except urllib.error.URLError as e:
        sys.exit("  download failed: %s" % e.reason)

    if have and resp.status != 206:
        # Server ignored the Range header; restart cleanly rather than append.
        print("  server does not support resume, restarting")
        have, mode = 0, "wb"

    total = expected_bytes
    done = have
    start = time.time()
    last = 0.0
    # Whatever stops the transfer, the bytes already written stay on disk and
    # the next run resumes from them -- so every early stop says "run it again",
    # never "delete". The partial file is only wrong when it is too LONG.
    stopped = None
    with open(dest, mode) as f:
        try:
            while True:
                chunk = resp.read(1 << 20)
                if not chunk:
                    break
                f.write(chunk)
                done += len(chunk)
                now = time.time()
                if now - last > 0.5:
                    pct = 100.0 * done / total if total else 0
                    rate = (done - have) / max(now - start, 0.001)
                    sys.stdout.write("\r  %s / %s (%.1f%%)  %s/s      "
                                     % (human(done), human(total), pct, human(rate)))
                    sys.stdout.flush()
                    last = now
        except KeyboardInterrupt:
            stopped = ("interrupted", 130)
        except (OSError, http.client.HTTPException) as e:
            # Resets, timeouts and TLS errors are all OSError.
            stopped = ("connection lost (%s)" % type(e).__name__, 1)
    if stopped:
        # Measure the file, not the counter: a stop can land between the write
        # and the count.
        print("\n  %s at %s of %s -- run the same command again to resume."
              % (stopped[0], human(dest.stat().st_size), human(total)))
        sys.exit(stopped[1])
    print("\r  downloaded %s%s" % (human(done), " " * 24))

    # http.client does not raise when a server closes the connection early: the
    # read just returns nothing, so a short file arrives here as a clean finish.
    if total and done < total:
        sys.exit("  transfer ended early at %s of %s -- run the same command "
                 "again to resume." % (human(done), human(total)))
    if total and done > total:
        sys.exit("  size mismatch: got %d bytes, manifest says %d. "
                 "Delete %s and retry." % (done, total, dest))


def unpack(zip_path, target):
    """Extract into target, flattening a single wrapping directory if present."""
    with tempfile.TemporaryDirectory(dir=str(target.parent)) as tmp:
        tmp = Path(tmp)
        print("  extracting...")
        with zipfile.ZipFile(zip_path) as z:
            # Refuse entries that would escape the destination.
            for name in z.namelist():
                p = (tmp / name).resolve()
                if not str(p).startswith(str(tmp.resolve())):
                    sys.exit("  refusing unsafe zip entry: %s" % name)
            z.extractall(tmp)

        entries = [p for p in tmp.iterdir() if p.name != "__MACOSX"]
        root = entries[0] if len(entries) == 1 and entries[0].is_dir() else tmp

        target.mkdir(parents=True, exist_ok=True)
        for item in root.iterdir():
            if item.name == "__MACOSX":
                continue
            shutil.move(str(item), str(target / item.name))
    print("  unpacked to %s" % target)


def main():
    ap = argparse.ArgumentParser(description=__doc__,
                                 formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("pack", nargs="?", help="pack id from sample_packs.json")
    ap.add_argument("--list", action="store_true", help="list packs and exit")
    ap.add_argument("--samples-dir", default=None, help="samples root (default: <repo>/samples)")
    ap.add_argument("--force", action="store_true", help="replace an existing pack")
    ap.add_argument("--keep-zip", action="store_true", help="keep the downloaded archive")
    ap.add_argument("--no-index", action="store_true", help="skip building index.json")
    args = ap.parse_args()

    packs = load_manifest()
    samples_root = Path(args.samples_dir) if args.samples_dir else REPO / "samples"

    if args.list or not args.pack:
        samples_root.mkdir(parents=True, exist_ok=True)
        cmd_list(packs, samples_root)
        return

    if args.pack not in packs:
        sys.exit("unknown pack %r. Known: %s" % (args.pack, ", ".join(sorted(packs))))
    meta = packs[args.pack]
    target = samples_root / args.pack

    if target.exists() or target.is_symlink():
        if not args.force:
            kind = "symlink" if target.is_symlink() else "directory"
            sys.exit("%s already exists (%s). Use --force to replace it, or "
                     "index it in place with scripts/index_samples.py %s"
                     % (target, kind, args.pack))
        print("removing existing %s" % target)
        if target.is_symlink():
            target.unlink()
        else:
            shutil.rmtree(target)

    print("%s -- %s (%s)" % (args.pack, meta["name"], human(meta["bytes"])))
    if meta.get("rights") != "public-domain":
        print("  NOTE: rights are %r for this pack. Check %s before publishing"
              % (meta.get("rights"), meta.get("source", "its use page")))
    print("  credit: %s" % meta.get("credit", "-"))

    samples_root.mkdir(parents=True, exist_ok=True)
    zip_path = samples_root / ("%s.zip" % args.pack)
    download(meta["url"], zip_path, meta["bytes"])
    unpack(zip_path, target)

    if not args.keep_zip:
        zip_path.unlink(missing_ok=True)

    if not args.no_index:
        print("  indexing...")
        sys.stdout.flush()  # or, piped, the indexer's output lands above ours
        subprocess.run([sys.executable, str(REPO / "scripts" / "index_samples.py"),
                        "--samples-dir", str(samples_root), args.pack], check=False)

    print("done. Reference samples in a config as "
          "\"%s/<folder>/<file>.wav\"" % args.pack)


if __name__ == "__main__":
    main()
