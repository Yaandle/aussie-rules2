class_name WeeklyTimeBudget
extends RefCounted
## One week's pool of minutes and what has been booked into it.
##
## It knows nothing about drills: an entry is an id, a category and a length.
## That is on purpose. Career's recovery work (ice bath, massage and the rest)
## has its own budget today; if the two are ever to be one week, those items are
## booked here under their own category and both compete for the same minutes.

const TRAINING := "training"
const RECOVERY := "recovery"

var total_minutes := CoachTuning.WEEKLY_MINUTES
## [{id: String, category: String, minutes: int}], in booking order.
var entries: Array[Dictionary] = []


func _init(minutes := CoachTuning.WEEKLY_MINUTES) -> void:
	total_minutes = maxi(minutes, 0)


func used(category := "") -> int:
	var sum := 0
	for entry in entries:
		if category.is_empty() or entry["category"] == category:
			sum += int(entry["minutes"])
	return sum


func remaining() -> int:
	return total_minutes - used()


func can_book(minutes: int) -> bool:
	return minutes > 0 and minutes <= remaining()


## False (and nothing booked) when it doesn't fit. The same id may be booked
## more than once: two kicking sessions in a week is a normal week.
func book(id: String, minutes: int, category := TRAINING) -> bool:
	if not can_book(minutes):
		return false
	entries.append({"id": id, "category": category, "minutes": minutes})
	return true


## A drill takes the length the catalogue gives it.
func book_drill(library: CoachDrillLibrary, id: String) -> bool:
	return library.has(id) and book(id, int(library.drill(id)["minutes"]))


## Removes the latest booking of `id`.
func cancel(id: String) -> bool:
	for i in range(entries.size() - 1, -1, -1):
		if entries[i]["id"] == id:
			entries.remove_at(i)
			return true
	return false


func ids(category := TRAINING) -> Array:
	var found: Array = []
	for entry in entries:
		if entry["category"] == category:
			found.append(entry["id"])
	return found


func clear() -> void:
	entries.clear()


func to_dict() -> Dictionary:
	return {"total_minutes": total_minutes, "entries": entries.duplicate(true)}


## Entries that no longer fit (a shorter week in an old save) are dropped.
static func from_dict(data: Dictionary) -> WeeklyTimeBudget:
	var budget := WeeklyTimeBudget.new(int(data.get("total_minutes", CoachTuning.WEEKLY_MINUTES)))
	for entry: Variant in data.get("entries", []):
		if entry is Dictionary:
			budget.book(String(entry.get("id", "")), int(entry.get("minutes", 0)),
				String(entry.get("category", TRAINING)))
	return budget
