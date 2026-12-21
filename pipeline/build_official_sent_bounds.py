from pathlib import Path
import re
import pandas as pd

# Resolve paths relative to the repository root (assuming this script sits in pipeline/ or data/)
repo_root = Path(__file__).resolve().parent.parent
penn_path = repo_root / "naturalstories/parses/penn/all-parses-aligned.txt.penn"
out_path  = repo_root / "data/official_sent_bounds.tsv"

with open(penn_path, encoding="utf-8") as f:
    text = f.read()

# Split each constituent parse tree by top-level (ROOT (skipping leading whitespace)
raw_trees = [t for t in re.split(r"(?=\(ROOT\b)", text) if t.strip()]

records = []
for sent_id, tree in enumerate(raw_trees, start=1):
    # Match all leaf nodes formatted as token/item.zone or token/item.zone.sub (ignoring -NONE- traces)
    matches = re.findall(r"[^\s()]+\/(\d+)\.(\d+)(?:\.[A-Za-z0-9]+)?\)", tree)
    
    # Deduplicate (item, zone) pairs in order of appearance within the current sentence
    # (e.g., merging sub-tokens 1.10.1 and 1.10.2 back into a single presentation zone 10)
    seen = set()
    sent_zones = []
    for item_str, zone_str in matches:
        key = (int(item_str), int(zone_str))
        if key not in seen:
            seen.add(key)
            sent_zones.append(key)
            
    sent_len = len(sent_zones)
    for idx, (item_id, zone_id) in enumerate(sent_zones, start=1):
        records.append({
            "item": item_id,
            "zone": zone_id,
            "official_sent_id": sent_id,
            "official_in_sent_pos": idx,
            "official_sent_len": sent_len,
            "is_sent_initial": (idx == 1),
            "is_sent_final": (idx == sent_len)
        })

df_bounds = pd.DataFrame(records)

# Defensive check: inspect whether any presentation zones span across multiple parse trees
unique_zones = df_bounds[["item", "zone"]].drop_duplicates().shape[0]
print(f"* Total constituent parse trees parsed (sentences): {len(raw_trees)}")
print(f"* Total (item, zone) rows extracted:                {len(df_bounds)} (unique zones: {unique_zones})")

out_path.parent.mkdir(parents=True, exist_ok=True)
df_bounds.to_csv(out_path, sep="\t", index=False)
print(f"Saved official sentence boundary mapping to: {out_path}")
