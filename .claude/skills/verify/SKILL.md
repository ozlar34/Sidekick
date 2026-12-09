---
name: verify
description: Pointer for /verify on this repo. Proving a Sidekick change live (launch, drive, screenshots, saved files) is the verify-sidekick skill; load that.
---

# Verify Sidekick live

Moved to [`../verify-sidekick/SKILL.md`](../verify-sidekick/SKILL.md) (2026-12-09). Follow that skill: it has the launch, doctor, drive, evidence and cleanup steps, and the feature map in `../verify-sidekick/features/`.

Do not stop the app with `pkill -x Sidekick`: that also stops the installed Sidekick. Use `.claude/skills/verify-sidekick/sk-verify.sh cleanup`.
