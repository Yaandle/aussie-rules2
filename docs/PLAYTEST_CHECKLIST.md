# Playtest checklist

Only what needs a person playing. Triaged 2026-12-11: everything an agent could
run headless was run and moved to the last section; stale lines were dropped.
Tick or strike a line when played; a failure goes back to the doc named in the
line. Numbers in `Tuning` for all of these are unplaytested feel guesses.

Set up once: Settings > AUTO SWITCH **FULL**, SWITCH PLAYER on any button,
`8THBUILD` on the CHARACTER screen (it is the default), Field 1. Play a Full
Game vs AI with a gamepad for most of it; keyboard only where a line says.
About 110 minutes in the order below.

## Menus and UI (about 12 min)

- [ ] Main menu: the backdrop montage shows your Settings oval in five slow, low shots with no clipping through fence or players, and the text stays readable on each.
- [ ] FULL GAME: team select (YOUR TEAM / OPPOSITION can't match) goes to match setup, B goes back; SHOW SQUAD (button, click, T or RB) shows the 18-player table for the row you were on, it fits the card and Down/Up moves in and out of it.
- [ ] Side select has a MATCH SETUP button reachable with a click, A/Enter and the D-pad; it opens the pregame screen and the hints bar reads sensibly on each stop.
- [ ] Pregame: DEFENSIVE PRESSURE LOOSE/BALANCED/TIGHT visibly moves your dots on the board and shows the opposition's outlined dots and marking links, other cards hide them; icons show no arrows until a card is open, locked cards have padlocks (YOUR POSITION unlocks on 1 PLAYER), and the shape badge follows FORMATION / PRESSURE.
- [ ] Pregame CAMERA card: accept it, then left/right change the zoom with the preview updating, B/up/down leaves; pause-menu CAMERA ZOOM runs WIDE 60% to TIGHT 250% and Enter there jumps between presets, matching the pregame.
- [ ] Settings on a pad: A opens HUD STYLE and REMAP CONTROLS and cycles a HUD option; with many rows, up/down or the wheel scrolls inside the card while title and hint bar stay put.
- [ ] REMAP: LB/RB (or Tab) swaps KEYBOARD and CONTROLLER, opening on the device you used; on CONTROLLER, A then any button or trigger rebinds, Start cancels, and the rebind survives a restart; after rebinding SWITCH PLAYER the old button (D-pad left) and LB do nothing.
- [ ] HUD STYLE: BALL DROP OFF / CHEVRON / RING with colour and size; MARK CUE and TIMING RING each switch off alone (letter gone, or no closing circle and no pad pulse) without changing whether a mark is caught; PASS TARGET switches off and picks its colour.
- [ ] Goal prompt: after a mark within 60 m a small "[Y] Goals" chip shows bottom right (no brown box, no "Set Shot for Goal" beside it), Y swings the camera behind you in about half a second and it reads "[LT] Aim [RT] Kick"; Y with no mark in range is still the aggressive mark; same in Career.
- [ ] Call-for-ball cue: call for the ball (A) in single-player control and a small "/ | \" shows under your feet for about a second, big enough to see.
- [ ] CHARACTER screen: the player stands on Field 1 under the match sky, centred right of the card; ATTRIBUTES / APPEARANCE switch with Tab / Y or a click; APPEARANCE frames the whole player head to boots; the hint strip reads.
- [ ] Fresh install shows Build 8 (copy `character_profile.cfg` and `career_profile.cfg` somewhere, delete them, start a match and open CHARACTER, then put them back): players wear Build 8, not primitives.

## Gameplay: carrying, kicking, passing (about 18 min)

- [ ] Fend: carrying, tap RB with nobody near and the left arm goes out straight for about half a second with the ball staying in the right hand; tap it as a defender runs at you from the front and your palm lands on his chest, he is driven back about a metre and you keep the ball. Does it read as a fend and not make breaking a tackle too easy? (A hard square tackle at ~4 m/s+ still holds; a defender already lunging isn't shoved.)
- [ ] Snap / banana: hold LB while kicking; aimed 45 degrees or more across your body to the left it is a flatter, softer snap that hooks left, anything else is a banana that bends a few metres right; the aim arc shows the bend and the ball follows it.
- [ ] Pass target ring: carrying, a ring sits under the teammate your next handball (stick or facing) or kick (aim, in stance) goes to, and when he is running a diamond and line show the aim point ahead of him; it doesn't flicker between two teammates and the diamond is where the ball actually goes.
- [ ] Handball assist: tap handball with the stick roughly at a running teammate (inside ~28 degrees) and the ball goes to where he is running; point well off every teammate and it goes where you pointed. Too sticky, or still missing runners?
- [ ] Kick assist on a gamepad: in stance aim at the space a runner is heading into, the aim line pulls onto the diamond, power stays yours, and the ball lands in front of him when the landing ring meets the diamond.
- [ ] Lead runs: while a teammate (or you) carries in the open, two teammates break ahead to either side and keep running; they read as presenting for the ball, not as charging off, running into opponents or leaving a hole far from play.
- [ ] AI passes in a full match: passes to a runner land in front of him, a short kick no longer flies 30 m, none go behind or over a runner's head or to the wrong teammate (turn `PASS_LEAD_ENABLED` / `AI_PASS_LEAD` off to compare).
- [ ] Juke (hold LB and flick the RIGHT stick sideways while carrying and running, `L` + arrow tap on keyboard; LB needed since 2026-12-17): flick when a charging defender is 2 to 5 m out and he lunges at where you were and misses, stunned 1.3 s, while you run on; too early or at the last instant you're tackled. Is the window fair, and does the miss read as grabbing air rather than clipping through you?
- [ ] Juke feel: the cut is about 60 degrees in 0.1 s, then 85% pace for 0.3 s with the heading staying where it turned; it reads as a plant and a cut, not skating, and the 1 s cooldown is right. A tackler behind you or on the side you cut into still gets you.
- [ ] Spin (hold LB and flick the right stick back as a tackler arrives, ~3 to 5 m out): the body turns a full circle, the path curves away from the nearest defender, a tackle landing in the first 0.4 s breaks and you keep the ball at 70% pace; too early or late costs half a second and a 2.5 s cooldown. Is it worth the price, and does the circle read as a spin and not the model turning on the spot?
- [ ] Right-stick flicks never juke while setting up a kick (LT held) or with the stick merely resting while the camera or aim moves it; a handball or kick straight out of a juke or spin still goes where you aimed.
- [ ] AI forwards shooting: an unpressured forward inside ~40 m slows, squares up and kicks, most go through and some are behinds; is it too accurate, or the square-up too slow so he gets caught? An AI snap under pressure goes at the goal's centre with the power for the distance, not a dribbled 40% kick; an AI carrier deep in a pocket or near the boundary passes or works it in instead of shooting from a tight angle.
- [ ] Free kick for holding the ball or running too far: the awarded player starts on the spot and the man on the mark stands on that exact spot facing him; after any mark or free kick the nearest opponent jogs onto the spot and turns as the kicker walks back (an opponent starting 12 m+ away can still be jogging in). No man on the mark at a goal-square kick-in.
- [ ] PLAY ON: catch a kick that isn't a mark (under 15 m, touched, or off the ground) and the banner says "PLAY ON — <why>"; a clean 15 m+ kick taken on the full must never be called play on (that would be a real bug).
- [ ] Ruck: the hit-out tap leaves at about 6 m/s and first lands about 6 m away (raise `RUCK_HIT_OUT_SPEED` to ~12.6 for the old 15 m if it feels short); tapped to a runner it reads as a tap to him.
- [ ] After the ruck tap, take control of a runner and the chase camera swings round behind the player (the same pan as after a switch) instead of staying side-on; moving the right stick cancels the swing.
- [ ] Animation LOD: in FULL SIDE and chase, players 35 m and 70 m from the camera run and turn normally with no visible stutter and no pose pop as they come closer; `ANIM_LOD_ENABLED` off is the comparison. A full match holds frame rate with many contests at once.

## Marking (about 12 min)

- [ ] Cue in the world: no disc over the picture; a thin ring in the tier's colour on the turf at the player's feet, a second ring closing across the grass that lands and goes solid at press-now, and the letter (A / X / Y) over the head; it reads from broadcast and chase cameras and the green (A) ring is visible on green grass (`WORLD_*` in `mark_prompt.gd`).
- [ ] Incoming cue: a dimmed badge with the closing ring shows ~1.5 to 3 s before a kick comes down near you (from 18 m), brightens into the live badge with no jump in the ring, and the dimmed letter (A, or Y if an opponent is near the drop) rarely misleads. Is it early enough?
- [ ] Uncontested chest mark shows (A) from the start and holding it on the ring takes the mark; a contested or high ball shows (Y) and the ring times the leap.
- [ ] Jump attribute: CHARACTER > JUMPING moves 0.70x to 1.50x; at 1.50 the (Y) leap reads as a big leap, not a float, at 0.70 a small one, and the ring timing feels unchanged.
- [ ] Y jump buffer and momentum: press Y a touch early on a fast kick (8 m+ out) and it goes when the ball arrives instead of being dropped; jump on the run and at a jog and you travel on at the pace you left the ground and land still moving, without overshooting crossing deliveries.
- [ ] Contested marks, human v AI: the better-timed, better-placed player (timing and position outweigh height and body) takes it, the same way every time, a leaper as well placed as you beats a grounded hold, and losing reads as being out-marked, not a dropped input. Say which way it is still unfair.
- [ ] Contested marks where nobody takes it (the better-rated player's hands never reach the ball) look like a spoiled contest, not a ball you had; note how often it happens.
- [ ] AI in packs: AI players leap (Y) for contested marks and still mark often enough around other players without their leaps costing too many marks.
- [ ] Marking packs: two bodies meeting in the air tumble on the ragdoll as they land and the one who marked it stays up; soft contacts (a standing pack, the heavier player) land on their feet with a nudge, hard ones (running into the pack, high up) go down; about one pack fall every two minutes in an all-AI match is not too often or too rare.
- [ ] Mark vibration: a catch is a firm thump on the pad, a mark taken in a contest is longer and harder, and both feel distinct from a miss and from the kick.
- [ ] Mark-timing assist (Settings > HUD STYLE > MARKING > TIMING ASSIST ON): under a kick the game drops to 0.4x about 0.6 s before the press instant and a small graph shows the ball's arc, a window and a dot that goes green in the window; the dot reaches the window smoothly, it starts early enough, and pausing mid slow-down leaves the menus at normal speed.
- [ ] Fist away: in a mark contest tap RB and the ruck-tap leap punches the ball about 9 m/s along the right stick (or on along its line); knee-high balls go under the leap; it reads as a fist, not a ruck palm.
- [ ] Intercept: with no kicker to smother, RB as an opponent's handball passes within ~3 m steps onto its line, arms out, and takes it if it comes within reach (it isn't a mark); mistimed, it goes by.
- [ ] A running mark (X) takes the ball in stride and doesn't let it go past; the contested-mark loser's trunk doesn't whip round as they turn away (known: one sweep row snaps).

## Tackling and ragdoll (about 18 min)

- [ ] Held-up tackle head-on: the pair fights for a second and the better of the hit walks the other back about half a metre, a contest not a slide; from the side they go off diagonally with the tackler swinging round; from behind the carrier drags the tackler on a couple of metres; neither teleports or spins on the spot.
- [ ] Wrestle bodies: feet step the way the pair moves (not sliding), both trunks lean in (14 degrees) and give when overpowered, the hands land on the other player's chest, and the hold ends smoothly with no snap upright or spin; the heavier Career player wins ground.
- [ ] Broken tackles: a tackle that breaks rocks the carrier forward over the grab and he runs on with the ball while the tackler is jerked after him and stumbles; glancing or slow tackles (from the side, little closing speed) break more often, hard ones still always hold.
- [ ] Running into someone with no tackle: both torsos give and come back, hands come up, and they settle within a second; head-on at a sprint is a real knock, a brush hardly anything; sway of 6 degrees on a head-on jog to 18 on a hard knock feels right.
- [ ] Shoulder to shoulder at a sprint: a small sideways sway, no buzzing while pressed together, the heavier or fresher one moves the other off line by about 0.2 to 0.5 m/s; a glancing bump knocks the carrier away from the bumper, not along his run, and the nudger rocks back a little.
- [ ] Held-up stand, bump-miss stumble and ruck stagger: the legs come back under the body rather than freezing mid-stride; ruckmen rock off a ruck shove against the AI.
- [ ] No snaps: nothing jerks at the end of a knock (physics fades over 0.2 s) and there is no gap between shirt and shorts at the waist; late in a long sprint a knock looks looser than fresh, and you want that.
- [ ] A fast kick into a pack no longer launches the player who catches it, and the catcher's hands stay on the ball when bodies jolt in a contest.
- [ ] X is the Lunge only (no X smother), RB smothers a kicker lining up, and a Slide sling (B) is a quick grab-and-throw: the tackler steps into the carrier, his trunk gives on the hit, he plants within ~0.6 m and stands where he tackled, and the carrier's fall is unchanged.
- [ ] AI ragdolls you: let an AI Slide you while carrying; a winning sling puts you down on the ragdoll, a stand holds you up on physics. AI v AI tackles (watch a few) sling to the ragdoll, stand fights on feet, holds wrestle, with no frame-rate hit with many at once (`TACKLE_RAGDOLL_AI_V_AI` off for clips).
- [ ] Get-ups (Build 8): face down the player plants both hands, pushes up, brings a knee through (kneeling on the grass, not in it) and stands with no bob; face up they sit up, rock onto their feet and stand; no clipping up through the turf; about 1 s is not too long in play.
- [ ] Downed player: after a tackle the ball bounces off the lying body, a leaping marker or a runner's upper body isn't stopped over them, you still can't run through them at ground level, and nobody sinks into a lying player or pops at the get-up's end.
- [ ] LT shepherd: hold LT without the ball for a T-pose, elbows straight, feet wider while moving, the body facing one way as you move any direction (no flip), 4.2 m/s, feet on the turf; a tap of LT still spoils a ball in reach (keyboard has no spoil key yet).
- [ ] After a kick, handball, miss or hit-out the arms come back down beside the body with no swing out to the sides; elbows never bend backwards or twist in handballs, kicks, hit-outs and tackles; there is no hop as the player steps into a kick.

## Switching (about 12 min)

Headless confirmed the AUTO SWITCH rules; these are the hands-on and feel parts.

- [ ] Tap switch (Tab / D-pad left or your binding) while already nearest the ball goes to the second nearest within 0.6 s, a third tap to the third; one tap never takes you off the ball; it acts on the button's release and doesn't feel late.
- [ ] The dashed white marker under the player a tap would pick reads in both cameras and is clearly not your own ring.
- [ ] Hold the switch button and flick the right stick toward a teammate: you go to him (a close player a little off the line beats a far one dead on it) and the camera doesn't turn while the button is held; a bare flick in 3RD PERSON never switches.
- [ ] FULL SIDE with the opposition on the ball: a bare right-stick flick switches control to the teammate that way in any AUTO SWITCH mode; with your team on the ball it switches nothing. A hard stick release doesn't switch you back the other way (`FLICK_REBOUND_*`).
- [ ] AUTO SWITCH OFF over a quarter in 3RD PERSON and one in FULL SIDE (right stick, LB taps, bump, snap): control moves only on your SWITCH PLAYER press or hold+flick (plus the FULL SIDE defence flick above); note any other switch and what you were pressing.
- [ ] ASSISTED: you stay on the kicker after your own kick until a teammate gathers or marks, then jump to him; a centre bounce, ball-up or throw-in sends you to the ruckman; defence is by hand. Does staying on the kicker feel right?
- [ ] FULL: after any kick, theirs or yours, you move to whoever is nearest where the shadow says it comes down (~0.2 s after an AI kick, after your own kick clip, never for a shot at goal), staying put if you're already running at the drop (stick held) or within 8 m or switched by hand in the last 2.5 s; on defence you sit on your player nearest their carrier without flipping between two near-equal defenders. Too early, too late, twitchy, ever the wrong player?
- [ ] Nothing ever switches you mid-mark, mid-tackle, in kick stance, holding A, in a ruck contest or on the ground; at the opposition's free kick one switch press goes to the next nearest teammate; a teammate's intercept mark puts you on him every time.
- [ ] SWITCH ON DEFENCE: with it unbound, tapping LB switches nothing while bump (hold LB + flick) and snap/banana on LB still work; bound on the CONTROLLER remap tab, a quick tap without the ball switches to the player nearest it and never while your side has the ball.

## Cameras (about 8 min)

- [ ] 3RD PERSON automatic view with the right stick untouched: it swings in behind where you run and toward a kick coming down, never snaps or wobbles, doesn't spin if you jog back for a second; look around and let go and it eases back about 1.6 s later; holding the stick to the side while it swings keeps you running straight; it stays 2.2 m behind you at 300%.
- [ ] 3RD PERSON near scenery: past posts, the fence and trees the camera doesn't jump in for posts or fences, eases in for big scenery and slowly back out, and is never inside a tree or player.
- [ ] On a switch, 3RD PERSON glides to a nearby new player (cuts only past 30 m), moving the right stick during the swing takes the camera straight away, and broadcast pans smoothly and leads a kick toward its drop.
- [ ] FULL SIDE: the far wing doesn't shrink players to dots at WIDE zoom and the far side isn't too tight to see teammates; the broadcast camera stops following the ball a few metres past the posts after a goal and holds, rather than chasing it into the trees; the end-on camera stays inside the boundary fence at the far end.
- [ ] Shadows: Full Game, Kick to Kick and a highlight replay show a solid shadow under every player and the ball with no flicker or shimmer at the edges as the camera pans; the ball's shadow is a soft blob that shrinks and fades as it rises and vanishes while someone holds it.

## Player model and look (about 14 min)

- [ ] Build 8 against `docs/review/8thbuild/reference_vs_build8.png` and `turnaround_vs_build8.png`, close up on CHARACTER and at match distance: loose guernsey over the shorts, wide sash taking the trim colour (dark on a light guernsey, off-white on a dark one), black collar, V-neck, deep armholes, boxy hem, socks at mid-calf; say what's still off in front, side and back.
- [ ] Shoulders and armholes: shoulders read as one line from neck through the deltoid down the arm; in marks, hit-outs and handballs (arms up and across) the strap stays on the shoulder with no gap or black sliver at the armhole and no guernsey showing through the shoulder skin; the armhole stays cut in (decided 2026-12-04).
- [ ] Hands and face close up: real fingers with the wrist joining arm to hand in one piece, a nose, lidded eyes, lips and ears; idle has arms straight down, standing tall, with the deltoids not catching the armhole.
- [ ] Loose guernsey in play: the hem stays over the shorts in sprints, marks, tackles and falls and diagonal runs; no skin shows through the shorts' hem (a few-millimetre sliver at the inner hem is possible) in a big tackle takedown or knock-back; the number's plain panel on the back reads as a real guernsey in your kit and the away kit.
- [ ] Boots, socks and elbows: the boot keeps its shape in kicks and falls (no rubbery boot or kink at the collar) with the sock top below the calf, one sock vertex may show ~7 mm through the boot for a frame on a smother dive, and elbows round over in runs, handballs and marks with no point or pinch.
- [ ] Skin and guernsey in tackles and falls: with the head thrown back or body curled the V-neck skin stays under the binding, the smother dive's hem across the seat reads as a hem, and nothing of the guernsey's inside shows.
- [ ] Teams are told apart at a glance in FULL SIDE with the guernsey as the main colour; home, away and a custom kit each recolour every part (guernsey, collar, shorts, socks, boots); numbers 1 to 18 by slot are crisp and the right way round and fade out cleanly at distance, dark on a light guernsey and off-white on a dark one (try a mid-tone near the 0.55 split); hair mixes look natural with nothing poking through.
- [ ] Idle life: standing players breathe, shift weight, turn their heads to the ball, and their arms and chest swing and settle when a player pulls up or takes off; it isn't too much or too in-step, and tackles look as before (the layer is off within 3 m of an opponent).
- [ ] Walking and running: a walk plants each foot with no sliding, a jog and sprint keep feet on the turf with hips turning and arms swinging evenly, a stand-to-sprint and a stop show no scissoring, and a 90 degree cut at a sprint stays readable.
- [ ] Foot planting (Builds 7 and 8; `FOOT_PLANT_ENABLED` false if it looks wrong): stand still and flick the left stick round 90 to 180 degrees, then jog off and sprint-cut; the feet step to the new facing (one, then the other) instead of the body spinning on sliding boots, no foot slides under a planted boot, and there is no knee pop at the start or the stop.
- [ ] Smother dive: the diver pushes up and runs on with no snap upright; knees never flip to the other side in tackled or get-up poses; the first frames of a tackle fall don't snap and the forearms don't flick.

## Highlights (about 20 min; needs a real match, then the Highlights screen)

- [ ] Export window: E / Y or EXPORT CLIPS blurs the page and opens a picker with one row per type (clip count and length), the clip-files row and EXPORT; ticking, EXPORT, CANCEL, Esc mid-export and the done message work with pad, keyboard and mouse, files land in `highlights/`, and on a small window the clip list scrolls (wheel, or up/down follows the highlighted row) with EXPORT and CLOSE staying on screen.
- [ ] Type toggles (keys 1 to 8 or a click) switch goals, behinds, marks, tackles, bumps, long kicks, rucks and general play; an off type vanishes from the list and the export, an on type ticks its best few, counts look right and the choices survive a restart; play a half, tick TACKLES and export and `NN_tackle_16x9.avi` clips exist, filmed from behind the tackler.
- [ ] Camera pick: left / right on a type row changes that type's default and on a moment row that moment's camera, both stick; the Format row's 16:9 only renders about half the frames of both shapes with no `_9x16` files; third-person framing sits behind and above the kicker, marker or tackler looking the way they run and holds on a turn, a stop and a ball in the air, also in 9:16.
- [ ] Auto camera: each goal shows the kick side-on, the flight, then cuts behind the posts with the ball coming through (a high kick is not mostly sky); marks, tackles and bumps are low and side-on with players big and nobody standing in front; CAMERA FRAMING WIDE/STANDARD/CLOSE/TIGHT behaves; no jolts inside a shot, no camera inside a tree or player, no random-feeling cuts.
- [ ] Output: `highlight.mp4` holds only the ticked types in match order and `match_16x9.mp4` has dead time cut (cuts after a goal and before a bounce are not too early or late); with ALSO EXPORT THE FULL MATCH off the export finishes in a fraction of the time and still has every goal, mark and tackle with lead-in and tail, and each goal runs about 1 s past the score.
- [ ] Full match render: with the row on the whole dead-time-cut match renders, a full human match with recording on adds no new hitches, and cancelling during quarter 2's render leaves `match_q1_16x9.mp4`, `match_video.json` with `"complete": false` and no `.partial` file; a cancelled clip export is in `moments.json` with `"complete": false` and a smaller `frames`.
- [ ] MATCH view (Highlights screen, T / View): the full match plays with breaks cut, dragging the timeline seeks, up / down land on each moment's band, ticks line up with what you see (a goal tick as the ball goes through) and aren't too busy; left / right in a band changes that moment's camera (its letter changes), outside a band the match camera, and an export uses them, cuts cleanly at each band and the third-person shots follow the right player.
- [ ] Ranking by camera: each Highlights row shows `CAM nn` after a few seconds and the list re-sorts; the order feels right and the re-sort while browsing isn't annoying.
- [ ] General play clips read as a passage of play (a 3+ disposal chain or bouncing run), not a random cut, with a lead-in that isn't too long or short; bodies in a replay keep their numbers and hair.
- [ ] Slow motion (export window > SLOW MOTION, off by default): each goal, behind, mark, tackle and bump slows to 0.6x then 0.3x for about 0.75 s around the key frame and back; it reads as slow motion not a stutter, 0.3x isn't too slow and the lead-in is right.
- [ ] Export quality and blur: VIDEO QUALITY HIGH looks cleaner than FAST on a goal clip (check file size), BLURRED BACKGROUND softens close side-on shots but not broadcast wide shots without looking like a fake miniature, and the window still fits on screen with its extra rows.
- [ ] Generator (`scenes/dev/highlight_generator.tscn`, windowed, `--fixed-fps 60`): a run exports goal / mark / tackle clips from mixed cameras into `highlights/generated/`, the footage reads as AI play and `moments.json` says `"footage": "generated"`, `"mode": "ai_vs_ai"`.
- [ ] Recorder lock: play a Full Game with the recorder on while a second game is open; the first one's match video still renders and the second logs "another game is recording" and records moments only. (The warning itself was seen headless.)
- [ ] The four README GIFs (`docs/media/*.gif`, re-recorded 2026-12-11 on a real ground) look like the game (lighting, turf, framing, smooth camera), the marking take reads as a mark taken in stride, the tackling takes read as wrap / fend rather than a miss, the ruck demo reads as a tap to a runner, the kicking set shot goes through (not a bounce), and the 3.9 to 9.4 MB sizes are fine for the README.

## Career (about 3 min)

- [ ] Career character screen: JUMPING is a fifth trainable row and the card still fits with five rows; an old Career save loads with JUMPING at the default and OVERALL ratings shift only a little; Career's Create/Edit screens frame the whole player.
- [ ] A Career match uses the roster numbers, with your player in the one you chose.

## Dev tools (about 6 min)

- [ ] Animation viewer > CONTESTS: RESULT sits beside the contest buttons with no scrolling at 1280x720 and 1920x1080 and the OUTCOME, A/B and formula lines read while the contest plays; the CONTACT panel (B's pace, both staminas) reads out what the real tackle decided.
- [ ] Animation viewer > MARK DELIVERY: SAFE shows A, RUN X, AGGRESSIVE Y; CONTESTED with Opponents 1 to 5 puts them 5 to 8 m out from different sides, they run in and leap into the pack a beat apart, the best hands take it (readout says PACK MARK) and the bodies that met tumble on the ragdoll as they land, whoever marked it staying up; YOU PLAY lets you press the real controls (stick steers, A hold, X tap, Y jump) with CUE LETTER and TIMING RING buttons hiding each half and a result line like a match's.
- [ ] ML page and ragdoll lab: the ML page shows every stage's cards, chart and text beside its controls and RUN / TRAIN / APPLY / SAVE still work; the ragdoll lab menu fits without scrolling and its readout columns line up; Tab or the D-pad walks a panel in reading order with a rust outline, a mouse click leaves no focus behind so Space / K / T / L / R still work, and FREE MOVE input never presses a panel button.
- [ ] Body Lab (animation viewer > BODY LAB): a Lunge from the right plays on its own with the camera side-on keeping the pair clear of the panel and plots, the menu scrolls on a short window; `.` steps one tick and looks right one tick at a time, `,` or dragging the plots takes the bodies (skin, not just lines) back and Space or `.` resumes cleanly; the balance plate is green under planted feet and goes red when a standing body is pushed past them (POKE, CHEST, 260 to 420 N·s from the front), and the diamond sits inside a green plate when still.
- [ ] Body Lab plots and poke: PIN RUN then change TACKLER weight, a gait or 60 / 240 Hz and the grey line is the pinned run lined up at contact, EXPORT writes `user://body_lab/<id>_<hz>hz.json`; POKE HEAD, CHEST, HIPS, THIGH and WHOLE-BODY FALL from front, side and behind, and a chest push of 420 N·s leaning a standing player only ~3 degrees is the stagger you expect (or too stiff).

## Verified headless 2026-12-11 (not playtests; for the record)

`scenario_batch --compare` printed "COMPARE: 21 scenarios match (0 notes)" before any run; no code was changed, so there was no after-run.

- `fend_check`: the arm comes out with nobody near (blend 1.00) and a jogging defender is shoved back 1.54 m with the carrier keeping the ball.
- `juke_check`: all cases as expected (juke whiffs 0.10 to 0.22 s before contact, too early or late is tackled, behind and cut-into side aren't slipped, spin breaks 0.13 to 0.27 s before contact, a handball out of either ends the move, flicks ahead or from standstill do nothing).
- `mark_contest_check`: 9 / 9 (front position, jump 1.5 peaks 1.26 m vs 0.70 peaks 0.60 m, timing and position outweigh height and body, twins resolve the same way twice).
- `jump_probe`: peak 0.85 m, pace in the air 8.2 of 8.4 m/s (3.1 held at a jog), so the leap keeps its momentum.
- `pass_lead_check`: all as expected (human handball 0.12 m vs 2.52 m aimed at the receiver, human kick 0.19 m vs 7.55 m, AI handball 0.12 vs 4.58 m, AI kick 1.45 vs 10.24 m).
- `goal_kick_check` (2 rounds, seed 1, staged unpressured shots): 15 m 12/12 goals, 25 m 10 goals 2 behinds, 35 m 8 goals 4 behinds, 45 m no shot taken (passes or runs on); 63% goals of 48 staged.
- `switch_check --probe=1` (every policy gate per mode, OFF / ASSISTED / FULL), a bare right-stick flick switches nothing in either camera in any mode, a bare flick on defence switches in FULL SIDE only, a tap of LB switches nothing by default, the bound button switched 8 of 8 presses in FULL SIDE and 7 of 8 in 3RD PERSON, `switch_audit` right player 100% (drop error 2.0 m) on 14 kicks.
- `body_lab_check`: PASS (a step is one tick at 60 and 240 Hz, stop-before-contact, review leaves the live run alone, every contact type lands on 6th, 7th and 8thbuild).
- `mark_cue_selftest`: PASS (0 failures). `kick_turnover_check`: runs (6 of 28 kicks turned over in 240 s). `chase_camera_audit`: 0 cuts, 0 arm jumps, 0 frames inside scenery in 60 s of chase and of FULL SIDE.
- Boot, no script errors: main menu, settings, character, HUD style, remap, side select, pregame, highlights, training, all eight Career screens, match end, pause, Full Game, Kick to Kick, mark challenge, tackle tutorial, animation viewer, Body Lab, ragdoll lab, build compare.

## Ragdoll hand-off, Builds 7 and 8 (2026-12-11, `Tuning.RAGDOLL_HINGE_FIT` and `RAGDOLL_LIMB_HANDOFF`)
- [ ] Tackle a sprinting carrier (lunge or slide) and watch the first half second of the fall: arms and legs should carry on swinging into the fall rather than freezing, and no forearm should whip or bend backwards. Pass = no limb stops dead or snaps; if it looks worse, set the two switches false.
- [ ] Top-speed taper (`Tuning.ACCEL_TAPER_ENABLED`): sprint from a standstill and from a jog. Pass = reaching top speed feels softer, not slower or floaty (about a tenth of a second longer); if it feels sluggish set the switch false.

## Get-up hand-back (2026-12-12, `Tuning.RAGDOLL_GETUP_OWN_BLEND`)
- [ ] Get tackled to the ground (a lunge from the side and a bump both) and watch the body as it hands over to the get-up. Pass = it stays exactly where it lies and rises out of that pose; no flip, slide or leg snap in the first third of a second. It used to jump up to half a metre and turn over in one frame (measured, three builds); set the switch false to compare.

## Back and side gaits (2026-12-12, `Tuning.LOCO_SIDE_GAITS`, Builds 7 and 8)
- [ ] Backpedal (take a mark, then stick back) and strafe (stick sideways with the body facing the ball) at a jog and a hard run: pass = the feet step with the body and don't slide, the trunk stays upright (it is 5 degrees forward), and the back foot doesn't reach out in front of the hips more than a jog's does (measured +0.27 m at 2.7 m/s; `LOCO_SIDE_BACK_PLANT` 0.15 brings it to +0.23, 0 to +0.18, at a little more slide). Say if the stepping looks too quick (3.5-4.5 steps a second at speed) or the blend in and out from a jog or a stop snaps. Set the switch false to compare.
- [ ] Shepherd stance (LT held) in every direction, then forward-right: pass = a low wide stance with the arms out and quick steps, the hips steady (3 cm bob; forward diagonals bob about 14 cm and always did), feet not sliding; `LOCO_SIDE_SHEPHERD_DROP` (0.28 m) is the depth.

## Coming to rest (2026-12-15, `Tuning.FOOT_PLANT_SETTLE_STEP`, Builds 7 and 8)
- [ ] Sprint and let go of the stick, from the side camera if you can: pass = the feet stay put as the body pulls up and one foot takes a small step to square the stance; no foot jumps sideways or slides back under the hips at the last moment (it used to snap up to 26 cm in one frame). Set the switch false to compare.
- [ ] Turn on the spot with dabs of the stick, and pivot hard (110 degrees) a few times: pass = stepping, not sliding; a third small step after a big pivot is expected. Say if it looks fidgety (`FOOT_PLANT_SETTLE_DISTANCE` 0.07 m; higher means fewer settling steps).
- [ ] Sling-tackle someone and stand still afterwards (also after a lunge tackle that keeps you up): pass = you stand on both feet. You used to stand on one with the other hanging, for as long as you stood.

## Braking posture (2026-12-15, `Tuning.BRAKE_POSE`, Build 8 only)
- [ ] Sprint and let go of the stick, then jog and let go: pass = the player sits back into the stop (trunk behind upright, hips lower, feet landing ahead, arms forward) and rises out of it over about half a second; the jog stop is milder. Too much or too little: `BRAKE_LEAN_DEG` (12), `BRAKE_HIPS_BACK` (0.10 m), `BRAKE_RELEASE_RATE` (7, higher rises quicker). Set the switch false to compare.
- [ ] Hard cut (90 and 180 degrees) at a sprint: a brief sit into the plant is expected. Say if a 90 degree cut looks like it is stopping.
- [ ] Pull up and kick or handball straight away, and get tackled or bumped while pulling up: pass = no snap upright as the action starts, and the tackle looks as it did before.

## Walk arms (2026-12-15, Build 8 only, the walk clip)
- [ ] Walk a Build 8 player, then speed up into a jog and slow back down: pass = walking arms hang by the sides and swing from the shoulder (no hands on hips), and the arms bend into the jog and straighten back without a snap. Hands too low or swinging too much: `BUILD_OVERRIDES` in tools/blender/author_7thbuild_gaits.py, re-author and export (MOTOR_CONTROL_AUDIT.md section 12).

## UI audit fixes and display settings (2026-12-14)
- [ ] Career > edit player (the pencil on the character screen) at 1280 x 720 and 1600 x 900: five attribute rows (the fifth is JUMPING), the SAVE button sits below the fifth row and the hint bar stays inside the card. Pass = nothing overlaps; the plain character screen layout is unchanged (`career_character_screen.gd`).
- [ ] Match setup (Full Game pregame): the FORMATION card shows ATTACKING (and every other value) on one line at 1280 x 720, no half word on a second line (`full_game_pregame_screen.gd`, `_fit_card_value`).
- [ ] Settings > DISPLAY / VSYNC / GRAPHICS (new, `Settings.apply_display`): FULLSCREEN fills the screen at once and WINDOWED puts the window back; GRAPHICS LOW is visibly softer with rougher edges but a higher frame rate, HIGH is how the game always looked; all three still hold after quitting and starting again. Pass = each takes effect the moment it changes. Only the API was exercised headless, the fullscreen toggle was not flipped.

## AI off-ball flow (2026-12-14, `Tuning.AI_OFFBALL_FLOW`; set it false to get the old AI back)
- [ ] Full Game vs AI from the broadcast camera, one quarter, watching the players without the ball: they hold a zone that moves with the ball, keep stepping rather than standing, face the ball while walking, and teammates of the carrier show at handball range (3 to 10 m); at a ball-up the nearby players ring it and keep shuffling. Pass = it reads like a match and not a crowd: no lasting pile of ten players on the ball, play still opens into kicks and marks, goals still come. Too crowded: lower `AI_FLOW_ZONE_PULL` / `AI_FLOW_CARRIER_PULL`.
- [ ] Take the ball under pressure: the nearest defender should give you about half a second before he tackles (`AI_FLOW_PRESS_DELAY`), then tackle properly. Pass = the carrier can dispose, run or juke first; a tackle the instant a ball arrives is the fault.
- [ ] Passing between AI players: more of them go astray than with the old AI (kept 59% against 70% in the all-AI check, because the players stay close to the ball). Pass = it looks like contested football; a side that cannot string three disposals together is the fault, and the cure is the next AI item (where a kick lands), not this one.
- [ ] Try `Tuning.AI_FLOW_MATCHUPS := true` for one quarter: every defender follows his opposite number goal-side about 3.5 m off. Pass = it looks like man-on-man football and the carrier gets handballs to him under pressure; it is on trial for a bigger share of turnovers (kept 54%), so keep it off if the quarter turns into a scramble (`AI_FLOW_MARK_GAP` wider is the dial).
- [ ] A loose ball (spill, a ball-up): a second player runs in behind the first and stops a few metres short for the crumb (`AI_FLOW_FALL_*`). Pass = no two players run into the same spot, the ball is not left alone.

## Umpire banner, centre square, siren kick (2026-12-15, from the playtest)
- [ ] Handball to a teammate and take a ruck tap yourself, a few times each: no "PLAY ON — NOT FROM A KICK" banner. It should still say PLAY ON for a take of a kick that isn't a mark (a kick under 15 m, one that hit the ground, one touched in the air).
- [ ] Centre bounce, after a goal (the long wait) and at a quarter start: only the ruck and the three on-ballers a side stand inside the big 50 m square, and everyone else holds outside its line, pacing on the spot, until the umpire throws the ball up; then they run in. Pass = nobody crosses the line early. Walk your own player at the line before the throw-up (switch to a non-mid if you can): he should not get across (`Tuning.CENTRE_SQUARE_CLOSED`, false = the old behaviour).
- [ ] The siren: with the ball in open play, a free kick, a kick-in or a mark out of range when the clock hits zero, the quarter ends at once (no "KICK AFTER THE SIREN"); with a mark held inside about 60 m of goal it still gives that one kick. Check once with each if you can.

## Tackle press (2026-12-17, `Tuning.TACKLE_PRESS_BUFFER` 0.15 s, `TACKLE_PRESS_BLOCK_HOLD` 0.4 s; `TACKLE_PRESS_KEEP := false` gives the old handling back)
- [ ] Press tackle when a carrier comes within reach, every press should respond. Try B and X, a beat early as he runs at you (about one stride out), straight after a bump or a fend while you are still staggered, and as he picks a loose ball up. Pass = each press dives, dashes or tackles; a press that does nothing with the carrier inside a body length is the fault. Also watch it isn't too sticky: a press a second early must not fire on its own, and B to kick or X to handball must never turn into a tackle after the ball has gone. AI tackling is unchanged.
