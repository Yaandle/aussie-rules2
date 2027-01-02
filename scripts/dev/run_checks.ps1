<#
.SYNOPSIS
  Runs every headless dev check that gives a verdict and prints one table.

.DESCRIPTION
  The checks under scenes/dev each answer one question about one system (does
  the mark contest still rank the same pair the same way, does a switch still
  land on the right player, does a lead pass still reach a runner), and until
  now each had to be remembered and run by hand. This runs the ones with an
  exit code, one after another, headless at a fixed 60 fps so the answer does
  not depend on the machine, and says which failed. A run is about five minutes.
  After those it boots every scene under scenes/ui and scenes/modes for 90 frames and
  fails one that prints a script or parse error (a screen nothing else loads can break
  in _ready without any other check noticing); -NoBoot skips that part.

    powershell -File scripts/dev/run_checks.ps1
    powershell -File scripts/dev/run_checks.ps1 -Only load_all,switch
    powershell -File scripts/dev/run_checks.ps1 -Only boot_
    powershell -File scripts/dev/run_checks.ps1 -NoBoot
    powershell -File scripts/dev/run_checks.ps1 -Godot D:\path\to\godot_console.exe

  The Godot binary is -Godot, else $env:GODOT, else the path in docs/LESSONS.md.
  Exits 1 if any check failed. The scenario batch is compared against the
  baseline for Build 6 (docs/baselines/); a change that is meant to move a
  tackle outcome rewrites that baseline in the same commit (see its Status
  block in docs/MOTOR_CONTROL_AUDIT.md).
#>
param(
	[string]$Godot = $(if ($env:GODOT) { $env:GODOT } else { "D:\Downloads\Godot_v4.6-stable_win64.exe\Godot_v4.6-stable_win64_console.exe" }),
	[string[]]$Only = @(),
	[int]$TimeoutSeconds = 600,
	[switch]$NoBoot
)

$repo = Resolve-Path (Join-Path $PSScriptRoot "..\..")

# name, scene, extra engine args, extra user args, a line that must appear (or "" for exit code only)
$checks = @(
	@{ Name = "load_all";      Scene = "load_all_check";      Engine = @();                                         User = @();            Must = "failures=0" },
	@{ Name = "body_lab";      Scene = "body_lab_check";      Engine = @("--fixed-fps", "60");                      User = @();            Must = "" },
	@{ Name = "mark_contest";  Scene = "mark_contest_check";  Engine = @("--fixed-fps", "60");                      User = @();            Must = "" },
	@{ Name = "switch";        Scene = "switch_check";        Engine = @("--fixed-fps", "60");                      User = @();            Must = "" },
	@{ Name = "pass_lead";     Scene = "pass_lead_check";     Engine = @("--fixed-fps", "60");                      User = @();            Must = "" },
	@{ Name = "juke";          Scene = "juke_check";          Engine = @("--fixed-fps", "60");                      User = @();            Must = "" },
	@{ Name = "juke_lb";       Scene = "juke_lb_check";       Engine = @("--fixed-fps", "60");                      User = @();            Must = "all as expected" },
	@{ Name = "juke_step";     Scene = "juke_step_check";     Engine = @("--fixed-fps", "60");                      User = @();            Must = "all as expected" },
	@{ Name = "steer_states";  Scene = "steer_states_probe";  Engine = @("--fixed-fps", "60");                      User = @();            Must = "all as expected" },
	@{ Name = "fend";          Scene = "fend_check";          Engine = @("--fixed-fps", "60");                      User = @();            Must = "" },
	@{ Name = "tackle_press";  Scene = "tackle_press_check";  Engine = @("--fixed-fps", "60");                      User = @();            Must = "no press swallowed" },
	@{ Name = "scenario_b6";   Scene = "scenario_batch";      Engine = @("--fixed-fps", "60", "--quit-after", "900"); User = @("--compare"); Must = "scenarios match" },
	@{ Name = "push_ladder_b9"; Scene = "scenario_batch";     Engine = @("--fixed-fps", "60", "--quit-after", "900"); User = @("--set=res://data/scenarios/push_ladder.json", "--compare"); Must = "scenarios match" },
	@{ Name = "getup_b9";      Scene = "getup_check";         Engine = @("--fixed-fps", "60", "--quit-after", "3000"); User = @("--model=9thbuild"); Must = "0 failures" },
	@{ Name = "getup_b10";      Scene = "getup_check";         Engine = @("--fixed-fps", "60", "--quit-after", "3000"); User = @("--model=10thbuild"); Must = "0 failures" },
	@{ Name = "ragdoll_joints_b9"; Scene = "ragdoll_joint_check"; Engine = @("--fixed-fps", "60", "--quit-after", "3000"); User = @("--model=9thbuild"); Must = "worst hinge reverse" },
	@{ Name = "ragdoll_joints_b10"; Scene = "ragdoll_joint_check"; Engine = @("--fixed-fps", "60", "--quit-after", "3000"); User = @("--model=10thbuild"); Must = "worst hinge reverse" },
	@{ Name = "build10";       Scene = "build10_check";       Engine = @("--fixed-fps", "60");                      User = @();            Must = "all as expected"; NoErrors = $true },
	@{ Name = "centre_square"; Scene = "centre_square_check"; Engine = @("--fixed-fps", "60");                      User = @("--seed=1");  Must = "closed to all but the on-ballers" },
	@{ Name = "shot_choice";   Scene = "shot_choice_check";   Engine = @("--fixed-fps", "60");                      User = @("--cases");   Must = "all as expected" },
	@{ Name = "siren_kick";    Scene = "siren_kick_check";    Engine = @("--fixed-fps", "60");                      User = @();            Must = "all as expected" },
	@{ Name = "mark_stoppage"; Scene = "mark_stoppage_check"; Engine = @("--fixed-fps", "60");                      User = @();            Must = "all as expected" },
	@{ Name = "restart_walk";  Scene = "restart_walk_check";  Engine = @("--fixed-fps", "60");                      User = @();            Must = "all as expected" },
	@{ Name = "jostle";        Scene = "jostle_check";        Engine = @("--fixed-fps", "60");                      User = @();            Must = "all as expected" },
	@{ Name = "mark_dive";      Scene = "mark_dive_check";      Engine = @("--fixed-fps", "60");                      User = @();            Must = "all as expected" },
	@{ Name = "air_steer";      Scene = "air_steer_check";      Engine = @("--fixed-fps", "60");                      User = @();            Must = "all as expected" },
	@{ Name = "tackle_adjacent"; Scene = "tackle_adjacent_check"; Engine = @("--fixed-fps", "60");                  User = @();            Must = "all as expected" },
	@{ Name = "tackle_variety"; Scene = "tackle_variety_check"; Engine = @("--fixed-fps", "60");                      User = @();            Must = "tackle variety: 0 failures"; NoErrors = $true },
	@{ Name = "oob_coast";      Scene = "oob_coast_check";      Engine = @("--fixed-fps", "60");                      User = @();            Must = "all as expected" },
	@{ Name = "ruck_ai";        Scene = "ruck_ai_check";        Engine = @("--fixed-fps", "60");                      User = @();            Must = "all as expected" },
	@{ Name = "ruck_contest";   Scene = "ruck_contest_check";   Engine = @("--fixed-fps", "60");                      User = @();            Must = "all as expected" },
	@{ Name = "ruck_handover";  Scene = "ruck_handover_check";  Engine = @("--fixed-fps", "60");                      User = @();            Must = "all as expected" },
	@{ Name = "play_on_banner"; Scene = "play_on_banner_check"; Engine = @("--fixed-fps", "60");                    User = @();            Must = "all as expected" },
	@{ Name = "quick_setup";   Scene = "quick_setup_check";   Engine = @("--fixed-fps", "60");                      User = @();            Must = "all as expected" },
	@{ Name = "stamina";       Scene = "stamina_check";       Engine = @("--fixed-fps", "60");                      User = @();            Must = "all as expected"; NoErrors = $true },
	@{ Name = "career";        Scene = "career_check";        Engine = @();                                         User = @();            Must = "all as expected"; NoErrors = $true },
	@{ Name = "career_finals"; Scene = "career_finals_check"; Engine = @();                                         User = @();            Must = "all as expected"; NoErrors = $true },
	@{ Name = "coach";         Scene = "coach_check";         Engine = @();                                         User = @();            Must = "all as expected"; NoErrors = $true },
	@{ Name = "coach_season";  Scene = "coach_season_check";  Engine = @();                                         User = @();            Must = "COACH_SEASON_CHECK PASS"; NoErrors = $true },
	@{ Name = "dql";           Scene = "dql_check";           Engine = @();                                         User = @();            Must = "all as expected" }
)

# Every screen and mode: a boot with no script errors. Path is a res:// scene; NoErrors
# makes a "SCRIPT ERROR" or "Parse Error" line in the output a failure.
if (-not $NoBoot) {
	foreach ($dir in @("scenes/ui", "scenes/modes")) {
		foreach ($f in (Get-ChildItem (Join-Path $repo $dir) -Filter *.tscn | Sort-Object Name)) {
			$checks += @{ Name = "boot_$($f.BaseName)"; Path = "res://$dir/$($f.Name)"; Engine = @("--quit-after", "90");
				User = @(); Must = ""; NoErrors = $true }
		}
	}
}

if ($Only.Count -gt 0) {
	$checks = $checks | Where-Object { $name = $_.Name; ($Only | Where-Object { $name -like "*$_*" }).Count -gt 0 }
}

$rows = @()
foreach ($c in $checks) {
	$scene = if ($c.Path) { $c.Path } else { "res://scenes/dev/$($c.Scene).tscn" }
	$argList = @("--headless", "--path", "`"$repo`"") + $c.Engine + @($scene)
	if ($c.User.Count -gt 0) { $argList += @("--") + $c.User }
	$stamp = Get-Date
	$out = Join-Path ([IO.Path]::GetTempPath()) "run_checks_$($c.Name).txt"
	$proc = Start-Process -FilePath $Godot -ArgumentList $argList -NoNewWindow -PassThru `
		-RedirectStandardOutput $out -RedirectStandardError "$out.err"
	$null = $proc.Handle   # without this, ExitCode reads back empty once the process is gone
	if (-not $proc.WaitForExit($TimeoutSeconds * 1000)) {
		# The console build starts the real engine as a child: end the whole tree.
		& taskkill.exe /PID $proc.Id /T /F | Out-Null
		$verdict = "TIMEOUT"
	} else {
		$text = "$(Get-Content $out -Raw -ErrorAction SilentlyContinue)$(Get-Content "$out.err" -Raw -ErrorAction SilentlyContinue)"
		$ok = ($proc.ExitCode -eq 0) -and ($c.Must -eq "" -or $text.Contains($c.Must))
		if ($ok -and $c.NoErrors -and ($text -match "SCRIPT ERROR|Parse Error|Failed to load script")) { $ok = $false }
		$verdict = if ($ok) { "PASS" } else { "FAIL (exit $($proc.ExitCode))" }
	}
	$secs = [int]((Get-Date) - $stamp).TotalSeconds
	$rows += [pscustomobject]@{ Check = $c.Name; Verdict = $verdict; Seconds = $secs; Output = $out }
	Write-Host ("{0,-14} {1,-16} {2,4}s" -f $c.Name, $verdict, $secs)
}

$failed = @($rows | Where-Object { $_.Verdict -ne "PASS" })
Write-Host ""
if ($failed.Count -eq 0) {
	Write-Host "ALL $($rows.Count) CHECKS PASS"
	exit 0
}
Write-Host "$($failed.Count) OF $($rows.Count) FAILED: $(($failed | ForEach-Object { $_.Check }) -join ', ')"
foreach ($f in $failed) { Write-Host "  output: $($f.Output)" }
exit 1
