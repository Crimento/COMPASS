"""Run with python3 tests/fomod.py [path/to/the-release.zip]. No MO2 install required."""
from itertools import combinations
from pathlib import Path
import sys
import xml.etree.ElementTree as ET
from zipfile import ZipFile

ROOT = Path(__file__).resolve().parents[1]
config = ET.parse(ROOT / "fomod/ModuleConfig.xml").getroot()
info = ET.parse(ROOT / "fomod/info.xml").getroot()
assert info.findtext("Name") == config.findtext("moduleName") and info.findtext("Version")


def files(directory):
    return {p for p in directory.rglob("*") if p.is_file()}


def install(rules):
    result = {}
    for rule in rules:
        assert rule.tag == "folder", f"unexpected install rule: {rule.tag}"
        source = ROOT / rule.attrib["source"].replace("\\", "/")
        dest = Path(rule.attrib["destination"].replace("\\", "/"))
        assert source.is_dir() and dest == Path("gamedata"), f"bad mapping: {rule.attrib}"
        for p in files(source):
            target = dest / p.relative_to(source)
            assert target not in result, f"two payloads install {target}"
            result[target] = p
    return result


base = {p.relative_to(ROOT): p for p in files(ROOT / "gamedata")}
assert Path("gamedata/scripts/compass_station.script") in base
patches = {
    "HD Inventory Icons Framework": ("hd-inventory-icons-framework", "compass_guiding_hd_icons.script"),
    "Quick Action Wheel": ("quick-action-wheel", "compass_guiding_qaw.script"),
}
(group,) = config.findall("./installSteps/installStep/optionalFileGroups/group")
assert group.get("type") == "SelectAny"
plugins = {p.attrib["name"]: p for p in group.findall("plugins/plugin")}
assert plugins.keys() == patches.keys()
for plugin in plugins.values():
    assert plugin.find("typeDescriptor/type").get("name") == "Optional", "patch must be unchecked by default"

for count in range(len(patches) + 1):
    for selected in combinations(patches, count):
        rules = list(config.find("requiredInstallFiles"))
        expected = base.copy()
        for name in selected:
            rules.extend(plugins[name].find("files"))
            directory, script = patches[name]
            target = Path("gamedata/scripts") / script
            assert target not in base
            expected[target] = ROOT / "optional" / directory / target
        installed = install(rules)
        assert installed == expected, f"wrong installed files for {selected}"
        if count == len(patches):
            assert set(installed.values()) == set(base.values()) | files(ROOT / "optional"), "unreachable patch payload"

if len(sys.argv) > 1:
    shipped = files(ROOT / "fomod") | files(ROOT / "gamedata") | files(ROOT / "optional") | {ROOT / "README.md", ROOT / "LICENSE.md"}
    with ZipFile(sys.argv[1]) as archive:
        names = [z.filename for z in archive.infolist() if not z.is_dir()]
        assert sorted(names) == sorted(p.relative_to(ROOT).as_posix() for p in shipped), "wrong ZIP layout or payload"
        for p in shipped:
            assert archive.read(p.relative_to(ROOT).as_posix()) == p.read_bytes(), f"stale ZIP file: {p.name}"
    print("Release ZIP matches the tested installer and payloads")
print("fomod: OK (base only, icons only, wheel only, both)")
