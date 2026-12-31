# How Second Take finds matches

## Originals

A library item has a stable source identifier and a separate content hash. Two files with equal names, dimensions or byte counts can have different content. A SHA-256 digest covers every original byte, read in chunks. A renamed copy remains a duplicate.

For Photos assets with several original resources, the digest includes resource types and each component’s digest. A Live Photo needs its paired movie. Files in Photos with the same original may have different nondestructive edits. Check edited copies individually. Items that could only be read in part are protected.

## Photos

Second Take normalizes orientation and color for a small preview. It compares brightness, color, edge patterns and a local Vision feature print. Near-identical layouts are checked again for localized changes and a different count of faces. A missing Vision print falls back to color, aspect ratio and perceptual hashes.

A visual index retrieves candidates from overlapping hash bands, feature signs and nearby items. Buckets and candidate counts are bounded to keep work manageable on large libraries. A close match across dates can appear in Different Versions. Similar Shots uses the time range and sensitivity in Settings. Every member of a visual group must match the same reference, so a succession of small changes cannot join unrelated endpoints.

Identical originals share a representative during visual comparison. Different Versions brings back the other copies so they can be reviewed together. A file can appear in several collections. Saving a choice reserves the whole group, preventing conflicting changes.

The suggestions are estimates. Crops, overlays, strong edits, long gaps, busy scenes and library size can change which candidates are found. Tiny differences between expressions may still be missed. Similar Shots and Bursts always start with every photo kept.

## Videos

AVFoundation samples 6 to 64 positions in playback order. Full-length matches need consistent visual agreement across the sequence. For an excerpt the matcher tests offsets inside the longer movie and requires several distinct frames. Comparison playback uses that offset and stops at the end of the shorter interval.

Short inserts in long videos, slow motion, speed changes and static footage can be missed. Visual comparisons do not establish that two soundtracks match. Listen to each track before deciding. A byte-identical video includes identical audio bytes.

## Shared Albums

This check compares shared entries against the current visible Photos library, including entries the regular duplicate scan skipped because their originals were unavailable. The same shared identifier can appear in several albums and counts once in All Albums. Separate posts with different identifiers are separate entries. The check uses album identifiers so albums with the same name stay distinct.

A shared item is confirmed in the library only when Photos returns the same asset identifier in both sources or the original bytes match, including the required components of a Live Photo. Second Take reuses verified results from the open scan when the asset revision agrees. For plausible matches with the same dimensions, it attempts local original verification on the closest candidate.

Second Take compares local previews across dates and resolutions. It checks aspect ratio, luminance, edges, color and local detail. Video poster images must also have close durations. A thumbnail alone cannot verify motion or audio. When a preview is missing, a close capture time and equal dimensions can suggest a candidate. These clues can only produce a possible match without stronger evidence.

No Local Match describes the previews checked. Edited images, different video posters, inaccessible originals, missing previews, restricted Photos access and assets outside the visible library can prevent a match. Unchecked covers items without enough evidence to run a meaningful comparison. The footer shows how many library previews were usable.

## Suggestions

Resolution is the main ranking signal. Motion, RAW, HDR, edits, sharpness, exposure, relative face capture quality, audio and frame rate can influence the suggestion. A larger file does not necessarily mean better quality. Vision estimates face capture quality on this Mac. Second Take does not identify people or store face crops.

A soft photograph can be intentional. Very Dark and Blurry Photos use brightness, contrast and edge thresholds for browsing. Only explicit selections enter review from those collections.

## Dates and Snapchat

The app collects candidate dates independently of image selection. It reads Photos creation dates, EXIF capture dates, video metadata and supported export timestamps. For Photos, EXIF inspection is limited to the first 512 KiB of the original photo stream. Some formats keep their metadata elsewhere.

An unzipped export can include `memories_history.json`, `chat_history.json` or `snap_history.json`. A matching UUID or media token can connect a filename to an export record. A uniquely matched Memory time is a capture candidate. A chat time is a send date and needs manual selection. Conversations and participant names are excluded from stored results.

For Memories without IDs, a single matching day and media type can produce a possible time for a `-main` file. This is a manual hint. Ambiguous records stay unresolved. A filename carrying only a day opens the time editor. If an import removed every identifier and the original timestamp, the real capture time may be unknowable.

Check Dates labels the current Photos, camera, video or XMP date separately from suggested dates. An export timestamp can be a suggestion even if the original has no stored date. The same moment appears once. A filename day that duplicates an existing capture date is omitted.

EXIF dates without offsets use the Mac’s local time zone. Explicit offsets are honored. When supported, Photos capture time zones accompany the chosen date. For a filename day the time editor starts with the current clock time, including seconds, in the capture time zone when available. If the item has no time, the editor suggests noon. Confirm or adjust it before using the date. The editor displays the time zone in use.
