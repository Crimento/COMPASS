# C.O.M.P.A.S.S

Crimento's Omnidirectional Modulated Portable Anomalous Slipstreaming Stations.

GAMMA addon for placeable Hideout Furniture teleportation stations.

## Install

Download the `.zip` from GitHub and install it as a normal MO2 addon anywhere after xlibs and Hideout Furniture.

Expected tree:

```text
C.O.M.P.A.S.S/
  gamedata/
    scripts/
      compass_station.script
```

## Requirements

This mod was created for the G.A.M.M.A modpack.

It has not been tested with vanilla Anomaly, but should work with the required dependencies installed:

- [xlibs](https://www.moddb.com/mods/stalker-anomaly/addons/xlibs-1001) by @damiansirbu-stalker for logging, messaging, and location name detection
- [Hideout Furniture](https://www.moddb.com/mods/stalker-anomaly/addons/hideout-furniture-hf) by @Aoldri for the placeable objects framework
- [Expanded/Fixed Maps All In One](https://www.moddb.com/mods/stalker-anomaly/addons/expandedfixed-maps-all-in-one) by HailTheMonolith for several teleport failure locations

## Usage

Read *COMPASS Field Manual I: Relay Stations* to unlock the station in the workbench's **Furniture** category. It requires **Expert Tools** (`itm_expertkit`). The base cost per station is **10 Metallic Scrap, 5 Aluminized Fiberglass, 5 Textolite, and 20 Capacitors**.

You can deploy **10 stations by default** across all maps. To change the limit, set **Maximum deployed stations** in the C.O.M.P.A.S.S MCM menu (1–50, including your home station). Lowering the limit leaves existing stations usable. If you're at or above the limit, choosing **Place** leaves the kit in your inventory.

Use a station's menu to fast travel to another station for free. With ten stations deployed, you can choose from nine destinations. Four rows are visible at a time; scroll to see the rest.

Choose **Set this station as home** to mark the station you're using, even if it's your only one. Only one station can be home at a time. From another station, your home appears first in the list with a green `[Home]` tag beside its region; other destinations stay in alphabetical order. The label doesn't affect travel; there's no recall device or fuel yet.

For balance and lore reasons, the station also requires calibration time after placement and has a configurable failure chance. Both can be adjusted in MCM.

### Field manuals

| Volume | Debug item section | Crafting unlock |
| --- | --- | --- |
| *COMPASS Field Manual I: Relay Stations* | `recipe_compass_station` | Deployable station |
| *COMPASS Field Manual II: Personal Recall* | `recipe_compass_recall` | None yet (planned: handheld return to the home station) |

Both volumes use Strelok's Worn Notebook model and its 2×1 inventory icon; the title tells them apart.

Each volume has one hand-placed world copy per save. It appears when you visit its map, including on existing saves; picking it up or reading it does not cause a replacement to spawn. The books are not added to traders or random loot. Debug copies (**F7 → Item Spawner → Items (Note)**) are separate from these placements.

Choose **Read** to add a volume to your PDA Notes. The first copy is consumed; reading another copy of a known volume leaves it in your inventory. On first reading Volume I, close the recipe viewer to see the short message from its binding. The full Monolithian note is in the Volume I PDA entry, including on saves that already learned it. As with other GAMMA manuals, let the game run for about eight seconds immediately after loading before reading so PDA interactions are active.

The workshop checks Volume I's existing PDA note. Saves that already have it do not need another copy. Knowing only Volume II or the old `recipe_basic_4` (*The Art of Artefacts Fusion Vol. 1*) does not unlock the station.

## Credits

- GSC Game World for creating the wonderful world of S.T.A.L.K.E.R.
- @Grokitach for the G.A.M.M.A modpack
- @damiansirbu-stalker for an extremely useful modding library providing easy access to many essential things
- @Aoldri for Hideout Furniture that allowed the base building part in Anomaly in the first place
- **Cr3pis** for the station kit's 2×1 radio icon, cropped from the Western Goods patch in the [Cr3pis Icon Pack](https://www.moddb.com/mods/stalker-anomaly/addons/cr3pis-icon-pack). It is bundled under [Cr3pis's reuse terms](https://pastebin.com/fBjRAtv8); neither Western Goods nor the icon pack is required.
- OpenAI Codex for most of the technical parts and code review

## TODO

### Progression and travel

- [x] Add two readable manuals with independent, persistent knowledge.
- [x] Place each book once on its intended map and hide a clue to Volume II in Volume I.
- [x] Verify both physical copies settle on their intended surfaces and are within pickup range.
- [x] Make Volume I unlock the Expert Tools recipe for the deployable station.
- [ ] Make Volume II unlock a new Compass-artefact recall device.
- [ ] Have the handheld target the designated home station; reject activation in underground labs or when there is no home.
- [ ] Play the artefact activation gesture and time the recall teleport to it.
- [ ] Charge the station one Gauss cell per trip, not a whole box.
- [ ] For both devices, make emissions and psy-storms send the traveller to a random eligible landing point instead of the selected station or home.
- [ ] Balance crafting and travel costs, then playtest the full progression on top of the per-step checks.

### Other

- Create an actual model for the station instead of reusing the `transiver` Anomaly prop
- Optionally offer higher-resolution radio artwork via FOMOD. The bundled icon uses the same 2×1 footprint with or without HD Icons Framework.
- Add more failure destinations
