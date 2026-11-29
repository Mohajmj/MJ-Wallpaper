# MJ-Wallpaper 1.1 — UI handoff

## Scope
- Replaces the four-tab root navigation with one dark, RTL-aware home screen.
- Keeps Settings in the top header.
- Adds one unified Media entry point with Photos (video picker) and Files import actions.
- Keeps the Create workflow as a focused sheet opened by the main CTA.
- Shows imported videos on the home screen.
- Moves Reports & History into Settings so the existing capability remains reachable.
- Sets marketing version to 1.1.0 and build number to 2.

## Preserved
- `Sources/Engine` is unchanged.
- `Store.swift`, pickers, conversion pipeline, output delivery, and file formats are unchanged.
- Existing Library/Create/Reports/Settings views remain in the source; the new root view is the primary entry point.

## Validation
- Swift syntax parsing passed with `swiftc -frontend -parse`.
- `project.yml` parsed successfully as YAML.
- A full iOS build and device run require macOS with Xcode and XcodeGen; these were not available in this environment.
