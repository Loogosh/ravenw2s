-- Highlights from Twow Raid Visuals patch-O 1.4.18 (spellId -> radius / duration / type).
-- r   = radius in yards. Source: 1.14 DB2 where a radius exists, otherwise the
--       1.4.18 patch-O danger-area radius (model W/2; W is a diameter).
-- ttl = seconds. Source: 1.14 DB2 duration where present, otherwise 1.4.18 DBC
--       duration, otherwise the patch-O model S value (for spells with no duration).
-- t   = ground      cast at a ground destination (existing auto-zone scanner handles it)
--       self        cast around the caster (existing self-AoE listener handles it)
--       target      aura applied to a unit (new target-aura listener handles it)
--       target_area area centred on the cast target (data kept for future use)
-- Only entries with a circle/radius are listed. Pure colour/head-mark highlights
-- (e.g. Rune of Combustion, Thaddius charges, Attack Order) live in the reports.
-- Runtime uses t="target" (target-aura listener) and t="self" (self-AoE listener).
-- Ground rows are reference values for a later step; the existing auto-zone
-- scanner keeps using its own DB2-based values.
RW2S_HIGHLIGHTS_SOURCE = "patch-O 1.4.18"
RW2S_HIGHLIGHTS = {
  -- ground
  [51180] = { n = "Blizzard",              r = 10.0, ttl = 10.0, t = "ground" },
  [57657] = { n = "Blizzard",              r = 10.0, ttl = 12.0, t = "ground" },
  [26607] = { n = "Blizzard",              r = 10.0, ttl = 10.0, t = "ground" },
  [19717] = { n = "Rain of Fire",          r = 10.0, ttl = 6.0,  t = "ground" },
  [28794] = { n = "Rain of Fire",          r = 10.0, ttl = 6.0,  t = "ground" },
  [41372] = { n = "Rain of Destruction",   r = 10.0, ttl = 10.0, t = "ground" },
  [22275] = { n = "Flamestrike",           r = 5.0,  ttl = 8.0,  t = "ground" },
  [51113] = { n = "Flamestrike",           r = 5.0,  ttl = 8.0,  t = "ground" },
  [51298] = { n = "Ignite Rock",           r = 10.0, ttl = 12.0, t = "ground" },
  [52040] = { n = "Ignite Earth",          r = 10.0, ttl = 18.0, t = "ground" },
  [26550] = { n = "Lightning Cloud",       r = 10.0, ttl = 15.0, t = "ground" },
  [52729] = { n = "Rune of Power",         r = 8.0,  ttl = 8.0,  t = "ground" },
  [25786] = { n = "Toxic Vapors",          r = 8.0,  ttl = 120.0, t = "ground" },
  [25989] = { n = "Toxin",                 r = 5.0,  ttl = 9.0,  t = "ground" },
  [28547] = { n = "Chill",                 r = 3.0,  ttl = 15.0, t = "ground" },
  [51182] = { n = "Guided Ley-Beam",       r = 20.0, ttl = 10.0, t = "ground" },
  [52866] = { n = "Poison Cloud",          r = 8.0,  ttl = 10.0, t = "ground" },
  [49047] = { n = "Volley of Arrows",      r = 8.0,  ttl = 10.0, t = "ground" },
  [37099] = { n = "Earthquake",            r = 10.0, ttl = 3.0,  t = "ground" },
  [48306] = { n = "Earthquake",            r = 10.0, ttl = 4.0,  t = "ground" },
  [48307] = { n = "Earthquake",            r = 10.0, ttl = 4.0,  t = "ground" },
  [48308] = { n = "Earthquake",            r = 10.0, ttl = 4.0,  t = "ground" },

  -- self-centred / caster-area highlights
  [25698] = { n = "Explode",               r = 2.0,  ttl = 7.0,  t = "self" }, -- no DBC radius; patch model R2 (effect name says 4.5y)
  [19695] = { n = "Inferno",               r = 5.0,  ttl = 8.0,  t = "self" },
  [42037] = { n = "Fire Nova",             r = 20.0, ttl = 8.0,  t = "self" },
  [804]   = { n = "Explode Bug",           r = 8.5,  ttl = 4.0,  t = "self" }, -- DBC EffectRadiusIndex=40 is aura/trigger; used patch ring R8.5
  [26093] = { n = "Quake",                 r = 8.0,  ttl = 30.0, t = "self" },
  [51203] = { n = "Overflowing Hatred",    r = 15.0, ttl = 30.0, t = "self" },
  [57646] = { n = "Overflowing Arcana",    r = 15.0, ttl = 12.0, t = "self" },

  -- target auras (used by the target-aura listener)
  [20475] = { n = "Living Bomb",           r = 17.5, ttl = 8.0,  t = "target" },
  [51166] = { n = "Mark of the Highlord",  r = 9.0,  ttl = 20.0, t = "target" },
  [52011] = { n = "Guided Ley-Beam",       r = 17.5, ttl = 5.0,  t = "target" },
  [52674] = { n = "Corruption of Medivh",  r = 7.5,  ttl = 12.0, t = "target" },
  [33046] = { n = "Seed of Corruption",    r = 7.5,  ttl = 12.0, t = "target" },
  [34772] = { n = "Dream Fever",           r = 6.0,  ttl = 60.0, t = "target" },
  [36825] = { n = "Flames of Purgation",   r = 5.0,  ttl = 8.0,  t = "target" },
  [52796] = { n = "Withered Defiling",     r = 6.0,  ttl = 12.0, t = "target" },

  -- target-centred area (no target-aura handler yet)
  [52813] = { n = "Infected Secretion",    r = 10.0, ttl = 30.0, t = "target_area" },
}
