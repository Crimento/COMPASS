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

The crafting recipe is unlocked by `The Art of Artefacts Fusion Vol. 3` and requires an RF receiver, a Compass artifact, and some metal scrap.

You can deploy **10 stations by default** across all maps. To change the limit, set **Maximum deployed stations** in the C.O.M.P.A.S.S MCM menu (1–50, including your home station). Lowering the limit leaves existing stations usable. If you're at or above the limit, choosing **Place** leaves the kit in your inventory.

Use a station's menu to fast travel to another station for free. With ten stations deployed, you can choose from nine destinations. Four rows are visible at a time; scroll to see the rest.

Choose **Set this station as home** to mark the station you're using, even if it's your only one. Only one station can be home at a time. From another station, your home appears first in the list with a green `[Home]` tag beside its region; other destinations stay in alphabetical order. The label doesn't affect travel; there's no recall device or fuel yet.

For balance and lore reasons, the station also requires calibration time after placement and has a configurable failure chance. Both can be adjusted in MCM.

## Credits

- GSC Game World for creating the wonderful world of S.T.A.L.K.E.R.
- @Grokitach for the G.A.M.M.A modpack
- @damiansirbu-stalker for an extremely useful modding library providing easy access to many essential things
- @Aoldri for Hideout Furniture that allowed the base building part in Anomaly in the first place
- **Cr3pis** for the station kit's 2×1 radio icon, cropped from the Western Goods patch in the [Cr3pis Icon Pack](https://www.moddb.com/mods/stalker-anomaly/addons/cr3pis-icon-pack). It is bundled under [Cr3pis's reuse terms](https://pastebin.com/fBjRAtv8); neither Western Goods nor the icon pack is required.
- OpenAI Codex for most of the technical parts and code review

## TODO

- Create an actual model for the station instead of reusing the `transiver` Anomaly prop
- Optionally offer higher-resolution radio artwork via FOMOD. The bundled icon uses the same 2×1 footprint with or without HD Icons Framework.
- Add more failure destinations
