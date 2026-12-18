# Several files on one map, and Rename

Status: approved by the owner on 18 Dec 2026.

## Why

An App Store review of 2.4 (5 stars, UK, 8 Dec 2026) asked for three things:

1. Show multiple files on a map at once.
2. Rename imported files.
3. Share To from the iPhone Files app.

The third already works and needs no change. It was checked on 18 Dec 2026 with an ad-hoc signed
2.4 build on an iOS 27.0 simulator: one KML, then KML + KMZ + GPX + GeoJSON together, shared from
Files to Pinfold. Not checked: a physical iPhone, or files stored in iCloud Drive.

## Goals

- Tick several files and see all their places on one map.
- Each place still belongs to its own file: Favorites, Seen and notes work as usual.
- Give a file any name, on every device.

## Non-goals

- Creating a merged file, or exporting KML.
- Saving a set of files as a group that can be reopened.
- Coloring pins by file. Pins keep the icons from their own file.
- Renaming the original file on disk, or renaming places.

## Approaches

Chosen by the owner:

- **Show together (picked).** A temporary combined map. Nothing is written, files stay separate,
  online lists keep updating. It can't be shared as one file.
- **Merge into one file.** A new file that can be kept and shared, but a frozen copy: online lists
  inside it stop updating, and it needs a KML writer plus copying icons, photos, Favorites and
  notes.

How to build the map (builder's call):

- **Teach the existing map to take several files (picked).** One pin, line and selection code path,
  and a single file is simply a list of one.
- **Join the parsed files into one in-memory document.** Smaller change to the map, but icons,
  photos, Favorites and notes are all looked up per file, so each would need a way back.
- **A second map view.** No risk to the current map, but two copies of the same code to maintain.

## Several files on one map

### What the user sees

In Select mode on Files, the bottom bar gains **Show on Map** (a map icon) beside Archive:

```
 [ map icon ]    3 Files Selected    [ archive icon ]
```

- It is enabled once at least one file is ticked, and is not shown in the Archive list.
- It opens a full-screen map with a Done button, framed to fit every place.
- Done returns to the list, still in Select mode with the same files ticked.
- Tapping a pin shows the usual card, plus a line with the file's name.
- Tapping the card opens the place's screen. Its "Show on Map" returns to the combined map with
  that place selected.
- The card's long-press menu and the menu-bar place commands are the usual ones.

### Rules

- A place that appears in two files is shown once per file. Marking one as a favorite does not
  change the other.
- The map appears once every file has loaded, with a spinner until then, so it doesn't jump around.
- A file that can't be opened is skipped. A banner names it: "Couldn't open "Rome"". If none can be
  opened, or none has places, the screen says so instead of showing an empty map.
- Files still in iCloud are downloaded first, as when opening them.
- Image downloads follow the same rules as opening each file. There is no new permission prompt.
- Network links inside files are not followed, and no prompt is shown for them.
- The combined map always opens fitted. It neither uses nor changes the position remembered for
  each file's own map, and it is not reopened when the app relaunches.
- A file that refreshes while the combined map is open shows its new places the next time the map
  is opened.
- The existing rule that forces clustering above 2,000 places counts all the files together.

### How it fits the code

- `PlacemarkMapRepresentable` takes a list of sources (entry, document, placemarks, annotations,
  resource revision) instead of one of each.
- Pins, overlays, selection and decoration are keyed by file folder + `stableKey`, because
  `stableKey` is only unique within a file.
- The pin image cache is also keyed by file, because two files can use the same style id for
  different icons.
- The saved camera becomes optional: the single-file map passes one, the combined map doesn't.
- The combined map is a `fullScreenCover` on the window's root with its own `NavigationRouter`, so
  it doesn't disturb the open file, the split view or session restore.
- Files are parsed off the main actor with the existing loader, a few at a time.

## Rename

### What the user sees

- **Rename** in the file's long-press menu and in its screen's "⋯" menu, in a group of its own
  just before the online-list actions. **Rename…** in the iPad/Mac File Actions menu.
- Also on the row's swipe, between Share and Refresh (owner decision, 2026-12-18, after the first build). Nothing in the Archive list.
- It opens an alert titled "Rename File" with the current name filled in, and Cancel and Save.
- Save is disabled when the name is blank. Spaces at the ends are trimmed. Two files may share a
  name.
- It is disabled for files that can't be changed, as Archive is.

### Rules

- Only `displayName` in `metadata.json` changes. The original and `sourceFilename` stay as they
  are, so Share still sends the original filename.
- The new name shows in the list, the title, search, Spotlight and Shortcuts right away, and syncs
  over iCloud.
- Online lists keep the new name when they refresh, which is how refresh already behaves.
- If two devices rename the same file at the same time, the version iCloud picks as current wins,
  as for the sidecar's other single-value fields.
- The File Description sheet uses the file's current name as its title. Today it uses the name
  inside the file, which would still show the old one.
- A failed save uses the existing "couldn't save" alert and keeps the old name.

## Testing

- Unit tests: keys don't collide when two files share a `stableKey` or a style id; Favorites go to
  the right file; a file that fails to load is reported and the others still load; rename trims,
  rejects blank names, refuses read-only files, survives a refresh and leaves the original alone.
- The existing single-file map tests keep passing.
- In the simulator, on iPhone and iPad: both features from start to finish, the single-file map
  (pins, lines, remembered position), and a large file combined with a small one.

## Left to the builder

Type and file names, how many files parse at once, and the exact wording of the empty and error
states within the project's copy rules.
