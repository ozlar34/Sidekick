"""Small helpers over Scripts/debug-harness/sk.py for verification journeys.
  import sys; sys.path.insert(0, ".claude/skills/verify-sidekick"); import skv; from skv import sk
"""
import os, sys, time
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "../../../Scripts/debug-harness"))
import sk  # noqa: E402

NOTES = os.path.join(os.environ.get("TMPDIR", "/tmp").rstrip("/"), "sidekick-debug", "notes")

def _norm(s): return s.lower().replace("-", " ").strip()

def note(title):
    """The /state entry of the note with this title. Case and hyphens are ignored, because a fixture's title is
    'Heading one' after the one-time migration and 'heading-one' without it."""
    hits = [n for n in sk.state()["notes"] if _norm(n["title"]) == _norm(title)]
    if len(hits) != 1: raise LookupError(f"{len(hits)} notes match {title!r}: {[n['title'] for n in sk.state()['notes']]}")
    return hits[0]

def open_note(title):
    """Select a note and wait until the editor shows it. Returns its /state entry."""
    n = note(title); sk.call("POST", "/open", {"id": n["id"]})
    wait(lambda s: s["selectedNoteID"] == n["id"] and s["editor"] is not None, "editor shows " + title)
    return n

def wait(pred, what, timeout=5.0):
    """Poll /state until pred(state) is true; returns that state. Raises with `what` on timeout."""
    end = time.time() + timeout
    while True:
        s = sk.state()
        if pred(s): return s
        if time.time() > end: raise TimeoutError("timed out waiting for: " + what)
        time.sleep(0.1)

def wait_file(path, pred, what, timeout=5.0):
    """Poll a file under NOTES until pred(bytes) is true; returns the bytes. A missing file reads as None."""
    end = time.time() + timeout; full = os.path.join(NOTES, path)
    while True:
        data = open(full, "rb").read() if os.path.exists(full) else None
        if pred(data): return data
        if time.time() > end: raise TimeoutError("timed out waiting for: " + what)
        time.sleep(0.1)

def key(chars, *mods): return sk.call("POST", "/key", {"chars": chars, "mods": list(mods)})
def named(name, *mods): return sk.call("POST", "/key", {"key": name, "mods": list(mods)})
def type_(text): return sk.call("POST", "/type", {"text": text})
