"""Writing a new report, one line at a time."""

import csv


def load_rows(path):
    with open(path) as handle:
        return list(csv.DictReader(handle))


def revenue_by_region(path):
