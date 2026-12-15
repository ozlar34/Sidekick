# Contributing

Thanks for your interest in Sidekick.

## A one-person project

One person builds Sidekick in spare time. There is no promise of a reply time,
and a pull request may wait or be closed. Before a large change, open an issue
first, so we can agree on it before you spend the time.

## Build and run

Sidekick is a Swift package (SwiftPM). There is no Xcode project.

- `./build-and-run.sh` builds a release app to `/Applications/Sidekick.app` and opens it.
- `swift build` makes a debug build in `.build/debug/`.

## Test

Run `swift test`. The tests need full Xcode, not only the Command Line Tools,
because the SwiftUI macro plugins come with Xcode.

CI runs `swift test` on every push and pull request
(`.github/workflows/test.yml`). Please make sure it passes.

## How the code is laid out

[docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) describes the modules and how they talk to each other.

## Commit messages

A commit message is `type(scope): ` and a sentence on what changes for the user,
then "Before, ..." and "Now ...", with a short slug in brackets at the end. Example:

```
fix(release): the app bundle carries the menu bar icon. Before, make-app.sh copied only AppIcon.icns; now it copies the template images too (fix release-menu-bar-icon)
```

Types in use: `feat`, `fix`, `refactor`, `chore`, `docs`.
