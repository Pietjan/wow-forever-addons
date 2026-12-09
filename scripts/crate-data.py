#!/usr/bin/env python3
"""Write addons/CraftProfit/CrateData.lua: Waylaid Crates, the bundles that fill them, and the Favor a sealed crate brings.

    crate-data.py [data dir]     default ~/src/github.com/pietjan/wow-forever-data

Sources, client tables from <data dir>/cache/<newest build>/:
- ItemXItemEffect.csv, ItemEffect.csv: a crate's use spell, "Stock Crate".
- Spell.csv: that spell's description lists the bundles in order, "$M3 Peacebloom"
  ... "$M7 Briarthorn": the item named after $Mn is filled n-1 effects in.
- SpellEffect.csv: effect index n-1 (a dummy, effect 3) holds the amount.
- ItemSparse.csv: crate names, quality and RequiredLevel (to use it, so to
  fill it), and the bundle items' IDs by name.

The shared description (spell 1308117) says "Fill the crate with any bundle
from the following list": one bundle fills a crate.

Not in the client (the filling is a server-side script):
- Favor per sealed crate: wowhead's Forever quest pages "A Sealed Crate"
  91899-91907, read 2026-12-09 (FAVOR below).
- Which sealed crate a filled crate becomes: guessed from the crate's
  quality (raw goods quality 1 -> the 5/10/15/20 family, crafted goods
  quality 2 -> the 10/20/30/40 family). The addon records what really
  happens when you fill one and uses that over this guess.
"""
import csv
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
OUT = ROOT / "addons" / "CraftProfit" / "CrateData.lua"
DUMMY = "3"  # SpellEffect.Effect
TIERS = ["Apprentice", "Journeyman", "Expert", "Artisan"]
# Sealed crate item -> Favor, from wowhead's quest pages (quest in the comment).
FAVOR = {
    248765: 5,  # 91899 Sealed Apprentice Crate
    248766: 10,  # 91900 Sealed Journeyman Crate
    248767: 15,  # 91901 Sealed Expert Crate
    248768: 20,  # 91902 Sealed Artisan Crate
    248770: 10,  # 91904 Sealed Apprentice Crate
    248771: 20,  # 91905 Sealed Journeyman Crate
    248772: 30,  # 91906 Sealed Expert Crate
    248773: 40,  # 91907 Sealed Artisan Crate
}
# Names that two items share: the one the game hands out. 11099 is Classic's
# unused copy (never seen at the auction house); mining gives 11370.
SAME_NAME = {"Dark Iron Ore": 11370}
FAMILY = {"1": 248765, "2": 248770}  # crate quality -> sealed Apprentice crate of the guessed family


def rows(path):
    with open(path, newline="", encoding="utf-8") as handle:
        return list(csv.DictReader(handle))


def build_key(name):
    return tuple(int(part) for part in name.split("."))


def lua_string(text):
    return '"' + text.replace("\\", "\\\\").replace('"', '\\"') + '"'


def main():
    data = Path(sys.argv[1]) if len(sys.argv) > 1 else Path.home() / "src/github.com/pietjan/wow-forever-data"
    needed = ("ItemXItemEffect.csv", "ItemEffect.csv", "Spell.csv", "SpellEffect.csv", "ItemSparse.csv")
    builds = sorted(
        (d for d in (data / "cache").iterdir() if d.is_dir() and re.fullmatch(r"[\d.]+", d.name) and all((d / n).exists() for n in needed)),
        key=lambda d: build_key(d.name),
    )
    if not builds:
        sys.exit(f"no cached client tables under {data / 'cache'}")
    cache = builds[-1]

    sparse = {r["ID"]: r for r in rows(cache / "ItemSparse.csv")}
    by_name = {}
    for item_id, r in sparse.items():
        by_name.setdefault(r["Display_lang"], []).append(int(item_id))
    effect_of = {r["ItemID"]: r["ItemEffectID"] for r in rows(cache / "ItemXItemEffect.csv")}
    spell_of = {r["ID"]: r["SpellID"] for r in rows(cache / "ItemEffect.csv")}
    text_of = {r["ID"]: r["Description_lang"] for r in rows(cache / "Spell.csv")}
    effects = {}
    for r in rows(cache / "SpellEffect.csv"):
        effects.setdefault(r["SpellID"], {})[int(r["EffectIndex"])] = r

    crates = []
    for item_id, r in sparse.items():
        name = r["Display_lang"]
        m = re.fullmatch(r"Waylaid Crate: (?:\w+ )?(Apprentice|Journeyman|Expert|Artisan) (\w+)", name)
        if not m:
            continue
        spell = spell_of.get(effect_of.get(item_id))
        bundles = []
        for n, bundle_name in re.findall(r"\$M(\d) ([^\n|]+)", text_of.get(spell, "")):
            effect = effects.get(spell, {}).get(int(n) - 1)
            if not effect or effect["Effect"] != DUMMY:
                sys.exit(f"{name}: no amount for {bundle_name} (spell {spell}, $M{n})")
            ids = by_name.get(bundle_name.strip(), [])
            if bundle_name.strip() in SAME_NAME:
                ids = [SAME_NAME[bundle_name.strip()]]
            if len(ids) != 1:
                sys.exit(f"{name}: {bundle_name!r} names {len(ids)} items: {ids}")
            bundles.append((ids[0], int(float(effect["EffectBasePointsF"])), bundle_name.strip()))
        if not bundles:
            sys.exit(f"{name}: no bundles in spell {spell}")
        tier = TIERS.index(m.group(1))
        sealed = FAMILY[r["OverallQualityID"]] + tier
        crates.append((int(item_id), name, tier + 1, sealed, int(spell), bundles, int(r["RequiredLevel"])))
    crates.sort()

    out = [
        "-- Generated by scripts/crate-data.py from the client tables of",
        f"-- build {cache.name}. Do not edit.",
        "local _, ns = ...",
        "",
        "-- Waylaid Crate -> { name, tier 1..4, level needed to fill it, guessed sealed crate,",
        "-- Stock Crate spell, bundles = { { item, amount }, ... } }: any one bundle fills the crate.",
        "ns.crates = {",
    ]
    for item_id, name, tier, sealed, spell, bundles, level in crates:
        parts = ", ".join(f"{{ {b[0]}, {b[1]} }}" for b in bundles)
        names = ", ".join(f"{b[1]} {b[2]}" for b in bundles)
        out.append(f"\t[{item_id}] = {{ name = {lua_string(name)}, tier = {tier}, level = {level}, sealed = {sealed}, spell = {spell}, bundles = {{ {parts} }} }}, -- {names}")
    out += [
        "}",
        "",
        "-- Sealed crate -> Merchant's Favor its quest gives (wowhead, quests 91899-91907).",
        "ns.sealedFavor = {",
    ]
    for item_id, favor in sorted(FAVOR.items()):
        out.append(f"\t[{item_id}] = {favor},")
    out += ["}", ""]
    OUT.write_text("\n".join(out), encoding="utf-8")
    print(f"{OUT.relative_to(ROOT)}: {len(crates)} crates, {sum(len(c[5]) for c in crates)} bundles, build {cache.name}")


if __name__ == "__main__":
    main()
