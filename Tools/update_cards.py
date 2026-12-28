#!/usr/bin/env python3
"""Build the offline Simplified Chinese card list. Pass a HearthstoneJSON build to refresh."""
import argparse
from email.utils import parsedate_to_datetime
import json
from pathlib import Path
import re
import subprocess
import tempfile


def build_tsv(records):
    ids, dbf_ids, lines = set(), set(), []
    for card in sorted(records, key=lambda c: c["dbfId"]):
        identifier, dbf_id, name = card["id"], card["dbfId"], card["name"]
        if not identifier or not name or not dbf_id or identifier in ids or dbf_id in dbf_ids:
            raise ValueError(f"Missing or duplicate card {identifier} ({dbf_id})")
        ids.add(identifier)
        dbf_ids.add(dbf_id)
        fields = [identifier, str(dbf_id), name, str(card.get("cost", 0)),
                  card.get("cardClass", ""), card.get("type", "")]
        if any(ch in field for field in fields for ch in "\t\r\n"):
            raise ValueError(f"Invalid TSV data for {identifier}")
        lines.append("\t".join(fields))
    if len(lines) < 30000 or "HERO_02" not in ids or "CORE_GIL_836" not in ids:
        raise ValueError("Expected the full card list including non-collectible cards.")
    return "\n".join(lines) + "\n"


def effect(text):
    """Keep printed text, not live-game status alternatives or formatting tags."""
    if "[DNT]" in text or "#EXPANDLIST(" in text:
        return ""
    text = re.split(r"@(?=<[bi]>)|(?<=[。！])0(?=[^回\d])", text, maxsplit=1)[0]
    text = re.sub(r"\[x\]|</?[bi]>|>/b>", "", text, flags=re.I)
    text = re.sub(r"[$#]+[ad]?", "", text)
    # In-game variable values (minion stats, current progress, etc.) aren't static.
    text = text.replace("兆示{0}", "兆示").replace("{0}的青玉魔像", "青玉魔像")
    text = text.replace("{0}。{1}。", "")
    if "白银之手新兵" in text.replace("\n", ""):
        text = text.replace("{0}", "1/1")
    text = re.sub(r"\{\d+\}|@", "X", text)
    return "\n".join(line.strip() for line in text.splitlines()).strip()


def card_detail(card):
    item = {"text": effect(card.get("text", ""))}
    # Keep rarity on the exact ID. A Core reprint may differ from the original.
    for field in ("attack", "health", "durability", "armor", "rarity"):
        if field in card:
            item[field] = card[field]
    # Most weapons have durability=0 and carry actual uses in health.
    # Locations also use the health tag for their remaining activations.
    if card.get("type") in ("WEAPON", "LOCATION") and "health" in item:
        health = item.pop("health")
        item["durability"] = item.get("durability") or health
    if "races" in card:
        item["races"] = card["races"]
    # What decides which cards an effect can offer. Only cards players can own.
    if card.get("collectible") and card.get("set") != "HERO_SKINS":
        for field, source in (("set", "set"), ("classes", "classes"), ("school", "spellSchool"), ("tags", "mechanics")):
            if source in card:
                item[field] = card[source]
        if "runeCost" in card:
            item["runes"] = "".join(letter * card["runeCost"].get(rune, 0)
                                    for letter, rune in (("B", "blood"), ("F", "frost"), ("U", "unholy")))
    return item


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    # The 37.2 client build (258741) predates the live balance hotfix in 260747.
    parser.add_argument("build", type=int, nargs="?", default=260747)
    build = parser.parse_args().build
    url = f"https://api.hearthstonejson.com/v1/{build}/zhCN/cards.json"
    with tempfile.NamedTemporaryFile() as head:
        raw = subprocess.check_output(["curl", "--fail", "--silent", "--show-error",
                                       "--location", "--compressed", "--retry", "2",
                                       "--max-time", "90", "--dump-header", head.name, url])
        lines = Path(head.name).read_text(encoding="latin-1").splitlines()
    headers = {k.strip().lower(): v.strip() for k, _, v in (line.partition(":") for line in lines)}
    records = json.loads(raw)
    tsv = build_tsv(records)
    details = {c["id"]: card_detail(c) for c in records}
    resources = Path(__file__).resolve().parents[1] / "Resources"
    resources.mkdir(exist_ok=True)
    cards = resources / "cards.tsv"
    if not cards.exists() or cards.read_text(encoding="utf-8") != tsv:
        cards.write_text(tsv, encoding="utf-8")
    (resources / "details.json").write_text(
        json.dumps(details, ensure_ascii=False, separators=(",", ":")), encoding="utf-8")
    # The app compares this with its own downloads and with the latest online table.
    source = {"tag": str(build), "etag": headers["etag"],
              "modified": parsedate_to_datetime(headers["last-modified"]).strftime("%Y-%m-%dT%H:%M:%SZ")}
    (resources / "source.json").write_text(json.dumps(source, indent=2) + "\n", encoding="utf-8")
    print(f"{url} -> cards.tsv + details.json ({len(records)} cards)")
