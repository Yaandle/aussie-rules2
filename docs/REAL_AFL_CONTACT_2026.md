# Real AFL contact movement, 2026 Grand Final (research for the ruck and fend-off pass)

Written 2026-12-30. Source: "Fremantle v Brisbane Lions Highlights | 2026 Toyota AFL Grand Final" (AFL
channel), <https://www.youtube.com/watch?v=kDnwzmkHVjQ>, 9:29, 25 fps. Navy = Fremantle, red = Brisbane.
A research session watched it in the app's browser at 1080p (not downloaded), swept it at 1-2 s steps and
stepped the contacts at 0.04-0.12 s; the full findings (408 lines) and 53 reference frames (~20 MB) are
kept outside the repo, so this page keeps the numbers the code was built from. The older
`docs/REAL_AFL_REFERENCE.md` covers positioning and stoppages in the 2024-26 Grand Finals; this one is
about **what bodies do in contact**.

**How far to trust it.** Distances use a 2.0 m ruckman as the ruler, ±30% (zooms and perspective). Angles
are by eye, ±10°. A highlights reel under-represents ordinary bumps. Three rucks and one match is a small
sample. **No front-on open-palm fend was found in the footage**: the only hold-offs are a straight arm
reaching back at a chaser running alongside (6:05.9, held at least 0.8 s, the holder's stride unbroken)
and one at a falling ball (2:38.9). So the front-on fend numbers in the code are inferred from a
two-hand shove (1:05.16, teammates celebrating) and from those hold-offs, not measured.

## What the ruckmen do (0:29.1-0:30.6, the best view; also 0:04.6 and 1:30.2)

- Run in 2-3 strides at about 3 m/s with heads tipped back ~30° on the ball, plant, jump off **one leg**
  with the other knee driven to hip height at the opponent.
- First contact is knees and shins at centres of about **0.8 m**; the loser has **one or both palms on the
  winner's chest or shoulder**. The winner's trunk tilts back **10-15°** about 0.1 s after contact.
- They **do not bounce apart**. Centres close from ~1.6 m to **~0.65 m** and stay there through the tap;
  horizontal speed is gone ~0.15 s after contact (a ~3 m/s closing speed is absorbed, not reversed);
  pelvis travel caused by the hit is **≤ 0.15 m**. They land within arm's reach, about 1.0 m, the beaten
  man first, feet shoulder width, knees bent. A hand on the other's arm after landing.
- Airtime 0.6-0.8 s (rise 0.45-0.7 m). One open hand taps at full stretch about 0.5 s after take-off, ~3.1 m
  up. The tapping arm is animated, the other hand is the one that rests on the opponent.
- A side-by-side ruck at a pocket stoppage (1:30) collides shoulder to flank, later, not chest to chest.

## What a hit looks like (graded, not a ragdoll)

| Level | Closing speed (guess) | Trunk | Feet | Duration |
|---|---|---|---|---|
| Brush | under 1.5 m/s | 3-8° | stride unchanged | 0.2-0.3 s |
| Shove / bump (1:05 shove, ruck air hit) | 1.5-3 | 10-20° | 0-1 step of 0.3-0.5 m | 0.3-0.5 s |
| Hit, stays up (2:57, 8:38) | 3-5 | hips turn 30-40° | 1-2 steps | ~0.6 s |
| Stumble (2:22) | over 5 | 40-90° forward | 2-3 catch steps, a hand down | 1.0-1.5 s |
| Floored (3:43) | | to the ground | | 0.5 s down, 1.2-1.4 s up |

- The two-hand shove (1:05.16): elbows 90° to straight in **0.10-0.15 s**; the receiver's trunk rocks back
  **15-20°**, arms come back and down as a counterweight, **one step back (0.3-0.5 m)**, balance in
  0.3-0.4 s. Not a fall, not a slide.
- Someone held off from the **side or behind** goes **forward**: trunk 40-50° (to past 60°), hands reaching
  for the holder, legs crossing, on the ground in 0.4-0.5 s if the momentum is large.
- Balance is saved by a hand on the ground (1-1.5 s to upright), a wide bent-knee base, or 1-2 short
  steps. Arms go out **once**; there is no windmilling.
- The player who is braced and facing where they are going keeps their speed through contact.

## How the game uses it (2026-12-30)

| Footage | Game |
|---|---|
| Ruck: no bounce, centres 0.8 → 0.65 m, ≤ 0.15 m travel | `RUCK_MEET_PUSH` 2.0 → 0, `RUCK_MEET_CLOSE` 0.7 (a small squeeze), `RUCK_MEET_COMMON` (both given the mass-weighted common velocity, capped by `RUCK_MEET_COMMON_MAX`), `RUCK_MEET_RECOIL_BRAKE` 2 → 5, `RUCK_COLLIDE_PUSH` 1.6 → 0.5 |
| Trunk tilt 10-15° at ~0.1 s, gone by landing | animated spine rock, `RUCK_MEET_TILT_*` (the physics trunk alone gives only 0-5°) |
| Palm on the other's chest/shoulder 0.2-0.3 s | `RUCK_MEET_PALM*`: the free (left) hand flat on his near shoulder/flank, only where the arm reaches; the tapping arm is never touched |
| Shove: arms from 90° to straight, receiver rocks back 15-20°, steps back, arms counter | fend held: `FEND_HELD_ROCK_DEG` 14, `FEND_STUMBLE_*` (graded steps, scaled by closing speed), `FEND_HELD_ARMS_*` (shoulder swing, out to the sides, clear of the carrier) |
| Palm flat, on the chest | `FEND_PALM_FLAT`: the palm surface (not the fingertips) on the chest, `FEND_PALM_AIR` 0.02 m off the shirt |

`scripts/dev/ruck_contact_probe.gd` and `fend_contact_probe.gd` print the numbers above from the game
(headless); the targets in the footage column are what they are read against.

## What a probe cannot tell you

Whether it *looks* right at game speed from the broadcast camera: the stumble steps, how far the arms
swing, how the lean reads on the ruckman who is already higher than the other (the game's rucks leap at
different times, so one is often 0.4-0.5 m above the other and only the lower man's palm reaches). That
is on `docs/PLAYTEST_CHECKLIST.md`.
