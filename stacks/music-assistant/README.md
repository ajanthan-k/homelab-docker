# Music Assistant

Music Assistant 2.10.9 runs separately from Home Assistant and Navidrome. It
reads the Navidrome library and sends audio to networked players. Home Assistant
controls Music Assistant through its built-in integration.

## Access

- Web UI: <https://music-assistant.internal.ajanthank.com>
- Local API/UI: <http://192.168.50.50:8095>
- Player audio streams: `http://192.168.50.50:8097` (LAN HTTP, independently of Caddy)

Username is `ajanthan`; the initial password matches the existing
Navidrome/Soulbeet login. The private initial record is
`credentials.local.json` (mode 600, ignored by Git). If changing a password,
update the private record as well. Tokens and provider passwords live in
Music Assistant's private `data/` directory; do not commit it.

The HTTPS frontend uses Caddy. Speaker streams and Home Assistant use the local
server address, so players do not need HTTPS support or access to the proxy.
The Music Assistant integration is already installed and loaded in Home
Assistant; this is not a Home Assistant OS app/add-on installation.

## Music source

The Open Subsonic provider connects to Navidrome with:

- Base URL: `http://192.168.50.50`
- Port: `4533`
- Path: empty
- Existing Navidrome user, so its private `krnb` playlist remains accessible
- Original/raw files requested; podcasts and radio synchronization disabled

Music Assistant does not mount or modify the music directory. Acquisition,
tagging and imports remain in the [Navidrome stack](../navidrome/README.md).
The finished library remains `/mnt/data/media/music`, with the old collection
separate. Navidrome's mobile Opus settings do not force Music Assistant to use
Opus: this provider requests the original FLAC. Music Assistant negotiates the
speaker output format and can resample or apply volume normalization.

The initial synchronization imported all 240 library tracks. The `krnb`
playlist contains all 147 entries in source order, including its repeat.

## Players

| Player | Device | Connection |
| --- | --- | --- |
| Bedroom HiFi | WiiM Pro Plus, `192.168.50.73` | Native WiiM; AirPlay available for mixed groups |
| Sonos One | Sonos One, `192.168.50.52` | Native Sonos S2; AirPlay also available |
| Living Room TV | TCL Google TV, `192.168.50.235` | Google Cast; soundbar audio follows the TV's eARC output |
| Bedroom speakers | Optional saved group | Bedroom HiFi + Sonos One |

The IPs above are discovery results, not manually pinned addresses. Normal
mDNS/UPnP discovery is enabled and follows address changes. Keep these devices
on the same LAN as the server. There was no need to change UniFi router settings.

The WiiM's connection to the desktop does not make the PC a prerequisite:
Music Assistant streams over the network to the WiiM, which can switch away
from the PC's input when playback starts.

The soundbar is not a separately discovered player in this installation. Select
Living Room TV and make sure the TV's sound output is set to HDMI eARC. The TV
may need to be on, and playback may wake it. The TV is not included in the
bedroom group.

Select **Bedroom speakers** to play to the WiiM and Sonos together. Creating
the group does not start playback or permanently combine the physical devices.
MA advertises these players as compatible for synchronized grouping; it can
switch protocols to bridge WiiM and Sonos through AirPlay. Their AirPlay
streaming modes are currently set to **AirPlay 1 (RAOP)** with a measured
**+227 ms WiiM delay** and **0 ms Sonos delay**, following the recording analysis below. Independent native
playback remains available. Audible playback and alignment must be checked at
the speakers; configuration/discovery alone does not prove acoustic sync.

## Home Assistant

The integration uses `http://192.168.50.50:8095` with a persistent Music
Assistant authentication token. Newly created controls have clear IDs:

- `media_player.bedroom_hifi_music_assistant`
- `media_player.sonos_one_music_assistant`
- `media_player.living_room_tv_music_assistant`
- `media_player.bedroom_speakers`

Use these for Navidrome library playback, queue control and transfers through
Music Assistant. Existing native Sonos/Cast entities are retained for existing
automations and device-specific functions. The MA Home Assistant player
provider was not added, avoiding an unnecessary loop through HA's native players.

### Front door chime on Sonos

Home Assistant automation **Front door - Quiet Sonos chime**
(`front_door_quiet_sonos_chime`) listens for
`binary_sensor.front_door_visitor` changing from `off` to `on`: the Reolink
doorbell button, not motion/person detection. The existing phone notification
automation is separate and retained.

It uses the native `media_player.bedroom` Sonos entity with
`media_player.play_media`, `announce: true`, and currently `extra.volume: 30` (percent).
Sonos overlays the chime, ducks current music and restores its level afterwards,
without replacing the queue or changing the Music Assistant speaker group.
The cooldown is five seconds and unavailable/unknown Sonos states are skipped.

The generated soft two-note chime is 2.4 seconds long and stored at
`/docker/homeassistant/config/www/sounds/front-door-chime.mp3`, served to Sonos
at `http://192.168.50.50:8123/local/sounds/front-door-chime.mp3`.
Automation configuration is in
`/docker/homeassistant/config/automations.yaml`. Change `extra.volume` there
or in the Home Assistant automation editor to tune announcement loudness;
the speaker's normal music volume is not changed by the automation.

Validation on 2026-10-31: Home Assistant configuration check passed, the local
MP3 returned HTTP 200 and decoded successfully, and a manual automation trigger
completed without errors. The Sonos normal volume remained 50% before/after
the test; the clip's separate announcement volume was 15% during that test and
is now 30% in the live automation. An actual physical
doorbell press has not been simulated or tested by the agent.

## Operations

```sh
cd /docker/music-assistant
docker compose config --quiet
docker compose up -d
docker compose ps
docker compose logs --tail 100
```

The image is pinned to a stable version and digest. It uses the image's default
root user with host networking and persistent local SSD state in `data/`.
AirPlay 2 multi-room synchronization needs its shared PTP clock to bind UDP
319/320. Running as an ordinary non-root Docker user prevented this and caused
the reported WiiM/Sonos offset. An explicit `NET_BIND_SERVICE` capability alone
did not grant an effective capability to UID 1000 on this host, so the supported
default user is retained. There is no privileged mode, additional capability
grant, in-container SMB/NFS mount or host-wide sysctl change.

Back up `data/` and the private credential record. Stop Music Assistant for a
filesystem copy of its databases, or use a consistent SQLite backup. Retain the
whole state directory, including encryption keys and authentication databases.
The Compose file and this README are allowed through `/docker/.gitignore`;
all runtime state and credentials remain ignored. Changes are uncommitted.

## Validation

- Compose configuration and container health checked.
- Caddy configuration validated and HTTPS frontend reachable.
- Navidrome library and the complete `krnb` playlist read through MA.
- All three physical players discovered and available through native providers.
- An original Navidrome FLAC decoded by MA into a playable preview stream.
- Home Assistant integration loaded and its playback entities created.
- Individual WiiM and Sonos playback confirmed by the user.
- Grouped playback initially had an audible offset. Logs identified failed
  AirPlay 2 PTP binding under the non-root user; the container user was corrected.
  The `cliairplay` shared clock daemon now owns UDP 319 and 320, and Home
  Assistant control/library access still works after the restart. Group
  The user still heard Sonos about half a second behind after that correction.
  A trial Sonos AirPlay correction of -500 ms made it ahead. Analysis of the
  user's DEAN `하루살이` recording measured a Sonos lead of about **1710 ms**,
  confirmed by waveform and rhythmic-feature matching. AirPlay 2 logs also
  showed repeated start-time re-anchoring. Both AirPlay outputs were changed to
  **AirPlay 1 (RAOP)** and both corrections reset to **0 ms** for a fresh
  baseline. The second phone recording measured Sonos **226.83 ms behind**,
  consistently across 17 mixed-speaker windows. The faster WiiM AirPlay output
  now has **+227 ms** delay, with Sonos remaining at **0 ms**. Native solo
  playback settings are retained. The user confirmed fresh grouped playback
  is aligned ("bang on") on 2026-10-31. This is a listening confirmation;
  no post-correction recording was measured. Analysis artifacts are in
  `/home/ajanthan/scratch/music-sync-analysis/`.
- TV/eARC behavior requires listening at the device; do not infer it from an
  idle/available state.

## References

- <https://www.music-assistant.io/installation/>
- <https://www.music-assistant.io/music-providers/subsonic/>
- <https://www.music-assistant.io/player-support/wiim/>
- <https://www.music-assistant.io/player-support/sonos/>
- <https://www.music-assistant.io/player-support/google-cast/>
- <https://www.home-assistant.io/integrations/music_assistant/>
