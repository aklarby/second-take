<p align="center">
  <img src="docs/images/SecondTake.png" width="112" height="112" alt="">
</p>

<h1 align="center">Second Take</h1>

<p align="center">
  Find duplicate photos and videos, compare similar shots, and check Shared Albums.
  <br>
  Choose the copy you want to keep and the date that belongs to it.
</p>

<p align="center">
  <strong><a href="https://github.com/aklarby/second-take/releases/latest/download/SecondTake.dmg">Download for Mac</a></strong> ·
  <a href="https://github.com/aklarby/second-take/releases/latest">Release notes</a> ·
  <a href="docs/Matching.md">How matching works</a> ·
  <a href="docs/Data.md">Privacy and cleanup</a> ·
  <a href="#build">Build from source</a>
</p>

## Install

Open **SecondTake.dmg**, drag **Second Take** into **Applications**, and open the app. It runs on Apple silicon and Intel Macs with macOS 14 or later.

Compare your Photos library, Finder folders and unzipped Snapchat exports on your Mac. Second Take has no account or upload service. iCloud downloads are off by default, and you review changes before they’re applied.

Choose **Second Take → Check for Updates…** to read release notes and install a newer version.
You can opt into daily checks in the same menu. You approve each installation.
If your copy has no update menu, install Second Take 1.1.2 or later once from the download link above.

## Start with the sample

Open **Second Take** and click **Explore Sample Library**. No Photos permission is needed.

1. Open **Check Dates** and select the hillside photo. Compare the camera date with the day in its filename. Choose **Use This Day…** to check the time or **Skip** to decide later.
2. In **Duplicates**, open the coffee photos. Under **Date to Keep**, choose the Snapchat Memory time, then click the camera copy to keep it. The photo and date can come from different copies.
3. Open **Review Changes**. Check the kept file, the date beneath it and the destination of each removal. **Change Choice** takes you back. **Undo** discards just that choice.
4. Click **Try Changes** to simulate cleanup. Reset the sample with ⌘R.

Try **Different Versions** for the lake photo saved at two resolutions, **Similar Shots** for two moments at the beach, or **Shorter Clips** to play a four-second excerpt alongside its full video.

## Check Shared Albums

Choose **Check Shared Albums** on the welcome screen, **Shared Albums** in the sidebar, or press ⇧⌘A. You can do this without a duplicate scan. The sample library includes two overlapping albums if you want to try it first.

Select an album or browse **All Albums**. Open a thumbnail to inspect the date, resolution and any candidate from your Photos library. Use the left and right arrow keys to move between items. Double-click a photo to zoom. For videos, press Space to play or pause.

| Result | Meaning |
| --- | --- |
| No Local Match | No match was found in the previews Second Take could compare. A copy could still exist. |
| Possible Matches | A similar image, a video thumbnail with a close duration, or matching capture details warrant a closer look. |
| Unchecked | An item lacked a usable preview, no comparable library previews were available, or Photos access was limited. |
| In Library | The library contains the same Photos asset or a copy with identical original files. |

The check is read-only and always uses local media. It covers the Shared Albums that Photos exposes to Second Take. Hidden items and Finder folders are excluded. iCloud Shared Photo Library is a separate feature. Check the preview coverage in the footer before drawing conclusions.

To keep a copy, [open the shared album in Photos](https://support.apple.com/en-us/148570), select the items, Control-click and choose **Save to Library** or **Import**. Return to Second Take and choose **Check Again**. A shared copy may have different metadata or a lower resolution than the original.

## Scan your own library

Choose **Scan Photos Library** for your Mac’s system Photos library. To include folders or an export, use **Choose Sources**. Select Photos and the unzipped export together to compare across both. Include the export’s JSON folder if you have it.

The first time you choose Photos or Shared Albums, macOS asks for access. Choose **Allow Full Access** to compare your whole library. If you previously declined, open **System Settings → Privacy & Security → Photos**, allow Second Take and try again. If access already appears enabled but the app can’t confirm it, quit any older copies and open the [latest signed version](https://github.com/aklarby/second-take/releases/latest/download/SecondTake.dmg). Folder scans and the sample library work without Photos access.

The first duplicate scan reads originals and can take a while on a large library. Photos downloads from iCloud are off by default. You can pause or cancel during analysis. When you scan again, Second Take checks for changes and reuses completed work.

For a full offline scan with iCloud Photos, check that you have enough free space. In [Photos → Settings → iCloud](https://support.apple.com/en-euro/guide/photos/phtf5e48489c/mac), choose **Download Originals to this Mac** to turn off **Optimize Mac Storage**. Leave iCloud Photos enabled and wait for the downloads to finish. You can keep optimization on and run a partial scan if space is tight. Second Take leaves your Photos settings alone.

**Scan Details** groups originals that require iCloud separately from unreadable files and other failures. Expand the count to browse or search skipped filenames. Only items that were analyzed are included in comparison results.

| Collection | What to look for |
| --- | --- |
| Duplicates | Identical original bytes, possibly with different edits, names or library dates |
| Different Versions | Likely resizes, re-encodes or other close renditions |
| Similar Shots | Related photos from the same moment, with every shot initially kept |
| Shorter Clips | A possible excerpt aligned with a longer recording |
| Bursts | Photos from one camera burst |
| Clean Up | Screenshots, recordings, soft or dark photos, large videos and questionable dates |

## Choose what to keep

For a pair in **Duplicates** or **Different Versions**, choose **Keep Left** or **Keep Right** directly in the grid. The other copy is marked for removal in Review. Click the images to compare them first. In the comparison, click the copy you want to keep to advance. Use the back arrow to revisit your last choice.

- **Skip** leaves a group in the grid for later.
- **Keep Both** or **Keep All** leaves the originals alone and hides that match on future scans. Restore it under **Dismissed**.
- **Mark for Removal** adds one cleanup item to Review. Keep browsing, or use **Select** for several items at once.
- **Check Dates** shows the stored date and each distinct alternative with its source. Keep the current date to dismiss the suggestion, choose another date to review, or set a custom time. A filename supplies only a calendar day. Check the time before using it.

Double-click a photo to zoom. Drag while zoomed to compare the same area. For groups with checkboxes, keep as many as you like. In a larger group, click a thumbnail to change the right side, or Control-click it and choose **Show on Left**. For video, use Space to play both and the sound menu to listen to one at a time.

When dates differ, choose the date before clicking a copy. The default is the earliest plausible capture time. Use **Settings → Date to Keep → Ask when dates differ** to require an explicit choice. File creation and chat timestamps need a manual choice. Open File Information with ⌘I for more options.

## Before applying changes

**Review Changes** shows all saved choices for the current sources. Your library changes only after you confirm **Apply Changes**. Back up important originals before large cleanups.

- In Photos, the chosen item stays in place. Second Take can update its date, favorite status, location and editable album memberships. Captions and keywords depend on system and SDK support. Edits on discarded copies do not transfer.
- In folders, date and location updates create an XMP file next to the original. The image or video itself stays unchanged. An app must support that XMP file to display the new details. Existing sidecars are protected.
- Photos removals go to **Recently Deleted**. Changes to iCloud Photos can sync across devices. Folder removals use the **Finder Trash**. Second Take never empties either.
- Photos and Finder apply changes separately. If one operation fails, completed changes can remain. Read the report and check any remaining choices in Review.

After cleanup, Second Take updates the affected groups and returns to your collection. You can continue without another scan. Use **Scan Again** to pick up changes made outside the app. You can keep browsing while the same sources refresh.

## Settings and shortcuts

Similar Shots initially compares a 90-second window. Widen the window, change sensitivity or search across all dates in Settings. Exact copies and close versions are compared across dates.

| Shortcut | Action |
| --- | --- |
| ⌘O | Choose sources |
| ⌘R | Scan again or reset the sample |
| ⇧⌘A | Check Shared Albums |
| ⌘F | Find a filename, folder or album |
| ← or →, ↑ or ↓ | Previous or next group |
| 1 or 2 | Keep the left or right copy of a pair |
| S | Skip for now |
| K | Keep the item or group and dismiss it |
| Delete | Mark a single cleanup item for removal |
| ⌘I | Inspect files and metadata options |
| Space | Play or pause videos |
| Return | Add a checkbox selection to Review |
| ⇧⌘R | Open saved choices |
| Esc | Return to the grid |

## Build

The deployment target is macOS 14. Use a Mac with current Xcode and Swift 5.10 or newer. Open `Package.swift` in Xcode or use Terminal. The Mac packaging script downloads and verifies [Sparkle](https://sparkle-project.org/) on the first build. SwiftPM tests run without the updater.

```sh
swift test
./build-macos.sh
open "Second Take.app"
```

For changes to the app, see the [Swift conventions and code map](AGENTS.md). Run `./check-swift.sh` to check formatting, size and imports.

Use the packaged app for Photos access. The bundle includes the required privacy descriptions, icon, license and sample media. Run `./build-macos.sh --dmg` to create a local universal disk image in `dist/`. This leaves the development app in place.

Local builds are ad hoc signed. See [Distributing Second Take](docs/Distribution.md) for Developer ID signing and notarization. The build script never uploads anything.

See [How matching works](docs/Matching.md), [Data and cleanup](docs/Data.md), [App artwork](docs/Artwork.md) and [Sample images](docs/Sample.md).

[MIT License](LICENSE)
