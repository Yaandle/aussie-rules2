# Playtest checklist

Things that need a person playing the game, with one check each. Newest
first. Tick or strike an item when it's been played; anything that fails
goes back to its doc. Older "needs your eyes" lists still live in their
own docs: `ANIMATION_RAGDOLL_AUDIT.md` (kick, carry, phase lock, bank,
tackles), `MECHANICS_AUDIT.md` (ragdoll stages 2-5) and the 2026-10-30
playtest commit (HUD, park turf, ruck, training).

## Switching and the incoming mark cue (pre-Day-5 W3, 2026-11-18)

Full Game, FULL TEAM control. Numbers in `Tuning` (`SWITCH_*`, `AUTO_SWITCH_*`, `MARK_CUE_INCOMING_RADIUS`) are unplaytested feel guesses.

- [ ] Cycle: with you already nearest the ball, double-tap switch (Tab / D-pad left) and you go to the second nearest; a third tap goes to the third. One tap still never takes you off the ball. Is 0.6 s between taps (`SWITCH_CYCLE_WINDOW`) right?
- [ ] Switch now acts on the button's release, not the press. Does a tap feel late?
- [ ] Marker: a small dashed white ring under the player a tap would pick. Does it read in both cameras, and is it obviously not your own ring?
- [ ] Directional (either camera, since 2026-12-09): hold switch and flick the right stick (Tab + arrow key) toward a teammate. You go to them, and the camera doesn't turn while the button's held. A bare flick only turns the camera (CHASE) or does nothing (FULL-SIDE); it never switches.
- [ ] Directional pick: does it choose who you meant (a close player a little off the line beats a far one dead on it)? `Tuning.SWITCH_BARE_FLICK` brings the old bare flick back in FULL-SIDE if you miss it.
- [ ] AUTO SWITCH FULL, after a kick (yours, a teammate's, theirs): ~0.2 s after an AI kick, or after your own kick clip, you're on the HOME player nearest the shadow. If you were already within 8 m of the drop, it leaves you there. Too soon, too late, ever the wrong player? (A shot at goal never switches.)
- [ ] AUTO SWITCH ASSISTED, after your own kick: you stay on the kicker. If a teammate (AI) catches or gathers it, you move to them the moment they have it. Does staying on the kicker feel right, or do you want to be sent to the receiver?
- [ ] Nothing ever switches you mid-mark, mid-tackle, in kick stance, holding A, in a ruck contest or on the ground.
- [ ] Incoming mark cue: a dimmed badge with the ring closing shows ~1.5-3 s before a kick comes down near you (it used to show ~0.3 s out), brightening into the live badge. Does the ring keep moving smoothly through the hand-over? Does the dimmed letter (A, or Y if an opponent is near the drop) mislead when the live one turns out different?

## Pre-playtest fixes (2026-11-16, branch `update`)

- [ ] Free-kick taker on the spot (6AG-c): after a holding-the-ball or running-too-far free, the player awarded it now starts on the spot and walks back along the line from there, and the man on the mark stands on that same spot facing him. Before, the taker could be 2-7 m away from the spot. A man on the mark who starts 12 m+ away can still be jogging in, facing the spot, when an AI kicker plays on.

## Fend you can see, goal kick (2026-11-16, branch `update`)

- [ ] Fend arm: run with the ball and tap RB with nobody near. The left arm should go out straight for about half a second while the ball stays in the right hand. Before this fix the arm only showed if you were already being hit.
- [ ] Fend push: tap RB as a defender runs at you from the front. Your palm should land on their chest and they should be driven back about a metre, off balance for 0.4 s, and you keep the ball. Does it read as a fend? Does it make breaking a tackle too easy? A defender already diving or lunging at you isn't shoved: that tackle lands and the old fend rule (balance loss cut 35%) decides it. `Tuning.FEND_CONTACT_REACH`, `FEND_SHOVE_*`.
- [ ] Goal kick (merged 2026-11-15, `1cc2b39`): take a legal mark within 60 m of goal and a "Y · GOALS" chip shows bottom right. Press Y: the camera swings behind you in about half a second and the chip reads "LT AIM · RT KICK". Does the shot clock (the older set-shot system) still behave alongside it? Y without a mark in range should still be the aggressive mark. `Tuning.GOAL_KICK_*`.

## README demos re-recorded on a real ground (2026-11-13, branch `update`)

- [ ] Watch the four `docs/media/video/*.mp4` (and the README GIFs). Do they look like the game: lighting, turf, framing close enough, camera smooth? Nobody has watched them in motion; only stills were checked.
- [ ] Marking demo, take 2 (Running mark at 3.0 s): the run logged no mark for it. Is the ball taken in stride, or does it go past?
- [ ] Tackling demo, take 1: the wrap (tap X) put the carrier down alone with the tackler on their feet (outcome "fall"), not the both-go-down wrap. Fine for a "wrap tackle" caption?
- [ ] Tackling demo, take 3 (fend-off at 7.2 s): does the straight arm read, and does the broken tackle look like a fend rather than a miss? The tackle staged is a soft side-on step-in (b 0.28), the kind a fend breaks.
- [ ] Ruck demo: the runner gathering the tap at about 3.5 s. Does it read as a tap to a runner? Is the park scoreboard in shot showing anything odd?
- [ ] Kicking demo: the set shot crossed the goal line 0.8 m up. Did it go through on the full or bounce through? Are the goals big enough in frame?
- [ ] GIF size: 3.9-9.4 MB each at 640 px, 20 fps, 64 colours a frame. Skin tones band a little. Acceptable on the README page?

## Marking block: jump attribute and contested marks (2026-11-12, branch `update`)

- [ ] Jump (6AD): CHARACTER screen, JUMPING row now moves (0.70x-1.50x). At 1.50 the (Y) leap goes about 1.25 m off the ground, at 0.70 about 0.6 m (it was 0.82 m for everyone). Does the top end read as a big leap, not a float? The (Y) ring timing should feel unchanged. `Tuning.CHARACTER_JUMP_*`.
- [ ] Jump in Career: JUMPING is a fifth trainable row on the Career character screen. Does the card still fit with five rows? An old Career save should load with JUMPING at the default. OVERALL ratings shift a little (five attributes averaged, not four).
- [ ] Contested marks (6AE): go up against an opponent for the same ball. The one with better timing, front position, higher hands (height + jump) or more body should take it, the same way every time. Stand beside a heavier or higher-leaping opponent and hold (A): they should take it off you. Does losing one read as being out-marked, not as a dropped input? `MarkContest`, `Tuning.MARK_CONTEST_*`.
- [ ] Contested marks where nobody takes it: if the better-rated player's own hands never reach the ball, it goes through the pack and nobody marks. How often does that happen, and does it look right (a spoiled contest) or wrong (a ball you had)?
- [ ] Mark-timing assist (6AF, a test feature, off by default): Settings > HUD STYLE > MARKING > TIMING ASSIST ON. Under a kick the game drops to 0.4x as the press instant comes up, and a small dark graph over your player shows the ball's arc, a window on it and the ball as a dot; press when the dot is in the window (it goes green). Does the slow-down help or annoy, and does it come in early enough (it starts 0.6 s before the press instant)? Does the dot reach the window smoothly, or jump into it at the last moment? Pausing mid slow-down should leave the menus at normal speed. `Tuning.MARK_ASSIST_*`.
- [ ] AI in packs: do AI players still mark often enough around other players (they hold (A) under every ball, so they are in most contests)?

## Section B: fend, fist, snap/banana, call lines (2026-11-11, branch `update`)

- [ ] Fend off (6Y): carrying, tap RB (J) as a tackler closes from in front: your left arm goes out straight (ball in the right hand) and a soft or glancing tackle breaks, the tackler shoved back. A hard square one (~4 m/s+) still holds; from behind a fend does nothing. `Tuning.FEND_*`.
- [ ] Fist away (6Y): in a mark contest (prompt up), tap RB: the ruck-tap leap, and the ball is punched about 9 m/s along the right stick, or on along its line. Knee-high balls go under the leap. Does it read as a fist, not a ruck palm? `Tuning.FIST_*`.
- [ ] Snap / banana (6Z): hold LB (L) while kicking. Aimed 45°+ across your body to the left (right-footer) is a snap: flatter, softer, hooks hard left. Anything else is a banana that bends right a few metres, away from the body (flipped 2026-11-12: it used to bend left like the snap). The trajectory arc shows the bend; check the ball follows it. Everyone kicks right-footed for now. `Tuning.KICK_SNAP_*`, `KICK_BANANA_*`, `BALL_SIDESPIN_MAGNUS_COEFF`.
- [ ] Ruck tap distance (2026-11-11): the tap now leaves at its tuned 6 m/s and first lands ~6 m away; it used to fly ~15 m (a knock() bug doubled it). If it now feels too short, raise `Tuning.RUCK_HIT_OUT_SPEED` (about 12.6 gives back the old tap).
- [ ] Call lines (6V): in single-player control, call for the ball (A): a small "/ | \" shows under your feet for about a second. Big enough?

## Section A small fixes (2026-11-11, branch `update`)

- [ ] Man on the mark (6X): after a mark AND after a free kick for a tackle, the nearest opponent jogs onto the exact spot and stands facing the kicker, turning as the kicker walks back and lines up. No man on the mark for a goal-square kick-in.
- [ ] Settings on a pad (6AB): (A) opens HUD STYLE and REMAP CONTROLS, and (A) cycles a HUD Style option.
- [ ] Remap tabs (6AB): LB / RB (or Tab) swaps KEYBOARD and CONTROLLER; it opens on the device you're using. On CONTROLLER, (A) then any button or trigger rebinds; Start cancels. Check a rebind survives a restart.
- [ ] SWITCH ON DEFENCE (6AB): unbound by default since 2026-12-09 (LB used to switch on a tap and did so even with SWITCH PLAYER moved to L3). Tapping LB must switch nothing; bump (hold LB + flick) and the snap/banana kick on LB are untouched. If you bind it on the CONTROLLER remap tab: a quick tap without the ball switches to the player nearest it, never while your side has the ball. `Tuning.DEFENCE_SWITCH_TAP_MAX`.
- [ ] TEAM in FULL GAME (6AC): TEAM is gone from the main menu. FULL GAME opens a side select (your team, opposition; they can't match), then the TEAM page (A continues, B back), then match setup (B goes back to TEAM). The scoreboard and goal banner show the clubs. Career's own screens unchanged.
- [ ] Team select squad table (2026-11-26): FULL GAME goes team select -> match setup (no TEAM LIST page; B on match setup returns to team select). SHOW SQUAD (button under the card, click it, or T / RB) shows the 18-player table under the pickers; it follows the YOUR TEAM / OPPOSITION row you were last on and rebuilds when you change club. Down from the button scrolls into it, up from its top comes back. Check the table fits the card and nothing overlaps.
- [ ] Match setup DEFENSIVE PRESSURE (2026-11-26): with the cursor on that card the board shows the opposition's outlined dots and the marking links; LOOSE/BALANCED/TIGHT visibly moves your dots away from / onto them. Other cards hide them again.
- [ ] Marking cue size (6T): the X/Y/A badge and ring are about two-thirds their old size. Still readable at FULL SIDE? One dial: `MarkPrompt.CUE_SCALE`.

## The held-up wrestle and contact direction (2026-11-10, branch `update`)

See `docs/ANIMATION_RAGDOLL_AUDIT.md` (last section). Numbers are Tuning's
"The held-up wrestle" and "Direction from the angle of contact".

- [ ] **Held-up tackle, head-on:** the pair fights for a second and the player with the better of the hit walks the other back about half a metre; it reads as a contest, not a slide.
- [ ] **Held-up tackle from the side:** the pair goes off diagonally and the tackler swings round the carrier; neither teleports or spins on the spot.
- [ ] **Held-up from behind:** the carrier drags the tackler on a couple of metres.
- [ ] **Legs in the hold:** the feet step the way the pair moves instead of sliding (`TACKLE_WRESTLE_LEGS`); say if the stepping legs look wrong under the grab and held clips.
- [ ] **Trunks in the hold:** both lean into each other and give when overpowered; the amount (`TACKLE_WRESTLE_LEAN_DEG` 14, `TRUNK_SHARE` 1) looks right.
- [ ] **End of the hold:** both come out of it smoothly, no snap upright and no spin to face the way they were pushed.
- [ ] **Heavy v light (Career weights):** the heavier player wins ground in a hold.
- [ ] **Glancing bump from the side:** the carrier is knocked away from the bumper, not along the bumper's run.
- [ ] **Contested mark, the loser:** watch for the trunk whipping round as they turn away (one sweep row snaps; not fixed).

## Dev tool screens (2026-11-10, branch `update`)


- [ ] **Animation viewer, CONTESTS:** RESULT sits beside the contest buttons with no scrolling at 1280×720 and 1920×1080; OUTCOME, the A/B lines and the formula lines are readable while the contest plays.
- [ ] **ML page:** every stage's cards, chart and text show in the RESULTS column beside its controls; RUN, TRAIN, APPLY and SAVE still do what they did.
- [ ] **Ragdoll lab:** the menu fits without scrolling and the readout's columns line up.
- [ ] **Keyboard and pad focus (new):** Tab or the d-pad lands on the first button, walks the panel in reading order and shows a rust outline; a mouse click doesn't leave focus behind, so the lab's Space / K / T / L / R still work after one.
- [ ] **FREE MOVE:** pad or keyboard input doesn't press a panel button while you're moving the player.

## Contact on the motor ragdoll (2026-11-10, branch `update`)

See `docs/ANIMATION_RAGDOLL_AUDIT.md` ("Contact on the motor ragdoll").
The animation viewer's CONTESTS tab has a CONTACT panel (B's pace, both
staminas) and reads out what the real tackle decided.

- [ ] **Running into someone:** both torsos give and come back; nobody looks frozen or rubbery. Head-on at a sprint should look like a real knock, a brush hardly anything.
- [ ] **A tackle that breaks:** the carrier rocks forward over the grab and runs on with the ball still in their hands; the tackler is jerked after them.
- [ ] **A held-up tackle (AI Slides, ball-ups):** both stay on their feet but visibly take it; the pair slides on a metre or two instead of stopping dead.
- [ ] **Held-up stand, bump-miss stumble, ruck stagger:** the legs come back under the body rather than staying frozen mid-stride.
- [ ] **Contested marks:** bodies meeting in the contest jolt each other; the catcher's hands stay on the ball.
- [ ] **No snaps:** nothing jerks at the end of a knock (physics fades out over 0.2 s); watch the waist for any gap between shirt and shorts.
- [ ] **Stamina:** late in a long sprint, a knock should look looser than the same knock fresh. Is that noticeable, and is it wanted?
- [ ] **The catcher flung by the ball (fixed):** a fast kick into a pack no longer launches the player who catches it.
- [ ] **Frame rate:** a crowded contest (several knocks at once) doesn't hitch. Each player builds their ragdoll (~1-1.5 ms) on their first knock.

## Build 7 shoulders, idle and the character screen (2026-11-09, branch `build7-polish`)

See `docs/BUILD7_MODEL.md` ("Shoulders, arms and idle").

- [ ] **Build 7 body:** square shoulders that run into the arms, slimmer arms and elbows, a V from chest to waist; it should read closer to Build 6's build.
- [ ] **Armhole edge:** the trim band round each armhole reads as the guernsey's edge at match distance and doesn't flicker when the arms swing.
- [ ] **Raised arms (marks, spoils):** the shoulder cap lifts with the arm; nothing pokes through on top of the shoulder.
- [ ] **Standing idle (Build 7):** arms hang relaxed at the sides with a slow breath, at stoppages and on the character screens; no A-pose.
- [ ] **Tackle on a standing player (Build 7):** the ragdoll starts cleanly from the arms-down idle (no arm snap on the first frame).
- [ ] **CHARACTER screen:** the player stands on Field 1 (the park) under the match sky, centred right of the card; ATTRIBUTES / APPEARANCE tabs switch with Tab / Y or a click; the hint strip is readable.
- [ ] **APPEARANCE zoom:** the whole player, head to boots, is in frame (Career's Create/Edit screens got the same framing).

## Contact (2026-11-09, branch `build7-polish`)

Both builds; see `docs/ANIMATION_RAGDOLL_AUDIT.md`'s Phase 3 section.

- [ ] **Running into a player head-on (no tackle):** both rock back a few degrees and get their hands up to each other, then settle within a second.
- [ ] **Shoulder to shoulder at a sprint:** a small sideways sway on contact, no buzzing while you stay pressed together.
- [ ] **Glancing bump and contest nudge:** the one bumped staggers away from the hit; the nudger rocks back a little.
- [ ] **Ruck shove against the AI:** both ruckmen rock off the contact.
- [ ] **Sway size:** 6° on a head-on jog and up to 18° on a hard knock feel right (PlayerAnimation "Contact reaction").
- [ ] **Build 7 run, arms:** the elbows now point a little differently in the swing (fitted to the ragdoll's elbow); check the swing still looks natural.

## Mark prompt (2026-11-09)

- [ ] **Uncontested chest mark:** the prompt shows (A) from the start, and holding (A) on the ring takes it.
- [ ] **Contested or high ball:** the prompt still shows (Y), and the ring times the leap.

## Build 7 motion (2026-11-09, branch `build7-polish`)

Build 7 only; see `docs/ANIMATION_RAGDOLL_AUDIT.md`'s 2026-11-09 section.

- [ ] **Walk:** a player walking into position plants each foot; no sliding, no shuffling jog.
- [ ] **Jog and sprint:** feet stay put on the turf, the hips turn and the shoulders counter-turn, arms swing evenly.
- [ ] **Accelerating from a stand to a sprint and stopping:** no scissoring or pop between walk, jog and run.
- [ ] **Cuts at a sprint:** the run stays readable through a 90° cut (the bank is unchanged).
- [ ] **Smother dive:** the diver pushes up and runs on, no snap upright at the end.
- [ ] **Tackled (canned and the ragdoll get-up):** the knees never flip to the other side.
- [ ] **Running marks and bounces:** the legs keep the new stride under the catch and the bounce.
- [ ] **Tackles on Build 7:** the first frames of the fall don't snap, and the forearms don't flick (fixed in Phase 3; the hand-off now matches Build 6).
- [ ] **Turning on the spot:** still spins over idle with sliding feet (not fixed yet).

## Build 7 polish (2026-11-08, branch `build7-polish`)

Pick Build 7 on the CHARACTER screen's MODEL row first (Build 6 stays the
default). See `docs/BUILD7_MODEL.md`.

- [ ] **Overall look, chase camera:** a quick-play match reads as athletic AFL players, not mannequins.
- [ ] **Full-side camera:** you can tell the teams apart at a glance, and the guernsey reads as the main colour.
- [ ] **Numbers, chase camera:** each player wears their own number (1-18 by team slot), crisp, the right way round.
- [ ] **Numbers at distance:** they fade out cleanly far away; no shimmer or crawling digits.
- [ ] **Number colour:** dark on a light guernsey, off-white on a dark one; try a mid-tone custom kit near the 0.55 split.
- [ ] **Career match:** players wear their roster numbers, and your player wears the one you chose.
- [ ] **Highlights replay:** bodies in a replay keep their numbers and hair.
- [ ] **Hair:** the colour mix across a team looks natural; nothing pokes through the hair from any angle.
- [ ] **Sprint:** no skin shows at the front of the shorts on a high knee.
- [ ] **Smother dive, tackled, knocked back, takedown:** no skin through the shorts round the crotch or seat.
- [ ] **Marks with arms up:** the shoulders and guernsey yoke hold their shape; no gap at the armpit.
- [ ] **Ragdoll tackles and falls:** limbs, collar and boots stay clean through the fall and the get-up.
- [ ] **Kits:** home, away and a custom kit each recolour every part (guernsey, collar, shorts, socks, boots).
- [ ] **Frame rate:** a full match on Build 7 runs at least as smoothly as Build 6 on your machine.
- [ ] **Character screens:** the preview wears 17 for now (no number is passed to a preview); say if that should change.
- [ ] **Highlights export window:** E / Y or the EXPORT CLIPS button blurs the page and opens the picker; ticking, EXPORT, CANCEL, Esc-to-cancel mid-export and the done message all work with pad, keyboard and mouse, and the files land in `highlights/`.
- [ ] Shoulder push (2026-11-11): run alongside an opponent and lean in — the heavier/fresher one should move the other off their line (~0.2-0.5 m/s), both trunks leaning in. `Tuning.SHOULDER_PUSH_*`; switch off with `SHOULDER_PUSH_ENABLED`.
- [ ] Hands on the body (2026-11-11): in a held-up tackle or a front-on collision the palms should land on the other player's chest, not swing past. `ArmIK`, `PlayerAnimation.CONTACT_HANDS_*`.
- [ ] AI ragdolls you (2026-11-11, 6T): let an AI Slide-tackle you while carrying; a winning sling should put you down on the ragdoll, a stand should hold you up on physics. AI-v-AI tackles stay on clips. Watch how often it fires.
- [ ] AI-v-AI ragdoll tackles (2026-11-11): watch AI Slides on each other; slings should fall on the ragdoll, stands fight on their feet, holds wrestle. Check frame rate with many at once; `Tuning.TACKLE_RAGDOLL_AI_V_AI` turns it off.

## Highlights v2 (2026-11-11)

Needs a real match (or the generator) and the Highlights screen. See `docs/HIGHLIGHTS.md`.

- [ ] **Type toggles:** keys 1-8 (or a click) switch goals, behinds, marks, tackles, bumps, long kicks, rucks and general play. An off type disappears from the list and is never exported; on ticks its best few. The counts look right and the choices are still there after a restart.
- [ ] **Tackles reach an export:** play a half, tick TACKLES, export: `NN_tackle_16x9.avi` clips exist, filmed from behind the tackler. Goals and marks no longer crowd them out of the list.
- [ ] **Third-person camera framing:** behind and above the kicker / marker / tackler, looking the way they run, like the match's chase camera. Check it holds on a turn, when the player stops, and when the ball is in the air. `ReplayStage.THIRD_*`.
- [ ] **Third-person in 9:16:** the narrow frame still holds the tackle (`THIRD_FOV_PORTRAIT`).
- [ ] **Camera pick:** in the export window left / right on a type row changes that type's default, on a moment row changes that moment's camera; both stick.
- [ ] **Format row:** 16:9 only renders roughly half the frames of both shapes (the count line says how many), and no `_9x16` files appear.
- [ ] **General play:** switch it on; clips of a 3+ disposal chain or a bouncing run read as a passage of play, not a random cut. Say if the lead-in is too long or short (`GENERAL_*`).
- [ ] **Goal camera after the score:** the broadcast camera stops following the ball a few metres past the posts and holds, instead of chasing it into the trees or swinging to the centre.
- [ ] **End-on camera:** stays inside the boundary fence on a goal at the far end.
- [ ] **Cancelled export:** cancel part-way; the clip being rendered is in moments.json with `"complete": false` and a smaller `frames`.
- [ ] **Generator** (`scenes/dev/highlight_generator.tscn`, windowed, `--fixed-fps 60`): a run exports goal / mark / tackle clips from mixed cameras into `highlights/generated/`; the footage reads as AI play, and moments.json says `"footage": "generated"`, `"mode": "ai_vs_ai"`.
- [ ] **Full-match video** (export with FULL MATCH VIDEO on): `match_16x9.mp4` plays the whole match with breaks cut; say whether the cuts after a goal and before a bounce come too early or late (`DEAD_KEEP_AFTER` 2.5 s, `DEAD_KEEP_BEFORE` 2.0 s, `DEAD_MIN` 4 s), and whether broadcast-only reads well for a whole match.
- [ ] **Full-match record cost:** play a full human match with full-match recording on; no new hitches (it writes ~270 KB/s to `highlights/_recording/`).
- [ ] **Cancel the full render:** cancel during quarter 2's render; the folder keeps `match_q1_16x9.mp4`, `match_video.json` says `"complete": false`, and no `.partial` file is left.
- [ ] **MATCH view** (Highlights screen, T / View): the full match plays with breaks cut; clicking and dragging the timeline seeks; ↑ / ↓ land on each moment's band; the ticks line up with what you see (a goal tick as the ball goes through). Say if the timeline is too busy or the tick colours don't read.
- [ ] **Cameras on the timeline:** in the MATCH view, ← / → inside a band changes that moment's camera (its letter changes), outside changes the match camera; export and check `match_16x9.mp4` and `highlight.mp4` use them, cut cleanly at each band, and the third-person shots follow the right player.
- [ ] **Export window (2026-11-17):** one row per type with its clip count and length, the clip-files row, EXPORT; an export makes `match_16x9.mp4` (dead time cut) and `highlight.mp4` (only the ticked types, in match order). Say if anything still reads as duplicated or out of order.
- [ ] **Idle life:** standing players breathe, shift weight foot to foot, turn their heads to the ball; arms and chest swing and settle when a player pulls up or takes off ("jelly"). Say if it's too much, too little or too in-step (`IDLE_*`, `JELLY_*` in player_animation.gd). Tackles should look exactly as before (the layer is off within 3 m of an opponent).
- [ ] **Shot chips:** after a mark in range only "Y · GOALS" shows bottom right, not "Set Shot for Goal" as well.

## Playtest 2026-11-18 follow-ups (branch `update`)

- [ ] **Switch at the opposition's free kick:** on the mark, one switch press goes to the next nearest teammate (it used to do nothing when you were the nearest).
- [ ] **Intercept mark:** a teammate's intercept mark puts you on him every time (FULL TEAM).
- [ ] **Goal prompt:** after a mark in range the bottom-right shows the small "[Y] Goals" key chip, not a brown box; once accepted, "[LT] Aim [RT] Kick". Same in Career.
- [ ] **Mark cue:** bigger (CUE_SCALE 0.88), ring lead 2.4 s, the dimmed incoming badge from 18 m (was 12) and more visible; say if it's now early enough.
- [ ] **HUD STYLE > BALL DROP:** OFF / CHEVRON / RING, colour, size.
- [ ] **Animation viewer MARK DELIVERY:** SAFE shows A, RUN X, AGGRESSIVE Y; CONTESTED with Opponents 1-5 puts them in a line beside the marker, facing his way.
- [ ] **PLAY ON call:** catch a kick that isn't a mark (under 15 m, touched, or off the ground): the banner says "PLAY ON — <why>". Tell me if a clean 15 m+ kick taken on the full is ever called play on: that would be a real bug.
- [ ] **Broken tackles:** glancing or slow tackles (from the side, little closing speed) now break more often (Lunge break at p ≥ 0.4, Slide ≥ 0.85); the tackler is pushed back and stumbles (recoil 0.9). Hard tackles still always hold.
- [ ] **Main menu backdrop:** the montage shows your Settings oval (Field 1 or 2), five slow low shots in warm late light; no shot clips through the fence or a player. Title, subtitle, corner tags, CHARACTER divider and the W A S D / ENTER / C keycaps match the reference; text stays readable on every shot.
- [ ] **X is the Lunge only** (the X smother was taken out again: it clashed with the slide tackle). RB smothers a kicker lining up.
- [ ] **RB intercept:** with no kicker to smother, RB as an opponent's handball passes within ~3 m steps onto its line with arms out and takes it if it comes within reach; mistimed, it goes by. Not a mark (it's a handball).
- [ ] **LT shepherd stance:** hold LT without the ball: low crouch, arms out, the body keeps facing the same way while you move any direction (no flip), at 4.2 m/s; feet stay on the turf. A tap of LT still spoils a ball in reach. Keyboard has no spoil key yet (remap one to try it).
- [ ] **Slide sling tackler** (animation viewer CONTESTS > Slide, and a B sling in a match): quick grab-and-throw; he steps into the carrier, his trunk gives on the hit, he plants within ~0.6 m and stands where he tackled (no sliding on flat feet, no running off). The carrier's fall is unchanged. Watch the clip's last 0.3 s: its feet still slide back to stance (authored clip).
- [ ] **Full Game pregame:** your oval behind the panels; cards show icons with no arrows (chevrons only while a card is open), padlocks over locked cards (YOUR POSITION unlocks on 1 PLAYER); the shape badge beside the board changes with FORMATION / PRESSURE; it hides while the CAMERA card shows its preview.

## Build 8 player model (2026-11-20, docs/BUILD8_MODEL.md)

Pick `8THBUILD` on the CHARACTER screen's MODEL row (it isn't the default).

- [ ] **Look against the reference** (`docs/review/8thbuild/reference_vs_build8.png`): the loose guernsey worn over the shorts, the wide sash, the black collar, socks at mid-calf, the hair and the face, close up and at match distance. Say what's still off.
- [ ] **Sash colour:** it takes the trim colour (dark on a light guernsey, off-white on a dark one); no team has its own accent colour yet. Say if you want an accent picker on the CHARACTER screen or per-team accents.
- [ ] **Number on the back:** the sash stops at a plain panel round the number. Say if that reads as a real guernsey, on your kit and the away kit.
- [ ] **Boots in kicks and falls:** the boot keeps its shape as the foot points and the sock bends above it (no rubbery boot). Say if the kink at the collar shows.
- [ ] **Smother dive:** the guernsey hem across the seat reads as a hem, not a stray line.
- [ ] **Loose guernsey in play:** the hem stays over the shorts in sprints, marks, tackles and falls; nothing of the shorts comes through it.
- [ ] **Diagonal runs and falls:** no skin should show through the shorts' hem when you run on the diagonal (a few-millimetre sliver at the inner hem is possible), in a big tackle takedown or when you're knocked back.
- [ ] **Turnaround pass (2026-11-21), against `docs/review/8thbuild/turnaround_vs_build8.png`:** the shoulders read as one line (neck, strap, the round deltoid, down the arm) with no join where the arm meets the guernsey; the V-neck, the deep armholes and the longer, boxier hem; slimmer thighs. Say what's still off in front, side and back.
- [ ] **Shoulders in play:** marks, hit-outs and handballs (arms up and across) don't open a gap or show a black sliver at the armhole's top; the strap stays on the shoulder.
- [ ] **V-neck in tackles and falls:** with the head thrown back or the body curled, the skin in the V stays under the binding (nothing of the guernsey's inside shows).

## AI goal kicking (2026-11-21, `ai_brain.gd` shots; `scripts/dev/goal_kick_check.gd`)

- [ ] **AI shots in range:** an unpressured AI forward inside ~40 m slows, squares up to goal and kicks; most go through, some are behinds (each player's own kicking accuracy still adds error). Say if it's now too accurate, or the square-up is too slow and gets them caught (`AI_SHOT_TURN_FRAMES` 8, `AI_SHOT_HOLD_GAIT` 0.3).
- [ ] **AI from 45 m+:** it passes forward or runs on instead of a shot that can't make the distance.
- [ ] **AI snap under pressure:** a quick kick at the goal's centre with the power for the distance, not a dribbled 40% kick.

## Marking cue in the world, and the marking pack (2026-11-24)

- [ ] **Marking cue:** no button disc over the picture any more. A thin ring in the tier's colour sits on the turf round your player's feet, a second ring closes in across the grass and lands on it at press-now (it goes solid), and the letter (A / X / Y) floats over the head. Say if it reads in a match from the broadcast and chase cameras, and if the letter is big enough (`WORLD_*` in `mark_prompt.gd`). The (A) green ring on green grass is the one to check.
- [ ] **Animation viewer, CONTESTS > MARK DELIVERY, CONTESTED, Opponents 2-5:** the opponents start 5-8 m out from different sides, run in, and leap up and forward into the pack a beat apart; the best-placed hands take it (B or an opponent: the readout says PACK MARK), and the bodies that met in the air tumble on the ragdoll as they come down; whoever took the mark stays up. Say if the run-ins, the pack or the fall look wrong (`PACK_*` in `animation_viewer.gd` and `tuning.gd`).
- [ ] **Marking packs in matches:** an AI now leaps (Y) for a contested mark (an opponent near the ball) instead of only holding A (`AI_MARK_PACK_LEAP`). Two bodies that meet in the air going for a mark, yours included, both tumble on the ragdoll as they come down; the one who marked it keeps their feet. About one pack fall every two minutes in an all-AI match. Say if it's too often, too rare, or the AI's leaps cost it too many marks (`PACK_RAGDOLL_IN_MATCHES` turns the falls off).

## Build 6 rework (2026-11-24, docs/BUILD6_REWORK.md)

Pick `6THBUILD` on the CHARACTER screen's MODEL row.

- [ ] **Your design kept:** it should still read as your model (shirt caps, shorts, boots, head, the shoulder flow), with the new hands, face, hair, sash, number and sock bands on top. Say anything that changed more than you wanted.
- [ ] **Hands:** close up in the idle and in a mark; the wrist join reads as one arm into one hand.
- [ ] **Idle:** arms hang straight down beside the thighs, standing tall; nothing pokes when the character screen loops it.
- [ ] **Shoulder cap in play:** the shirt's cap folds out a little behind the shoulder with the arms down; say if it shows at match distance.
- [ ] **Tackles and falls:** no skin through the shorts; a centimetre of shoulder may show past the cap in a tackle.

## Highlight cameras and the match zoom (2026-11-24, docs/HIGHLIGHTS_AUDIT.md)

- [ ] **Auto camera, goals:** export a match: each goal shows the kick side-on, the flight, then cuts behind the posts with the ball coming through. Say if the cut is too early or late (`POSTS_CUT_DIST`, `POSTS_LEAD_FRAMES` in `replay_stage.gd`) or a high kick is mostly sky.
- [ ] **Auto camera, marks/tackles/bumps:** low and side-on, players big; nobody standing in front of the contest. Say if it's too tight or too wide (the export window's CAMERA FRAMING row: WIDE/STANDARD/CLOSE/TIGHT).
- [ ] **No jank:** no jolts inside a shot, no camera inside a tree or a player, no cut that feels random.
- [ ] **Goal tails:** in highlight.mp4 each goal now runs ~1 s longer after the score (the celebration isn't cut).
- [ ] **Match zoom:** pregame and pause CAMERA ZOOM go from WIDE 60% (50% min) to TIGHT 250% (300% max) and agree with each other; Enter in the pause menu jumps between the named presets. On Full-Side the far wing no longer shrinks players to dots: say if the far side is now too tight to see team-mates (`CAM_FULL_SIDE_MIN_SUBJECT`).
- [ ] **3rd person at 300%:** the camera stops 2.2 m behind you (`CAM_CHASE_MIN_ARM`); say if that's too close.
- [ ] **Ranking by camera (2026-11-25):** on the Highlights page each row shows `CAM nn` after a few seconds and the list re-sorts; the card explains the rank. Say if the order feels wrong (a clear close moment below a distant one), or the re-sort while you're browsing is annoying. Weights are `SIZE_POINTS` etc. in `highlight_visibility.gd`, `RANK_FLOOR` how much the camera can cost a moment.

## Build 8 side-by-side pass (2026-11-25, docs/BUILD8_MODEL.md)

Pick `8THBUILD`. Compare with `docs/review/8thbuild/turnaround_vs_build8.png`.

- [ ] **Hands and face** close up on the CHARACTER screen: real fingers, a nose, lidded eyes, lips, ears.
- [ ] **Idle:** arms straight down, standing tall; the bigger deltoids don't catch the guernsey's armhole.
- [ ] **Socks and boots:** sock top below the calf with the band under it; shorter boots with a high collar. Say if the boots now look too short in a kick.
- [ ] **Smother dive:** one sock vertex can show ~7 mm through the boot for a frame.
- [ ] **Elbows (arms pass):** in runs, handballs and marks the elbow rounds over, no point or pinch behind it.
- [ ] **Side on (arms pass):** the arm hangs down the middle of the torso, palm to the thigh; the chest, neck and calves read as deep as the reference's.
- [ ] **Side on (third pass), against `docs/review/8thbuild/side_close_vs_build8.png`:** the shoulder reads as one piece from neck to deltoid to arm, the neck runs into the head, the guernsey fits like a singlet. Say what's still off.
- [ ] **Marks and hit-outs:** the top of the shoulder (now partly on the clavicle) stays round with the arms up; no crease under the strap's end.
- [ ] **Armholes (fourth pass):** the singlet's armhole curves in across the chest and the shoulder outside it is skin that the arm grows out of, front, side and back. In marks and tackles, no guernsey shows through the shoulder's skin and the binding stays on.

- [ ] **3rd-person camera, automatic view (2026-11-25):** don't touch the right stick: the view should swing in behind where you run and toward a kick coming down, never snap or wobble, and not spin round if you jog back toward it for a second. Look around, let go: about a second later it eases back. Hold the stick to the side while it swings: you should keep running straight, not curl. Run past posts, the fence and trees: the camera doesn't jump in for posts or fences; it eases in for big scenery and back out slowly. Numbers are `CAM_AUTO_*` / `CAM_FOCUS_SMOOTH_*` / `CAM_COLLIDE_*` in tuning.gd.
- [ ] **Auto-switching (2026-11-26):** on an opposition kick, control goes to whoever is nearest where the shadow says it comes down, not someone near the kicker. If you're already running at the drop (stick held), or you switched by hand in the last 2.5 s, it leaves you alone. Try it on ASSISTED and FULL, in 3rd person and broadcast. Tunables: `AUTO_SWITCH_*` in tuning.gd.
- [ ] **Broadcast flick switching (2026-11-26):** let the right stick go hard: the rebound must not switch you the other way; a deliberate flick still switches. `FLICK_REBOUND_*`.
- [ ] **Cameras on a switch (2026-11-26):** 3rd person glides to a nearby new player (cuts only past 30 m), and moving the right stick during the swing round takes the camera straight away. The view now waits 1.6 s after your look before it comes back. Broadcast pans smoothly on a switch and leads a kick toward its drop.

## Get-ups, marking packs, LT shepherd (2026-11-26)

- [ ] **Get-ups (Builds 6, 7, 8):** after a tackle or fall, face down the player plants both hands, pushes up, brings a knee through and stands; face up they sit up on their hands, rock onto their feet and stand (`docs/review/getup/getups_build8.png`). No clipping up through the turf. They take ~1 s to get up now (was ~0.5 s): say if that's too long in play.
- [ ] **Marking packs:** soft contacts in the air (a standing pack, the heavier player) land on their feet with a nudge; hard ones (running into the pack, high up) still go down. Say if too many or too few fall (`Tuning.PACK_KEEP_FEET_KNOCK`).
- [ ] **LT shepherd:** arms straight out like a T, elbows straight, standing and moving; feet wider once moving (`docs/review/getup/shepherd_t_build8.png`).


## Build 8 motion pass (2026-12-03, archived BUILD8_ANIMATION_AUDIT.md)

Pick `8THBUILD`. Before/after strips: `docs/review/8thbuild/motion_before.png` and `motion_after.png`.

- [ ] **After a kick, handball, miss or hit-out:** the arms come back down to hang beside the body, with no swing out to the sides as the player returns to standing or running.
- [ ] **Elbows:** in handballs (the wind-up), kicks (the balance arm swung back), hit-outs and tackles, no elbow ever bends backwards or twists. Say if any arm now looks stiff or the elbow points somewhere odd (the solver may swing the elbow a long way round to keep it bending forward).
- [ ] **Get-ups:** face down, the knee kneels on the grass (it used to sink into it) and the body no longer bobs as it rises. Face up, the hands push off the top of the turf.
- [ ] **Kick start:** no little hop as the player steps into the kick.
- [ ] **Tackles (X grab, held, takedown) and AI falls:** arms look the same as before, but smoother at the end; tackled players' backsides sit on the turf, not in it.
- [ ] **Model, against `docs/review/8thbuild/front_close_vs_build8.png`:** a slimmer deltoid insertion, a biceps peak, the forearm tapering to the wrist, a thinner armhole trim and a thicker neck. The armhole stays cut in (decided 2026-12-04).

## AI goal kicking misses, pre-PR audit (2026-12-05)

- [ ] **AI set shots:** an AI forward now misses some: almost never from 15-25 m, about one in three from 35 m, about half from 45 m, more under pressure and with a poor kicker. Say if it's now too wasteful or still too accurate (`AI_SHOT_AIM_SD_*` in tuning.gd).
- [ ] **No pocket shots:** an AI carrier deep in a pocket or near the boundary passes or works the ball in instead of shooting from a tight angle (`AI_SHOT_MIN_MOUTH_DEG`, 5 degrees of goal mouth).

## Showcase pass (2026-12-07)

- [ ] **Fresh install shows Build 8:** move `character_profile.cfg` and `career_profile.cfg` aside, start a match and the CHARACTER screen: players wear Build 8, not the placeholder primitives. Restore your saves afterwards.
- [ ] **Downed capsule (2026-12-07):** after a tackle, a player lying on the turf no longer has an invisible standing body: the ball bounces off the body that's there, and a leaping marker or a runner's upper body isn't stopped over them. You still can't run through the body at ground level. Say if anyone sinks into a lying player or pops at the get-up's end (`TACKLE_DOWN_CAPSULE_HEIGHT` 0.7, `_DELAY` 0.35 s).
- [ ] **Slow motion (2026-12-07):** export window > SLOW MOTION (off by default). Export a match with it on: each goal, behind, mark, tackle and bump slows (0.6x, then 0.3x for about 0.75 s around the score, catch or hit, then back). Does the stepped ramp read as slow motion or as a stutter? Is 0.3x too slow, and is the lead-in right (`HighlightTable.SLOWMO_ZONES`)? Headless: the video comes out 3-7% longer on four real recordings, with every range tiling and no frame out of order. The video tool must read `keep[].speed` (docs/HIGHLIGHTS.md).
- [ ] **Export quality and blur (2026-12-07):** export window > VIDEO QUALITY HIGH (CRF 16, "slow": slower encode, cleaner picture; check it against FAST on a goal clip and the file size) and BLURRED BACKGROUND (close side-on shots go soft behind the player; broadcast wide shots stay sharp). Does the blur help or look like a fake miniature? Does the window still fit on screen with its four new rows (`HighlightTable.DOF_*` for the look)? Not seen by me: headless has no renderer.
- [ ] **MATCH SETUP button (2026-12-08):** on the side-select screen there is a MATCH SETUP button beside the toggle; click it, press A/Enter on it, or reach it with the D-pad (left/right from the toggle, down from the squad). It goes to the pregame screen. The hints bar should read sensibly on each stop.
- [ ] **Pregame camera zoom (2026-12-08):** on the full-game pregame screen, go to the CAMERA card with the D-pad and press up/accept: left/right now change the zoom with the preview updating, B/up/down leaves. The hint bar names the controls.
- [ ] **Ruck camera swing-back (2026-12-08):** tap the ruck as the ruckman, then take control of a runner: the chase camera swings round behind the player (the same pan as after a switch) instead of staying side-on. Moving the right stick cancels the swing.
- [ ] **AUTO SWITCH (2026-12-08):** settings > AUTO SWITCH OFF: play a full match and control must never move except when you press switch (gathers, marks and kicks by teammates leave you where you are; the stoppage hand to the ruckman still happens). ASSISTED: control follows a teammate's gather or mark and moves after kicks. FULL: as ASSISTED, sooner, and after an AI teammate's kick.
- [ ] **Highlights only by default (2026-12-08):** export a full match's highlights with the new ALSO EXPORT THE FULL MATCH row left off: it finishes in a fraction of the old time, highlight.mp4 still has every goal, mark and tackle with its lead-in and tail, and match_video.json says highlights_only. Turn the row on and export again: the whole dead-time-cut match renders as before.
- [ ] **Animation LOD (2026-12-08):** play a full match, then in FULL SIDE and in chase look at players far from the camera (35 m and 70 m): they should run and turn normally, with no stutter you can see and no pose pop as they come closer or get involved in play. Windowed 1080p p95 frame went from about 23-24 ms to 16-19 ms in a scripted run. `Tuning.ANIM_LOD_ENABLED` turns it off to compare.

## Body Lab (2026-12-08, dev tool, docs/MOTOR_CONTROL_AUDIT.md Phase 1)

- [ ] **Opens and reads:** animation viewer > BODY LAB. A Lunge from the right on two running players plays on its own, the camera sits side-on to the hit and keeps the pair in the clear space (right of the panel, above the plots), and the menu scrolls rather than running off a short window. Say what is hard to read.
- [ ] **Transport:** Space plays and pauses, `.` steps exactly one tick (watch the TICK card go up by one), STOP BEFORE CONTACT then `.` is the tick of the hit, 0.1x and 0.25x slow it. Headless says a step is one physics tick; what I can't judge is whether the animation looks right one tick at a time.
- [ ] **Review:** pause, press `,` several times or click/drag in the plots: the bodies go back to what they were doing (the skin, not just the lines), and Space or `.` carries on from where you left it. Say if a pose looks wrong or the live end doesn't resume cleanly.
- [ ] **Balance overlay:** the green or red plate under the planted feet, the diamond (where the body is heading) and the cross with its drop line. Standing and still, the diamond should sit inside a green plate; at a run it is red by nature. Does the plate go red when a standing body is pushed past its feet? (POKE, CHEST, 260-420 N·s from the front.)
- [ ] **Plots and the reference:** PIN RUN, then change TACKLER weight, a gait, or 60 / 240 Hz: the grey line is the pinned run lined up at the contact. EXPORT writes `user://body_lab/<id>_<hz>hz.json`.
- [ ] **Poke:** POKE with HEAD, CHEST, HIPS, THIGH and WHOLE-BODY FALL, from front, side and behind. A chest push of 420 N·s on a standing player leans them only about 3 degrees at full tone: is that the stagger you expect, or too stiff? (This is the existing knock model, shown honestly.)

## Marking pass (2026-12-08)

- [ ] **Mark cue toggles:** settings > HUD style > MARKING: MARK CUE (A / X / Y) and TIMING RING each switch off on their own. With the ring off there is no closing circle and no "now" pulse in the pad; with the letter off the A/X/Y letter is gone; both off hides the cue. Catching a mark must not change either way (display only).
- [ ] **Animation viewer, MARK DELIVERY > YOU PLAY:** pick a tier (A / X / Y or AUTO) and press it with the real controls (stick steers, A hold, X tap, Y jump) while watching the ring. CUE LETTER and TIMING RING buttons hide each half of the cue. CONTESTED / OPPONENTS still run the real contest. The result line should read as it does in a match.
- [ ] **Contested marks (2026-12-08):** MarkContest now weights timing (4.0) and position (3.5) above height (2.0) and body (1.0). In a pack, a mark you time in the ideal window and take with the ball nearer your hands should beat a late or off-line leaper. A leaper who is as well timed and placed as you should still out-mark a grounded hold. Tell me which way it is still unfair.
- [ ] **Mark vibration (2026-12-08):** a catch is a firm thump on the pad (0.45 / 0.85 for 0.22 s); a mark taken with other players in the contest is longer and harder (0.7 / 1.0 for 0.38 s). Check both are felt and distinct from a miss and from the kick.
- [ ] **Y jump buffer (2026-12-08):** press Y a touch early on a fast kick (ball 8 m or more out): the jump now waits up to 0.30 s for the ball to come into range instead of 0.12 s, so it goes when the ball arrives rather than being dropped.
- [ ] **Y leap keeps its pace (2026-12-08):** jump for a mark on the run, then at a jog: you should travel on through the air at the pace you left the ground with, and land still moving (before, a sprinter lost 1.9 m/s in the air and a jogger over half their pace, so the leap felt like it stalled). Standing leaps are unchanged. `Tuning.MARK_LEAP_KEEPS_MOMENTUM` false brings the old drag back. Check you do not now overshoot the ball on crossing deliveries.
- [ ] **AUTO SWITCH OFF, round two (2026-12-08):** with it OFF in FULL SIDE, nudging or flicking the right stick must no longer move control (it did: a bare flick switched in the wide view); you switch only with the switch button (D-pad left / Tab, tap or hold + flick) or LB on defence. The hand to the ruckman at a ball-up or throw-in no longer happens either. Play a whole quarter in FULL SIDE and in 3RD PERSON with it OFF and note any switch you did not ask for, and what you were pressing.

## Lead passes and the pass target (2026-12-09, `PassLead`)

- [ ] **Pass target ring:** carrying the ball, a ring appears under the teammate your next handball (left stick, or the way you face if it's neutral) or kick (the aim, in stance) goes to. When he is running, a diamond and a line show the point it is aimed at, ahead of him. Settings > HUD STYLE > PASS TARGET switches it off and picks its colour. Say if it flickers between two teammates, or if the diamond is somewhere that isn't where the ball goes.
- [ ] **Handball assist:** tap handball with the stick roughly at a running teammate (inside about 28 degrees): the ball goes to where he is running to, not behind him. Point well off every teammate and it goes where you pointed. `PASS_ASSIST_HANDBALL_BLEND` is how far it turns (0.85; 0 is the old stick-only handball). Is it too sticky, or still missing runners?
- [ ] **Kick assist (gamepad):** in stance, aim at the space a runner is heading into: the aim line pulls onto the diamond. Power stays yours: set it off the landing ring so the ring meets the diamond. Before, the pull went to where the receiver stood, so a runner was always kicked to behind.
- [ ] **AI passes:** teammates' passes to a runner land in front of him (and a short kick no longer flies 30 m: it is charged to the distance). Watch a full match for passes that still go behind or over the runner's head, and for any that now go to the wrong teammate. `Tuning.PASS_LEAD_ENABLED` / `AI_PASS_LEAD` false put the old aim back for a side-by-side.
- [ ] **Lead runs (AI teammates, off the ball):** while a teammate (or you) carries the ball in the open, two teammates break for the space ahead of him, one to each side, and keep running as he does, so there is someone to give it to and passes land in front of them. Watch a full match, and with you carrying: do the runners read as presenting for the ball, or do they look like they are charging off for no reason, run into the opposition, or leave a hole a long way from where the play turns over? `Tuning.AI_OFFBALL_RUNS` false is the old drift; `AI_LEAD_RUNNERS`, `AI_LEAD_AHEAD` and `AI_LEAD_LATERAL` size it.

## Juke and spin (2026-12-09, `Tuning`'s "Juke and spin")

Gamepad: flick the RIGHT stick while carrying and running (arrow tap on a keyboard). Sideways to your run is a juke, back is a spin, ahead does nothing. Every number is an unplaytested feel guess.

- [ ] **Juke beats a tackler you read:** run at a defender who is coming at you, and flick sideways when he is 2 to 5 m out. He should lunge at where you were and miss, and be stunned for it (1.3 s) while you run on. Flick too early (he has time to correct) or at the last instant (he is already on you) and you are tackled as normal. Is the window fair, or too tight to ever hit, or so wide it's a cheat code? `EVADE_SLIP_FROM` and `EVADE_SLIP_TO` are the window, `EVADE_ANGLE_DEG` the cut.
- [ ] **A juke whiff looks like a whiff:** in the headless check a juked tackler is still 0.74 to 0.83 m from you at the closest, so the miss is a near thing. Does the tackler read as grabbing at air, or as clipping through you?
- [ ] **Juke feel:** the cut is 60 degrees in about 0.1 s, then you carry on at 85% pace for 0.3 s and the heading stays where it turned (it does not snap back to the stick). Does it read as a plant and a cut? Is the 1 s cooldown right? The legs blend through a strafe as the facing lags; say if it looks like skating.
- [ ] **Juke won't beat everyone:** a tackler behind you, or one on the side you cut into, still gets you. Try both.
- [ ] **Spin breaks a tackle you can't dodge:** flick back as a tackler arrives (roughly 3 to 5 m out). The body turns a full circle, the path curves away from the nearest defender, and the tackle that lands in the first 0.4 s breaks instead of holding; you keep the ball and keep running at 70% pace. Spin too early or too late and it is half a second of lost pace and a 2.5 s cooldown. Is the spin worth its price? Does the circle look like a spin or like the model turning on the spot (it is the rig turning over a running body)?
- [ ] **Flick versus other right-stick uses:** a flick while you are setting up a kick (LT held) or in any action should not juke. With a defender near and the right stick resting, you should not juke by accident when the camera or aim moves it.
- [ ] **Disposal out of a juke:** juke, then handball or kick straight away: the juke ends and the disposal goes. After a spin, check the ball still goes where you aimed.

## AUTO SWITCH and the switch buttons (2026-12-09, `Settings.AutoSwitch`)

Definitions are on the settings screen (select AUTO SWITCH and the side panel spells out the three) and in `Settings.AutoSwitch`'s comment. The headless check (`scenes/dev/switch_check.tscn`) proves the rules; these need your hands.

- [ ] **OFF is OFF:** settings > AUTO SWITCH OFF, SWITCH PLAYER on L3 (or anything). Play a quarter in 3RD PERSON and one in FULL SIDE, moving the camera with the right stick, tapping LB, using bump and snap. Control must move only when you press SWITCH PLAYER (or hold it and flick). Headless: 0 automatic switches in 120 s with 78 stick flicks and 29 LB taps in both cameras. If it still moves, note what you pressed and what the ball was doing.
- [ ] **Your binding wins:** after rebinding SWITCH PLAYER, the old button (D-pad left) does nothing, and LB does nothing.
- [ ] **ASSISTED, offence:** you are always on the ball carrier. A teammate gathers or marks: you jump to them. You kick and the ball is in the air: you stay on the kicker, with no switch to the contest or the receiver, until a teammate has the ball.
- [ ] **ASSISTED, defence:** nothing moves you (you switch by hand), except a centre bounce, ball-up or throw-in sends you to the ruckman. Does the missing defence help hurt?
- [ ] **FULL, defence:** when they have the ball, you are on your player nearest their carrier, and on the nearest to a loose ball; it should not flip between two defenders at about the same distance (`AUTO_SWITCH_DEFENCE_MARGIN` 3 m) or jump away within 2.5 s of a switch you made. Too twitchy, too sticky?
- [ ] **FULL, kicks:** their kick, or your teammate's: you move to whoever is nearest where it comes down.


## Player shadows (2026-12-11)
- [ ] Full Game, Kick to Kick and a highlight replay show a solid shadow under every player and the ball; no flicker or shimmer on the shadow edges while the camera pans.
- [ ] The ball has a soft shadow on the turf that shrinks and fades as it goes up, and disappears while someone holds it.
- [ ] FULL SIDE camera, opposition has the ball: a bare right-stick flick switches control to the teammate that way (any AUTO SWITCH mode). With your team on the ball, or in 3RD PERSON, the stick alone still switches nothing.
- [ ] Highlights > Export window on a small window: the clip list scrolls (wheel, or ↑/↓ follows the highlighted row) and EXPORT / CLOSE stay on screen.
- [ ] Settings with many rows: ↑/↓ or the mouse wheel scrolls the rows inside the card; the title and hint bar stay put.
- [ ] Play a Full Game with the highlights recorder on and, with a second game open at the same time, check the first one's match video still renders (the second logs "another game is recording" and records moments only).

## Foot planting (2026-12-11, `Tuning.FOOT_PLANT_*`, Builds 7 and 8 only)
- [ ] Stand still and flick the left stick round 90-180 degrees, then jog off and sprint-cut: the feet should step to the new facing (one, then the other) instead of the whole body spinning on sliding boots, and a jog/sprint should show no skating. Pass = no foot slides under a planted boot and no pop in the knees at the start or the stop; if it looks wrong, set `FOOT_PLANT_ENABLED` false.
