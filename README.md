# Stack Your Buffs

WoW Forever addon: keeps your own buffs up. A row of icons near the top of the screen shows only what needs attention, and clicking an icon fixes it. Covers class buffs, Well Fed food (+5% kill XP), the Cozy Sleeping Bag (+3% XP), the Elemental Attractor, flasks in raids, a trinket with no stats in raids, weapon poisons, imbues, stones and oils, and any other long buff you get. When you're grouped, a second row lets you ask party members for buffs their class can give.

## Install

`./install.sh` symlinks this folder into `_forever_/Interface/AddOns/`. Edit here, `/reload` in game.

## The reminder row

| State | Look | When |
| --- | --- | --- |
| soon | gold border, slow pulse, timer + bar | early warning (quiet) |
| final | orange border, fast pulse | final warning: sound + chat line (+ center-screen text for the bedroll and food), once per buff application |
| missing | red border, strong pulse, "CAST" / "EAT" / "UNROLL" / "USE" / "APPLY" | the buff is gone and you can fix it |
| low | blue border, "1/3" | bedroll below 3/3 while the bag is ready |
| frozen | dimmed, no pulse | buffs can't be read (combat, or the game hides them in dungeons/battlegrounds). Timers keep counting from the last good read; final warnings still come, marked "about" |

- **Left-click** fixes it: casts your highest known rank on yourself, eats the best Well Fed food in your bags, unrolls the bedroll, uses the Elemental Attractor, or applies a poison, stone or oil (`/use item` + `/use 16|17`).
- **Right-click** snoozes it for 10 minutes. **Shift+right-click** hides it until the buff is back. `/syb unsnooze` brings everything back.
- **Hovering** shows what's wrong, what the click will do, and notes like "dismount first" or "the bag can't be unrolled in towns".
- **Alt+drag** any icon moves both rows anywhere on the screen (no need to unlock); the position is saved. A short Alt+click does nothing, so it can't cast by accident. Not in combat (the game locks secure buttons). Change the key with `/syb dragkey alt|ctrl|shift|off` or in the options (Look > Move rows with). `/syb move` (drag the blue box) still works.

## What's covered

| Reminder | Default | Notes |
| --- | --- | --- |
| Well Fed | on | Warning windows: 3 min (early) and 1 min (final). When you have Well Fed food in your bags but aren't Well Fed: one chat line + a chime + the EAT icon. XP foods (tooltip mentions experience) are picked first, then the highest-level food. Waits until you leave inns and cities. Off at the level cap (toggle). |
| Cozy Sleeping Bag | on | Well-Rested (spell 429959, item 211527). Early warning at 10 min, **final warning at 3 min** (sound, center text, chat; it can't be set below 3). Also shows "low" below 3/3 when the bag is ready and you're not resting. One minute on the bag before it ends gives a fresh 2 h. Hidden at the level cap, without a bag (unless the buff is running out), and while the bag is on cooldown. |
| Elemental Attractor | on | Magical Awareness (spell 1297774, item 281371): 2 h, lets Motes of Unstable Magic drop from skilled spellcasters and bosses. A **USE** icon when the buff is missing and the Attractor is in your bags (click uses it); early and final warnings before it runs out. Never in inns and cities. Hidden without the item. |
| Class buffs | per class | Mage: Arcane Intellect, armor. Priest: Fortitude, Inner Fire, Divine Spirit, Shadowform (Shadow Protection off). Druid: Mark of the Wild, Thorns (Omen of Clarity left out: a passive proc). Paladin: blessing, aura (Righteous Fury off). Hunter: aspect, Trueshot Aura. Warlock: Demon Armor/Skin. Shaman: Lightning Shield, weapon imbue. Warrior: Battle Shout (off: 2 min buff). Group versions (Arcane Brilliance, Prayer of Fortitude, Gift of the Wild, Greater Blessings...) count. |
| Flask (in raids) | on | Inside raid instances only. A **DRINK** icon when no flask is on you: it drinks the best one in your bags for your raid role (healers Flask of Distilled Wisdom, casters Supreme Power, tanks, melee and hunters Flask of the Titans; Chromatic Resistance counts but is never suggested). **NO FLASK** (nothing to click) when you have none, with the one to bring in the tooltip. Early and final warnings before the 2 h run out. **Before the pull:** a ready check or a pull timer (DBM's and BigWigs' use the game's countdown) with no flask or no weapon oil on you gives one loud warning: center text, sound and chat. |
| No-stat trinket (in raids) | on | Inside raid instances only. A trinket that gives no stats in either trinket slot (Argent Dawn Commission, Carrot on a Stick, Lookie's Spyglass) gets a **SWAP** icon (nothing to click: you pick the raid trinket) and one loud warning (center text, sound, chat) when you enter the raid with it on or put it on there, and again at the ready check or pull timer. It's gear, not a buff, so it works while the game hides buffs in raids. Trinkets whose only power is a Use: effect (Zandalarian Hero Medallion, Diamond Flask), the anti-undead ones (Seal/Rune of the Dawn) and PvP insignias aren't on the list; `/syb trinket 1` or `2` marks the one in that slot as having no stats, or not. |
| Rogue poisons | on | Main and off hand, the highest-rank poison in your bags. "Final" also at 5 charges or fewer. Never in inns and cities. |
| Weapon oil/stone | on | Everyone but rogues and shamans, main hand and off hand. An **APPLY** icon when an oil or stone that fits the weapon is in your bags but not on it (click puts it on); early and final warnings before it wears off. Picks Mana Oil first for healers, Wizard Oil first for casters, otherwise a Sharpening Stone (edged weapons) or Weightstone (blunt weapons), then Shadow/Frost Oil. Every rank counts (Minor, Lesser, Brilliant, Blessed, Dense, Elemental...). Never in inns and cities: it shows in the open world and in dungeons. Hidden without an oil or stone, and for wands and fishing poles. **Healers:** when the best oil in your bags isn't a Mana Oil, the tooltip (and one chat line per session) says Lesser Mana Oil (+8 mana every 5 s) does more for your mana; in a raid with no oil at all, a **NO OIL** icon says to bring it. |
| Other long buffs | chat | Any buff of 5+ min not covered above (camp objects, elixirs, world buffs) is remembered per character. Each one can be set to Off / Chat (a line when it nears the end and when it runs out) / Icon + chat in the options. |

Spells with several choices (paladin aura/blessing, hunter aspect, mage/warlock armor, shaman imbue) cast the one you last cast yourself, or the one picked in the options. Aspect of the Cheetah/Pack count as having an aspect but are never cast by the reminder.

**Fell off vs ran out:** a loss is confirmed only if the buff is still missing a second later and auras were readable (so loading screens don't cause false alarms). "Ran out" means it was in its warning window; "fell off early" means dispelled, cancelled or replaced. Losses while dead are summed up in one line after you're back ("Lost on death: ...").

**Stays quiet:** dead, on a flight path, in battlegrounds, during combat (frozen). Food and bedroll reminders wait until you leave inns and cities (the bedroll's final warning still shows). Buffs under 10 min, the Elemental Attractor and weapon oils, stones and poisons don't nag in town either; out in the world and in dungeons they all do.

## Your group buffs (party)

In a group, buffs other people can use go to the people they help, and you only get a reminder for yourself if you need the buff too:

| Buff | For |
| --- | --- |
| Thorns | every tank (solo: you) |
| Arcane Intellect, Divine Spirit | mana users (mage, priest, warlock, druid, shaman, paladin, hunter) |
| Mark of the Wild, Power Word: Fortitude, Shadow Protection | everyone |

Each buff gets one icon. It shows the name of the next person who needs it (most urgent first; tanks first among equals, then you) and, when several do, how many. Left-click casts it on that person. The icon then moves on to the next one, and the tooltip lists who else is waiting. Members who are out of range, dead or offline are skipped. Party members' buffs are read the same way as yours (out of combat, and not where the game hides auras).

Roles are worked out automatically; there is nothing to set. While you're grouped the addon keeps gathering evidence and picks the strongest. The member with the highest tank score is the tank; anyone else scoring 70 or more is a tank too, so in a raid with two or three tanks each of them gets Thorns (one icon, the main tank first, then the next):

| Evidence | How it's gathered | Tank | Healer |
| --- | --- | --- | --- |
| The game's assigned role | role check / group finder | 90 | 90 |
| Raid Main Tank mark | set in the raid window | 90 | |
| Spec (WoW Forever: `C_SpecializationInfo` for you, `GetInspectSpecialization` for others; talent tabs on classic clients) | inspects each member out of combat when in range, every 2 s until everyone is known; cached per character for 12 h, again after a level-up | Protection 80; Feral + Bear Form or aggro 78; Feral alone 50 | Holy, Discipline, Restoration 80 |
| Tank form right now | Bear Form, Dire Bear Form, Righteous Fury, Defensive Stance on them | 75 | |
| Fights | seconds they held aggro or enemies were attacking them; heals they cast (fading after each fight) | 70 | 70 (3+ heals) |
| Gear | shield in the off hand (warrior, paladin), seen when inspecting | 40 | |
| Group makeup | the only warrior; the only class that can heal | 30 | 25 |

Talent trees per class: warrior Arms/Fury damage, Protection tank; paladin Holy healer, Protection tank, Retribution damage; priest Discipline/Holy healer, Shadow damage; druid Balance damage, Feral tank or damage, Restoration healer; shaman Elemental/Enhancement damage, Restoration healer; mage, warlock, rogue, hunter damage. Someone whose talents say damage or healing isn't taken for the tank just because they pulled aggro. Mana users are known from the class. Mana buffs go to healers first. If nothing shows who tanks yet, Thorns isn't suggested for anyone. `/syb roles` shows everyone's role and why, and how many members still need inspecting.

`/syb party off` (or the options checkbox) goes back to "your own buffs only".

## Party asks

When you're grouped, a second row lists buffs you're missing (or that end soon) that a group member can give: right class and level, online and alive. In-range players are preferred, then the highest level. Click to whisper them (`/syb ask party` asks in group chat instead; `/syb ask off` hides the row). Each buff can be asked for once a minute. Right-click hides that buff from the row for 30 min.

Covered: Fortitude, Mark of the Wild, Arcane Intellect and Divine Spirit (mana users only; Divine Spirit is a talent), Thorns and Shadow Protection (off), and a paladin blessing (Might for warriors, rogues, hunters and paladins, Wisdom for the rest; changeable). Buffs your own class casts aren't offered.

## Commands

`/syb` (options), `/syb status`, `/syb test` (20 s preview), `/syb move` / `/syb lock`, `/syb dragkey alt|ctrl|shift|off`, `/syb reset`, `/syb unsnooze`, `/syb sound|bigtext|chat`, `/syb bedroll <minutes>`, `/syb ask whisper|party|off`, `/syb party on|off`, `/syb roles`, `/syb trinket [1|2]` (your trinkets; mark one as having no stats, or not), `/syb auras` (current buffs with ids), `/syb diag` (API support, known spells), `/syb log ...`.

## Settings

- Per character (`StackYourBuffsCharDB`): which reminders are on, preferred spells, watch modes and seen buffs.
- Account-wide (`StackYourBuffsDB`): warning times, alerts, town rules, party settings, look, position.

## Logging

Same pattern as VendorPrinter. `Log.lua` writes to `StackYourBuffsLog` (last 5000 lines, DEBUG by default), saved on `/reload` or logout to `_forever_/WTF/Account/<ACCOUNT>/SavedVariables/StackYourBuffs.lua`. What's logged:
- events, the reminder set whenever it changes, and the buff list (names + ids) whenever it changes
- bag scans (Well Fed foods found), known spells, final warnings, losses, asks, clicks, settings and slash commands
- errors, with their stack
- spell ids in `Data.lua` that resolve to the wrong name

`/syb log [n]`, `/syb log level <lvl>`, `/syb log echo [on|off]`, `/syb log clear`.

## Files

| File | Role |
| --- | --- |
| `Log.lua` | Logger, `SafeCall` error capture, `/syb log` |
| `Core.lua` | Defaults, events, internal messages, secret-value helpers, combat deferral, sounds, center text, slash commands |
| `Data.lua` | Reminder entries (class spells with all rank ids, group versions), party ask rules, bedroll/Well Fed ids, name resolution |
| `Auras.lua` | Reads your buffs and weapon enchants (out of combat, only when readable), `/syb auras` |
| `Bags.lua` | Well Fed foods (tooltip text; XP flag), poisons/stones/oils by name, bedroll count and cooldown |
| `Roles.lua` | Automatic roles: inspect loop with talent-tree table, fight evidence (aggro, attacks, heals), forms, gear, group makeup; `/syb roles` |
| `Rules.lua` | Turns all that into reminders; group buffs on the members who need them; warning stages, loss detection, food alert, death summary, watched buffs, party asks, `/syb status` |
| `Display.lua` | The reminder row: secure click-to-fix buttons, colors, pulse, timers, tooltips, snooze, move mode, preview |
| `Ask.lua` | The party ask row |
| `Options.lua` | Options window, `/syb diag` |

## Status / to verify in game (v0.1.0, 2026-11-18)

Tested only under a mocked API (luajit). Still to check in game:
- Do the Classic spell ids match Forever's? (`/syb diag` lists known spells; a mismatch is logged as WARN.)
- Do secure buttons cast and use items with left-click-up?
- What do Well Fed food tooltips say (the "experience" wording for XP food)?
- Do the poison macros work?
- Is `C_Secrets.ShouldAurasBeSecret` true in dungeons out of combat?
- What are the camp object buff names? (They'll show up under "Other long buffs".)

2026-11-20: group buffs on the members who need them (Thorns on the tank, Intellect/Spirit on mana users, Mark/Fortitude on everyone) with tank detection. Tested in the addon sandbox (use case `StackYourBuffs/party-buffs`, plus mage, shield, attacked-by-enemies, healer-by-heals, feral-in-bear and inspect-retry cases); not yet in game. To check in game: `/syb roles` in a group (does inspecting talents work on Forever?), party members' buffs readable out of combat, and the click landing on the named member.

2026-11-29: hold Alt (or Ctrl/Shift, `/syb dragkey`) and drag any icon to move the rows, without unlocking. The position is now saved as the row's top center, so the row keeps growing from its middle. Tested in the addon sandbox (new use case `StackYourBuffs/alt-drag`; `buff-reminders`, `move-the-bar` and `party-buffs` still pass). To check in game: Alt+drag moves the rows, a short Alt+click on an icon does nothing (it relies on the game ignoring an unknown secure action type, `alt-type1 = "sybmove"`; if it shows a Lua error, tell me), and the row stays where you left it after `/reload`.

2026-12-10 (0.2.1): Thorns for every tank, not just one. Before, only the top-scoring member counted as the tank, so in a raid with two or three tanks only one of them got the Thorns reminder. Now anyone else with a strong tank sign (assigned role, raid Main Tank mark, tank talents, a tank form or stance, or holding enemies in fights) is a tank too; the icon goes to them one after the other, and its tooltip lists every tank and why. Tested in the addon sandbox (new use case `StackYourBuffs/two-tanks`, a Protection warrior and a Protection paladin in one group; the other use cases still pass). The sandbox has no raids, so to check in game: in a raid with several tanks, `/syb roles` lists each of them as a tank.

2026-12-10 (0.3.0): weapon oil and stone reminders, now on by default (they were off, so Wizard Oil in your bags never got a reminder), for the off hand too. The oil or stone is picked by role and weapon type, and none of them shows in inns and cities (open world and dungeons only; rogue poisons follow the same rule). A weapon enchant the game hides from addons for a moment (as Forever can in instances) keeps its last known state instead of looking "missing". Tested in the addon sandbox (new use case `StackYourBuffs/weapon-oil`: no reminder in Orgrimmar, the reminder in Durotar and in Blackrock Depths, one click applies the Wizard Oil, a Sharpening Stone is never offered for a staff; the other use cases still pass).

2026-12-10 (0.3.1): roles from specs. WoW Forever's talent window is retail's: there are no talent tabs (`GetTalentTabInfo`) and no global `GetSpecialization`, so the addon never inspected anyone (`/syb roles` always said "N not inspected yet") and read your own talents as nothing. A Protection paladin without an assigned group role came out as damage, and so did you as a Restoration druid. It now reads your spec from `C_SpecializationInfo` and inspects the group's specs with `GetInspectSpecialization` (as VuhDo does on Forever), taking the role the client gives for the spec; a druid's Feral spec stays "tank or damage, by what they do". The log says once per session which talent API the client has and what your spec reads as. Tested in the addon sandbox (new use case `StackYourBuffs/forever-specs`, with the sandbox's new `client.specs` mode: no talent tabs, specs only; the old code gives the exact "Bramm damage ... 3 not inspected yet" from the game). To check in game: `/syb roles` in a group should say "(spec Protection)" and so on after a few seconds near each member.

2026-12-13 (0.4.0): flask and healer oil, after a review of Koda's Hyjal Summit log (never a flask, never an oil, mana down to 3–5% in every kill). New **Flask (in raids)** reminder with a DRINK / NO FLASK icon, and a loud warning at a ready check or pull timer when the flask or the weapon oil is missing. Healers get Mana Oil suggested over Wizard Oil, and a NO OIL icon in raids when they carry none. Your raid role comes from your gear first (+healing well above +spell damage is healing gear), because Forever reads every druid's spec as plain "Druid", and a druid may tank dungeons and heal raids; then from the group roles. `/syb status` shows the role and why. Tested in the addon sandbox (new use case `StackYourBuffs/raid-healer`: DRINK and APPLY in Hyjal Summit, the healer tip, the ready check warning, both clicks, a quiet pull timer once all is on, NO FLASK / NO OIL with empty bags, nothing outside the raid; the other 8 use cases still pass). To check in game: `/syb status` in your healing gear should say HEALER (if it says "+0 healing", Forever lacks `GetSpellBonusHealing` and the role then comes from your heals in the group), and the ready check warning in the next raid.

2026-12-13 (0.5.0): a warning for a trinket with no stats in raids. Koda has the Argent Dawn Commission on as trinket 1 (Syndicator's saved gear: Argent Dawn Commission + Serenity Field; the log shows it put on at 06:06 today). New **No-stat trinket (in raids)** reminder: a SWAP icon and one loud warning when you enter a raid (or put the trinket on there), and the trinket is named in the ready check / pull timer warning. The list is short on purpose (Argent Dawn Commission 12846, Carrot on a Stick 11122, Lookie's Spyglass 273298), because on-use-only raid trinkets have no passive stats either; `/syb trinket 1|2` adds or removes one. The trinket is read from your gear, so the warning also comes while the game hides buffs (and the ready check warning now names the trinket even then, instead of saying nothing). Tested in the addon sandbox (new use case `StackYourBuffs/no-stat-trinket`: no warning in Orgrimmar, the warning once on entering Hyjal Summit, the SWAP tooltip, the ready check line, the icon gone after swapping, a Carrot on a Stick caught with buffs hidden, `/syb trinket 2`, nothing back in town; the other 9 use cases still pass). To check in game: zone into the raid with the Commission on.

2026-12-21 (0.5.1): the center-screen warnings have their own frame. They used the game's raid warning frame, which tainted it: boss messages shown there afterwards failed with "attempt to perform arithmetic on a secret number value (execution tainted by 'StackYourBuffs')". They now show just below that frame, two at most, and fade after 6 s. Tested in the addon sandbox (`StackYourBuffs/no-stat-trinket` checks that the warning shows, fades and never calls the raid warning frame; the other use cases still pass). To check in game: no `RaidWarning.lua` errors in the next raid.

## Languages

English, Spanish (Spain and Latin America) and Brazilian Portuguese, picked from the game's own language. Terms follow Blizzard's official translations. Slash commands stay the same in every language, and log lines are in English.

To add or fix one, edit the files in `Locales/`: each line is the English text and its translation, and anything missing shows in English.

## License

MIT No Attribution (see [LICENSE](LICENSE)): use it, change it, share it, sell it. No credit needed.
