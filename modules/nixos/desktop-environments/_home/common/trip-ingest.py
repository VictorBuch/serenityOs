"""trip-ingest: sort a trip's camera files into Days/Day NN - YYYY-MM-DD/.

Originals are never moved, renamed or deleted. Every Days/ entry is either a
hardlink to the original (same data, no extra space) or, for videos whose
audio Resolve on Linux cannot read, a copy made by davinci-convert.

  trip-ingest TRIP_DIR CAMERA_DIR... [--start D] [--end D] [--tz ZONE]
              [--no-convert] [--apply]

Without --apply nothing is written; it prints the plan. Safe to re-run: files
already in place are skipped, so new footage can be added later.
"""
import argparse
import bisect
import collections
import json
import os
import re
import subprocess
import sys
import tempfile
from datetime import date

PHOTO = {".jpg", ".jpeg", ".png", ".heic", ".dng"}
VIDEO = {".mov", ".mp4", ".m4v", ".mts"}
RAW360 = {".insv"}  # reframe in Insta360 Studio; export flat into the day
IPHONE = re.compile(r"IMG_(\d+)\.", re.I)


def ext(p):
    return os.path.splitext(p)[1].lower()


def parse_date(s):
    m = re.match(r"(\d{4})[-:](\d\d)[-:](\d\d)", s or "")
    try:
        return date(int(m[1]), int(m[2]), int(m[3])) if m else None
    except ValueError:  # 0000:00:00 and friends
        return None


def name_date(name):
    for m in re.finditer(r"(20\d\d)(\d\d)(\d\d)", name):
        if d := parse_date(f"{m[1]}-{m[2]}-{m[3]}"):
            return d


def label(d, start):
    return f"Day {(d - start).days + 1:02d} - {d}"


def folder(d, start, end):
    if d is None:
        return "_No Date"
    return label(d, start) if start <= d <= end else "_Extras"


def infer(num, known, start, end):
    """iPhone videos often lose their date in transfer, but IMG_ numbers are
    shared with photos: take the day of the photos numbered either side."""
    nums = [n for n, _ in known]
    i = bisect.bisect(nums, num)
    p = known[i - 1][1] if i else None
    q = known[i][1] if i < len(known) else None
    if p and p == q:
        return folder(p, start, end)
    if p and q:
        return f"_Check date/{label(p, start)} or {label(q, start)[:6]}"
    if p or q:
        return f"_Check date/near {label(p or q, start)}"
    return "_No Date"


def exif_dates(dirs, tz):
    env = dict(os.environ, **({"TZ": tz} if tz else {}))
    out = subprocess.run(
        ["exiftool", "-q", "-q", "-r", "-json", "-api", "QuickTimeUTC",
         "-d", "%Y-%m-%d", "-DateTimeOriginal", "-Keys:CreationDate",
         "-CreateDate", *dirs],
        capture_output=True, text=True, env=env).stdout
    return {os.path.abspath(t["SourceFile"]): t for t in json.loads(out or "[]")}


def plan(files, tags, start_arg, end_arg):
    dated, pending, known = {}, [], collections.defaultdict(list)
    for f in files:
        t, name = tags.get(f, {}), os.path.basename(f)
        d = (parse_date(t.get("DateTimeOriginal"))
             or parse_date(t.get("CreationDate")) or name_date(name))
        m = IPHONE.match(name)
        if not d and m and ext(f) in VIDEO:
            pending.append((f, int(m[1])))  # CreateDate is the transfer date
            continue
        dated[f] = d or parse_date(t.get("CreateDate"))
        if m and dated[f]:
            known[os.path.dirname(f)].append((int(m[1]), dated[f]))
    days = [d for d in dated.values() if d]
    start, end = start_arg or min(days), end_arg or max(days)
    target = {f: folder(d, start, end) for f, d in dated.items()}
    for f, num in pending:
        target[f] = infer(num, sorted(known[os.path.dirname(f)]), start, end)
    for f in target:
        if ext(f) in RAW360:
            target[f] += "/360 raw"
    return target


def convert(videos, days):
    """Run davinci-convert into a scratch dir; return {original: output}."""
    done, failed = {}, []
    batches, seen = collections.defaultdict(list), collections.Counter()
    for f in videos:  # same stem twice in one run = same output name
        stem = os.path.splitext(os.path.basename(f))[0]
        batches[seen[stem]].append(f)
        seen[stem] += 1
    for batch in batches.values():
        tmp = tempfile.mkdtemp(dir=days, prefix=".convert-")
        env = dict(os.environ, DAVINCI_CONVERT_OUT=tmp, DAVINCI_CONVERT_NOTIFY="0")
        proc = subprocess.Popen(["davinci-convert", *batch], env=env, text=True,
                                stdin=subprocess.DEVNULL, stdout=subprocess.PIPE)
        log = ""
        for line in proc.stdout:
            print(line, end="")
            log += line
        proc.wait()
        for f in batch:
            out = os.path.join(tmp, os.path.splitext(os.path.basename(f))[0] + ".mov")
            if os.path.exists(out):
                done[f] = out
            elif f"  convert  {os.path.basename(f)} (" in log:
                failed.append(f)
    return done, failed


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("trip")
    ap.add_argument("cameras", nargs="+", help="folders inside TRIP with camera files")
    ap.add_argument("--start", type=date.fromisoformat, help="day 1 (default: first date)")
    ap.add_argument("--end", type=date.fromisoformat, help="last day; later goes to _Extras")
    ap.add_argument("--tz", help="time zone of the trip, e.g. Europe/Madrid")
    ap.add_argument("--no-convert", action="store_true", help="hardlink videos as-is")
    ap.add_argument("--apply", action="store_true", help="actually do it")
    a = ap.parse_args()

    trip = os.path.abspath(a.trip)
    days = os.path.join(trip, "Days")
    dirs = [os.path.join(trip, c) for c in a.cameras]
    files = [os.path.join(dp, f) for d in dirs for dp, _, fs in os.walk(d)
             for f in fs if ext(f) in PHOTO | VIDEO | RAW360]
    target = plan(files, exif_dates(dirs, a.tz), a.start, a.end)

    # Respect hand sorting: files moved within Days/ are converted where they
    # are now, and files listed in .ingested (deleted from Days/) stay gone.
    ledger = os.path.join(days, ".ingested")
    seen = set(open(ledger).read().splitlines()) if os.path.exists(ledger) else set()
    placed, names = {}, set()
    for dp, _, fs in os.walk(days):
        for n in fs:
            placed[os.stat(os.path.join(dp, n)).st_ino] = os.path.relpath(dp, days)
            names.add(n)
    for f in list(target):
        stem = os.path.splitext(os.path.basename(f))[0]
        if os.stat(f).st_ino in placed:
            target[f] = placed[os.stat(f).st_ino]
        elif os.path.relpath(f, trip) in seen or (ext(f) in VIDEO and stem + ".mov" in names):
            del target[f]  # removed on purpose, or already converted

    links, videos, extra = [], [], 0
    for f, t in sorted(target.items()):
        link = os.path.join(days, t, os.path.basename(f))
        conv = os.path.join(days, t, os.path.splitext(os.path.basename(f))[0] + ".mov")
        if ext(f) in VIDEO and not a.no_convert:
            if not os.path.exists(conv) or os.path.samefile(conv, f):
                videos.append(f)  # not converted yet (davinci-convert skips ok ones)
                extra += os.path.getsize(f)
        elif not os.path.exists(link):
            links.append((f, link))

    count = collections.Counter(target[f] for f, _ in links)
    count.update(target[f] for f in videos)
    for k in sorted(count):
        print(f"{count[k]:5d}  Days/{k}")
    print(f"\n{len(files)} camera files, {len(links)} to link, {len(videos)} videos to check "
          f"for conversion (up to {extra / 1e9:.1f} GB of new copies)")
    if not a.apply:
        print("Dry run. Add --apply to do it.")
        return

    def place(src, dst):
        os.makedirs(os.path.dirname(dst), exist_ok=True)
        if os.path.exists(dst):
            print(f"  skip, name taken: {dst}")
        else:
            os.link(src, dst)

    for f, link in links:
        place(f, link)
    os.makedirs(days, exist_ok=True)
    done, failed = convert(videos, days) if videos else ({}, [])
    for f in videos:
        link = os.path.join(days, target[f], os.path.basename(f))
        if f not in done:
            if not os.path.exists(link):
                place(f, link)
            continue
        conv = os.path.splitext(link)[0] + ".mov"
        os.makedirs(os.path.dirname(conv), exist_ok=True)
        if os.path.exists(conv) and not os.path.samefile(conv, f):
            print(f"  skip, name taken: {conv}")
            continue
        os.replace(done[f], conv)  # swaps out a hardlink name, never the original
        if link != conv and os.path.exists(link) and os.path.samefile(link, f):
            os.unlink(link)  # extra name for the original; original keeps its own
    for d in os.listdir(days):
        if d.startswith(".convert-"):
            try:
                os.rmdir(os.path.join(days, d))
            except OSError:
                print(f"  left behind: Days/{d}")
    with open(ledger, "w") as fh:
        fh.write("\n".join(sorted(seen | {os.path.relpath(f, trip) for f in target})) + "\n")
    print(f"\nconverted {len(done)} videos" + (f", FAILED {len(failed)}:" if failed else ""))
    for f in failed:
        print(f"  {f} (hardlinked unconverted)")


def self_test():
    s, e = date(2026, 6, 22), date(2026, 7, 19)
    known = [(10, date(2026, 6, 22)), (12, date(2026, 6, 22)), (20, date(2026, 6, 23))]
    assert infer(11, known, s, e) == "Day 01 - 2026-06-22"
    assert infer(15, known, s, e) == "_Check date/Day 01 - 2026-06-22 or Day 02"
    assert infer(5, known, s, e) == "_Check date/near Day 01 - 2026-06-22"
    assert folder(date(2026, 8, 26), s, e) == "_Extras"
    assert name_date("PXL_20260623_202632348.jpg") == date(2026, 6, 23)
    assert name_date("x_20263234_20260701.jpg") == date(2026, 7, 1)
    print("ok")


if __name__ == "__main__":
    self_test() if sys.argv[1:] == ["--self-test"] else main()
