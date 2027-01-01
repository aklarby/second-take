# Second Take

Second Take compares media and stages cleanup choices on macOS. A suggestion can eventually remove a real original. Read [Data and cleanup](docs/Data.md) for the write path and [Matching](docs/Matching.md) for how evidence becomes a group.

## Where a Change Belongs

| Change | Start here |
| --- | --- |
| Identity, capture evidence or ranking | [Model](Sources/SecondTake/Model) defines `Media`, `DateEvidence`, `Match` and `Ranking`. |
| Read originals or reuse analysis | [Library](Sources/SecondTake/Library) owns inventory, Photos and folder reads, `Scanner.run` and the SQLite cache. |
| Group candidates | [Analysis](Sources/SecondTake/Analysis) owns `Matcher.find`, visual comparisons and video alignment. |
| Choose a survivor or apply a change | [Cleanup](Sources/SecondTake/Cleanup) owns `Decision`, `ReviewPlan`, `ApplyChanges` and PhotoKit writes. |
| Present or remember a review | [UI](Sources/SecondTake/UI) renders it. [App](Sources/SecondTake/App) owns `Workspace`, preferences and review history. |
| Check a shared album | [Shared](Sources/SecondTake/Shared) has a separate, read-only inventory and preview cache. |

To follow **Apply Changes**, start at [Workspace.apply](Sources/SecondTake/App/Workspace.swift). It passes the reviewed items and plan to [ApplyChanges.run](Sources/SecondTake/Cleanup/Apply.swift). [Scan.applying](Sources/SecondTake/Library/ScanChanges.swift) uses the resulting `ChangeReport` to update affected groups. The view never decides which files are safe to remove.

## Rules That Protect Originals

- A path or Photos identifier locates one item. Its digest describes the original bytes. Its revision includes review-relevant metadata. Identical copies can have different IDs. A pending removal must still match the reviewed revision. A verified Keep Both dismissal may survive a metadata-only edit.
- A visual match is a suggestion. Preserve the distinction between exact originals, versions and similar shots. Keep unverified or protected media out of destructive proposals. Keep Shared Albums read-only and offline. Their IDs never enter ordinary review.
- Recheck the selected sources, originals and survivors before a write. Require explicit confirmation. Folder removals use Trash. Record partial success across sidecars, Photos and Finder so a retry cannot repeat completed work.
- Keep decisions in [review history](Sources/SecondTake/App/Preferences.swift) and rebuildable analysis in [AnalysisCache](Sources/SecondTake/Library/AnalysisCache.swift). A cache hit must preserve fresh metadata. Keep sample choices isolated from real reviews.

### Follow One Rule

Why does **Keep Both** survive a favorite edit? Compare `Match.id` and `Match.dismissalID` in [Groups.swift](Sources/SecondTake/Model/Groups.swift), then read [Workspace.isDismissed](Sources/SecondTake/App/WorkspaceReview.swift). [The Keep Both test](Tests/SecondTakeTests/WorkspaceReviewTests.swift) changes metadata first and the content digest second. Only the second change brings the suggestion back.

```sh
swift test --filter WorkspaceReviewTests/testKeepBothFollowsTheSameOriginalsAcrossMetadataChangesOnly
```

## Swift Conventions

Start a model change by naming the record, its stable ID, how it relates to other records and how long it lives. Say which values come from the source, which the user chose and which can be rebuilt. Test what happens on a repeat run and when opening state saved by an older build.

- **Keep one path through the code.** A view or App Intent collects input. The app coordinates the work. A named operation makes the decision. Keep database queries, permissions and file access with their owners. Two screens that need the same answer call the same operation.
- **Name the concept and the action.** Extend the existing feature first. Name a new file for the thing it owns and a function for what it does, as in `ReviewPlan.validate(_:)`. Use UpperCamelCase for types and lowerCamelCase for functions and values, including `assetID` and `fileURL`. Comments explain why. Keep tickets and review history in the change description.
- **Model the outcomes.** Use a struct for a value and an enum when only one state can be true. Derive display labels from the model. Migrate persistent choices. Invalidate a cache only if its source can reproduce it.
- **Expose the smallest useful API.** Keep details `private`. Use the default `internal` within a module, `package` between targets of one Swift package and `public` for external callers. Add a protocol when there is a real alternative implementation, including a test double.
- **Own asynchronous work.** Publish UI state on `@MainActor`. Keep scans and decoding off it. A new `Task` can inherit the caller’s actor. Pass `Sendable` values between actors, limit concurrent work and check cancellation. After an `await`, confirm the result still belongs to the active operation.
- **Preserve failure information.** Use `throws` for errors a caller can handle. Distinguish cancellation, missing data and failure. Report completed writes separately. Reserve `try?` for cases where the fallback covers every error it hides.
- **Reuse native controls and nearby layouts.** Prefer system typography, semantic colors and familiar labels. Check keyboard access, dark appearance, long labels and the relevant empty and failure states.

## Verification

From the repository root, run `./check-swift.sh` with Xcode’s `swift-format` and SwiftParser. It checks formatting, size and restricted imports without editing source. Use four spaces and a 120-column target. To format one file, run `xcrun swift-format format -i path/to/File.swift`.

Keep Swift files within 1,000 lines and functions, initializers and computed properties within 150 lines, including SwiftUI `body`. Split by responsibility. The [import rules](Tools/CheckSwift.swift) should change only when ownership moves.

Add a focused regression test beside the nearest test for the operation. Use generated fixtures, temporary directories and substitutes for system writes. Keep personal data, local paths and credentials out of logs, examples and commits. Update model documentation with behavior changes. Report the checks run and anything still unverified.

Run `swift test` and `./build-macos.sh`. Start with [MatchingTests](Tests/SecondTakeTests/MatchingTests.swift) for grouping or [FileChangesTests](Tests/SecondTakeTests/FileChangesTests.swift) for writes. Use the generated sample and a temporary Trash destination. Automated tests must leave real Photos libraries and Finder Trash untouched.
