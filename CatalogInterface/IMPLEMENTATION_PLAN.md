# Catalog Manager: scene-first implementation plan

Updated: 2026-11-04

## Non-negotiable direction

- The application interface is the authored **`CatalogInterface` artboard** in
  [scene.rml](./scene.rml), not a newly designed replacement artboard.
- Preserve its composition, typography, colors, nested `ProjectDetails`,
  prepared buttons, `Project`, `Tag`, and `Param` components.
- Extend those components and their view models. Do not rebuild their visuals
  in SwiftUI/AppKit or add another toolbar/sidebar/dialog system.
- Swift mounts the scene and connects view-model data/actions to CSV/Python/OS
  capabilities. Local UI behavior belongs in Rive listeners/state machines.
- Use Rive scroll layouts, not pagination. Tag values remain `P/F/N/B/S/E/T/n`.
- **No add/edit functionality in the current iteration.**
- **Animation rendering in the black preview screen is deferred.** Wiring the
  selected animation's metadata, parameters and preview controls is current work.

The discarded `CatalogWorkspace`, integration harness, native name editor,
confirmation system and replacement sidebar have been removed. The Python
parsing/persistence foundation is retained; the application does not currently
expose writes.

## Priority 1: make the authored scene functional

Verified: 9 native integration tests and 59 Python tests pass. Rive verification
and inspection are clean. The original layout was rendered and compared with
its pre-wiring screenshot; the authoritative CSV tables were not changed.

### Binding tree

```text
CatalogInterface -> MainVM
  setButtons[]   -> SetButtonVM -> SetButton
  projectsList[] -> ProjectVM   -> Project
    tagsList[]   -> TagVM       -> Tag
  details        -> DetailsVM  -> existing ProjectDetails
    fileName / artboardLabel
    parameters[] -> BooleanVM | NumberVM | FileVM | EnumVM | StringVM | NoteVM
      -> ParamBoolean | ParamNumber | ParamFile | ParamEnum | ParamString | ParamNote
    triggerButton / previewButton -> StartButtonVM
    updateButton / pushButton / linkButton -> ButtonVM
  pushAllButton / serverButton / generateAllButton / syncButton -> ButtonVM
```

The added contracts and extracted tab component are in
[bindings.rml](./bindings.rml). The original placements remain in
[scene.rml](./scene.rml).

- `dataBindPathIds` hands each nested placement its instance from the owning VM.
  Do not combine this with an independent `isStateful` instance: it would make
  the displayed component and the host's data diverge.
- Each prepared button owns its click/hover/down/up/exit listeners. Click fires
  its `activate` trigger; exit clears both hover and pressed state.
- Keep one host subscription per trigger. A real pointer gesture must reach the
  same retained VM instance that the component displays.
- `ProjectDetails` listens to its preview button's trigger and toggles
  `DetailsVM.previewMode` **inside Rive**. The host resolves the matching source
  and artboard labels from catalog data.
- Keep `ButtonVM` and `StartButtonVM` distinct: component lists resolve component
  artboards by VM type.
- Authored default/named instances must contain the values used by bindings and
  subscriptions, including empty lists, false booleans, numbers and triggers.
  A property declaration alone did not materialize those values in the tested
  runtime. Verify the resolved data, not just successful compilation.

### Lists and selection

- Mount all catalog rows, using Rive clipping, scroll constraints, elastic
  physics and virtualization.
- Selection and checkboxes remain independent.
- Selection updates the existing filename/artboard labels and replaces the
  parameter list (clearing the template's sample items on load).
- Each typed parameter component (`ParamBoolean`, `ParamNumber`, `ParamFile`,
  `ParamEnum`, `ParamString`, `ParamNote`) receives the actual parsed CSV name
  and default/bounds via its corresponding VM (`BooleanVM`, `NumberVM`,
  `FileVM`, `EnumVM`, `StringVM`, `NoteVM`); notes use `NoteVM`.
- No parameter editing or promotion of preview test values to CSV is exposed.

### Group tabs

- The existing tab design is extracted into a reusable `SetButton` artboard.
  `MainVM.setButtons` supplies All / Welltory / Personal / Crew Mingle.
- All means every animation, **not an ownership assignment**.
- No ownership data exists in the current CSVs. Do not infer it from filenames
  or equate Selected 1/2 presentation tables with ownership.
- `ProjectVM.group` is prepared for manual assignments in Rive. Empty means
  unassigned; `Welltory;Personal` demonstrates multiple runtime memberships.
- Group switching preserves row instances and checkbox state. A group can be
  empty; do not silently substitute the full catalog.
- These manual assignments are currently in-memory only.

### Acceptance gates

- Original 934x800 layout remains visually recognizable, including all existing
  button and screen positions.
- 143 real entries load without modifying source tables.
- Real gestures select rows, check independently, scroll to the final entry,
  switch group tabs and activate the actual nested button VMs.
- Selected filename/artboard/parameters come from the selected CSV row.
- Main/preview toggles the Rive mode and source metadata. Trigger requests carry
  the selected trigger; they do not pretend to play an animation yet.

## Priority 2: connect prepared operation buttons

Implemented and verified:

1. `Update All`: runs `_generate_html.py --no-copy` without implicit export
   scanning while preserving the generator's existing CLI behavior and import
   tests.
2. `Server`: manages an owned loopback `127.0.0.1` HTTP server and opens the
   exact generated page (`pages/<page_stem>.html` or `index.html`).
3. Selected `Update` and `Link`: `Update` runs `_generate_html.py --no-copy --page <stem>`
   with explicit single-page scope; `Link` copies/opens the active local server
   URL when running or the deployed GitHub Pages URL otherwise.
4. Git Push / Sync: `Sync Files`, `Push`, and `Git Push All` run dry-run
   diff/scope inspection first and require explicit confirmation before
   copying changed files (never deleting extra destination `.riv` files) or
   staging/pushing scoped catalog paths (never staging `.DS_Store` or
   unrelated changes).

Python remains responsible for CSV/token/size grammar and generation.

## Priority 3: persist group membership

Implemented and verified via additive `_anim_groups.csv`
(`filename,artboard_mode,artboard,trigger,group`), one entry/group assignment
per row, allowing multiple groups per animation.
- `_anim_groups.csv` participates in `catalog_persistence.py` revision
  conflict detection, backups, and journaled rollback recovery.
- Group identity survives version bumps (`_v1` -> `_v2`) and distinguishes
  shared-artboard entries; `CatalogStore` loads persisted groups on startup and
  exposes `saveGroups(_:for:)` through `CatalogBridge.save`.

The existing `_anim_list.csv` and `_anim_names.csv` remain authoritative for
configuration and names. Selected 1/2 remain presentation sets with their
existing public URLs; they are not ownership groups.

## Priority 4: animation renderer in the authored screen

Implemented and verified using a transparent native `RiveUIView` (`previewView`)
placed directly over `MainVM.details.screenX / screenY / screenWidth / screenHeight`
(measured `630, 28, 296, 400` in the 934x800 scene under `rive 1.15.0`), scaled
and clipped using the same contain-fit transform as `CatalogSurface`.

- Loads `riv/<src>.riv` (or `riv/<src>_preview.riv` / `"preview"` artboard when
  `previewMode` is active), selects the configured `artboard` and `stateMachine`,
  supports `gpu` via `Worker.Configuration(enableGPUCanvas:)`, and registers
  referenced `fonts/` and `img/` assets.
- Binds the animation's default `ViewModelInstance`, applies CSV parameter
  defaults, propagates live `BooleanVM` / `NumberVM` updates from the details
  panel, fires `triggerButton` (`Start`) on the preview `ViewModelInstance`, and
  cancels stale loads on rapid selection.
- Note on cross-file `ArtboardProperty` vs overlay rendering: `RiveRuntime`
  6.29.0 exposes `ViewModelInstance.setValue(of: ArtboardProperty, to: Artboard?)`,
  which swaps nested artboards but does not expose custom state-machine
  selection, live parameter `ViewModelInstance` binding, referenced `fonts/` and
  `img/` loading, or multi-engine comparison in the same slot.
- Two-engine preview feasibility: the same `Screen Display` overlay slot can
  swap between native `RiveUIView` (Apple Metal/`RiveRuntime`) and `WKWebView`
  running `@rive-app/webgl2` when an engine switcher is added to the scene.

## Later: add/edit and distribution

Add/edit forms, native text entry, persistent group editing, import, full
presentation-set generation, publishing/deployment verification and iOS sync are
out of the current scene-wiring scope.

The retained JSON bridge supports `load/validate/save/recover`; its save boundary
tracks CSV/names/optional metadata revisions, preserves untouched bytes and uses
locking, atomic per-file replacement, retained backups and an interruption
journal. Keep that tested boundary when editing returns.

## Running and verification

```bash
CatalogInterface/macOS/run.sh
python3 -B -m unittest test_catalog_core test_catalog_persistence test_copy_recent
swift test --package-path CatalogInterface/macOS \
  --scratch-path "$HOME/Library/Caches/RiveCatalogManager"
rive CatalogInterface --verify
rive inspect CatalogInterface --summary
rive CatalogInterface --screenshot --advance=1s
```

Build products stay outside Dropbox. The executable's `@executable_path` runtime
search path lets it find the adjacent Rive framework without opening Xcode.
Screenshots are local checks only; do not use `rive push` for preview.
