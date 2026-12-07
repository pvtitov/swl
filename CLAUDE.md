# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Project overview

"Simple Wish List" (internal prefix `Awl`, e.g. `AwlViewModel`, `AwlTheme`) is an Android app (Kotlin, Jetpack Compose) that lets a user keep a wish list and share it with friends without a dedicated backend: each user's wish list is a JSON file (`wishlist_2.awl`) in their own Google Drive, and friends read it via a share token. The only Gradle module is `app` (`com.github.pvtitov.simplewishlist`). Drive access comes from the external `noserver` SDK (see below).

## Build system

Gradle with Groovy DSL (`settings.gradle`, `build.gradle`, `app/build.gradle`). Every plugin and library version lives in the version catalog `gradle/libs.versions.toml` (`alias(libs.plugins.x)` / `libs.x`); don't add version literals to the build scripts. AGP 8.12.3, Kotlin 2.2.21, compileSdk/targetSdk 36, minSdk 24, JVM target 17, core library desugaring on.

```
./gradlew assembleDebug                                   # build the app
./gradlew :app:testDebugUnitTest                          # JVM unit tests
./gradlew test --tests "*.AwlViewModelTests"              # single test class
./gradlew test --tests "*.AwlViewModelTests.WHEN login*"  # single test method (names are backticked sentences; use a wildcard)
./gradlew connectedAndroidTest                            # instrumented tests (device/emulator needed)
./gradlew lint
```

No ktlint/detekt/editorconfig. CI (`.github/workflows/ci.yml`) runs the gate `./gradlew :app:testDebugUnitTest assembleDebug lint` on pull requests and pushes to `master`, with dummy `local.properties` keys. To make it gate merges, require the `gate` check in GitHub branch protection.

`gradle.properties` is committed (`.gitignore` re-includes it after `*.properties`). The build needs it: without `android.useAndroidX=true`, `checkDebugAarMetadata` fails.

### Required `local.properties` keys

`app/build.gradle` turns two `local.properties` values into `BuildConfig` fields: `GOOGLE_WEB_CLIENT_ID` and `GOOGLE_API_KEY`. They are interpolated **raw** into `buildConfigField "String", ...`, so each value must include its own double quotes (`GOOGLE_WEB_CLIENT_ID="123-abc.apps.googleusercontent.com"`). If a key is missing or blank, Gradle configuration fails with a message naming the key. `*.properties` is gitignored.

### `noserver` dependency

`noserver` used to live in this repo. It is now a standalone SDK (GitHub `pvtitov/noserver`, normally checked out at `../noserver`), consumed as `com.github.pvtitov:noserver:2.0.0` from JitPack (`settings.gradle`). If you need to test against unpublished `noserver` changes, run `publishToMavenLocal` in that repo and temporarily add `mavenLocal()` to `settings.gradle`.

The OAuth web client ID is tied to this app's package and signing cert, so `noserver` doesn't bake one in. `DI.init(context)` (called first thing in `MainActivity.onCreate`) calls `NoServer.configure(GOOGLE_WEB_CLIENT_ID, GOOGLE_API_KEY)` before any Drive access and records `filesDir` for the local cache file. The SDK surface used here is `GoogleDriveRepository<T>(fileName, default)` with `login()` (returns the user's share token), `download()`, `download(shareToken)`, `upload(...)` and `logout()`. Its docs and tests live in its own repo.

## Architecture

Clean-architecture layering inside `app`, wired by hand (no Hilt/Koin):

```
UI (Compose)  →  AwlViewModel  →  Interactor  →  Local/RemoteRepository (domain interfaces)
                                                   ↓ data impls
                                   LocalDataSource (JSON file)   RemoteDataSource (noserver/Drive)
```

- **`utils/DI`**: a singleton object holding lazy `interactor` and `logger`. **`app/src/test/.../utils/DI.kt` is a second copy with the same fully-qualified name.** It shadows the main one in JVM unit tests and swaps `LoggerDefault` (which uses `android.util.Log`) for `LoggerTest` (`println`). If you change `DI`, change both files. Classes reach the logger through `DI.logger`, so use `DI.logger` rather than `android.util.Log` in anything that unit tests touch.
- **`domain/`**: `model` (`Wish`, `User`, and `Status<T>` = `Success(result)` | `Failure(error)`), `repository` interfaces, and `interactor/InteractorDefault`. That interactor holds the business rules: reads go to the local cache first and fall back to remote (writing the result back to the cache); add/edit/delete wish rewrite the whole list in the local repository and then upload that full list to Drive (`RemoteRepository.upload`). One `Mutex` covers each change from reading the list to the end of its upload, so uploads never overlap and the last change wins on Drive. If the upload fails, the local change is kept and the `Status.Failure` carries the upload error; the next successful upload carries every pending change because it sends the whole list. Edits from several devices are not merged: the latest upload wins. Friends are local only.
- **`data/`**: `model` holds the `@Serializable` DTOs, `mapper/MapperUtils` handles `toData()`/`toDomain()`, and `repository` holds the implementations. Every repository method is wrapped in `runCatchingCancellable` (`data/repository/Utils.kt`), which converts exceptions to `Status.Failure` and rethrows `CancellationException`. `datasource/LocalDataSourceImpl` keeps the signed-in user, my wish list, the friend list and friends' wish lists in memory and in one JSON file, `filesDir/local_cache.json` (`LocalCacheDto`), rewritten through a temp file and rename on every change. It survives process death, `logout()` deletes it, and it is excluded from Auto Backup and device transfer (`res/xml/backup_rules.xml`, `data_extraction_rules.xml`). `noserver` keeps its Drive client in memory only, so after a restart `AwlViewModel` restores the session from this file (`Interactor.getCurrentUser()`) and shows local data without touching Drive. The next Drive call (an upload) signs in again on demand through `NoServerActivity`. `RemoteDataSourceDefault` wraps `GoogleDriveRepository`. A user's identity is their Drive share token: domain `User.id` maps 1:1 to `UserDto.shareToken`, and friends' wish lists are cached and downloaded by that token.
- **Name clash**: `domain/repository/LocalRepository` is an interface, and `data/repository/LocalRepository` is the concrete class implementing it under the same simple name. `InteractorDefault` and `DI` import the *concrete* data-layer class. Remote uses `RemoteRepository`/`RemoteRepositoryDefault` instead.
- **`ui/viewmodel/AwlViewModel`**: the single ViewModel for every screen. Its constructor takes `(interactor, dispatcherIo = Dispatchers.IO)`, and production code builds it through `AwlViewModel.Factory` from `DI.interactor`. It exposes `StateFlow`s (`isAuthorizedFlow`, `isLoadingFlow`, `myWishListFlow`, `friendListFlow`, `wishListByFriendFlow`) plus fire-and-forget action methods that launch on `viewModelScope` and then reload data. It maps domain `Wish` to the UI `ui/model/Wish` (the domain type is aliased as `DomainWish`).
- **Navigation** (`ui/composable/common/NavigationComposable`) uses Jetpack Navigation 3. `ui/model/Screen` is a `@Serializable` sealed `NavKey`. The back stack comes from `rememberNavBackStack` and is rendered by `NavDisplay`. Screens that show list items carry **indices** into the ViewModel's lists (`MyWish(wishIndex)`, `Wishes(friendIndex)`, `Wish(friendIndex, wishIndex)`), not the items themselves. The back-stack rules live in `ScreenBackStack` (`open`/`back`/`current`): only `MyWishes`/`Friends`/`Wishes` are kept, the stack is cleared when you open a screen from anywhere else, and system back pops exactly when the top-bar back arrow is shown. A `LaunchedEffect` on `AwlViewModel.authorizationStateFlow` switches between `Login` and `MyWishes`. That flow is `null` until the ViewModel has restored the session left by an earlier process, so a restored back stack isn't redirected to `Login` too early. If a restored screen's index is out of range of the (reloaded) lists, `ScreenBackStack.fallBackIfOutOfRange` replaces it with its parent tab, and index screens read items with `getOrNull`. The top-bar Save button sets an `isSaveClicked` flag that the active screen consumes and acknowledges through `onSaveClickHandled`.
- **`ui/composable/{common,element,item,screen}`**: shared scaffolding, small reusable pieces, list rows, and full screens.

## Tests

- `AwlViewModelTests` is the specification of the desired `AwlViewModel` behaviour (auth, session restore after a restart, my wish list, adding a friend). Each test name starts with a requirement ID (A1–A5, S1–S3, L1–L4, W1–W7, F1), and the class KDoc holds the shared definitions and the decided-but-untested cases. Tests are written for the desired behaviour, not the current code. Ones that the production code doesn't satisfy yet are `@Ignore`d with a reason pointing at the backlog task that will make them pass (currently AWL-22).
- `app/src/test/.../ui/viewmodel/AwlViewModelTests.kt` builds the real `InteractorDefault` and repositories on top of in-file `LocalDataSourceFake`/`RemoteDataSourceFake` and runs `AwlViewModel` under `runTest`. Each test calls `prepareViewModel(InitData(...))`, which seeds the fakes (`myWishListLocal`/`myWishListRemote`, plus `loginFails`/`logoutFails`/`downloadFails`/`uploadFails`) and logs in first unless `shouldLogin = false`. `InitData(localDataSource = ...)` swaps the local fake for a real `LocalDataSourceImpl`; the S1 restart test uses that to build a second ViewModel over the same file. To add a requirement, give its test the next ID in its group, follow the same pattern and fake at the data-source level.
- `app/src/test/.../ui/composable/common/ScreenBackStackTests.kt` covers the navigation back-stack rules, including the out-of-range index fallback.
- `app/src/test/.../data/datasource/LocalDataSourceImplTests.kt` covers the persisted local cache (a new instance over the same file, logout, an unreadable file). Tests give `LocalDataSourceImpl` a `TemporaryFolder` file and, where they use `advanceUntilIdle()`, their `StandardTestDispatcher` as its IO dispatcher.
- Mockito, mockito-kotlin and MockK are on the test classpath but unused.
- `androidTest` only holds the stock `ExampleInstrumentedTest`.

## Repository hygiene

- Build outputs (`*.aab`, `*.apk`, `app/release/`) are gitignored. Don't commit them; the old `app/release/app-release.aab` (added in `bf58803`) is still in history.

- `private/` (gitignored) holds release signing artifacts, built `.aab`/`.apk` files, and internal planning/privacy-policy notes. Never stage anything from it.
- An earlier, abandoned rewrite of the sharing layer (`protocol/`: `ShareProtocol`, `SharingManager`, `SigningManager`, …) was deleted; commit `a79c874` ("protocol in progress. might not compile") has the last copy.

## Autonomous backlog loop

- The backlog is the Jira project **AWL** (`pvtitov.atlassian.net`, Kanban board). Tasks are referred to by issue key (`AWL-22`) everywhere: code comments, `@Ignore` reasons, commit subjects. Issues AWL-5…AWL-25 were migrated from an earlier file-based backlog (`T-0xx` IDs, which older commit messages still use); a comment on each done one links to its old agent notes. Conventions: label `agent` or `human` says who works the issue; label `proposed` means it waits for human approval (remove the label to approve); label `blocked` means the agent stopped with questions (answer in a comment or edit the description, then remove the label); "is blocked by" links are dependencies; board rank is the order. The description is the task, written by the human, with an Acceptance list.
- Only `scripts/agent-loop.sh` talks to Jira, through the REST API with an API token in `~/.config/awl-agent/jira.env` (`JIRA_EMAIL`, `JIRA_API_TOKEN`; read, never sourced, unreadable to the agent). It picks the highest-ranked issue in a To Do status with label `agent`, without `proposed`/`blocked`/`human`, whose blockers are all done; moves it to In Progress; and writes it with its comments (Jira wiki markup) to a task directory. `scripts/agent-loop.sh next` prints that issue without changing anything, which also checks the credentials.
- `/backlog-task <task dir>` (`.claude/skills/backlog-task/SKILL.md`) runs one task through triage → plan → DoD → implement → verify & commit. The agent writes its report (wiki markup) to `report.md` and files for the human to `attach/` in the task directory, and returns a typed result (`scripts/agent/result-schema.json`) that may list `proposed_tasks`. The agent session has no MCP servers (`--strict-mcp-config`) and no network route to Jira, so it can't change issues.
- `scripts/agent-loop.sh [N]` runs up to N tasks, each in a fresh headless session, on a non-main branch with a clean tree. `touch .agent-stop` stops it between tasks. Logs go to `.agent-logs/` (stream-json transcripts, so a session can be inspected or `claude --resume`d, plus each task's `task.md` and `report.md`).
- The loop doesn't trust the agent's result. It runs the agent with generated settings (`scripts/agent-loop.sh settings` prints them): Bash in the Claude Code sandbox with a Google/Maven/Gradle network allowlist, no writes to `.claude/`, `scripts/`, `.github/`, `private/`, no reads of credentials (`~/.ssh`, `~/.config/gcloud`, the Jira token, …), `~/.gradle` or the other worktrees' `private/` and `local.properties`, a separate `GRADLE_USER_HOME` (`~/.gradle-agent`), a per-task `--max-budget-usd`, and the `scripts/agent/guard-bash.sh` PreToolUse hook. After each task it checks: no other refs moved, the result names the issue it was given, a report exists, the tree is clean; for `BLOCKED`, that nothing was committed; for `DONE`, that a commit exists, every commit subject starts with `<KEY>: `, and no tests were deleted or `@Ignore`d. It then re-runs the gate and has a read-only reviewer session (`scripts/agent/review-prompt.md`, given the task, the report and the diff) approve the change. Only then does it post the report as a comment, attach the files, create the proposed issues (linked "relates to"), and move the issue to Done (or, for `BLOCKED`, label it `blocked` and move it back to To Do). Any failure stops the loop, keeps the commit for a human and leaves the issue In Progress.
- Nothing about a task is committed except the change itself: reports, patches of failed attempts and evidence live on the Jira issue.
- The loop runs a baseline gate before the first task. It refuses to start on a red build.
- Every gate the script runs uses `--no-daemon` under Anthropic's sandbox runtime `srt` (install once: `npm install -g @anthropic-ai/sandbox-runtime@0.0.83`), with the agent's network and read limits. Daemons matter because a sandboxed `./gradlew` only hands the build to a running daemon, so a daemon started outside the sandbox runs agent builds unsandboxed. The script kills every Gradle/Kotlin daemon from `~/.gradle-agent` before and after each agent session, and `~/.gradle-agent/gradle.properties` (rewritten by the script, write-protected from the agent) makes Kotlin compile in-process. Kotlin daemons are discovered through the shared `~/Library/Application Support/kotlin`, which the sandboxes can't read. Java on macOS ignores `$TMPDIR`, so the agent and the gate each get their own temp dir through `JAVA_TOOL_OPTIONS=-Djava.io.tmpdir=…`.
