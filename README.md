# C.O.M.P.A.S.S

Crimento's Omnidirectional Modulated Portable Anomalous Slipstreaming Stations.

GAMMA addon for placeable Hideout Furniture teleportation stations.

## Install

Open the **FOMOD ZIP** in Mod Organizer 2 using **Install a new mod from an archive**. The base mod is always installed. On **Compatibility patches**, tick only the mods enabled in your profile; you can select neither, either, or both:

- **HD Inventory Icons Framework** — use the regular Compass artefact’s inventory artwork and scale for the Guiding Compass. No separate texture pack is required.
- **Quick Action Wheel** — add the Guiding Compass to a custom tab in HarukaSai’s wheel.

Place C.O.M.P.A.S.S after xlibs, Hideout Furniture, and any selected patch dependencies in MO2’s left pane. To change selections, reinstall and choose **Replace**, not **Merge**, so unchecked patches are removed. Disable any old COMPASS overlays you installed as separate mods.

## Requirements

This mod was created for the G.A.M.M.A modpack.

It has not been tested with vanilla Anomaly, but should work with the required dependencies installed:

- [xlibs](https://www.moddb.com/mods/stalker-anomaly/addons/xlibs-1001) by @damiansirbu-stalker, 1.10.0 or newer, for logging, messaging, and location name detection
- [Hideout Furniture](https://www.moddb.com/mods/stalker-anomaly/addons/hideout-furniture-hf) by @Aoldri for the placeable objects framework
- [Expanded/Fixed Maps All In One](https://www.moddb.com/mods/stalker-anomaly/addons/expandedfixed-maps-all-in-one) by HailTheMonolith for several teleport failure locations

## Usage

Read *COMPASS Field Manual I: Relay Stations* to unlock the station in the workbench's **Furniture** category. It requires **Expert Tools** (`itm_expertkit`). The base cost per station is **10 Metallic Scrap, 2 Surge Suppressors, 5 Textolite, and 20 Capacitors**. You can craft the Surge Suppressor belt attachments or buy them from scientist traders.

You can deploy **10 stations by default** across all maps. To change the limit, set **Maximum deployed stations** in the C.O.M.P.A.S.S MCM menu (1–50, including your home station). Lowering the limit leaves existing stations usable. If you're at or above the limit, choosing **Place** leaves the kit in your inventory.

To power a station, carry a **Military Battery Unit** (`batteries_exo`, the battery used by powered exoskeletons) and choose **Load military battery**. A full unit gives **100% charge: four outgoing trips at 25% each**. Partly used batteries contribute their remaining charge. The station takes only what fits, leaving any excess in the battery; fully drained batteries are consumed.

If your game does **not define** the military battery, the menu offers **Load Gauss batteries** instead. In that mode each loose Gauss shot adds 12.5%, and a full eight-shot box still powers four trips. Running out of military batteries does not switch modes or spend your Gauss ammo. Existing stations keep their stored charge when you update. New stations start empty, and **packing up a station drains the remaining charge**.

Only the **departure** station pays, including when a trip is rerouted. An empty station can still receive travelers, serve as Home, and receive a Guiding Compass recall. With ten stations deployed, you can choose from nine destinations. Four rows are visible at a time; scroll to see the rest.

Choose **Set this station as home** to mark the station you're using, even if it's your only one. Only one station can be home at a time. From another station, your home appears first in the list with a green `[Home]` tag beside its region; other destinations stay in alphabetical order. Marking a station as home does not change station-to-station travel.

Calibration uses in-game time from placement, including hours spent asleep or on another map. With the default four hours, a station placed at 18:00 is ready at 22:00 even if you leave the level. On older saves, each station keeps its last recorded calibration progress if available; without a reliable record, it counts as calibrated when you upgrade. No need to pick it up or redeploy it.

Station calibration time and failure chance are configurable in MCM. **During an active emission or psy-storm, station travel always reroutes** to a random reachable point from the failure list, regardless of calibration or MCM odds. The selector shows 0% success if opened during the event; the station checks again when you choose a destination. Normal odds return when the event ends.

### Guiding Compass

Read *COMPASS Field Manual II: Personal Recall* to unlock the **Guiding Compass** (`itm_guiding_compass`) in the workbench's **Devices** category. With **Expert Tools**, combine one bare Compass artefact (`af_compass`), one RF Receiver (`detector_radio`), and one packed station kit (`itm_compass_station`). Crafting uses the kit in your inventory, not a deployed station.

At a deployed station, choose **Set this station as home**. On a surface map, right-click the Guiding Compass in your backpack and choose **Recall to home station**. After the backpack closes, the actor draws the Compass. When the right hand reaches the top of the raise, the Compass attempts to return you to the home's saved landing point, even if it is on another map. No home signal or an underground starting map blocks recall; a home that disappears before the raised-hand cue cannot receive you.

Outside emissions and psy-storms, each valid recall has a **2% chance** to shatter the Compass you activated and send you to a random station failure location instead of home. Set **C.O.M.P.A.S.S → Guiding Compass break chance** in MCM from **0%** to **100%**. If an emission or psy-storm is active **at the raised-hand cue**, you go to a random reachable failure location **without breaking the Compass**, even at 100%. If no failure landing is available during the event, travel is cancelled rather than sending you home.

The Compass sorts with PDAs and NVGs and has no passive artefact properties. GAMMA's four native quick-use slots accept consumables, not this device. Recall uses FDDA Redone's LAM2 animation manager; without it, the item and recipe still work, but recall is unavailable.

**Optional Quick Action Wheel shortcut:** Select **Quick Action Wheel** in the installer. Select a **custom** wheel tab (tab 1 in the tested GAMMA profile), then right-click the Compass in your backpack and choose **add to wheel**. Open the wheel with your configured key and left-click the Compass to start the same recall gesture. Right-click its wheel entry to remove the shortcut. The base mod does not require the wheel, and the overlay does not change F1–F4 or any keybinds.

The held Compass is drawn at 35% of the world model's size (`compass_prop_scale`). To adjust **where it sits in the glove** without resizing it, change `compass_grip_offset` in [the item config](gamedata/configs/items/items/items_guiding_compass.ltx). Its three values are metres relative to the animated right hand, not the screen. On the stock gesture, a more negative middle value moves the Compass toward the fingers; a less negative value moves it back toward the wrist. Tune in `0.005` (5 mm) steps and restart to check the two-hand pose and the raised right hand. `0, 0, 0` restores the unadjusted grip. Neither setting affects the dropped item or icon. Rigs without a usable right-hand HUD attachment retain the original full-size preview.

By default the handheld uses the stock Compass icon. With the **HD Inventory Icons Framework** patch selected, the handheld follows the regular Compass’s icon in the framework inventory, including its atlas coordinates and display scale. This changes no artefact properties; the packed station keeps its 2×1 radio icon.

### Field manuals

| Volume | Debug item section | Crafting unlock |
| --- | --- | --- |
| *COMPASS Field Manual I: Relay Stations* | `recipe_compass_station` | Deployable station |
| *COMPASS Field Manual II: Personal Recall* | `recipe_compass_recall` | Guiding Compass |

Both volumes use Strelok's Worn Notebook model and its 2×1 inventory icon; the title tells them apart.

Each volume has one hand-placed world copy per save. It appears when you visit its map, including on existing saves. NPCs ignore loose field manuals; you can pick them up and read them normally. The books are not added to traders or random loot.

Picking up or reading a volume does not spawn a replacement. If an NPC already took one on an older save, check the NPC's inventory or body. Debug copies (**F7 → Item Spawner → Items (Note)**) are separate from these placements.

Choose **Read** to add a volume to your PDA Notes. The first copy is consumed; reading another copy of a known volume leaves it in your inventory. On first reading Volume I, close the recipe viewer to see the short message from its binding. The full Monolithian note is in the Volume I PDA entry, including on saves that already learned it. As with other GAMMA manuals, let the game run for about eight seconds immediately after loading before reading so PDA interactions are active.

The workshop checks each volume's existing PDA note. If you already read a volume, you do not need another copy. Volume I unlocks only the station; Volume II unlocks only the handheld. The old `recipe_basic_4` (*The Art of Artefacts Fusion Vol. 1*) unlocks neither.

## Packaging the installer

From a clean checkout, put the installer metadata and both payload directories at the ZIP root:

```sh
python3 -m zipfile -c COMPASS-FOMOD.zip fomod gamedata optional README.md LICENSE.md
```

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
- [x] Make Volume II unlock the craftable Guiding Compass.
- [x] Have the handheld target the designated home station; reject activation in underground labs or when there is no home.
- [x] Add the handheld artefact gesture for an in-game grip and timing test.
- [x] Trigger personal recall at the raised-hand crest of the activation clip (49%).
- [x] Power stations with military exoskeleton batteries (Gauss fallback if unavailable): four outgoing trips per full charge, none spent to receive.
- [x] During active emissions and psy-storms, reroute both devices to a random eligible landing point and preserve the Guiding Compass.
- [ ] Balance crafting and travel costs, then playtest the full progression on top of the per-step checks.

### Other

- Create an actual model for the station instead of reusing the `transiver` Anomaly prop
- Optionally offer higher-resolution radio artwork via FOMOD. The bundled icon uses the same 2×1 footprint with or without HD Icons Framework.
- Add more failure destinations
