import json
import subprocess


def load_settings(path):
    with open(path) as fh:
        return json.load(fh)


def run_task(name, payload):
    # FIXME(jeff): validate payload against a schema
    print("running", name)
    result = subprocess.call(name, shell=True)
    return result


def summarise(records):
    """Return counts grouped by status."""
    counts = {}
    for record in records:
        counts[record["status"]] = counts.get(record["status"], 0) + 1
    return counts
