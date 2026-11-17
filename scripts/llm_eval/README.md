# LLM eval harness (summaries / fact extraction)

Synthetic test only: `make_day.py` writes `day.txt` (7 short scenes buried in ~9.5k words of small talk,
about an hour of speech, 13.5k tokens) and `facts.json` (14 planted facts). No real recordings are used.

    cd scripts/llm_eval && python3 make_day.py
    swiftc -O -o run run.swift && ./run all        # ondevice1 | mr | pcc
    python3 grade.py out_*.txt                      # regex check; also read the output, owners can be wrong

Outputs (`day.txt`, `out_*.txt`, binaries) are gitignored.
