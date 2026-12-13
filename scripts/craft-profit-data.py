#!/usr/bin/env python3
"""Write addons/CraftProfit/Data.lua: which item teaches a recipe and the skill it needs, and the goods worth farming.

    craft-profit-data.py [guide dir]     default ~/src/github.com/pietjan/wow-profession-guide

Sources, all client tables from the profession guide's cache/<newest build>/:
- ItemEffect.csv: an item's spells; trigger 6 is "learn this spell", the
  recipe the pattern teaches (a recipe's ID in the profession window is
  its spell ID).
- ItemXItemEffect.csv: which item an ItemEffect row belongs to.
- ItemSparse.csv: the pattern's RequiredSkillRank, the skill it needs.
- SkillLine.csv, SkillLineAbility.csv: which spells are profession recipes
  (category 11), so class books and the like are left out.

Farmable goods (the farm list): trade goods of the kinds below that no
profession recipe makes (Item.csv class 7; SpellEffect effect 24 is
"create item"), with item level, vendor price, quality and name from
ItemSparse. Elementals are kept even when a recipe makes them: essences
drop from mobs, though alchemy can transmute them.

Tools (TOOLS below): items whose use makes an item, like the Salt Shaker
(Deeprock Salt into Refined Deeprock Salt). Not a profession recipe, so
no profession window lists it. From the tool's ItemEffect: the spell and
its cooldown; SpellEffect: the item made and how many (EffectBasePointsF,
0 read as 1); SpellReagents: what it uses; ItemSparse: the profession
and skill the tool needs to be used (RequiredSkill, RequiredSkillRank).

What a trainer wants for a recipe is not in the client; the addon reads it
at the trainer. Patterns that reach the client only as a hotfix are in none
of these files and are missing here.
"""
import csv
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
OUT = ROOT / "addons" / "CraftProfit" / "Data.lua"
LEARN_SPELL = "6"  # ItemEffect.TriggerType
PROFESSIONS = "11"  # SkillLine.CategoryID
CREATE_ITEM = "24"  # SpellEffect.Effect
TRADE_GOODS = "7"  # Item.ClassID
TOOLS = (15846,)  # Salt Shaker
FARMED = {"5": "cloth", "6": "leather", "7": "ore", "8": "meat", "9": "herb", "10": "elemental"}  # Item.SubclassID


def rows(path):
    with open(path, newline="", encoding="utf-8") as handle:
        return list(csv.DictReader(handle))


def build_key(name):
    return tuple(int(part) for part in name.split("."))


def main():
    guide = Path(sys.argv[1]) if len(sys.argv) > 1 else Path.home() / "src/github.com/pietjan/wow-profession-guide"
    needed = ("ItemEffect.csv", "ItemXItemEffect.csv", "ItemSparse.csv", "SkillLine.csv", "SkillLineAbility.csv", "Item.csv", "SpellEffect.csv", "SpellReagents.csv")
    builds = sorted(
        (d for d in (guide / "cache").iterdir() if all((d / name).exists() for name in needed)),
        key=lambda d: build_key(d.name),
    )
    if not builds:
        sys.exit(f"no cached client tables under {guide / 'cache'}")
    cache = builds[-1]

    skill_lines = rows(cache / "SkillLine.csv")
    lines = {r["ID"] for r in skill_lines if r["CategoryID"] == PROFESSIONS}
    line_name = {r["ID"]: r["DisplayName_lang"] for r in skill_lines}
    recipes = {int(r["Spell"]) for r in rows(cache / "SkillLineAbility.csv") if r["SkillLine"] in lines}
    item_of = {r["ItemEffectID"]: r["ItemID"] for r in rows(cache / "ItemXItemEffect.csv")}
    sparse = {r["ID"]: r for r in rows(cache / "ItemSparse.csv")}
    skill = {item: int(r["RequiredSkillRank"] or 0) for item, r in sparse.items()}
    item_effects = rows(cache / "ItemEffect.csv")
    spell_effects = rows(cache / "SpellEffect.csv")
    teaches = {}  # spell -> {item: skill}
    for row in item_effects:
        item = item_of.get(row["ID"])
        if row["TriggerType"] != LEARN_SPELL or not item or item not in skill:
            continue
        spell = int(row["SpellID"])
        if spell in recipes:
            teaches.setdefault(spell, {})[int(item)] = skill[item]

    crafted = {r["EffectItemType"] for r in spell_effects if r["Effect"] == CREATE_ITEM and int(r["SpellID"]) in recipes}
    farmable = []  # (item, kind, item level, vendor price, quality, name)
    for r in rows(cache / "Item.csv"):
        kind = FARMED.get(r["SubclassID"])
        item = sparse.get(r["ID"])
        if r["ClassID"] != TRADE_GOODS or not kind or not item:
            continue
        if r["ID"] in crafted and kind != "elemental":
            continue
        name = item["Display_lang"].replace("\\", "\\\\").replace('"', '\\"')
        farmable.append((int(r["ID"]), kind, int(item["ItemLevel"]), int(item["SellPrice"]), int(item["OverallQualityID"]), name))

    tools = []  # (spell, tool, item, makes, profession, skill, cooldown seconds, [(reagent, n)], tool name)
    effect_items = {}
    for r in rows(cache / "ItemXItemEffect.csv"):
        effect_items.setdefault(r["ItemID"], set()).add(r["ItemEffectID"])
    reagents_of = {r["SpellID"]: r for r in rows(cache / "SpellReagents.csv")}
    for tool in map(str, TOOLS):
        made = None
        for effect in item_effects:
            if effect["ID"] not in effect_items.get(tool, ()):
                continue
            for e in spell_effects:
                if e["SpellID"] == effect["SpellID"] and e["Effect"] == CREATE_ITEM:
                    made = (effect, e)
        if not made:
            sys.exit(f"tool {tool}: no use that makes an item")
        effect, e = made
        spell = effect["SpellID"]
        reagent_row = reagents_of.get(spell, {})
        reagents = [(int(reagent_row[f"Reagent_{i}"]), int(reagent_row[f"ReagentCount_{i}"])) for i in range(8)
                    if reagent_row and int(reagent_row[f"Reagent_{i}"] or 0) > 0]
        cooldown = max(int(effect["CoolDownMSec"] or 0), int(effect["CategoryCoolDownMSec"] or 0)) // 1000
        makes = max(1, int(float(e["EffectBasePointsF"] or 0)))
        need = sparse[tool]
        tools.append((int(spell), int(tool), int(e["EffectItemType"]), makes, line_name.get(need["RequiredSkill"], ""),
                      int(need["RequiredSkillRank"] or 0), cooldown, reagents, need["Display_lang"].replace('"', '\\"')))

    out = [
        "-- Generated by scripts/craft-profit-data.py from the client tables of",
        f"-- build {cache.name}. Do not edit.",
        "local _, ns = ...",
        "",
        "-- Recipe (spell ID) -> { pattern item ID, skill it needs, ... }",
        "ns.patterns = {",
    ]
    for spell, items in sorted(teaches.items()):
        pairs = ", ".join(f"{item}, {need}" for item, need in sorted(items.items()))
        out.append(f"\t[{spell}] = {{ {pairs} }},")
    out += [
        "}",
        "",
        "-- Farmable goods: item ID -> { kind, item level, vendor price, quality, name }",
        "ns.farmable = {",
    ]
    for item, kind, level, sell, quality, name in sorted(farmable):
        out.append(f'\t[{item}] = {{ "{kind}", {level}, {sell}, {quality}, "{name}" }},')
    out += [
        "}",
        "",
        "-- Tools whose use makes an item: spell ID -> { tool item ID, item made,",
        "-- how many, profession and skill needed to use it, cooldown in seconds,",
        "-- { reagent item ID, count, ... }, tool name }",
        "ns.tools = {",
    ]
    for spell, tool, item, makes, profession, need, cooldown, reagents, name in sorted(tools):
        flat = ", ".join(f"{r}, {n}" for r, n in reagents)
        out.append(f'\t[{spell}] = {{ {tool}, {item}, {makes}, "{profession}", {need}, {cooldown}, {{ {flat} }}, "{name}" }},')
    out += ["}", ""]
    OUT.write_text("\n".join(out), encoding="utf-8")
    print(f"{OUT.relative_to(ROOT)}: {len(teaches)} recipes taught by an item, {len(farmable)} farmable goods, {len(tools)} tools, build {cache.name}")


if __name__ == "__main__":
    main()
