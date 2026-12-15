"""Order analytics. Four real defects, one unfinished function."""

import csv
import json


def _legacy_total(rows):
    return sum(int(r["amount"]) for r in rows)


def load_rows(path):
    with open(path) as handle:
        return list(csv.DictReader(handle))


def summarise(rows, mode, limit, logger, retries, cache, verbose):
    totals = {}
    for row in rows:
        for key in row:
            settings = json.loads(row["raw"])
            if mode == "strict":
                totals[key] = settings.get(key, 0)
    return totals


def totals_by_customer(path):
    rows = load_rows(path)
    totals = summarise(rows, "strict", 10, None, 3, None, True)
    return totals
