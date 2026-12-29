<img src="docs/images/SecondTake.png" width="104" alt="Second Take icon">

# Second Take

A Mac app for comparing photos and videos in Photos, Finder folders, and unzipped Snapchat exports. You can keep the best-looking copy and give it the original capture date.

## Start with the sample

Open **Second Take** and click **Explore Sample Library**. No Photos permission is needed.

1. Open **Duplicates** and find the coffee photo from February 2022. The camera copy and the Snapchat Memory have the same file contents. The Memory has an earlier date.
2. Choose the photo you want. Open **Date to Keep** to choose the Memory date, the embedded date, or a custom time. The checkmark shows which time will be used.
3. Click **Review Changes**. Check the kept file, the date beneath it and the destination of each removal. **Change Choice** takes you back. **Undo** discards just that choice.
4. Click **Try Changes** to simulate cleanup. Reset the sample with ⌘R.

Try **Different Versions** for the lake photo saved at two resolutions, **Similar Shots** for two moments at the beach, or **Shorter Clips** to play a four-second excerpt alongside its full video.

## Scan your own library

Choose **Scan Photos Library** for your Mac’s system Photos library. To include folders or an export, use **Choose Sources**. Select Photos and the unzipped export together to compare across both. Include the export’s JSON folder if you have it.

The first scan reads originals and can take a while on a large library. Photos downloads from iCloud are off by default. Pause or cancel during analysis. When you scan again, Second Take checks for changes and reuses completed work. **Scan Details** lists unreadable items and missing originals.

| Collection | What to look for |
| --- | --- |
| Duplicates | Identical original bytes, possibly with different edits, names or library dates |
| Different Versions | Likely resizes, re-encodes or other close renditions |
| Similar Shots | Related photos from the same moment, with every shot initially kept |
| Shorter Clips | A possible excerpt aligned with a longer recording |
| Bursts | Photos from one camera burst |
| Clean Up | Screenshots, recordings, soft or dark photos, large videos and questionable dates |

Click a photo to choose it. For groups with checkboxes, keep as many as you like. Zoom and pan together to compare details. In a larger group, click a thumbnail to change the right side, or Control-click it and choose **Show on Left**. For video, use Space to play both and the sound menu to listen to one at a time when audio is available.

**Keep Both** or **Keep All** dismisses a group. Restore it under **Dismissed**. **Save & Next** saves a choice for later review. In cleanup categories, **Select** lets you mark several items for removal. The bulk action for exact matches only includes eligible groups in the current results.

## Before applying changes

**Review Changes** shows all saved choices for the current sources. Your library changes only after you confirm **Apply Changes**. Back up important originals before large cleanups.

- In Photos, the chosen item stays in place. Second Take can update its date, favorite status, location and editable album memberships. Captions and keywords depend on system and SDK support. Edits on discarded copies do not transfer.
- In folders, date and location updates create an XMP file next to the original. The image or video itself stays unchanged. An app must support that XMP file to display the new details. Existing sidecars are protected.
- Photos removals go to **Recently Deleted**. Changes to iCloud Photos can sync across devices. Folder removals use the **Finder Trash**. Second Take never empties either.
- Photos and Finder apply changes separately. If one operation fails, completed changes can remain. Read the result and rescan before continuing.

## Settings and shortcuts

Choose the default date rule in **Settings**. The default is the earliest plausible capture time. You can choose the latest, keep the selected item’s date or ask whenever dates differ. File creation and chat timestamps need a manual choice.

Similar Shots initially compares a 90-second window. Widen the window, change sensitivity or search across all dates in Settings. Exact copies and close versions are compared across dates.

| Shortcut | Action |
| --- | --- |
| ⌘O | Choose sources |
| ⌘R | Scan again or reset the sample |
| ⌘F | Find a filename, folder or album |
| ↑ or ↓ | Previous or next group |
| ⌘I | Inspect files and metadata options |
| Space | Play or pause videos |
| Return | Review the current choice |
| ⇧⌘R | Open saved choices |
| Esc | Return to the grid |

## Build

The deployment target is macOS 14. Use a Mac with current Xcode and Swift 5.10 or newer. Open `Package.swift` in Xcode or use Terminal. The app has no third-party package dependencies.

```sh
swift test
./build-macos.sh
open "Second Take.app"
```

Use the packaged app for Photos access. The bundle includes the required privacy descriptions, icon and sample media. For both processor architectures and a drag-to-install disk image, run `./build-macos.sh --universal --dmg`. The disk image goes in `dist/`.

Local builds are ad hoc signed. For external distribution, use `--identity` with your Developer ID Application identity, then notarize and staple the release separately. The build script never uploads anything.

See [How matching works](docs/Matching.md), [Data and cleanup](docs/Data.md), [App artwork](docs/Artwork.md) and [Sample images](docs/Sample.md).

[MIT License](LICENSE)
