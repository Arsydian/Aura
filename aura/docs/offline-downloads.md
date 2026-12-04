# Offline downloads

Keep books on the device, play them with no connection, and have that
listening still land on the server.

## What happens when you tap download

1. A playback session is opened with `forceDirectPlay: true` — the server's own
   answer to "which files make up this book", including each track's offset on
   the book's timeline. Direct play is *required*: a transcoded session hands
   back HLS playlists, which are useless as offline files, so a title that
   can't direct-play fails loudly instead of saving something unplayable.
2. Every track is streamed to `<appSupport>/downloads/<itemId>/`, plus the
   cover art.
3. A `manifest.json` records title, author, duration, chapters and the track
   offsets. **The manifest is what makes the download self-sufficient** — a
   downloaded book needs no server contact whatsoever to play.
4. The enumeration session is closed without moving the listener's position.

Downloads run one at a time (audiobooks are large; saturating the connection
would starve whatever is streaming). Cancelling or failing deletes the partial
directory, so a truncated book is never offered for playback — and neither is
one whose files went missing (`DownloadedBook.isComplete` re-checks the disk).

## Playing offline

`PlayerController.playItem` checks for a download **first**, so a downloaded
book is preferred even on a bad connection, not just a dead one. It builds a
synthetic session with a `local:` id from the manifest, which keeps chapters,
the scrubber and the sleep timer working unchanged while telling the sync path
that there is no server session to talk to.

## Progress sync

| | Streamed | Downloaded |
|---|---|---|
| Progress written via | session sync (`/api/session/:id/sync`) | `PATCH /api/me/progress/:id` (sessionless) |
| While the server is unreachable | retried next tick | **parked in the offline queue** |
| Listening-time stats | accrue | not recorded (no session) |

The offline queue (`lib/data/offline_progress_queue.dart`) keeps **one entry
per book — the newest**. That bounds the queue no matter how long the device
is offline, and it protects other devices: replaying a stale position would
drag the listener backwards. Entries are flushed on app start and after any
successful progress write, and each is dropped only once the server has
accepted it.

Finishing a book offline is queued the same way, `isFinished` and all.

## Testing it

`integration_test/download_offline_test.dart` does the whole loop in one run.
The mock server has a control switch — `GET /__mock/offline` makes every
endpoint answer 503, `GET /__mock/online` restores it — so the test can go
dark from inside the app's own process:

1. download a book (server up),
2. switch the server to refusing everything,
3. play the download and keep playing through a sync tick — since the audio
   stream would also be refused, playback can only be coming off the disk,
4. bring the server back and let the next tick flush the queue.

Verify server-side afterwards:

```bash
curl -s localhost:13378/api/me/progress/bk1 -H 'Authorization: Bearer x'
```

`currentTime` should have advanced past the fixture's starting 51 s.

Note: run the mock with `python3 -u` when you want to watch its log live —
otherwise Python block-buffers stdout into the redirect and its `PROGRESS`
lines appear only when the buffer flushes.

## Storage notes

Downloads live in the app's private support directory, so uninstalling the app
removes them and no media-scanner picks them up. On iOS that directory is
included in device backups; excluding it (`isExcludedFromBackup`) would need a
small platform channel and is worth doing before shipping large libraries to
the App Store.
