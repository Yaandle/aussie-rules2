# Renders the B-roll pack (see scripts/dev/broll_render.gd). Windowed: needs the GPU.
#   .\scripts\dev\broll_render.ps1 [-Out highlights/broll/2026-12-08] [-Size 3840x2160] [-Only id,id]
param([string]$Out = "highlights/broll/$(Get-Date -Format yyyy-MM-dd)", [string]$Size = "3840x2160", [string]$Only = "")
$godot = "D:\Downloads\Godot_v4.6-stable_win64.exe\Godot_v4.6-stable_win64_console.exe"
$more = @(); if ($Only) { $more += "--only=$Only" }
& $godot --path . res://scenes/dev/broll_render.tscn -- --shots=res://data/broll/shots.json --out=res://$Out --size=$Size @more
python scripts/dev/broll_contact.py $Out
