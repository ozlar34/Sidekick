# Sidekick: agent instructions

## Verifying the app: headless only
Oguz works on this Mac while you test. Never take his keyboard, mouse or screen.
- Prove a UI change in the debug app with `.claude/skills/verify-sidekick/sk-verify.sh launch` (headless: it never activates and its windows sit behind the desktop) and drive it through the harness. Recipes: `.claude/skills/verify-sidekick/SKILL.md`.
- On any Sidekick build (Sidekick.app, Sidekick Preview.app, the debug copy), never use System Events keystrokes or clicks, `set frontmost`, AXRaise, computer use, cliclick, posted CGEvents, or `open` without `-g`.
- Build or install a preview app if asked, but do not drive it: Oguz tries it himself.
- What needs real focus (first keystroke after a summon, real drags, the global hotkey): report it as not verified. Run `sk-verify.sh launch --foreground` only when Oguz asks for it in your session.
