# Data and cleanup

## What a scan reads

Photos access starts when you scan a source that includes Photos. PhotoKit supplies the assets the system makes available from the user library. Hidden items and shared albums are excluded. The cloud download preference defaults to off. Folder scans skip hidden entries, package contents and symbolic links. Select Photos as a source instead of opening a library package.

Analysis uses Apple frameworks on the Mac. Second Take has no account, analytics or upload service. Optional original downloads and subsequent library sync are managed by Photos. Scanning a folder on a network drive or through a cloud file provider can also involve that provider.

## What is saved locally

| Location | Contents |
| --- | --- |
| `~/Library/Caches/com.aklarby.SecondTake/Analysis.sqlite` | Reusable hashes, visual features, small color and edge signatures, file and media information, embedded dates and folder GPS when available |
| `~/Library/Application Support/Second Take/Review.json` | Recent sources, dismissed group IDs and saved decisions, including item identifiers or paths and the metadata selected for transfer |
| App preferences | Date and similarity settings, metadata options, download preference and thumbnail size |
| Temporary directory | Generated sample images and videos, discarded on leaving the sample or quitting normally |

The cache contains derived information about private media. It is stored locally without a separate encryption layer. Analysis rows expire after 180 days without being rewritten. **Clear Scan Cache** clears saved analysis. **Forget Sources and Choices** clears saved sources, pending choices and dismissals. Neither action edits originals.

A folder item is keyed by its path. A Photos item uses its local asset identifier. Each inventory checks a source-specific change stamp. A cache hit restores analysis while fresh library values supply favorites, permissions, albums and other mutable metadata. The scanner limits concurrent analysis to four workers and writes completed records as it goes.

Group identity includes the kind, member identities, file revisions, hashes and review-relevant metadata. A saved choice is restored only if the same group still exists and validates. One item cannot be scheduled in two pending changes. Sample choices are isolated from real reviews.

## What Apply Changes does

1. Validate that each choice still refers to the reviewed group and has a legal set of survivors. Only an explicitly selected cleanup item can be removed without another surviving copy.
2. Recheck the selected sources, current metadata, file revisions, protections and full hashes of both retained and removed originals. A mismatch stops the review before writes. Related RAW files, likely Live Photo pairs, Snapchat overlays and existing adjustment files are protected.
3. Create any requested XMP sidecars for folder files without overwriting existing files. The app reads its own sidecars again on the next scan.
4. Submit the reviewed Photos edits, additions to ordinary writable albums and deletions together through PhotoKit. The app retains an existing item. It does not flatten edits, reconstruct Live Photos or invoke the Photos app’s own merge command.
5. Recheck survivors and move reviewed loose files to the Finder Trash. There is no permanent deletion fallback. Report completed operations and the first failure, then refresh the library after changes.

Photos and Finder cannot share a single transaction. An XMP file can remain if Photos rejects a change. A Photos change can finish even when a later Finder move fails. Check the report before proceeding. Restoring a removed copy does not reverse a date or other metadata change on its survivor. Size totals estimate the original resources you selected. The amount of space you recover can differ.

## Metadata limitations

Transfer is limited to properties supported by the current system and the app’s build SDK. Caption and keyword support uses the macOS 27 PhotoKit APIs when compiled with a compatible toolchain. Capture time zone transfer uses the macOS 27.3 APIs when available. Systems without caption access require individual review for Photos items. People assignments, edit histories, shared albums and unsupported metadata cannot be transferred.

Bulk review is restricted to ordinary exact matches within one source type. It excludes protected files, mixed Photos and Finder groups, edited assets, favorites, RAW, Live Photos, conflicting locations, conflicting capture evidence within an item, and other sensitive cases. It creates a proposal and still requires confirmation. No visual similarity threshold can schedule a bulk removal.

## Verification

Run `swift test` for the model, matching, date parsing, history, media decoding, cache and cleanup tests. The tests build fictional media, use temporary directories and replace the system Trash operation with a local test destination. PhotoKit callback behavior is tested without opening a personal Photos library. Actual Photos changes, permissions and iCloud sync need a separate test library and system authorization.
