#!/usr/bin/env python3
"""Copies the fTube Apple TV app's profiles and libraries to an ftube-sync server.

Until the tvOS app syncs by itself, this carries what's on the Apple TV over to the Android
TVs. Get the app's preferences from the Apple TV (Xcode → Devices → fTube → Download
Container…, then AppData/Library/Preferences/com.futube.app.plist) and run:

    python3 -I sync-server/import-tvos.py com.futube.app.plist http://192.168.1.118:3100

The token is read from $FTUBE_SYNC_TOKEN or from provisionSyncToken in ~/.ftube/provision.env.
Only profiles, history, resume points, saved videos, follows, blocks, searches, approved
channels and screen-time limits are sent; server addresses and API keys in the plist are not.

Everything except history goes up dated just after the dawn of time: it fills in what the
server lacks, beats a TV's own first upload, and never overrides a change made on a TV. History
entries are dated by when they were watched, so re-running the import later brings newer
Apple TV watches across. --dry-run prints a summary instead of sending.
"""
import argparse
import json
import os
import plistlib
import sys
import urllib.request

IMPORTED = 2          # beats an Android TV's first upload (1), loses to any real change
RELATED_CARRIED = 8   # as the Android app carries
VIDEO_FIELDS = {"id", "title", "author", "authorId", "lengthSeconds", "viewCount", "publishedText",
                "thumbnailUrl", "isLive", "authorThumbnailUrl", "related", "torrent"}
RENAMES = {"authorID": "authorId", "thumbnailURL": "thumbnailUrl",
           "authorThumbnailURL": "authorThumbnailUrl", "subtitleFileID": "subtitleFileId"}


def renamed(obj):
    if isinstance(obj, dict):
        return {RENAMES.get(k, k): renamed(v) for k, v in obj.items()}
    if isinstance(obj, list):
        return [renamed(v) for v in obj]
    return obj


def video(raw, related=True):
    v = {k: val for k, val in renamed(raw).items() if k in VIDEO_FIELDS and val is not None}
    if related and v.get("related"):
        v["related"] = [video(r, related=False) for r in v["related"][:RELATED_CARRIED]]
    else:
        v.pop("related", None)
    return v


def channel(raw):
    c = renamed(raw)
    return {k: c[k] for k in ("id", "name", "thumbnailUrl", "subCountText") if c.get(k) is not None}


def json_value(plist, key, default):
    raw = plist.get(key)
    if raw is None:
        return default
    if isinstance(raw, (bytes, str)):
        return json.loads(raw)
    return raw


def records(plist):
    out = []

    def add(ns, key, value, at=IMPORTED):
        out.append({"ns": ns, "key": key, "value": value, "updatedAt": int(at)})

    profiles = json_value(plist, "ftube.profiles", [])
    pins = plist.get("ftube.profilePINs") or {}
    for p in profiles:
        value = {"id": p["id"], "name": p["name"], "kind": p.get("kind", "adult").upper(),
                 "colorIndex": p.get("colorIndex", 0), "symbol": p.get("symbol", "person.fill")}
        if pins.get(p["id"]):
            value["pin"] = pins[p["id"]]
        add("profile", p["id"], value)

    for c in json_value(plist, "ftube.approvedChannels", []):
        add("approved", c["id"], {"channel": channel(c)})
    if "ftube.childSearchEnabled" in plist:
        add("family", "childSearchEnabled", {"value": bool(plist["ftube.childSearchEnabled"])})

    for p in profiles:
        pid = p["id"]
        dates = {k: v * 1000 for k, v in (plist.get(f"ftube.watchedDates.{pid}") or {}).items()}
        last = None
        for raw in json_value(plist, f"ftube.history.{pid}", []):
            at = dates.get(raw["id"], last)
            last = at
            if at is None:   # undated and nothing above it
                continue
            add("history", f"{pid}/{raw['id']}", {"video": video(raw), "watchedAt": int(at)}, at=at)
        for item, seconds in (plist.get(f"ftube.resume.{pid}") or {}).items():
            add("resume", f"{pid}/{item}", {"seconds": float(seconds)})
        # Oldest first: each lands at the front of the list on the TVs.
        for raw in reversed(json_value(plist, f"ftube.saved.{pid}", [])):
            add("saved", f"{pid}/{raw['id']}", {"video": video(raw, related=False)})
        for c in reversed(json_value(plist, f"ftube.followed.{pid}", [])):
            add("followed", f"{pid}/{c['id']}", {"channel": channel(c)})
        for c in json_value(plist, f"ftube.blockedChannels.{pid}", []):
            add("blockedChannel", f"{pid}/{c['id']}", {"channel": channel(c)})
        for vid in plist.get(f"ftube.blockedVideos.{pid}") or []:
            add("blockedVideo", f"{pid}/{vid}", {"on": True})
        for ns, key in (("searches", "searchHistory"), ("torrentSearches", "torrentSearchHistory")):
            terms = plist.get(f"ftube.{key}.{pid}") or []
            if terms:
                add(ns, pid, {"terms": list(terms)})
        limit = plist.get(f"ftube.screentime.limit.{pid}") or 0
        if limit:
            add("screenLimit", pid, {"minutes": int(limit)})
    return out, profiles


def token_from_env_file():
    path = os.path.expanduser("~/.ftube/provision.env")
    try:
        with open(path) as f:
            for line in f:
                if line.startswith("provisionSyncToken="):
                    return line.split("=", 1)[1].strip()
    except OSError:
        pass
    return ""


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("plist")
    ap.add_argument("server", help="e.g. http://192.168.1.118:3100")
    ap.add_argument("--dry-run", action="store_true")
    args = ap.parse_args()

    with open(args.plist, "rb") as f:
        plist = plistlib.load(f)
    recs, profiles = records(plist)
    counts = {}
    for r in recs:
        counts[r["ns"]] = counts.get(r["ns"], 0) + 1
    print("Profiles: " + ", ".join(f"{p['name']} ({p.get('kind', 'adult')})" for p in profiles))
    print("Records: " + ", ".join(f"{n} {ns}" for ns, n in sorted(counts.items())))
    if args.dry_run:
        return

    server = args.server.rstrip("/")
    if "://" not in server:
        server = "http://" + server
    token = os.environ.get("FTUBE_SYNC_TOKEN") or token_from_env_file()
    accepted = 0
    for i in range(0, len(recs), 500):
        body = json.dumps({"device": "appletv", "since": 2**62, "changes": recs[i:i + 500]}).encode()
        req = urllib.request.Request(f"{server}/v1/sync", data=body, method="POST",
                                     headers={"Content-Type": "application/json"})
        if token:
            req.add_header("Authorization", f"Bearer {token}")
        with urllib.request.urlopen(req, timeout=30) as resp:
            accepted += json.load(resp)["accepted"]
    print(f"Sent {len(recs)}; the server took {accepted} (the rest it already had, or had newer).")


if __name__ == "__main__":
    try:
        main()
    except urllib.error.HTTPError as e:
        sys.exit(f"Server said {e.code}: {e.read().decode(errors='replace')[:200]}")
