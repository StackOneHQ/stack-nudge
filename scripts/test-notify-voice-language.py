#!/usr/bin/env python3
"""Behaviour tests for the voice_language notify.sh posts with a phrase.

The app passes it to stackvox, so it has to name the phrase file the phrase
really came from: when a voice's own file is missing the phrase is English, and
reading that by French rules is worse than not saying which language it is.

Reuses the harness in test-notify-subagents.py (throwaway $HOME, fake panel
socket).

Usage: scripts/test-notify-voice-language.py [path/to/notify.sh]
"""

import importlib.util
import os
import shutil
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
spec = importlib.util.spec_from_file_location("harness", os.path.join(HERE, "test-notify-subagents.py"))
harness = importlib.util.module_from_spec(spec)
spec.loader.exec_module(harness)

# name, voice, event, stackvox installed, phrase file removed, expected voice_language
CASES = [
    ("english voice", "af_aoede", "stop", True, None, "en"),
    ("french voice", "ff_siwis", "stop", True, None, "fr"),
    ("french voice, permission", "ff_siwis", "permission", True, None, "fr"),
    ("hindi voice", "hf_alpha", "stop", True, None, "hi"),
    ("italian voice", "if_sara", "stop", True, None, "it"),
    ("portuguese voice", "pf_dora", "stop", True, None, "pt"),
    ("french voice, no french phrases", "ff_siwis", "stop", True, "fr.sh", "en"),
    ("french voice, no stackvox", "ff_siwis", "stop", False, None, "en"),
    # Not from a phrase file, so there is no language to report.
    ("welcome message", "ff_siwis", "welcome", True, None, None),
]

# notify.sh looks for stackvox under $HOME, which the harness only creates as it
# starts the hook.
WRAPPER = """#!/bin/sh
if [ "$WITH_STACKVOX" = yes ]; then
  mkdir -p "$HOME/.stack-nudge/venv/bin"
  ln -s /usr/bin/true "$HOME/.stack-nudge/venv/bin/stackvox"
fi
exec "$REAL_NOTIFY" "$@"
"""


def install_hook(workdir, notify, removed_phrases):
    """Copy the hook and its phrase files, so one can be removed."""
    hook_dir = tempfile.mkdtemp(dir=workdir)
    shutil.copy(notify, os.path.join(hook_dir, "notify.sh"))
    shutil.copytree(os.path.join(os.path.dirname(os.path.abspath(notify)), "phrases"),
                    os.path.join(hook_dir, "phrases"))
    if removed_phrases:
        os.remove(os.path.join(hook_dir, "phrases", removed_phrases))
    return os.path.join(hook_dir, "notify.sh")


def main():
    if sys.platform != "darwin":
        print("skipped: notify.sh only posts to the panel on macOS")
        return 0
    notify = harness.NOTIFY
    workdir = tempfile.mkdtemp(prefix="stack-nudge-test-voice-language-")
    passed = 0
    try:
        wrapper = os.path.join(workdir, "with-stackvox.sh")
        with open(wrapper, "w", encoding="utf-8") as wrapper_file:
            wrapper_file.write(WRAPPER)
        os.chmod(wrapper, 0o755)
        harness.NOTIFY = wrapper
        for name, voice, event, with_stackvox, removed, expected in CASES:
            env = {
                "REAL_NOTIFY": install_hook(workdir, notify, removed),
                "STACKNUDGE_VOICE_NAME": voice,
                "WITH_STACKVOX": "yes" if with_stackvox else "no",
            }
            posted_event = harness.posted_title("codex", {}, env, True, False, event, field="event")
            actual = harness.posted_title("codex", {}, env, True, False, event, field="voice_language")
            # Nothing posted at all would also read as "no language".
            ok = posted_event == event and actual == expected
            passed += ok
            print("%-4s %-32s expected=%-6r actual=%r" % ("PASS" if ok else "FAIL", name, expected, actual))
    finally:
        shutil.rmtree(workdir, ignore_errors=True)
    return 0 if passed == len(CASES) else 1


if __name__ == "__main__":
    sys.exit(main())
