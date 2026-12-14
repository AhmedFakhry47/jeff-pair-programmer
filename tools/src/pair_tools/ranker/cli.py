"""`pair-ranker` CLI (ISS-018, ISS-022)."""

from __future__ import annotations

import argparse
import json
import os
import sys
from pathlib import Path

from . import train as trainer


def default_feedback_path() -> Path:
    """Mirror the plugin's `vim.fn.stdpath("data")` location."""
    xdg = os.environ.get("XDG_DATA_HOME")
    if xdg:
        return Path(xdg) / "nvim" / "pair" / "feedback.jsonl"
    if sys.platform == "darwin":
        return Path.home() / ".local" / "share" / "nvim" / "pair" / "feedback.jsonl"
    return Path.home() / ".local" / "share" / "nvim" / "pair" / "feedback.jsonl"


def cmd_train(args: argparse.Namespace) -> int:
    path = Path(args.input) if args.input else default_feedback_path()
    dataset = trainer.load(path)

    print(f"feedback log: {path}")
    print(f"records: {len(dataset.rows)} ({dataset.n_positive} accepted)")

    model = trainer.train(dataset, seed=args.seed)
    metrics = model["metrics"]

    print(f"held-out AUC:  {metrics['held_out_auc']:.4f}")
    print(f"baseline AUC:  {metrics['baseline_auc']:.4f}  (per-rule accept rate)")

    if not metrics["beats_baseline"]:
        print(
            "\nThe model does NOT beat the per-rule accept-rate baseline.\n"
            "Shipping it would add complexity for no gain. Collect more data, "
            "or keep using the baseline.",
            file=sys.stderr,
        )
        if not args.force:
            return 1

    out = Path(args.output)
    out.write_text(json.dumps(model, indent=2, sort_keys=True) + "\n")
    print(f"\nwrote {out} ({len(model['weights'])} non-zero weights)")
    return 0


def cmd_inspect(args: argparse.Namespace) -> int:
    model = json.loads(Path(args.model).read_text())
    metrics = model.get("metrics", {})

    print(f"version:     {model.get('version')}")
    print(f"records:     {metrics.get('records')}")
    print(f"held-out AUC {metrics.get('held_out_auc')} vs baseline {metrics.get('baseline_auc')}")
    print(f"intercept:   {model['intercept']:+.4f}\n")

    weights = sorted(model["weights"].items(), key=lambda kv: -abs(kv[1]))
    print(f"{'feature':38s} {'weight':>9s}  effect")
    print("-" * 64)
    for name, weight in weights:
        effect = "more likely accepted" if weight > 0 else "less likely accepted"
        print(f"{name:38s} {weight:+9.4f}  {effect}")
    return 0


def cmd_score(args: argparse.Namespace) -> int:
    """Score one JSON record - used to verify the Lua scorer agrees."""
    model = json.loads(Path(args.model).read_text())
    row = json.loads(args.record)
    print(json.dumps({"score": round(trainer.score(model, row), 9)}))
    return 0


def main() -> int:
    parser = argparse.ArgumentParser(prog="pair-ranker", description=__doc__)
    sub = parser.add_subparsers(dest="command", required=True)

    p_train = sub.add_parser("train", help="train from a feedback log")
    p_train.add_argument("--input", help="feedback.jsonl (default: nvim data dir)")
    p_train.add_argument("--output", default="ranker.json")
    p_train.add_argument("--seed", type=int, default=0)
    p_train.add_argument(
        "--force", action="store_true", help="write the model even if it loses to the baseline"
    )
    p_train.set_defaults(func=cmd_train)

    p_inspect = sub.add_parser("inspect", help="print weights in a readable form")
    p_inspect.add_argument("model", nargs="?", default="ranker.json")
    p_inspect.set_defaults(func=cmd_inspect)

    p_score = sub.add_parser("score", help="score a single JSON record")
    p_score.add_argument("--model", default="ranker.json")
    p_score.add_argument("record")
    p_score.set_defaults(func=cmd_score)

    args = parser.parse_args()
    return args.func(args)


if __name__ == "__main__":
    raise SystemExit(main())
