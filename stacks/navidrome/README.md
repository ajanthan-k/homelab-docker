# Homelab music

This directory runs Navidrome, Soulbeet **full**, slskd, and Tidarr together. Music
Assistant runs separately in `/docker/music-assistant` and is connected to this
Navidrome library and Home Assistant; see its [deployment notes](../music-assistant/README.md).

## Services and sign-in

- Navidrome: <https://navidrome.internal.ajanthank.com>
- Aurral (trial): <https://aurral.internal.ajanthank.com>
- Soulbeet: <https://soulbeet.internal.ajanthank.com>
- slskd: <https://slskd.internal.ajanthank.com>
- Tidarr: <https://tidarr.internal.ajanthank.com>

Soulbeet also accepts Pocket ID. Its separate `admin` account is in 1Password
(Homelab vault, "soulbeet admin").

Aurral has its own account in 1Password (Homelab vault, "aurral").

Navidrome and Soulbeet use the same account. The initial username and generated
password are in 1Password (Homelab vault, "navidrome").
Change the password in Navidrome if desired, then log back into Soulbeet with
the new password. Update your private password record too.

slskd's **web** login is separate: `SLSKD_WEB_USERNAME` and
`SLSKD_WEB_PASSWORD` in the `navidrome` item in the Docker vault. Its Soulseek network login is another account,
configured in `data/slskd/slskd.yml` or slskd's web configuration editor.
Credentials and tokens belong in these private files or the apps' settings.

Tidarr uses a password-only web login, initially the same password as
Navidrome/Soulbeet. Its password and persistent JWT secret are in the `navidrome` item in the Docker vault as
`TIDARR_ADMIN_PASSWORD` and `TIDARR_JWT_SECRET`. Connect Tidal through Tidarr's
device authentication dialog; enter subscription credentials only on Tidal's
login page. Private Tidal authentication state lives under `data/tidarr/.tiddl`.

Direct LAN access: `http://192.168.50.50:4533` (Navidrome only; Music Assistant uses it).
Soulbeet, slskd and Tidarr are only reachable through Caddy.
Caddy routes are in `/docker/stacks/caddy/config/Caddyfile`, using `caddy_proxy`.

## How it fits together

1. Search and request music in Soulbeet.
2. Soulbeet asks slskd to download it from Soulseek.
3. Soulbeet's built-in beets tags and organizes completed downloads.
4. Navidrome indexes the finished library and streams it to web/mobile clients.
5. Music Assistant reads Navidrome via Open Subsonic and controls WiiM, Sonos
   and Google TV playback. Home Assistant's Music Assistant integration controls
   that separate Music Assistant server.

There is no separate beets server to install. Soulbeet runs beets as needed.
Tidarr is an additional download frontend for Tidal. Its output is staged
separately, then imported with the same full beets installation/database.
ListenBrainz supplies listening history and discovery; it does not host audio.
Importing Spotify history into ListenBrainz does not download the music.

## Storage

| Purpose | Host path | Container path |
| --- | --- | --- |
| Finished music | `/mnt/data/media/music` | `/music` in Soulbeet and Navidrome |
| Completed downloads | `/mnt/data/soulseek/downloads` | `/downloads` in Soulbeet and slskd |
| Incomplete downloads | `/mnt/data/soulseek/incomplete` | `/incomplete` in slskd |
| Navidrome database/cache | `/docker/stacks/navidrome/data` | `/data` in Navidrome |
| Soulbeet database/secrets | `/docker/stacks/navidrome/soulbeet-data` | `/data` in Soulbeet |
| slskd configuration/state | `/docker/stacks/navidrome/slskd-data` | `/app` in slskd |
| beets configuration | `/docker/stacks/navidrome/beets/config.yaml` | `/config/config.yaml` |
| Tidal completed batches | `/mnt/data/tidal/downloads` | `/music` in Tidarr; `/tidal` in Soulbeet |
| Tidal work in progress | `/mnt/data/tidal/processing` | `/shared/.processing` in Tidarr |
| Tidarr config/auth/history | `/docker/stacks/navidrome/data/tidarr` | `/shared` in Tidarr |

The old `/mnt/storage/Music` collection is untouched and is not mounted in this
stack. Navidrome's finished-music mount is read-only. All services run
as UID/GID 1000:1000.

`/mnt/data` is an NFS mount. Navidrome polls every five minutes because NFS
filesystem events are unreliable. You can also trigger a scan from Navidrome.
Service databases live on the local SSD. Soulbeet keeps a beets database for each
library folder under `/data/beets-libraries`; the one for `/music` is
`/data/beets-libraries/music/.beets_library.db`. Avoid concurrent manual beets
writes, and include these files in backups.

## Aurral trial

Aurral searches, previews and downloads music through Tidarr first, then slskd.
Soulbeet stays in place until the trial is over.

- Downloads go to `/mnt/data/media/music/Aurral`, inside the main music folder, so
  Navidrome picks them up on its next scan. Nothing moves them afterwards.
- Aurral names and tags these files. beets doesn't know about them, so don't move
  or rename them with beets.
- Aurral can play the rest of the library but only has read-only access to it.
- Version 3.4.1 only plays 30-second previews. Full-song previews from YouTube are
  in the nightly builds and should reach the next stable release. When they do,
  turn yt-dlp on in Aurral. Keep AAC off in the quality profile so that YouTube
  audio is never kept as a download.
- Korean songs can fail through Tidarr when Tidal only lists the English title.
  Aurral then tries slskd.
- Aurral has its own Administrator key, `aurral`, in `data/slskd/slskd.yml`. With a
  lesser role it can't read the downloads path, so it never collects the files.
- Tidarr downloads whole albums. For a single song, Aurral keeps the song and
  deletes the rest. Albums wait in `/mnt/data/tidal/aurral` until collected.
- Aurral's developers have frozen the built-in Tidarr connector:
  <https://github.com/lklynet/aurral/issues/2970>.

To end the trial, remove the `aurral` service, its Caddy route and its Homepage
entry, the `/shared/nzb_downloads` mount from Tidarr and the `aurral` key from slskd. Import anything worth
keeping from the `Aurral` folder with beets, then delete
`/docker/stacks/navidrome/data/aurral`.

## Soulseek connection

Your Soulseek account is configured and logged in. Soulbeet's downloader health
check passes, and a live search through Soulbeet returned downloadable peer
sources. To change or reconnect the account:

1. Log into slskd using its web login from the `navidrome` item in the Docker vault.
2. In the configuration editor, set `soulseek.username` and `soulseek.password`
   to your Soulseek account. These can also be edited directly in
   `data/slskd/slskd.yml`. When editing YAML, quote passwords as YAML strings.
3. Save, then connect from slskd. If needed, run
   `docker restart slskd`.
4. Confirm slskd reports **connected and logged in**. Soulbeet's downloader
   indicator should then become available.

Soulbeet already has `http://slskd:5030` and the generated API key saved in
**Settings > Config**. It has `/music` registered as the default download folder
and `http://navidrome:4533` configured for authentication and playlists.
The API key has the `ReadWrite` role; the admin web login handles configuration.

TCP port **50300** is published for Soulseek peer connections. You forwarded
TCP 50300 to `192.168.50.50:50300`; the external Soulseek port test confirmed
the port open on 2026-10-25.
No local folders are configured as Soulseek shares;
only add folders you intend to share.

## Importing, metadata, and artwork

The full image's own config was copied before customization, so its plugin list
and `/opt/beets-plugins` path are retained. Enabled plugins include MusicBrainz,
AcoustID fingerprints, cover fetching/embedding, lyrics, genres, and ReplayGain.
The ffmpeg ReplayGain backend writes loudness tags; audio is not transcoded.
Cover art and lyrics availability depends on the source and metadata match.

Album imports are enabled with `BEETS_ALBUM_MODE=true` for album artist/release
metadata and the album-art import pipeline. Complete albums work best. For a
mostly single-track workflow, set it to `false` and recreate Soulbeet; singleton
imports have different album metadata/artwork behavior.

Finished albums use `Album Artist/Album/Track Title`; singletons use
`Singles/Artist/Title`. Uncertain matches are skipped for review, with downloaded
files retained. Use Soulbeet's **Show matches**, **Retry import**, or **Import
as-is** controls when necessary. Duplicate imports keep the existing library
track (`duplicate_action: skip`).

For existing files, stage a **copy** under the downloads directory and import it
interactively with the same config/database:

```sh
docker exec soulbeet beet -c /config/config.yaml \
  -l /data/beets-libraries/music/.beets_library.db -d /music import /downloads/manual-import
```

The import moves staged files and writes tags. Work on copies if preserving
originals. Files copied straight into `/music` stream from Navidrome but will
not be registered in beets until imported.

### Albums downloaded directly in slskd

slskd writes to `/downloads`; it does not register those downloads in Soulbeet's
job list. Navidrome only reads `/music`. Import a completed album using the same
beets configuration and library database, even if Soulbeet's search UI failed:

```sh
cd /docker/stacks/navidrome
docker exec soulbeet beet -c /config/config.yaml \
  -l /data/beets-libraries/music/.beets_library.db -d /music \
  import -c "/downloads/ALBUM_FOLDER"
```

Replace `ALBUM_FOLDER` with the completed album directory. This command copies
files into the managed library, preserving the original slskd download. Review
the proposed match and select the correct edition; do not run simultaneous
Soulbeet and manual imports. Navidrome picks up the result on its next scan, or
trigger a scan in its UI. The Soulbeet download history will not gain a past job
for this manual import; playback/library views use Navidrome's indexed music.

On 2026-10-25, the directly downloaded LE SSERAFIM `‘PUREFLOW’, Pt. 1` was
imported with the standard 11-track MusicBrainz release
`c7df959e-44a8-4830-9586-644e7a6f080d`. All tracks remained MP3 320 kbps and
received embedded artwork and ReplayGain tags. Full decoding passed for all
11 original files. Navidrome indexed the album with all 11 tracks and cover art.
Original downloads were retained.

## Choosing download quality

In Soulbeet, use the album row's magnifying glass (**Search sources**) to open
**Download Options**. Expand a source to inspect every track's quality badge,
track list, and sizes before selecting it. The download arrow uses automatic
selection. The current **Quality: auto** text is a placeholder, not an editable
lossless-only preference.

FLAC 16-bit/44.1 kHz is a good archival default. Authentic 24-bit FLAC is also
fine, but a larger bit depth or sample rate does not guarantee a better master.
MP3 320 kbps is a high-quality lossy option with smaller files. Prefer a complete
matching edition, consistent track properties, and sensible durations. A
**Best match** score ranks metadata/completeness/format and availability; it
is not an audio integrity or lossless-authenticity check.

For LE SSERAFIM's `‘PUREFLOW’ pt.1`, MusicBrainz lists an 11-track standard
edition. Soulbeet currently selects the 24-track Amazon Music Track by Track
edition instead, so check the expanded track list before requesting it.
A direct slskd search for `pureflow` returned complete 11-track FLAC 24/44.1
and MP3 320 sources; the longer `LE SSERAFIM PUREFLOW` query returned no results.
This was a search only; no album download was started.

After downloading, codec/bit-depth/sample-rate inspection and a full decode
check can establish the file's format and detect corruption. They cannot prove
that a FLAC was never made from lossy audio; spectrograms provide clues but
are not definitive provenance checks. beets metadata/artwork processing does
not improve or certify audio quality.

## Tidarr: FLAC downloads and bulk import

Open <https://tidarr.internal.ajanthank.com>, connect your Tidal subscription,
then search or paste a Tidal track/album/playlist URL. For a mixed batch, build
a Tidal playlist and request it. Downloading complete albums for every playlist
track is disabled (`PLAYLIST_ALBUMS=false`). No watch lists are enabled by this
setup; downloads are requested manually.

The private `data/tidarr/.tiddl/config.toml` selects `track_quality="high"`:
CD-quality stereo FLAC (16-bit/44.1 kHz). Quality is locked in the UI so a
batch cannot accidentally select lossy audio. For higher-resolution FLAC,
change it to `"max"` and restart Tidarr with the queue idle. Metadata, embedded
covers, and lyrics are enabled; Dolby Atmos/video downloads are disabled.
Tidarr has two worker threads and persistent download history.

Output templates separate complete albums (`/tidal/albums`) from tracks and
playlists (`/tidal/tracks`) as seen inside Soulbeet. Files remain tagged with
their original album information. Staging paths include the Tidal release ID
and disc/track number so identically named releases cannot overwrite one
another. M3U generation is disabled because beets
renames/reorganizes imported files and would invalidate staged playlist paths.

After the queue finishes, run:

```sh
cd /docker/stacks/navidrome
./import-tidal albums          # Import complete albums with Tidal metadata
./import-tidal tracks          # Preserve Tidal tags; import individual tracks
# Or import both without prompting:
./import-tidal all --quiet
# Optional MusicBrainz rematching for albums; review the proposed edition:
./import-tidal albums --match
```

The helper runs `config/beets/import_tidal.py`, accepts FLAC only, and uses
Soulbeet's beets database for `/music`. It copies staged files into
`/mnt/data/media/music`, checks that the new files decode, then deletes staged
files whose recording (ISRC) is in the library. Pass `--keep` to leave them.
Duplicate imports skip existing library tracks. Imports preserve Tidal metadata (`-A`) by default;
Tidal already supplies release information, and unnecessary MusicBrainz
rematching can choose another edition or skip a valid album. `--match` opts
complete albums into MusicBrainz matching. Mixed tracks always use `-s -A`
so a partial album/playlist is not matched as a complete release.
The tracks importer checks ISRC recording IDs against existing FLAC album
tracks and singletons. When an ISRC is missing it compares artist, title,
album and duration (within three seconds). Distinct ISRCs are preserved even
when titles match. Beets' own singleton duplicate check only compares against
other singletons and does not distinguish recording IDs, so the helper does
that filtering before allowing selected new tracks into beets.

Albums are associated with their Tidal release IDs in flexible beets fields.
Different releases with identical names get distinct import names, optionally
using `/tidal/.releases.json` to supply readable edition names. Identical
recording/track lists are skipped. Source download tags remain unchanged.
The helper retains Tidal's embedded lyrics and source genres. It suppresses
redundant third-party lyrics requests and Last.fm genre guesses during Tidal
imports: artist-name collisions otherwise produced unrelated metal/rock genres
on Korean R&B tracks. The remaining full plugin configuration handles artwork
and ReplayGain. Soulbeet's own plugin settings are unchanged.
Different releases or versions may still need manual duplicate review.

New library directories and their ancestors have their timestamps refreshed
after import. This invalidates stale NFS directory listings that otherwise
hid some newly imported files from Navidrome despite direct reads succeeding.
The helper then fully decodes newly imported audio with ffmpeg. A decode
failure stops the command and identifies the file; staging originals remain
available for repair. Repeated imports skip already owned recordings.
Do not run a Soulbeet download/import at the same time as this helper. The
helper locks against another copy of itself, but not Soulbeet's own importer.

Tidarr's separate beets and ReplayGain processing are disabled, so one importer
owns the managed library. Tidarr does not mount the finished library. Its
Navidrome auto-scan integration is intentionally unset: a finished Tidarr job
only means staging is ready; Navidrome picks up files after beets imports them.
Navidrome scans every five minutes, or use its UI to scan immediately.

Tidarr's path-based existing file detection can't see music after staging is
cleaned, so requesting it again downloads it again. The import then skips the
tracks you own and removes the new copies.

## Navidrome streaming quality

The Opus transcoding profile defaults to 192 kbps; the existing Navidrome web
player uses Opus with a 192 kbps maximum. The default downsampling format is
Opus for clients requesting a bitrate limit without specifying a format.
Full HTTPS streams from a real FLAC were verified at both 192 and 256 kbps,
and ffprobe identified stereo Opus at 48 kHz. Opus uses variable bitrate, so
measured average bitrate need not exactly equal the requested target.

Playback app settings and Navidrome's **Players** page determine each client's
format/bitrate. Configure new mobile clients for Opus 192/256 where supported;
for hifi playback choose Original/no bitrate limit. A profile's default does
not automatically force every new client to transcode. Transcoding produces a
stream/cache entry and preserves the library's FLAC master.

During the switch to FLAC, the PUREFLOW MP3 album and its slskd download copies
were removed. DEAN's `instagram` was already FLAC and was retained. A consistent
backup of the previous beets database is stored privately in
`data/soulbeet/beets-before-flac-migration-20261025.db`.

The replacement PUREFLOW album was downloaded from Tidal as 11 FLAC 16/44.1
tracks and imported with embedded artwork and ReplayGain. Its FLAC audio-frame
checksums match the staging originals after tagging. DEAN's Tidal track was
downloaded to test the individual-track route; the final importer correctly
skips it because the retained FLAC is already in the library. Repeated batch
imports were checked: the library stays at two releases and 12 unique tracks.
All 12 managed files passed full decoding, and a completed Navidrome full scan
reports exactly those two releases with FLAC audio for every track.

## ListenBrainz and discovery

Your ListenBrainz token has been validated against your account in Soulbeet,
and Navidrome's ListenBrainz scrobbler is connected to the same account for new
plays. The account had one listen when checked. Discovery and automatic
deletion are currently disabled; import your Spotify history before generating
personalized discovery batches.

1. Import Spotify history into your existing ListenBrainz account when ready.
2. Navidrome's ListenBrainz scrobbler is already connected in your user settings
   to collect new plays. This is separate from Soulbeet's discovery credentials.
3. Soulbeet **Settings > Library** already has your ListenBrainz username/token.
4. Enable discovery for the Music folder. Start with one profile and a small
   batch, then choose **Generate**.

The Soulbeet player already has **Report Real Path** enabled in Navidrome,
which discovery needs for path/rating sync. Discovery tracks go under
`/music/Discovery/<profile>` and get Navidrome playlists. By default a rating
of 3+ stars promotes a discovery track; unrated discovery tracks can expire.
Keep the separate auto-delete option off unless you want 1-star tracks removed
from disk. Discovery requires actual audio downloads through connected slskd.

## Operations and backups

```sh
docker ps --filter label=com.docker.compose.project=navidrome
docker logs --tail 100 navidrome
```

Images are pinned to digests: Navidrome 0.64.2, slskd 0.26.2, Tidarr 1.2.8, and Soulbeet's
`full` image published 2026-10-24. `full` is a moving tier tag, so an intentional
update needs a new digest in Compose. Keep the full-tier plugins when changing
the beets config; `BEETS_CONFIG` **replaces**, rather than merges, the image's
config. slskd must remain at least 0.26 for Soulbeet's batches API.

Back up `config/beets/`, `data/` (incl. `data/soulbeet/`),
`data/slskd/`, the Caddyfile, and the music tree. Include `data/tidarr/` (Tidal tokens/history/config) and `import-tidal`.
Stop this stack while taking a filesystem copy of SQLite databases (or
use SQLite-aware backups), then start it again. Preserve `SOULBEET_SECRET_KEY`:
it encrypts stored provider credentials. Never commit private state or secrets.

## Validation performed

Compose validation, all three container health checks, Caddy validation, HTTPS
access, shared Navidrome/Soulbeet sign-in, slskd API authentication, and a live
MusicBrainz lookup passed. A generated test FLAC passed beets import, path
organization, cover embedding, ReplayGain tagging, Navidrome indexing, HTTPS
Open Subsonic streaming, and the cover-art API. The test audio and its isolated
database were removed. The first real album has since been imported as
documented above.

Soulbeet reports Navidrome connected, the downloader online, and beets ready.
Soulseek login and peer searching passed: a broad artist search returned 250
responses, and a search through Soulbeet returned 26 downloadable source groups.
No music downloads were queued during these checks. The ListenBrainz token and
Navidrome scrobbling link were validated. ListenBrainz discovery generation,
actual scrobble submission, and speaker playback have not been exercised.

### Tidal bulk download on 2026-10-25

The LE SSERAFIM catalog was requested without remix/package releases,
sped-up/slowed versions, or guest reworks. Original collaborations and
Japanese/English versions were retained. All 83 distinct requested recordings
are present in Navidrome. Per-release exclusions and readable edition names
are recorded in `/mnt/data/tidal/downloads/.releases.json`.

The existing Tidal `krnb` playlist was downloaded and recreated privately in
Navidrome as **krnb**, with all 147 positions in original order (146 unique
recordings). Eight old Tidal entries were unavailable; available reissues with
identical ISRCs recovered all eight. Verification found no requested recording
missing: 229 distinct requested recordings are present across the two batches.
The managed library has 240 FLAC files because recordings can appear on more
than one album/single release. All have embedded artwork and ReplayGain.

All 240 managed files were fully decoded. One imported `Choices` copy failed
decoding; its staging original was valid, and a verified replacement preserved
the Japanese-single metadata/artwork. ReplayGain was recomputed for that
release and its three tracks rechecked. No decode failures remain. A private
verification summary is in `data/soulbeet/tidal-bulk-verification-20261025.json`.
New imports now refresh directory timestamps for NFS visibility and verify
audio decoding automatically, as described above.

## Music Assistant

Music Assistant 2.10.9 is deployed in `/docker/music-assistant` with host
networking and persistent local SSD state. Open
<https://music-assistant.internal.ajanthank.com> using the existing music login.

Its Open Subsonic provider requests original FLAC from Navidrome at
`http://192.168.50.50:4533`. It uses the existing account so the private `krnb`
playlist is accessible. Music Assistant has synchronized all 240 tracks and
the playlist's 147 entries.

The WiiM Pro Plus and Sonos One use native player providers. Living Room TV is
also discovered through Google Cast; its Samsung soundbar receives the TV's
audio over eARC. An optional **Bedroom speakers** group combines the WiiM and
Sonos, with AirPlay available for cross-brand synchronization. Individual playback
on both bedroom speakers is confirmed. Grouped playback reported an offset;
AirPlay 2 clock synchronization was blocked by the initial non-root container
user. That setting was corrected. A subsequent -500 ms Sonos trial made it lead;
phone-recording analysis measured about 1710 ms of lead and AirPlay 2 logs showed
start-time re-anchoring. Both grouped AirPlay outputs now use AirPlay 1 (RAOP)
with zero corrections for a fresh baseline. A second recording measured Sonos
about 227 ms behind; WiiM's grouped AirPlay delay is now +227 ms and Sonos
remains at 0 ms. The user confirmed fresh grouped playback is aligned on
2026-10-31; see the Music Assistant notes and `~/scratch/music-sync-analysis/`.

Home Assistant's Music Assistant integration is installed and loaded. It
exposes separate MA playback entities without replacing the existing Sonos or
Cast controls. See [Music Assistant operations and device notes](../music-assistant/README.md)
for entity IDs, stream ports and backup instructions.

## Upstream documentation

- [Navidrome Docker installation](https://www.navidrome.org/docs/installation/docker/)
- [Soulbeet setup and discovery](https://github.com/terry90/soulbeet/tree/master)
- [Soulbeet full-tier plugins](https://github.com/terry90/soulbeet/blob/master/docs/beets-plugins.md)
- [slskd configuration](https://github.com/slskd/slskd/blob/master/docs/config.md)
- [Tidarr setup](https://github.com/cstaelen/tidarr)
- [Tidarr API](https://github.com/cstaelen/tidarr/wiki/Tidarr-API-Documentation)
- [Tiddl configuration](https://github.com/oskvr37/tiddl/blob/main/docs/config.example.toml)
- [Music Assistant installation](https://www.music-assistant.io/get-started/)
- [Music Assistant Open Subsonic](https://www.music-assistant.io/music-providers/subsonic/)
- [WiiM](https://www.music-assistant.io/player-support/wiim/) and [Sonos](https://www.music-assistant.io/player-support/sonos/)
- [Home Assistant integration](https://www.home-assistant.io/integrations/music_assistant)
