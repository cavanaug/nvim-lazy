#!/usr/bin/python3
"""Controlled CLI boundary for navigation regression tests; never reaches a core."""
import json
import os
import sys
import time
from pathlib import Path

path = Path(os.environ["HERDR_NAV_TEST_STATE"])
state = json.loads(path.read_text())
args = sys.argv[1:]
tool = Path(sys.argv[0]).name
if tool == "hc":
    if args[0] == "get":
        print(json.dumps({"state": "live", "labels": state["labels"]}))
    elif args[0] == "label":
        for item in args[2:]:
            key, value = item.split("=", 1)
            if value:
                state["labels"][key] = value
                if key == "herdr.nvim.request":
                    request = json.loads(value)
                    handled = not state.get("reject_navigation", False)
                    if handled:
                        state["moves"].append(request["direction"])
                    state["labels"]["herdr.nvim.reply"] = json.dumps({"id": request["id"], "handled": handled})
            else:
                state["labels"].pop(key, None)
        print("{}")
    else:
        raise SystemExit("unexpected hc command")
elif tool == "herdr-app":
    state["app_calls"] = state.get("app_calls", 0) + 1
    time.sleep(float(os.environ.get("HERDR_NAV_TEST_DELAY", "0")))
    if args == ["status"]:
        print(json.dumps({"focused_pane": state["focused_pane"]}))
    elif args[:2] == ["do", "pane.go"]:
        state["moves"].append(args[-1])
        state["focused_pane"] = "p2" if state["focused_pane"] == "p1" else "p1"
        print("{}")
    else:
        raise SystemExit("unexpected herdr-app command")
elif tool == "herdr":
    assert args[:2] == ["pane", "focus"], args
    state["tui_moves"].append(args[args.index("--direction") + 1])
    print("{}")
else:
    raise SystemExit("unexpected fixture executable")
path.write_text(json.dumps(state))
