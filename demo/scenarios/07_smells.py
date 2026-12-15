"""Imported from the old billing service. Nobody has read it in two years."""

import csv
import json


def _unused_migration_helper(rows):
    return [r for r in rows if r.get("legacy")]


def load_rows(path):
    with open(path) as handle:
        return list(csv.DictReader(handle))


def reconcile(rows, mode, limit, logger, retries, cache, verbose):
    print("DEBUG: reconcile start")
    totals = {}
    for row in rows:
        for key in row:
            settings = json.loads(row["raw"])
            if mode == "strict":
                if limit > 0:
                    if verbose:
                        if retries > 1:
                            totals[key] = settings.get(key, 0)
                        else:
                            totals[key] = 0
                    elif cache:
                        totals[key] = -1
            elif mode == "loose":
                totals[key] = 1
    print("DEBUG: reconcile done")
    return totals
