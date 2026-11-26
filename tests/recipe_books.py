"""Run with python3 tests/recipe_books.py. No GAMMA installation required."""
from math import isfinite
from pathlib import Path
import re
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
    lines = (line.partition(b";")[0].strip().decode("ascii") for line in (CONFIGS / path).read_bytes().splitlines())
    if not any(re.sub(r"\]\s*:\s*", "]:", line) == header for line in lines):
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


def check_recipe(name, category, book, materials):
    row = section(f"items/settings/mod_craft_{name}.ltx", f"![{category}]")[f"x_itm_{name}"]
    tool, gate, *parts = (field.strip() for field in row.split(","))
    assert tool == "3", f"{name}: expected Expert Tools (slot 3), got {tool!r}"
    assert gate == book, f"{name}: expected existing {book} unlock, got {gate!r}"
    assert len(parts) == 2 * len(materials) and dict(zip(parts[::2], parts[1::2])) == materials, \
        f"{name}: unexpected materials or quantities: {parts}"


def translations(lang, filename):
    path = CONFIGS / "text" / lang / filename
    data = path.read_bytes()
    assert re.match(rb"""<\?xml\b[^?]*\bencoding\s*=\s*["'](?:windows-1251|cp1251)["']""", data, re.I), \
        f"{path}: expected a Windows-1251 XML declaration"
    entries = ET.fromstring(data).findall("string")
    strings = {s.attrib["id"]: (s.findtext("text") or "").strip() for s in entries}
    assert len(entries) == len(strings), f"duplicate translation IDs in {path}"
    return strings


# GAMMA's ground gatherer shares the corpse loot table. Extend that table's ignore list;
# don't replace it or make all recipe books unlootable.
ignored = section("ai_tweaks/mod_xr_corpse_detection_compass.ltx", "![ignore_sections]")
assert ignored == dict.fromkeys(BOOKS, ""), f"unexpected NPC loot exclusions: {ignored}"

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

# Each gate uses the book section mapped above to its own saved PDA note.
check_recipe("compass_station", 8, BOOKS[0], {
    "prt_i_scrap": "10", "prt_o_retardant_12": "5", "prt_i_textolite": "5", "prt_i_capacitors": "20",
})
check_recipe("guiding_compass", 1, BOOKS[1], {"af_compass": "1", "detector_radio": "1", "itm_compass_station": "1"})

guiding = section("items/items/items_guiding_compass.ltx", "[itm_guiding_compass]:tch_junk")
for field, expected in {
    "kind": "i_device", "visual": r"dynamics\artefacts\af_compass.ogf",
    "inv_name": "st_compass_guiding", "inv_name_short": "st_compass_guiding", "description": "st_compass_guiding_descr",
    # Stock Anomaly af_compass, not the station radio or an optional icon pack.
    "inv_grid_x": "17", "inv_grid_y": "71", "inv_grid_width": "1", "inv_grid_height": "1",
}.items():
    assert guiding.get(field) == expected, f"itm_guiding_compass: expected {field} = {expected}"
stock_atlas = r"ui\ui_icon_equipment"
assert guiding.get("icons_texture", stock_atlas) == stock_atlas and guiding.get("inv_grid_scale", "1") == "1", \
    "Guiding Compass must use the stock Compass icon at native scale"
# The optional pack overrides presentation only; never inherit gameplay from af_compass.
s2_path = CONFIGS.parents[1] / "optional/martinlore-s2-icons/gamedata/configs/mod_system_compass_guiding_s2_icon.ltx"
s2 = section(s2_path, "![itm_guiding_compass]")
assert s2 == {"icons_texture": r"ui\ui_stalker2_artefacts", "inv_grid_x": "34", "inv_grid_y": "2",
              "inv_grid_width": "2", "inv_grid_height": "2", "inv_grid_scale": "2"}, \
    "expected only MartinLore's Compass sprite (one displayed cell at HD scale)"
assert guiding.get("class", "II_ATTCH") == "II_ATTCH" and guiding.get("slot", "-1") == "-1", \
    "Guiding Compass must remain a backpack tool"
for flag in ("belt", "af_actor_properties", "actor_properties"):
    assert guiding.get(flag, "false").lower() in {"false", "off", "no", "0"}, f"Guiding Compass enables {flag}"
for key in guiding.keys() - {"af_actor_properties"}:
    assert not (key.startswith(("af_", "additional_inventory_weight", "placeable_")) or key.endswith("_restore_speed")
                or key == "hit_absorbation_sect"), f"unexpected Guiding Compass property: {key}"
assert not guiding.get("script_binding", "").startswith("item_artefact."), "Guiding Compass uses the artefact binder"
assert guiding.get("use1_functor") == "compass_guiding.raise_label" and guiding.get("use1_action_functor") == "compass_guiding.raise"
assert guiding.get("use1_modes") == "inventory" and guiding.get("use1_containers") == "actor_bag"
gesture = section("items/items/items_guiding_compass.ltx", "[compass_guiding_gesture_hud]:artefact_hud")
assert gesture["item_visual"] == guiding["visual"] and gesture["item_attached"] == "true"
hands_only = section("items/items/items_guiding_compass.ltx", "[compass_guiding_gesture_hands]")
assert "item_visual" not in hands_only, "the scaled attachment must be the only visible Compass"
assert float(hands_only["compass_prop_scale"]) == 0.35, "unexpected first-person grip scale"
offset = tuple(map(float, hands_only["compass_grip_offset"].split(",")))
assert len(offset) == 3 and all(map(isfinite, offset)), "expected three finite bone-local grip offsets in metres"
for alias, hands in (("anm_show", "dev_artefact_draw"), ("anm_activate", "dev_artefact_use"), ("anm_hide", "dev_artefact_holster")):
    assert hands_only[alias] == hands, f"scaled prop must preserve the {alias} hand motion"
    assert [clip.strip() for clip in gesture[alias].split(",")] == [hands, "idle"], f"invalid hands/Compass motion for {alias}"

for lang, name in (("eng", "Guiding Compass"), ("rus", "Путеводный Компас")):
    strings = translations(lang, "st_compass_manuals.xml")
    assert all(strings.get(key) for key in needed), f"missing book text in {lang}"
    titles = [strings[reads[book]] for book in BOOKS]
    assert titles[0] != titles[1], f"indistinguishable books in {lang}"
    if lang == "rus":
        assert all("КОМПАС" in t for t in titles), "Russian text must decode as declared (Windows-1251)"

    strings = translations(lang, "st_compass.xml")
    assert strings.get(guiding["inv_name"]) == name, f"expected {name!r} in {lang}"
    for key in ("st_compass_guiding_raise", "st_compass_news_recall_no_home", "st_compass_news_recall_underground",
                "st_compass_news_recall_broken", "st_compass_news_recall_interrupted",
                "st_compass_news_storm_reroute", "st_compass_news_storm_no_landing",
                "ui_mcm_compass_station_guiding_break_chance", "ui_mcm_compass_station_guiding_break_chance_desc"):
        assert strings.get(key), f"missing recall text {key} in {lang}"
    descr = strings.get(guiding["description"])
    assert descr and (lang != "rus" or re.search("[А-Яа-яЁё]", descr)), f"missing localized Guiding Compass description in {lang}"

print("recipe_books: OK (independent Volume I station and Volume II Guiding Compass recipes, Expert Tools, EN/RU text)")
