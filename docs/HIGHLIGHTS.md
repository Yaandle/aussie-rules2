# Highlights

The last Full Game's best moments, replayed and exported for the daily video
series (`F:\dev\video-editor\video-editor`, `studio/daily`). Code:
`scripts/autoload/highlights.gd` (keeps the moments), `scripts/highlights/`
(recorder, table, replay stage and clip, exporter, prefs),
`scripts/ui/highlights_screen.gd` and `highlight_export_dialog.gd`. Every
ranking number is in `highlight_table.gd`; they are unplaytested feel guesses.

## Frame rate and sampling (2026-12-31)

Matches are recorded and exported at **60 fps** (they were 30). The recorder
takes one frame per 1/60 s of match time on the physics clock, exactly
(`meta.sampling` "even" in each `.replay` header): frame k is at k / fps, and
where the game renders under 60 fps the frames between renders are filled in. A
recording is about twice the size (~500 MB a match).

Since 2027-01-02 (`HighlightTable.LOD_POSES`, meta `lod_poses`) a far player's
bones are only as fresh as the animation LOD drew them: the file holds the pose,
and `ReplayClip.decode_body` blends it to the next real one, so read bones
through `ReplayClip`, not from the frame bytes. Where they stand is still
sampled every frame. Before, every recorded frame animated all 36 in full,
which cost the live game about a third of its processor time per frame.

A match recorded before this is 30 fps in name, sampled unevenly, and holds
stale poses for far players. Playback (the Highlights screen and every export)
goes by `match.json` `frame_times` and fills those stale stretches from the real
keys either side (`ReplayClip.keys_around`, up to `STALE_FILL_MAX_S`); the
files themselves aren't changed.

To render an older (or any) export's match video again:

    godot --path . res://scenes/dev/highlight_rerender.tscn -- --match --src=<export folder>

It writes `match_16x9.mp4`, `highlight.mp4` and `match_video.json` to a new
folder under `highlights/rerender/`.

`scenes/dev/replay_smooth_check.tscn` (headless; `-- --src=<folder>`) fails when
running players freeze, or hold one pose, in 2% or more of played-back frames.

## What the screen does

- **Types**: goals, behinds, marks, tackles, bumps, long kicks, rucks and
  general play (a passage of 3+ disposals in a row, or 2+ bounces, with no
  headline event; off by default). Each has a toggle (keys 1-8 or a click on
  the screen, or a row in the export window) and a count. A type that's off
  isn't listed and isn't exported. Since 2026-11-17 a type that's on ticks
  ALL its moments (`TYPES[type].keep` no longer limits it); Space / X on the
  page leaves a single moment out. Each type has its own memory cap
  (`TYPES[type].cap`), so goals can't push every tackle out.
- **Cameras**: `auto` (the director, every type's default since 2026-11-24:
  it picks and cuts shots by moment type, see "Cameras" below), `broadcast`,
  `close`, `end` and `third` (the in-game chase camera behind the moment's
  main player). A camera saved before the director came in, equal to the old
  default, is read as "not picked" (`camera_version` 2 in highlights.cfg). Per type in the export window
  (changing a type's camera there resets that type's per-moment picks), per
  moment on the page and on the MATCH timeline; defaults in
  `ReplayStage.DEFAULT_PRESET`.
- The choices are saved in `user://highlights.cfg` (`HighlightPrefs`).
- **Ranking by camera** (2026-11-25, `HighlightVisibility`): as the page
  opens it checks how well each moment is filmed by the camera it will be
  exported with (a few seconds, "checking cameras: N left" in the MOMENTS
  heading), then sorts the list by `rank_score` = the play's score ×
  (0.6 + 0.4 × camera score / 100). Each row shows the rank score and `CAM`
  (0-100); the card says why: "Rank 93 = play 94 × camera 98/100" and the
  reasons (players' size on screen, ball in frame, anything in the way, the
  key moment in frame). Changing a moment's camera re-checks it and re-sorts;
  changing the framing in the export window re-checks them all. Space / X
  still leaves any moment out: the ranking only orders them. Contrast and
  colour aren't judged (that needs rendered pixels).

## The export window (simplified 2026-11-17)

Playtest: "the export is not that simple... just showing the types". One
export makes the match video: `match_16x9.mp4` (the whole match, dead time
cut), `highlight.mp4` (every ticked moment of the ticked types, in match
order) and `match_video.json` (the timeline). The window lists only a row per
type (tick, how many clips and how long, camera), one row for the old
per-clip files (pref `clip_files`, off), and EXPORT / CLOSE. No per-moment
rows and no format row: the clip files, when asked for, are 16:9.

2026-12-07: four more rows under the types, all prefs in `highlights.cfg`: CAMERA FRAMING,
SLOW MOTION (`slow_motion`, see `keep[].speed` below), VIDEO QUALITY (`quality`: FAST is CRF 20 "veryfast",
HIGH is CRF 16 "slow", several times the encode time) and BLURRED BACKGROUND (`depth_of_field`: far blur
on shots within 28 m of the subject; wide shots stay sharp). The last two are written into
`match_video.json` as `quality` and `depth_of_field`.

A match that wasn't recorded in full has nothing to cut the videos from: the
window says so and the export saves each clip as its own file instead.

## Cameras (2026-11-24, docs/HIGHLIGHTS_AUDIT.md)

Highlights are re-shot from the recorded poses on `ReplayStage`; the match's
own camera and zoom (Settings.camera_zoom) never reach them, so changing the
zoom mid-match can't affect a recording or its frame alignment.

- **auto** (the director): goal/behind = the kick side-on from a little
  behind the kicker, the flight, then a cut behind the posts before the ball
  gets there (it always crosses in frame); mark = the flight, then a low
  side-on two-shot just before the catch; tackle/bump/ruck = side-on to the
  pair, from the side with fewer bystanders in the way; long kick = kick then
  flight; general and the match camera = the follow shot. A new shot is a
  cut; within a shot the lens eases and never moves over 14 m/s.
- **broadcast** is the follow shot on its own (as close as the framing allows,
  widening to hold kicker and ball while the ball is up).
- **Framing** (export window row, `framing` in highlights.cfg): WIDE,
  STANDARD (default), CLOSE, TIGHT = the main player at least 10/16/22/30% of
  the frame's height on every camera (`HighlightTable.FRAMING_FRACTION`).
- **Scenery**: no camera sits inside or looks through a tree, prop, stand or
  scoreboard (`CameraOccluders`), or sits in a player: it lifts, then pulls in.
- Measure any change with `scenes/dev/highlight_camera_audit.tscn`
  (`-- --folder=<export> --presets=auto,broadcast`; windowed with
  `--frames=<dir>` for stills, `--portrait` for 9:16, `--full` for the whole
  match on the match camera).

## Output

`highlights/<date>_<time>_<Home>-v-<Away>/` (the generator's go in
`highlights/generated/`):

    NN_<type>_16x9.avi (.mp4)        only with "clip files" on (or no full recording);
                                     the generator always makes them
    NN_<type>.replay                 raw poses (ReplayClip), always whole
    match.replay, match.json         the whole match (see "Full match")
    match_16x9.mp4, match_video.json that match rendered, dead time cut
    highlight.mp4                    the exported moments cut from it, in match
                                     order, overlaps merged, same cameras
    match_qN_16x9.mp4                a quarter's part, only while the render
                                     is unfinished (rendering the same folder
                                     again skips finished parts); deleted once
                                     joined
    moments.json
    export_status.json               {state: running | complete | cancelled,
                                     fraction, step, updated}; written as the
                                     export runs

## moments.json (version 2)

Version 2 only adds fields; every version 1 field is as it was.

Top level: `format`, `version` (2), **`footage`** (`"match"` or
`"generated"`: footage from `scenes/dev/highlight_generator.tscn`, not the
player's own play, so don't caption it as "I"), `match`, `exported_at`,
`output`, `moments`.

- `match`: `home`, `away`, `career`, `started`, `final`, `finished`, and
  **`mode`**: `"human_vs_ai"`, `"ai_vs_ai"` or `"staged"` (the generator
  writes `ai_vs_ai`).
- `output`: `folder`, `video`, `mp4`, `complete` (false if the export was
  cancelled), and **`aspect`** (`"both"`, `"16x9"`, `"9x16"`).

Per moment (v1 fields: `id`, `rank`, `type`, `label`, `caption`, `quarter`,
`game_clock`, `quarter_elapsed_s`, `match_time_s`, `duration_s`,
`event_offset_s`, `highlight_score`, `human_involved`, `players`
(`name`, `team`, `side`, `role`, `human`), `score_before`, `score_after`,
`facts`, `camera`, `files`), plus:

| field | meaning |
|---|---|
| `event_frame` | frame index of the moment itself in the clip (`event_offset_s` × `fps`) |
| `fps` | the `.replay`'s frame rate (added 2026-12-31: 60; a row without it is 30) |
| `frames` | video frames actually rendered |
| `replay_frames` | frames in the `.replay` |
| `complete` | `frames` == `replay_frames`; false for a clip cut short by a cancelled export |
| `events` | `[{frame, kind, player}]`, `kind` one of `kick`, `handball`, `mark`, `tackle`, `bump`, `bounce`, `goal`, `behind`, `siren`; `player` is a name or `""` |
| `kick_frame`, `kicker`, `kick_distance` | goals and behinds only: the kick that scored it. `kick_distance` is the ball's horizontal travel from the boot to the line, in metres (`facts.distance` is the same number). All `null` when nothing was kicked (a ball carried or rolled through) |

`players[].human` is true only for the player's own body: in a generated
(all-AI) match every player is `human: false`.

`facts.own_goal` is set when the scoring kick was taken by the other side
(a defender kicking through his own goal): `kicker` is that defender.

Added 2026-11-24 (still version 2, fields only):

| field | meaning |
|---|---|
| top-level `time_convention`, `quarter_length_s` | `quarter_elapsed_s` and `game_clock` count up from the bounce; the new `quarter_left_s` / `game_clock_left` count down (time left, the broadcast way) |
| `quarter_left_s`, `game_clock_left` | e.g. `103.2`, `"Q2 1:44 left"` |
| `framing` | the highlight framing the export used |
| `set_shot` | goals/behinds: true for a set shot (after a mark or free), false on the run, null with no kick |
| `score_method` | goals/behinds: `kick`, `handball`, `carried` (gathered or marked then carried through) or `unknown` |
| `last_touch`, `last_touch_frame` | goals/behinds: the last player to kick, handball, bounce, gather or mark it (the one to credit when `kicker` is null), and the clip frame (null if before the clip) |
| `contested` | marks: an opponent within 2 m at the catch (same as `facts.contested`) |
| `camera_quality` | 2026-11-25: `{score (0-100), subject_px (median height of the main player(s) at 1080 lines, null when the ball is the only subject), ball_vis, blocked (share of frames with scenery or another player in the way), key_seen, camera, framing, reasons: [strings]}` for the camera it was exported with |
| `rank_score` | `highlight_score` × (0.6 + 0.4 × camera score / 100): the order the page sorts by, so `rank` follows it |

A score the field trigger reported twice (the ball clipping it again as it
settled) no longer makes a second moment with `score_before` a goal too high.

Frame numbers are clip frames at `fps`; the video and the `.replay` line up
one to one (a re-render of an older match is the exception: 60 fps video from a
30 fps recording, see below).

## Full match

Since 2026-11-16 the recorder
also writes every frame of the match to `highlights/_recording/match.replay`
as it plays (pref `full_match` in `user://highlights.cfg`, on by default;
~9 KB a frame, ~500 MB a match at 60 fps). The next match overwrites it; an export
copies it into the match folder. It's a ReplayClip with `frame_count` -1
in its header (frames run to the end of the file), so the video side's
`replay.py` reads it as is.

`match.json` (`format` "aussie-rules-2-match", `version` 1): `fps`,
`frame_count`, `duration_s`, `frame_times` (each frame's recorder time, s:
exact multiples of 1/fps since 2026-12-31; in older recordings they're uneven
and a reader has to resample by them), `segments`
(`{quarter, from, to, t_from, t_to}`, a new one at each quarter or pause),
and `events` (every `kick`, `handball`, `mark`, `tackle`, `bump`, `bounce`,
`goal`, `behind`, `siren` of the match: `{frame, t, kind, player, team}`).
Since 2026-11-24 a `goal`/`behind` event also has `kicker`, `kick_frame`,
`kick_distance`, `set_shot`, `method` (as `score_method`) and `last_touch`, and
a `mark` event has `contested`. Top level adds `time_convention` and
`full_time`: the team box score exactly as the FULL TIME screen shows it
(`home`/`away`: `name, goals, behinds, points, score, kicks, handballs,
disposals, marks, tackles`, read from the same MatchState the screen reads,
plus `quarter`, `quarter_length_s`, `source`) and `event_counts` (`{kind:
{home, away, none}}` of `events`). The screen's `marks` counts every take, legal
or not, so it's higher than the legal `mark` events: use `full_time` to match
the screen.

moments.json adds (still version 2, fields only added) a top-level
`full_match` (`replay`, `json`, `frames`, `fps`) and per moment
`match_from`, `match_to`, `match_frame`: clip frame k is full-match frame
`match_from + k`, byte for byte.

## MATCH view (the timeline)

On the Highlights screen T (pad: View) switches to the MATCH view when the
match was recorded in full: the stage plays the whole recording, timed as
the full-match video (breaks and dead time cut, the same FullMatchCut), and a
timeline (`scripts/ui/match_timeline.gd`) sits under it: moment bands along
the top (lime when kept, outlined when selected), a tick per event coloured
by kind (goals and behinds tall), quarter dividers, the playhead. Click or
drag the bar to seek, up / down jump between moments, left / right change
the camera, [ / ] step (5 s playing, a frame paused), Esc or T goes back to
the clips. The first switch loads match.replay (~100 MB).

Cameras (`MatchCameraPlan`): each listed moment's band is filmed from that
moment's own camera (the same `camera` its clip export uses, with its framing:
third-person player, tackle pair, goal hold), the rest from the match camera
(pref `match_camera`, default broadcast). Left / right inside a band change
that moment's camera, outside every band the match camera; each band shows
its camera's letter. The export renders exactly this. Overlapping bands: the
better-ranked moment wins.

## Full-match video

**Highlights only by default (2026-12-08).** Unless the export window's ALSO EXPORT THE FULL MATCH row is on (pref `full_match_video`, off by default), `FullMatchCut.build(..., highlights_only)` trims the kept ranges to the protected moment stretches, so only those are rendered (about 40-50% of the dead-time-cut frames on three old matches, and far less than a full render). `highlight.mp4` is cut from that as before; `match_video.json` has `highlights_only: true` and its MATCH timeline covers just those stretches.

With the export window's FULL MATCH VIDEO row on (pref `full_video`, on by
default) an export also renders the whole recording, 16:9 1920x1080 at
60 fps from `HighlightTable.FULL_MATCH_CAMERA` (broadcast, following the
ball), with breaks and dead time cut (`FullMatchCut`: a stopped match clock
of `DEAD_MIN` s or more is cut, keeping `DEAD_KEEP_AFTER` s after it stops and
`DEAD_KEEP_BEFORE` s before play restarts; unplaytested guesses), except
that every exported moment's stretch, plus `MOMENT_PROTECT_LEAD` (0.5 s)
before and `MOMENT_PROTECT_TAIL` (1 s) after, is never cut (a goal used to
lose ~0.9 s of its celebration). The Highlights MATCH view cuts the same way
(from the ticked moments when it loads). The camera
snaps at each cut. Frames are resampled by `frame_times`, so the video's
timing is even even when the recording's wasn't.

ffmpeg (`HighlightPaths.ffmpeg()`: the `ffmpeg` key in highlights.cfg, the
video tool's `tools/ffmpeg/bin/ffmpeg.exe`, then PATH) gets raw frames piped
in, one H.264 part per quarter, joined into `match_16x9.mp4`. Without ffmpeg
each quarter is an MJPEG `match_qN_16x9.avi` and `video` is null.

`match_video.json` (`format` "aussie-rules-2-match-video", `version` 1):
`fps`, `size`, `camera`, `video`, `parts` (`{quarter, file, video_from,
frames}`, `file` null once joined into `video`), `frames`, `complete`, `recorded_s`, `video_s`, `trim` (the three
numbers used), `recording_fps` (added 2026-12-31: the rate `keep`'s `from` /
`to` and each event's `frame` count in; `fps` is the video's, and the two differ
when a 30 fps recording is re-rendered), `slow_motion` (whether the export used it), `keep` (`{from, to, quarter, video_from,
video_frames, speed}`: recording frames kept, inclusive, and where they start in the video; `speed` is
1 normally, 0.6 or 0.3 in a slow-motion stretch, so a range's video frames are 1/speed times its
recorded time; added 2026-12-07 with the export window's SLOW MOTION row, off by default. A reader that
assumed one video frame per recorded frame must use `speed`, and for an older
recording map by `match.json` `frame_times`; the zones are
`HighlightTable.SLOWMO_ZONES`, around each goal, behind, mark, tackle and bump's key frame, and pieces of
one stretch are consecutive ranges),
`markers` (every match.json event plus `video_frame` and `cut`: true when it
happened in cut time, then `video_frame` is the next kept frame), `moments`
(`{id, rank, type, label, video_from, video_to, video_frame, event_cut}` for
each exported moment), `cameras` (`{video_from, video_to, preset, moment}`:
which camera is on screen for each run of the video, `moment` an id or null
for the match camera) and `highlight` (`{file, frames, segments: [{video_from,
video_to, highlight_from, moments}]}` for highlight.mp4, or null). This is the
timeline the video tool reads. Added 2026-11-24: `trim.protect_lead`,
`trim.protect_tail`, `trim.protected` (recording-frame ranges never cut) and
`framing`. `match_video.json` and `highlight.mp4` are written under partial
names (`match_video.json.partial`, `highlight.partial.mp4`) and renamed
together at the very end, so a reader never sees one without the other.

## Checking an export

`scenes/dev/highlight_check.tscn` (headless is fine) reads a folder and checks
frame counts against the AVI headers, event frames, the generated flag, and
that a goal's `kick_distance` is within 3 m of the ball's travel from
`kick_frame` to `event_frame` with the kicker at the ball. `-- --cameras` also
replays each clip on every camera preset and reports how far it strays.

## B-roll pack (2026-12-08)

`scripts/dev/broll_render.gd` (+ `scenes/dev/broll_render.tscn`, `broll_render.ps1`, `broll_pick.py`,
`broll_contact.py`) renders no-HUD gameplay clips for the video-editor repo from real recorded play: a
shot in `data/broll/shots.json` names a `.replay` (usually a match's `match.replay`), a frame range and what
the lens follows. Poses come from `ReplayStage` at the recording's frame rate; the camera is a separate dev-only
rig set (side / wing / posts / overhead / chase / path, with lens and subject-size numbers), so the highlight
cameras are untouched. Output goes to `highlights/broll/<date>/` (git-ignored) with `broll.json` and
`contact.jpg`. 3840x2160 renders at ~0.09 s/frame on the GTX 1660 SUPER. The game has no night or weather.
