# CHIM-BiSR for CHIM

The CHIM version of CHIM-BiSR, for **Bathing in Skyrim - Renewed**. It does the same job as the CHIM (Legacy) plugin in the repository root, which stays unchanged.

Followers keep a sticky dirt marker. They can complain about their own hygiene, comment on the player's smell, and wash themselves with `Take_Bath` when they have soap or a wash rag and are at water or a wash basin.

## What the mod holds

```text
chim4/
  CHIM/Plugins/chim-bisr/       server half (this folder)
  Scripts/Source/ChimBisrChim.psc
  Scripts/Source/mzinCHIM.psc
```

| Piece | What it does |
| --- | --- |
| `plugin.json` | Settings, the `dirt_changed` event type, the `Take_Bath` action and the load script |
| `src/ChimBisrPlugin.php` | Keeps each actor's last tier, adds the hygiene section to NPC prompts, writes follower comments |
| `src/TakeBathAction.php` | Offers `Take_Bath` to dirty followers while **Allow Take_Bath** is on |
| `ChimBisrChim.psc` | Reads BiSR dirt, sends tier changes, asks for comments, runs `Take_Bath` in game |
| `mzinCHIM.psc` | CHIM version of the bridge the patched `mzinBathePlayerAlias` calls; forwards to `ChimBisrChim` |

The patched `mzinBathePlayerAlias.pex` is reused unchanged from `SkyrimPatch/Scripts/`. It scans every half game hour and on wash finish, and calls `mzinCHIM`.

## Install for CHIM

No release ships the CHIM version yet, so build it from this `chim4/` folder. The release ZIPs (`BiSR-CHIM-Patch.zip` and the tarballs) are all CHIM (Legacy).

1. Compile `chim4/Scripts/Source/ChimBisrChim.psc` and `mzinCHIM.psc` against `CHIM_API.psc` (shipped by CHIM) and the Bathing in Skyrim sources, as for the CHIM (Legacy) patch. Do not ship `CHIM_API.pex`.
2. Make one MO2 or Vortex mod with:
   - `CHIM/Plugins/chim-bisr/` (this folder);
   - `Scripts/ChimBisrChim.pex` and `Scripts/mzinCHIM.pex` (from step 1);
   - `Scripts/mzinBathePlayerAlias.pex` from `SkyrimPatch/Scripts/`.
3. Load it **below** Bathing in Skyrim - Renewed. Do not install the CHIM (Legacy) patch (`BiSR-CHIM-Patch.zip`) next to it: both ship `mzinCHIM`.
4. Start the game. CHIM uploads and enables the plugin on connect.
5. Settings are in the CHIM menu > **Plugins**, or on the server's **Server Plugins** page.

Server Plugins checks this repo's newest GitHub release for updates. Until a release ships the CHIM version, it may show the newest CHIM (Legacy) release as **Update available**. That release is not for CHIM: keep the build from this folder.

Bathing in Skyrim must be **enabled** in its MCM. Requirements: Bathing in Skyrim - Renewed, SKSE, PapyrusUtil, PO3 Papyrus Extender and CHIM.

CHIM checks `Bathing in Skyrim.esp` and PapyrusUtil before it uploads the plugin. PO3 Papyrus Extender is not checked: SKSE reports it as `powerofthree's Papyrus Extender`, but on VR and older Skyrim SE builds CHIM checks DLL names, and that DLL is `po3_PapyrusExtender.dll`.

## Install for CHIM (Legacy)

Unchanged. Use `BiSR-CHIM-Patch.zip` and `CHIM-BiSR.tar.gz` as the root README says.

## How the CHIM (Legacy) pieces map

| CHIM (Legacy) | CHIM |
| --- | --- |
| `plugins.chim_bisr_settings` table and `index.php` | Manifest `settings`, drawn on Server Plugins and in game |
| `plugins.chim_bisr_actor_state` table | `npcData()` per follower and `saveStore()` for the player; both follow saves |
| `bisr_dirt@...` and "is a bit dirty" `infoaction` lines, parsed in `preprocessing.php` | Event `plugin.chim-bisr.dirt_changed` from `CHIM_API.SendContextEvent` |
| Prompt injection and actor profile enricher (`globals.php`, `context_pre.php`) | Prompt section `bisr_hygiene` |
| `requestMessageForActor(..., "chat")` comments | `CHIM_API.RequestTurn`, answered in `plugin.turn.requested` |
| `ExtCmdBiSR_Bathe` / `Take_Bath` CSV action and `CHIM_CommandReceived` | PHP action `Take_Bath` with `game.script` `ChimBisrChim` |
| `core_npc_master.plugin_extended_data.chim_bisr` copy | `npcData()` itself; route `GET /api/v1/plugin/chim-bisr/hygiene` lists the party and the player |

## Differences

- **Enable CHIM-BiSR** is gone. Turn the plugin on or off on Server Plugins or in the in-game Plugins window.
- Only tier changes are sent, not every 1% change of dirt. The prompt only ever used the tier.
- A first clean reading after install is remembered without a prompt line, so clean followers add nothing.
- `Take_Bath` is offered only while the follower's last reported tier says they feel dirty.
- Comments respect **Followers Comment On Their Own Dirt** and **Followers Comment On Your Dirt** in the game half too.
