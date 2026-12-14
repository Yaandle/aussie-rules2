# Real AFL reference: what the last three Grand Finals show

Written 2026-12-09 after watching the 2024, 2025 and 2026 Grand Final highlight packages
frame by frame (sampled), plus the written match reports, and comparing both with what
`AIBrain` does today. It exists so gameplay changes to off-ball movement, positioning,
stoppages and contests start from what real players do. Read §4 first if you are here to
change the AI.

## 1. How this was done, and what it can't tell you

| Match | Footage watched | Sampling |
|---|---|---|
| 2026 GF, Brisbane 14.12 (96) d Fremantle 12.17 (89) | AFL highlights, 9:29, local 640x360 file in the video-editor repo (`media/afl-breakdown/placeholder/clips/aflgf26.mp4`) | one frame every 4 s (142 frames), then full-res frames of wide shots |
| 2025 GF, Brisbane 18.14 (122) d Geelong 11.9 (75) | AFL highlights, 8:29, YouTube `vYLdpKO20qk`, 854x480 | one frame every 6 s (85 frames) |
| 2024 GF, Brisbane 18.12 (120) d Sydney 9.6 (60) | AFL highlights, 7:21, YouTube `d6tkMo2ToZk`, 854x480 | one frame every 6 s (74 frames) |

Limits, plainly:
- **Highlights, not the match.** They are cut to goals, marks, tackles and scrambles, so they
  say nothing about how often anything happens and show almost no quiet off-ball play. Shots
  last roughly 2–6 s.
- **Sampled, not watched through.** Nothing here is a speed, a distance or a timing. Distances
  are "about" and read off the frames; I could not measure them.
- **No sound or commentary.** Everything about intent ("he is blocking for the marker") is an
  inference from posture, unless it came from the video-editor session's reviewed analysis.
- **Low resolution.** Jumper numbers and positions inside packs are often unreadable.
- **Third-party broadcast footage.** Frames were viewed for research only. None are stored in
  this repo; the contact sheets lived in a temp folder.
- Stats in §3 come from Wikipedia's match pages and AFL.com.au / ABC match reports. Where a
  figure rests on a model-written summary rather than the page text, it is left out.
- The "AR2 daily videos: Day 11 onwards" session's analysis (a reviewed breakdown of one 2026
  GF contest) is used where noted; its claims are marked seen/likely/unsure there.

## 2. What the footage shows

### Shape of play (wide and high-wing shots)
- In the wide shots, **almost every off-ball player is mid-stride**. Nobody stands and waits for
  the ball; they jog, lead, run with an opponent or shuffle to a spot. Standing still is rare
  and brief (a defender waiting on a kick-in, a player lining up a set shot).
- **Spacing is loose and paired.** A frame shows 8–14 players: a pack of 3–6 around the ball and
  the rest in **pairs, a forward and his defender within about 1–3 m**, spread 8–20 m from the
  next pair. The ground is wide open away from the ball.
- **Defenders sit on their opponent, goal-side**, not on a spot. In leads and marking
  contests the defender is almost always in contact or within an arm's length (2024
  6:06, 2025 1:18, 2026 1:08 and 3:20).
- **Support runs happen at the carrier's side and ahead of him.** Teammates run within about
  3–6 m of a carrier, often two on one side, so a handball receiver is already moving past him
  (2026 4:32, 4:48, 7:36; 2024 2:36). They do not stand and wait to be passed to.
- **The ball-up/bounce.** At a centre bounce I see the ruckmen at the centre and the mids ringed
  close around the square, with everyone else spread away from the contest. After the tap it
  becomes a clump of 4–6 within about 4 m, with a runner usually hitting the space in front
  (2026 0:08–0:28).

### Contests
- **Pack marks have 3–5 bodies under the ball.** Hands up, two or three leaping, the rest
  bracing; the front-position player is goal-side of the defender. The mark often spills
  (2026 1:08, 3:20).
- **Fall of the ball.** After a spill I see a second and third player arriving at ground level
  within a second, one bent to gather while others hold their opponent. This is the
  "stays down, wins the loose ball" idea the video-editor analysis found
  (`media/afl-breakdown/gf26/moments.md`).
- **Ground-ball scrums have 3–6 players** within 3 m, usually with someone on the ground and one
  gathering at speed (2025 0:24, 2024 0:12, 2026 3:48).
- **Tackles are wraps from the side or behind**, arms round the carrier's arms or upper body,
  finishing with both on the ground; run-down tackles come from 5–10 m behind the carrier
  (2026 4:20 and 6:04, 2025 3:00 and 4:12, 2024 4:18).
- **A diving smother or spoil** at close range is as common as a clean take.

### How it is shot (useful for the B-roll director)
- Alternating shots: a **high wing "Footy Cam"** wide, a **tight ground-level follow** at 2–6
  m with the carrier filling the frame, a **behind-the-goals wide** for shots at goal, then a
  **close cutaway** (celebration, coach, crowd). Most shots are 2–5 s.
- The kick is usually shown from the side at ground level, then the flight from the wing or
  behind the goals, then the face of the goal.
- Light matters: the 2025 and 2024 matches are in strong sun with bands of shadow across the
  ground; 2026 is overcast and flat.

## 3. Numbers from the reports (and how AR2 compares)

| Stat | 2024 | 2025 | 2026 |
|---|---|---|---|
| Disposals, winner v loser | 385-305 | 361-319 | 358-308 |
| Kicks / handballs | n/a | 230-199 / 131-120 | 245-203 / 113-105 |
| Marks | 158-88 | n/a | 84-77 |
| Tackles | 64-45 | 76-51 | n/a |
| Clearances | n/a | 52-37 | Fremantle 45-31 |
| Inside 50s | 51-49 | 66-51 | Fremantle 62-48 |

First figure is the winner's except where a team is named. Patterns in the reports that matter
for structure:
- **Brisbane's short, uncontested marking game** beat Sydney (2024: marks inside 50 22-9, 14-2 in
  the first half; a 20-minute run of 55-26 disposals and 13-3 inside-50s). Geelong shut it down
  early in 2025 by pushing Brisbane wide. Fremantle's tall forwards beat it in the air in 2026
  (contested marks 17-7).
- **Centre clearances decide quarters.** Fremantle won every centre clearance in Q2 and Q3 of
  2026 and led 17-9 for the match; Brisbane won the last three or four in a row to win the
  game. In 2025 Brisbane took over clearances in Q3.
- **Rebound chains from defence ended in goals** at the key moments: 2026 Q4 (a Brisbane chain
  to a contested mark and goal), 2025 Q3 (a rebound after a turnover in the centre), 2024 Q2
  (an intercepted hurried rebound).
- **Defenders intercept and run**: 2025 Zorko 28 disposals, Andrews 11 intercepts, Fletcher 6;
  2024 Zorko 9 rebounds and 7 intercepts, Starcevich 6 rebounds. Defence is also attack.
- **Taggers and matchups** are named in all three reports (Dunkley on Heeney in 2024, Starcevich
  on Dangerfield in 2025, Voss on Andrews in 2026). Man-on-man is the default.
- **Forward-half pressure** was how Brisbane got back into the 2026 game; the ABC piece cites nine
  first-half tackles inside a 50 to Fremantle's two (its wording leaves open which 50).

AR2 against the same ratios (six recent matches in `highlights/*/match.json`, about 82 kicks,
15 handballs, 44 marks and 24 tackles per match):

| Ratio | AR2 | Real |
|---|---|---|
| Handballs per kick | 0.18 | 0.49 (2026), 0.59 (2025), both teams combined |
| Tackles per kick | 0.29 | 0.30 (2025) |
| Marks per kick | 0.54 | 0.36 (2026) |
| Marks per disposal | 0.46 | 0.24 (2026), 0.36 (2024) |

So tackle volume is about right, **handballs are well under half of real use, and marks are
over-represented**. Handball chains and ground-ball play are the missing volume. Match length
differs (about 11 minutes real time), so only ratios are comparable.

## 4. Where the game differs (from `AIBrain`, not just the footage)

What the code does today, with the real behaviour beside it:

1. **Off-ball players drift to a slot.** `_think_support` aims between `home_position` and the
   ball (`AI_SUPPORT_PULL` 0.35) at gait 0.6, plus a spacing push; `_think_defend` and
   `_think_loose_ball` send everyone except the single nearest player to `home_position` at
   gait 0.5. Real: constant motion, facing the ball, shifting as a line. Players who arrive at
   a slot stop and idle. This is the "standing still, not facing the camera" in the B-roll.
2. **No matchups.** Only the closest teammate presses the carrier; nobody has an opponent.
   Real: a goal-side defender within 1–3 m of his man, front position contests, and a spare
   defender behind the contest to intercept.
3. **Stoppages are passive.** While a ruck contest is live, everyone not nominated holds at
   `home_position` (gait 0.5). Real: the ring of mids around the square, a runner on the tap
   direction, forwards and backs matching up around the spot.
4. **Only the nearest player goes to a loose ball.** Real: second and third players arrive at the
   fall of the ball (block, crumb), and teammates run to the receiver of a spill.
5. **Lead runs are the only forward off-ball behaviour** (`AI_LEAD_*`: two runners about 16 m
   ahead). Real: handball receivers run past the carrier at 3–6 m (the outside run), which is
   where the missing handball volume would come from.
6. **Handball use** is gated by `AI_HANDBALL_MAX` (18 m) and the disposal score; with no outside
   runners there is rarely a target at handball range.

**Status 2026-12-14.** Items 1 and 4 are built behind `Tuning.AI_OFFBALL_FLOW` (numbers and how
they were measured: `docs/GAME_AUDIT.md` section 1): every off-ball player holds a ball-shifted
zone, keeps pacing and faces the ball, the nearest defender waits a beat before the tackle, and a
second player backs up the chase to a loose ball. Item 2 (matchups) is built as a second switch,
`Tuning.AI_FLOW_MATCHUPS`, off: it moves the handball and mark ratios toward the real ones (0.42
handballs a kick, 0.43 marks a disposal) but loses a further 5 points of pass retention, so it
waits for a playtest. Item 3 is half met: at a stoppage the players who are not in the ruck
contest hold the same zone instead of the kickoff slot, but there is no ring and no runner on the
tap direction (the ruck contestants are unchanged). Items 5 and 6 are not met: handballs are 0.26
a kick without the matchups (0.42 with) and there is no dedicated outside runner. The flow's cost
is pass retention (59% against 70% for the old AI, `ai_flow_check`). `scenes/dev/off_ball_check.tscn`
is the measure.

Suggested order if you pick this up (each is a small, testable AI change; none needs physics):
a jog-floor and face-the-ball for every off-ball player; then nominated matchups for defenders;
then a stoppage ring; then second/third players to the fall of the ball; then outside runners
for handball receive. Verify with the scenario batch and `ai_flow_check` (see LESSONS.md),
and add the playtest lines to `PLAYTEST_CHECKLIST.md`.

## 5. Not covered (worth a follow-up)

- **Kick-in structure** (who runs where, short or long, the intercept zone): the highlights cut
  these away.
- **Zone and press structure over time** (line height, how a team pushes up): can't be read
  from highlights.
- **Speed and timing numbers**: a full-match broadcast or tracking data would be needed.
- A **full-match** broadcast, if the user has the rights to use one, would let a vision pass
  measure spacing and run speeds properly; the footy breakdown tool in the video-editor repo
  already has the claim/evidence format for it.
