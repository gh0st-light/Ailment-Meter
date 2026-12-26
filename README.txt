Ailment Meter 1.8 - Monster Hunter Wilds
========================================
Shows how far mount, paralysis, sleep, blast, poison, stun and elemental
blight are built up on large monsters, and when you can ride your Seikret
again after being knocked off. Read-only: it changes nothing in the game.


INSTALL
  1. REFramework           https://github.com/praydog/REFramework
  2. REFramework Direct2D  https://www.nexusmods.com/monsterhunterwilds/mods/142
     (both must match your game version)
  3. Copy the "reframework" folder from this zip into your game folder
     (Steam: right-click the game > Manage > Browse local files).

  Uninstall: delete reframework/autorun/ailment_meter.lua


WARNING
  - Values and times are NOT always exact. If you are not the quest host,
    buildup from other players can be missing.
  - With 2 or more monsters the list can overlap with a DPS meter or the
    game's HUD. Move it, lower Scale, or set "Max. monsters" to 1.


SETTINGS   Insert > Script Generated UI > Ailment Meter
  What to show     switch bars on or off, number of monsters
  Layout           position and size. "Adapt to the fight" shows only what is
                   building up or active, so the list can be empty at first.
                   With many monsters it gets smaller and adds a third column.
  Mount info       values of every weapon
  Help and status  notes and version


READING THE MOUNT ROW
  302 / 753  ~9 jumps   ~1:45   you are the host: jump attacks left with your
                                weapon, and the estimated time
  needs 753  ~14 jumps  ~2:30   you are a guest: total for the whole party
                                from zero, and a rough time
  ?  = no estimate yet          soon = could happen any moment
       As a guest the time only appears after you have seen a mount. If you
       join late, it can take one more mount.

  Mounting has no cooldown. Each mount only raises the buildup needed.


MOUNT VALUES PER ATTACK (base values without skills, February 2026)
  Great Sword     jump 55, charged jump 55 / 80 / 100, wall jump 30, sliding
                  or aerial 15-20 per hit
  Sword & Shield  jump 55, rising jump or gliding slash 45, aerial precise
                  attack 40, falling stab 1
  Dual Blades     jump 55 (20 + 35), Seikret dismount 8 per hit
  Long Sword      jump 30, jump spirit 40, double 30 + 30, triple 30 + 30 +
                  20, wall jump 65
  Hammer          jump 55, charged jump 55 / 80 / 100, aerial spin 10 per hit
  Hunting Horn    jump 55, sliding jump 55, wall jump 20
  Lance           dash jump 50 / 60 / 70 (faster is better), Seikret dismount
                  30
  Gunlance        jump thrust 55, jump slam / rising / sweep 35
  Switch Axe      axe jump 55, sword jump 50, sliding jump 45 / 40, wall jump
                  20 + 30, Seikret dismount 55
  Charge Blade    jump 55, sliding jump 45, wall jump sword 30 + 50 or axe 20
                  + 40, Seikret dismount 55
  Insect Glaive   jump 30, powered jump 20, jump advance 35, powered advance
                  15 + finisher 10, Seikret dismount 25 + 30
  Bow             jump attack 35, pierce coating 10 per hit
  Heavy Bowgun    jump melee 55, sliding melee 55, shots 0
  Light Bowgun    aerial melee 35, sliding melee 55, shots 0

  Normal ground attacks add 0.
  Needed: 75, then +230 per mount. Rey Dau, Uth Duna, Nu Udra, Gogmazios
  and Omega Planetes: 90, then +270. Quest and party size raise this.
  Source: https://github.com/dtlnor/mhws-rcol-record


PRIVACY
  Writes only reframework/data/ailment_meter.json (settings). Errors go to
  REFramework's normal log. Nothing is sent anywhere.

Use mods at your own risk.
