# Cut content left in the game files: what is there, what the mod brings back

Optional mod, **off by default** (`mod_cut_content = 1` in `mafia2re.ini`, or the launcher's *Cut content (mod)*
row on iOS). Code: `src/native/m2_mod_cut.cpp`. Nothing in the game files is changed or shipped: the mod only calls the
game's own Lua API and changes one argument of one engine call. With the setting at 0 no hook is installed.

Survey of the user's own GOG copy (`~/mafia2-re-data/game`): every `.sds` was read (SDS v19, zlib blocks; only
`tables/tables.sds` and `tables/ingame.sds` are encrypted and were not read), the Lua 5.1 bytecode of all 1752 scripts
was listed, and the exe's strings, Lua binding tables (`luaL_Reg` arrays) and code references were checked.

## Restored and checked on the macOS bench

| What | Evidence | Mod setting | Bench result |
|---|---|---|---|
| **Free Ride** (cut game mode) | `missionscript/freeraid_main.sds` (`scripts/missions/FreerideMain/FreerideScript.lua`); `game_director.sds`: `TempQuestStarter.gamePart0` (stream preset `free_area_state`, 50000 money, quest `freerideMain`), `ListOfQuests.freerideMain` (stream line `freeraid_main`); `skies/freeride.sds`; weather templates `DTFreeRide*`; exe: the main-menu name `FreeRide` is still hashed (0xef0cc0 → 0x1cbad30) but nothing reads it — the menu entry was removed | `mod_cut_freeride = 1`: New Game starts it instead of chapter 1 | Starts, summer city, daytime, Vito in Little Italy (69.6, 909.1), $500, Derek/Charlie/Brusky open, every car in the garage (`HasCar` true for Shubert Armoured, Hot Rod 1, Jeep…), no mission objective, pause menu and map work. Its autosave continues, with the mod on and also with it off. |
| **Unused player models** | `player/rtr*.sds` (Rags to Riches suits), `player/joe*.sds` (Joe as the player), referenced by no shop or story script | `mod_cut_outfit = RTRD1` … | Loaded without errors: RTRD1 RTRD2 RTRH RTRKSL RTRL1 RTRL2 RTRPRA RTRVEZ JOED1 JOEL1 JOEH JOEPRA; also JOED2 JOEL2 JOEKSL VITTEL_KAB VITUKL_KN (free ride, Continue, walk, camera turned to the front: `ChangePlayerModel` returns true, no errors beyond the usual run's, model whole). All Joe models (old and new) show Joe's face as a black shape; the Vito ones have their face. |

How the Free Ride start works: New Game calls the engine's start dispatcher 0x476250 (vtable 0x18f6c2c, so
`RecompOverride` reaches it) with `(kind 0, mission 1, part 1, "FirstCity", 1)`; it writes the numbers into the
datastore, and the GameDirector's `TempQuestStarter` runs `gameParts["gamePart" .. missionNumber]`. The mod passes
mission 0. Part 0 was left unfinished in one way: it has `fadeIn = false` and `FreerideScript` never ends the loading
screen, so the picture stayed black with loading hints while the game ran underneath. The mod does what the other parts
do once the player exists: `game.game:LodingFinishedNotify()`, `game.game:SoundFadeIn(1000)`,
`game.hud:FaderFadeIn(1000)` (only when `missionNumber` is 0). This is needed only for New Game: a free-ride save loaded with Continue ends its loading screen normally, with or without the mod (bench).

## Full inventory

How it was checked: (1) every `.sds` of the GOG copy listed (1987 archives); (2) all Lua bytecode in them listed
(constants, calls); (3) the exe's strings, Lua binding tables and code references; (4) the encrypted tables read from
the running game's memory on the bench (setting `mod_cut_dump = <text>` writes every guest heap block holding that
text, see `DumpBlocksWith`): the stream map (`StreamMapa.bin`, 3123 names) and the vehicle table. "Playable" means
checked on the macOS bench; "partly there" means it loads or runs but cannot be finished; "names only" means only
names, scripts or table entries are left and the data it needs is not in this copy.

### Modes and missions

| Item | Evidence | State |
|---|---|---|
| Free Ride ("Free Raid" in the stream map) | stream map section `Free Raid`: `free_area_state`, `freeraid_main`, `free_summer_load`, `free_winter_load`, `free_joe_load`, `generic_quest1..4`, `free_ride_joe_end`; see above | **Playable, in the mod** |
| Rags to Riches ("Mafia Arcade") | stream map: `Arcade_Main_Load`, `fr_director_load`, all `fr_italian/irish/chinese/bomber_m01..m10`, `fr_boss_port`, `fr_galante`, `fr_masion`/`fr_sds_mansion`, `fr_prison*`, `fr_vendetta`, `fr_smash_cars`, `fr_car_delivery`, `fr_execution`, `fr_beat_*`, `fr_destroy_*`, `fr_distillery*`, `fr_kill_enemy`, `fr_tutorial_fmv`; 149 of the 159 lines its scripts name exist (missing: `before_fmv_data_load`, `car_start`, `clear_start_pos`, `distil_load00/unload00`, `fmv_outro_start/end`, `ikona_start/init_start/end`) | **Partly there.** Bench: activating `Arcade_Main_Load` + `fr_director_load` in the free ride starts the director: Vito is moved to the prison hub, a gold job marker and the HUD prompt "View job" appear, the map says "Start the next job". Its intro video `video/dlc_rtr_1610.bik` is not in the game ("cannot open"), and pressing E at the marker opens nothing. Not offered. |
| RtR job types with no stream line | `script/fr_blocks`, `fr_fistfight`, `fr_kill_vendor`, `fr_police_chase`, `fr_racing`, `fr_rob_shop`, `fr_stealth_kill`, `fr_survival`, `fr_vip` | Scripts only: nothing loads them |
| QuickFight / QuickRace | exe menu names (0xef0ca0, 0xef0cb0), never read | Names only |
| Developer test mission | `missionscript/test_case.sds`; stream map `load_test`, `unload_test`, `AI_test`, `human2_test`, `h_test2_start/end` | Scripts and lines there, no way in; not tried |
| Gamescom demo | `script/demo05.sds`, `skies/gamescomdemo.sds`; stream map `tempDemo`; `video/demo_end.bik` named but not in the game | Partly there; not tried |
| Story leftovers with no loader | `missionscript/m09sq_wheelsonfire*.sds` + `m09sq_anims*` (side job "Wheels on Fire"), `sq_backlash_steve/tex`, `m03man`, `m03manwatcher`, `m08_derek`, `m15_man_mscr`, `m10_fmv1001init`; ~30 `script/m0x_*` (e.g. `m05_mg42`, `m07_man_under_car`, `m07_grave_anims`, `m03police_backup1/2`) | Not referenced by the stream map, the scripts or the exe by these names (they may be loaded under other names); not tried |

### Vehicles (vehicle table read from memory)

| Item | State |
|---|---|
| Half-track (`Half_track_pha`, `cars/half_track_pha.sds`) | In the table and the archive. `game.garage:CheatAddCar("Half_track_pha", true)` puts it in the garage (`HasCar` true); taking it out and driving was **not** verified, so it is not offered |
| Sherman M4A1, Wespe, Walker Rocket, Trautenberg Grande, Chaffeque, Waybar, Roller, Elysium, Desta | Table entries only; no car archives in this copy (DLC cars) |
| `emd`, `cars_universal2`, trains (`simpler_loko_1522`, `simpler_tendr`, `vagon_*`), `trailer_*`, `subway*` | Archives not named by the stream map or scripts; trains and trailers are used by the train / traffic tables, not cut |
| Garage cheats | `game.garage:CheatAddCar(name, true)`, `CheatAddCarColor`, `CheatAddCars`, `CheatAbandonCars` work (the free ride fills its garage with them) |

### Player models and characters

| Item | State |
|---|---|
| Rags to Riches suits RTRD1 RTRD2 RTRH RTRKSL RTRL1 RTRL2 RTRPRA RTRVEZ, Joe JOED1 JOED2 JOEL1 JOEL2 JOEH JOEKSL JOEPRA, Vito VITTEL_KAB (black outfit with a shoulder strap) VITUKL_KN (blue work overalls and cap) | **Playable, in the mod** (`mod_cut_outfit`). Joe's models: the face renders black (seen on JOED1 as well as the new ones) |
| VITNAH_T | Crashes the game; excluded |
| VITBIK, VITCOW, VITREB, VITSCHOOL, VITSTAR, VITSUIT, VITTUX | Names in the test mission only; no archives |
| Characters not in the stream map or scripts | `hchar/brianv2`, `frank`, `joebryl`, `joevez`, `vitmat`, `pepeobd`, `m03joeflatman`, `m09_sq_devky`, `m09_sq_harry`, `m09_vito_flat`, `m09event5_hchar`, `m09event14_hchar`, `m09sqguards`; `police_char/m14china_pol` — not tried |

### Places, menus, other

| Item | State |
|---|---|
| Interiors / shops not named by the stream map or scripts | `shops/03price`, `04roof_marcade`, `construction_prizemi`, `construction_strecha`, `crazy_horse2`, `falcone_satna`, `franhome`, `m09eventfactoryshop`, `mtrain`, `pizzeria`, `triads0`, `vitoa3shop`, `vitovila`, `odevyl`; `city_crash/sicily_crash` — many are likely loaded through the encrypted shop tables; not tried |
| Cheat screen | exe `C_GameCheatModule`, GUI calls `fillCheats`, `executeCheat`, `btnCheat%d` — GUI side not examined |
| Debug Lua API | `game.game:DbgToolActorInfo`, `EnableDebugDraw`, `SwitchDebugging`, `AllowDebugLogs`, `lua_debug>` console string — not wired to anything |
| Text | `TextDatabase_RTR.dat` (all Rags to Riches job names and texts, e.g. "Lost in Transit", "Dropping Bombers", car-theft jobs) |
| Encrypted tables | `tables/tables.sds`, `tables/ingame.sds` are encrypted on disk; the stream map and vehicle table were read from memory instead; the other tables (weapons, suits, shops) were not dumped |

## Found, not made playable (and why)

| What | Evidence | Why not |
|---|---|---|
| **Rags to Riches** (cut gang-career mode: Italians, Irish, Chinese, Bombers, 10 jobs each plus bosses) | `sds_*/missionscript/fr_game_director.sds` (`FRGameDirector`, `FRListOfQuests`, `QuestChain`, `FRRanks`, `Home`, `Weather`), `TextDatabase_RTR.dat` (job names: *Lost in Transit*, *Dropping Bombers*, …), ~70 `script/fr_*.sds`, `player/rtr*.sds`, weather `DT_RTR*`, GUI images `/maps/gui/RtR/*.dds`; exe: `game.game:RtRQuestStart/End/Cancel`, `RtRGameModule`, `rtrWarnNewGameDlg`, `crashobjects_colors_RTR.tbl` | Its director is loaded by its own stream lines (`fr_*_load`) from a separate mode that has no game part, menu or start path left; whether `StreamMapa.bin` (encrypted `tables.sds`) still lists those lines was not checked. Not tried. |
| QuickFight / QuickRace menu modes | exe: names hashed at 0xef0ca0 / 0xef0cb0, never read; `FRFight`, `FRRacing` scripts belong to Rags to Riches | Menu code removed. |
| Cheat screen | exe: `C_GameCheatModule`, GUI calls `fillCheats` / `executeCheat`, `btnCheat%d`; Lua `game.garage:CheatAddCar/CheatAddCarColor/CheatAddCars/CheatAbandonCars` | The garage cheats work (Free Ride uses them); the GUI screen itself was not looked into. |
| Developer test mission | `missionscript/test_case.sds` (`testScript/testMain.lua`): 58 named teleport points, weather and player-model switchers, FMV / shooting / throwing tests | Needs a menu of its own; models it lists (VITBIK, VITCOW, VITREB, VITSCHOOL, VITSTAR, VITSUIT, VITTUX) have no archives left. |
| Gamescom demo | `script/demo05.sds` (`Demo_05_Main`, `CON_DEMO` start points, city-limit blockers), `skies/gamescomdemo.sds` | Not tried. |
| Player model VITNAH_T | `player/vitnah_t.sds` | Crashes the game when put on (call into a heap address from 0x115db69): incomplete data. Excluded. |
| Player models JOED2, JOEL2, JOEKSL, VITTEL_KAB, VITUKL_KN | `player/*.sds` | Not tried (the run stopped at VITNAH_T). Not offered. |

## Second pass (1.2.16): what the in-game Mods menu brings back

Four parallel investigations on the macOS bench (notes kept outside the repo). What the iOS in-game **Mods** button
(free ride started from the launcher's МОДЫ only) now runs, all as Lua through `lua_cmd.lua` (m2_script.cpp):

| What | How | Bench result |
|---|---|---|
| **Rags to Riches jobs** | `ActivateStreamMapLine("fr_director_load")` (job markers, RtR texts; replaces the free-ride Lua state), then a director replica in the new state: a QuestDirector communicator answers the job script's `Loaded` with `OnLoadedFresh (variation, 1)`, creates the quest "main" it looks up, rewards on `Finished` and unloads the job's line 10 s later. 71 jobs (gangs, car thefts, the mansion finale) | "Lost in Transit" played to the end (reward, unload, no restart); others start and show their objective. Experimental: the director's own gold markers still open its missing dialog (it hangs), ranks are an empty script, unloading a running job restarts the game |
| **Teleports** | the test mission's named points, `SetPos` | 24 of the 58 points in the menu; far jumps need a key press to stream in (the overlay sends W) |
| **Weather** | `game.gfx:SetWeatherTemplate` with the six `DTFreeRide*` templates | rain, snow, night seen on screen; chapter and Gamescom templates do nothing (their skies are not loaded) |
| **Walker Rocket** | `game.garage:CheatAddCar("Walker_Rocket", true)`; `cars/walker_rocket.sds` exists in this copy | taken out of the garage and driven |

Still not playable, and why:
- **Half-track**: `half_track_pha.sds` lacks the effects and collision resources every drivable car has; the garage shows no model and won't take it out.
- **Wheels on Fire** (cut chapter 9 side job, a Gamescom 2009 build of the cut chapter 4 job "Hot Wheels"): its three archives load only by patching the stream map in memory; the objective and night come up, but its guards, cars and garage props have no loaders (about ten missing stream lines).
- **Developer test mission**: an automatic stress test (video, teleport, outfit, season, weather in a loop) that also writes save slots; its 58 points are what the teleports use.
- **Gamescom demo** (chapter 5 opening): no stream line loads `demo05.sds`, its cutscenes are not in the game.
- **Cheat screen**: no GUI layout for it is left; the four garage cheats are all the Lua side has.
- **Unused interiors** `vitovila`, `pizzeria`, `construction_strecha`, `m09eventfactoryshop`, `sicily_crash` and the characters `frank`, `brianv2`, `joebryl`, `vitmat`, `pepeobd`: in no load table; Lua can't load or spawn them. Most other "unused" interiors are loaded by the game's own city-shop table.
