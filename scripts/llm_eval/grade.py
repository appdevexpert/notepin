import json, re, sys
facts = json.load(open("facts.json"))
for f in sys.argv[1:]:
    t = open(f).read().lower()
    hit = [n for n, pats in facts if all(re.search(p, t) for p in pats)]
    miss = [n for n, _ in facts if n not in hit]
    print(f"{f}: {len(hit)}/{len(facts)}  missed: {', '.join(miss) or '-'}")
