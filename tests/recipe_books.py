"""Run with python3 tests/recipe_books.py. No GAMMA installation required."""
from pathlib import Path
import xml.etree.ElementTree as ET

CONFIGS = Path(__file__).resolve().parents[1] / "gamedata/configs"
BOOKS = ("recipe_compass_station", "recipe_compass_recall")
WORN_NOTEBOOK_ART = {
    "visual": r"dynamics\equipments\quest\notes_writing_book_1.ogf",
    "icons_texture": r"ui\ui_icon_equipment",
    "inv_grid_x": "8", "inv_grid_y": "15",
    "inv_grid_width": "2", "inv_grid_height": "1", "inv_grid_scale": "1",
}


def section(path, header):
    lines = iter(line.partition(";")[0].strip() for line in (CONFIGS / path).read_text("ascii").splitlines())
    if header not in lines:
        raise AssertionError(f"{path}: missing {header}")
    result = {}
    for line in lines:
        if line.startswith(("[", "![")):
            break
        if line:
            key, _, value = line.partition("=")
            assert key.strip() not in result, f"duplicate entry: {line}"
            result[key.strip()] = value.strip()
    return result


notes = section("plugins/mod_encyclopedia_compass_manuals.ltx", "![encyclopedia__notes]")
reads = section("plugins/mod_encyclopedia_interactivity_compass_manuals.ltx", "![encyclopedia_interactivity__notes]")
needed = {"st_compass_manual_station_hint"}
for book in BOOKS:
    item = section("items/items/items_recipes_compass.ltx", f"[{book}]:tch_letter")
    for field, expected in WORN_NOTEBOOK_ART.items():
        assert item.get(field) == expected, f"{book}: expected {field} = {expected} for the Worn Notebook"
    note = "encyclopedia__notes_" + book
    assert item["recipe"] == "true", f"Read would ignore {book}"
    assert reads[book] == note and notes[note] == "", f"{book} must unlock its own initially locked note"
    needed.update((item["inv_name"], item["inv_name_short"], item["description"], note, note + "_text"))

station = section("items/settings/mod_craft_compass_station.ltx", "![8]")["x_itm_compass_station"]
tool, manual, *parts = (field.strip() for field in station.split(","))
assert tool == "3", f"station must require Expert Tools (workshop_toolkits[3]), got {tool!r}"
assert manual == BOOKS[0], f"station must use the existing Volume I unlock, got {manual!r}"
materials = {"prt_i_scrap": "10", "prt_o_retardant_12": "5", "prt_i_textolite": "5", "prt_i_capacitors": "20"}
assert len(parts) == 2 * len(materials) and dict(zip(parts[::2], parts[1::2])) == materials, \
    f"unexpected station materials or quantities: {parts}"

for lang in ("eng", "rus"):
    xml = CONFIGS / "text" / lang / "st_compass_manuals.xml"
    entries = ET.parse(xml).getroot().findall("string")
    strings = {s.attrib["id"]: (s.findtext("text") or "").strip() for s in entries}
    assert len(entries) == len(strings), f"duplicate translation IDs in {lang}"
    assert all(strings.get(key) for key in needed), f"missing book text in {lang}"
    titles = [strings[reads[book]] for book in BOOKS]
    assert titles[0] != titles[1], f"indistinguishable books in {lang}"
    if lang == "rus":
        assert all("КОМПАС" in t for t in titles), "Russian text must decode as declared (Windows-1251)"

print("recipe_books: OK (independent PDA notes, EN/RU text, Volume I station recipe and Expert Tools)")
