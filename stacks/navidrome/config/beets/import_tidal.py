"""Import staged Tidal FLACs, preserving distinct releases and owned tracks."""

import argparse
import json
import os
import re
import shutil
import subprocess
import tempfile
import unicodedata
from collections import defaultdict
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

from beets.library import Item, Library
from mutagen.flac import FLAC
import yaml


# Soulbeet keeps each music folder's beets database beside its own database.
DATABASE = "/data/beets-libraries/music/.beets_library.db"


def library():
    # Opening a missing database would create an empty one and import everything again.
    if not Path(DATABASE).is_file():
        raise RuntimeError(f"beets database not found: {DATABASE}")
    # Paths in this beets database are relative to the managed music directory.
    return Library(DATABASE, directory="/music")


def norm(value):
    return unicodedata.normalize("NFKC", str(value or "")).strip().casefold()


def key(item):
    return tuple(norm(item.get(field)) for field in ("artist", "title", "album"))


def present(item):
    return Path(os.fsdecode(item.path)).is_file()


def read(path):
    return Item.from_path(os.fsencode(path))


def run(paths, *, singletons=False, match=False, quiet=False):
    with tempfile.TemporaryDirectory(prefix="tidal-config-") as temporary:
        config = yaml.safe_load(Path("/config/config.yaml").read_text())
        # Tidarr already embeds available Tidal lyrics. Keep those rather than
        # repeating third-party lyric requests for every item in a bulk batch.
        config.setdefault("lyrics", {})["auto"] = False
        # Artist-name collisions at Last.fm can tag Korean R&B as unrelated
        # metal/rock artists. Preserve source genres instead of those guesses.
        config.setdefault("lastgenre", {})["auto"] = False
        if singletons:
            # ISRC filtering above already removed owned recordings. beets'
            # artist/title check would discard distinct recordings with the
            # same title, even when their ISRCs differ.
            config["import"]["duplicate_action"] = "keep"
        config_path = str(Path(temporary) / "config.yaml")
        Path(config_path).write_text(yaml.safe_dump(config, sort_keys=False))
        command = ["beet", "-c", config_path, "-l", DATABASE,
                   "-d", "/music", "import", "-c"]
        if quiet or singletons:
            command.append("-q")
        if not match or singletons:
            command.append("-A")
        if singletons:
            command.append("-s")
        subprocess.run(command + [str(p) for p in paths], check=True)


def tracks(files):
    # beets' singleton duplicate check excludes album tracks. Check both here.
    existing = defaultdict(list)
    owned_isrc = set()
    for item in library().items():
        if item.format == "FLAC" and present(item):
            existing[key(item)].append((norm(item.isrc), item.length))
            if item.isrc:
                owned_isrc.add(norm(item.isrc))
    selected = []
    for path in files:
        item = read(path)
        isrc = norm(item.isrc)
        duplicate = bool(isrc and isrc in owned_isrc)
        if not duplicate:
            duplicate = any(
                (not isrc or not other_isrc) and abs(duration - item.length) < 3
                for other_isrc, duration in existing[key(item)]
            )
        if duplicate:
            print(f"Already owned: {item.artist} - {item.title}; skipping.", flush=True)
            continue
        selected.append(path)
        existing[key(item)].append((isrc, item.length))
        if isrc:
            owned_isrc.add(isrc)
    for offset in range(0, len(selected), 100):
        run(selected[offset:offset + 100], singletons=True)
    if not selected:
        print("No new individual tracks to import.", flush=True)


def clean_staging(files, unimported):
    """Delete staged files whose recording is safely in the library."""
    owned = {norm(i.isrc) for i in library().items() if i.isrc and present(i)}
    removed = kept = 0
    for path in files:
        isrc = norm(read(path).isrc)
        if isrc and isrc in owned and not any(path.is_relative_to(d) for d in unimported):
            path.unlink()
            removed += 1
            parent = path.parent
            while parent not in (Path("/tidal/albums"), Path("/tidal/tracks"), Path("/tidal")):
                if any(parent.iterdir()):
                    break
                parent.rmdir()
                parent = parent.parent
        else:
            kept += 1
    print(f"Removed {removed} staged files; kept {kept} not found in the library.", flush=True)


def signature(items):
    items = list(items)
    if not items or not all(i.isrc for i in items):
        return None
    return sorted((i.disc, i.track, norm(i.isrc)) for i in items)


def remember(album, source_id):
    if source_id:
        album["tidal_album_id"] = source_id
        album.store()


def albums(files, *, match=False, quiet=False):
    map_path = Path("/tidal/.releases.json")
    release_map = json.loads(map_path.read_text()) if map_path.exists() else {}
    unimported = set()
    groups = defaultdict(list)
    for path in files:
        release_dir = next((p for p in path.parents
                            if re.search(r" \[\d+\]$", p.name)), path.parent)
        groups[release_dir].append(path)
    # Canonical releases precede any redundant, differently packaged singles.
    def order(entry):
        found = re.search(r" \[(\d+)\]$", entry[0].name)
        meta = release_map.get(found.group(1), {}) if found else {}
        return bool(meta.get("duplicate_of")), str(entry[0])

    for folder, paths in sorted(groups.items(), key=order):
        found = re.search(r" \[(\d+)\]$", folder.name)
        source_id = found.group(1) if found else ""
        meta = release_map.get(source_id, {})
        if meta.get("exclude"):
            print(f"Excluded release {source_id}: {meta.get('title', folder.name)}", flush=True)
            continue
        incoming = [read(p) for p in paths]
        first = incoming[0]
        current = list(library().albums())
        if source_id and any(str(a.get("tidal_album_id") or "") == source_id
                             and all(present(i) for i in a.items()) for a in current):
            print(f"Already imported Tidal release {source_id}: {first.album}", flush=True)
            continue
        parent = meta.get("duplicate_of")
        if parent and any(str(a.get("tidal_album_id") or "") == parent for a in current):
            owned = {norm(i.isrc) for a in current for i in a.items() if present(i) and i.isrc}
            if all(i.isrc and norm(i.isrc) in owned for i in incoming):
                print(f"Release {source_id}: all recordings already owned; skipping.", flush=True)
                continue
        same = [a for a in current if norm(a.albumartist) == norm(first.albumartist or first.artist)
                and norm(a.album) == norm(first.album)]
        duplicate = next((a for a in same if signature(incoming) is not None
                          and signature(a.items()) == signature(incoming)
                          and all(present(i) for i in a.items())), None)
        if duplicate:
            remember(duplicate, source_id)
            print(f"Already owned release: {first.album}; skipping.", flush=True)
            continue
        display = meta.get("display_title", first.album)
        collision = [a for a in current if norm(a.albumartist) == norm(first.albumartist or first.artist)
                     and norm(a.album) == norm(display)]
        if collision:
            display += f" [Tidal {source_id or folder.name}]"
        print(f"Importing album: {display} ({len(paths)} tracks)", flush=True)
        # Preserve the staged downloads and their original tags. Rename only
        # an import copy when Tidal gives distinct releases identical titles.
        with tempfile.TemporaryDirectory(prefix="tidal-import-") as temporary:
            source = folder
            if display != first.album:
                source = Path(temporary) / "album"
                shutil.copytree(folder, source)
                for copied in source.rglob("*"):
                    if copied.suffix.lower() == ".flac":
                        tags = FLAC(copied)
                        tags["album"] = [display]
                        tags.save()
            run([source], match=match, quiet=quiet)
        imported = [a for a in library().albums()
                    if norm(a.albumartist) == norm(first.albumartist or first.artist)
                    and norm(a.album) == norm(display)]
        if not imported:
            if match:
                print(f"No album imported for {display}; review the metadata match.", flush=True)
                unimported.add(folder)
                continue
            raise RuntimeError(f"beets did not import {display}")
        remember(imported[-1], source_id)
    return unimported


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("mode", choices=["albums", "tracks", "all"], default="all", nargs="?")
    parser.add_argument("--quiet", action="store_true")
    parser.add_argument("--match", action="store_true")
    parser.add_argument("--keep", action="store_true", help="keep staged downloads after importing")
    args = parser.parse_args()
    staged = []
    unimported = set()
    before_ids = {item.id for item in library().items()}
    for batch in ("albums", "tracks"):
        if args.mode not in (batch, "all"):
            continue
        root = Path("/tidal") / batch
        files = sorted(p for p in root.rglob("*") if p.is_file())
        other = {".mp3", ".m4a", ".aac", ".ogg", ".opus", ".wav", ".aiff", ".alac"}
        rejected = [p for p in files if p.suffix.lower() in other]
        if rejected:
            raise RuntimeError(f"Expected FLAC-only staging; move other audio out first: {rejected[0]}")
        files = [p for p in files if p.suffix.lower() == ".flac"]
        if not files:
            print(f"No FLAC files in {root}; skipping.", flush=True)
        elif batch == "tracks":
            tracks(files)
        else:
            unimported = albums(files, match=args.match, quiet=args.quiet)
        staged += files
    # Directory timestamp restoration can leave NFS readdir caches unaware
    # of new files even though direct opens succeed. Refresh new directories
    # and their ancestors so Navidrome can enumerate the imported files.
    directories = set()
    new_files = []
    for item in library().items():
        if item.id in before_ids or not present(item):
            continue
        new_files.append(Path(os.fsdecode(item.path)))
        parent = Path(os.fsdecode(item.path)).parent
        while parent.is_relative_to("/music"):
            directories.add(parent)
            if parent == Path("/music"):
                break
            parent = parent.parent
    for directory in directories:
        os.utime(directory, None)
    if directories:
        print(f"Refreshed {len(directories)} library directories for NFS visibility.", flush=True)
    if new_files:
        ffmpeg = shutil.which("ffmpeg")
        if not ffmpeg:
            raise RuntimeError("ffmpeg is required to verify imported FLACs")

        def verify(path):
            result = subprocess.run(
                [ffmpeg, "-nostdin", "-v", "error", "-threads", "1", "-i", str(path),
                 "-map", "0:a:0", "-f", "null", "-"], capture_output=True, text=True)
            if result.returncode or result.stderr.strip():
                return f"{path}: {result.stderr.strip()[:400]}"
            return None

        with ThreadPoolExecutor(max_workers=3) as workers:
            errors = [error for error in workers.map(verify, new_files) if error]
        if errors:
            raise RuntimeError("Imported audio failed decoding; staged originals were retained:\n" +
                               "\n".join(errors))
        print(f"Verified decoding of {len(new_files)} newly imported FLAC files.", flush=True)
    # Reached only when every import and decode check above succeeded.
    if staged and not args.keep:
        clean_staging(staged, unimported)


if __name__ == "__main__":
    main()
