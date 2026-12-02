# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## ayoprismatic/jabby 1.0.0

Fork of `alicesaidhi/jabby@0.6.1` (436e482). Same public API, depends on `ayoprismatic/vide`,
`ayoprismatic/pebble` and `ayoprismatic/jecs`. Every fix has a test in `test/spec.luau`
(`lune run test/spec`, also with `STRICT=1`), which runs a fake server and client. Not tested in Studio.

### Security

- Any player could fill the server's memory with made-up message targets, or slow down the loop with one
  `ping`. Targets are checked first, `ping` carries no arguments, the unused `peer` remotes are gone.
- Watches did not check the sender, so a player without permission could record another player's client.
- Discovery messages need a player who may use Jabby on at least one side, `ping` only answers such players.
- Queries, inspectors and watches belong to the player who opened them.

### Fixed: data

- Saving an entity changed data: escapes in texts, nested calls, rotated CFrames, BrickColors, `1e-05`,
  `inf` and `nan`, envelopes, 8 bit colours, seven digit numbers, shared and cyclic tables, objects with a
  metatable, keys that are functions or instances, raycast and
  overlap parameters. Tables over 8192 characters could not be saved.
- A typo in a value removed the component. Text after the value was ignored (`10 + 5` saved 10).
- Components with spaces or digits in their name, or without one, could not be edited.

### Fixed: server

- A message for an unknown scheduler, watch, inspector or world, or with a wrong type, broke Jabby until the
  server closed. An error in one of its systems no longer stops the others.
- Queries, inspectors, schedulers and watches of players who left kept running.
- Queries: the last row of a page was missing, rows of a larger page stayed, only one side of a relationship
  was checked, tag-only queries failed, large tables never showed, deleted pairs were missed, a huge page
  froze the server, closing in the frame of the request did nothing, a refresh did not resend lost cells.
- `scheduler:run`: systems that run themselves, yield, or remove themselves errored. Every frame of a system that
  runs more than once is sent.
- Watches: hooks stayed on the world after an error or when a world was registered twice, delete and clear
  broke the sheet, `set` with nil shifted it, pairs had no names, skipped frames, start and stop in one frame.
- Query parser: escapes, names with digits, `(A, B) C` was read as `C`, unfinished relationships.
- Picking highlighted the parent of the registered part.

### Fixed: windows

- Closed windows kept collecting all messages and left a scheduler behind. `spawn_app` returned a closer that
  made `unmount_all()` throw later.
- Scheduler: broken search patterns, systems that never ran (NaN), removed systems, frames that arrive twice.
- Entity: an unsaved change was not shown again, late replies landed in the wrong editor, added rows did
  not show or stayed after a cancel, the delete message was sent every frame.
- Registry: bad page numbers, a new query kept the old page, turning pick off left the highlight, two windows
  shared one pick action, an older packet could overwrite a newer cell.

### Faster

Medians of 11 runs on fake instances and remotes, against the original 0.6.1 source with the same
dependencies (`BASE=<old src> lune run test/benches/review_bench`).

| Case | 0.6.1 | 1.0.0 | Change |
|---|---|---|---|
| scheduler:run x20000 | 40.787 ms | 17.654 ms | -56.7% |
| server loop without clients, 1000 frames | 28.830 ms | 15.208 ms | -47.3% |
| query over 5000 entities, 30 frames | 19.759 ms | 4.904 ms | -75.2% |
| inspect an entity with a table of 100, 200 frames | 39.038 ms | 34.889 ms | -10.6% |
| scheduler window, 50 systems, 30 frames | 75.755 ms | 58.753 ms | -22.4% |
| system window, frame with 300 changes after 1000 frames | 52.598 ms | 39.072 ms | -25.7% |
| registry window, 20 rows, 30 frames of changes | 32.479 ms | 26.919 ms | -17.1% |
| lon: write and read a table of 300 | 5.487 ms | 5.279 ms | -3.8% |

- `scheduler:run` wraps every game system, it no longer builds strings, start records or closures.
- Queries only sort when the matching entities changed. Tables are only sent again when their text changed.
- The system window builds its sheet once per change, the scheduler window computes averages once per update.
- `lon` reads long texts in linear time.

Tried and reverted, no clear gain: an early return in the horizontal scroller, shared prefixes in `convert_units`,
reading the component list without a copy.

### Not changed

- `lon` method calls (`game:GetService("X")`) still fail. Fixing them would let allowed users run more than
  today.
- Revoking a player's permission does not close what they have open. Lost cells of a query are only resent by
  a refresh. Hooks of a watched system that yields stay on the world until it resumes. Watches keep every frame
  until they are closed, tables in them are shown as they are now. `lon` can call functions it finds in values. `<` in a value breaks the rich text of the pick tooltip.

## 0.2.2 - 2025-03-07

### Changed

- Tables now replicate every frame in the entity widget

### Fixed

- Signed numbers

## 0.2.1 - 2025-02-28

### Fixed

- Fix a resource leak within the scheduler widget

## 0.2.0 - 2025-02-25

### Added

- Add get_entity_from_part to `World` interface.
- Add a selector for the Home app
- Phases will now be shown inside the Scheduler
- Add change tracker widgets
- Add separated pane for tags in the entity widget
- Add encoding / decoding into LON for `CFrame`, `Enum`, `NumberSequence`, `NumberSequenceKeypoint`, `NumberRange`, `ColorSequence`, `ColorSequenceKeypoint`, `Region3`
- Add encoding into LON for `RaycastResult` (converts into table)
- Add resizeable columns for tables
- Add `get_entity_from_part` as an alternative from obtaining entities from a Part
- Add `jabby.register` to replace `jabby.public`. Jabby will focus more on this in version 0.3

### Changes

- Registry replication is now done through unreliable remotes
- Id column is now shorter by default
- Update to Jecs 0.5.0
- Switches away from greentea to `t` for editor performance by @ffrostfall
- Move location where remotes get added to ReplicatedStorage

### Fixed

- Fix type for `jabby.set_check_function`
- Fix parsing for entity pointers
- Fix tags and nil values appearing as userdata in the query widget
- Fix entity highlighting erroring when an entity has a tag
- Fix systems not updating their state properly on the server
- Query view should work jecs 0.3.0

### Removed

- Removed `mark_system_frame_end` and `mark_system_frame_start`
- Removed `jabby.public` due to roblox-ts incompatibility

## 0.1.0 - 2024-08-26

### Added

- Initial Release
