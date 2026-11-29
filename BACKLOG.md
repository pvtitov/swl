# Backlog

Worked by the autonomous loop (`scripts/agent-loop.sh`, which runs `/backlog-task`
once per task in a fresh session). The protocol is in
`.claude/skills/backlog-task/SKILL.md`.

## Rules

- Tasks run **top to bottom**. To change priority, reorder them.
- Every task is a `### <ID>: <title>` heading followed by these fields:
  - `Status`: `proposed` (needs human approval) | `todo` | `in-progress` | `blocked` | `done`
  - `Assignee`: `agent` | `human`. The agent only picks `todo` + `agent` tasks.
  - `Depends on`: task IDs that must be `done` first, or `-`
  - `Blocker`: a link to `backlog/<ID>.md` when the task is blocked
- Each task's working file (triage, plan, DoD, verification log, blocker) is
  `backlog/<ID>.md`.
- **To unblock a task:** answer the questions in its `backlog/<ID>.md`, edit
  the task description if needed, and set `Status: todo` again.
- The agent may append new tasks only with `Status: proposed`.

---

### T-001: Provide a build environment for the agent (JDK 17+ and Android SDK)
- Status: done
- Assignee: human
- Depends on: -

The agent has to run `./gradlew :app:testDebugUnitTest assembleDebug` to
prove any task is done. The current sandbox can't do that yet:
- JDK 21 is installed (`apt install openjdk-21-jdk-headless`).
- Android cmdline-tools are partly downloaded to `~/android-sdk` (the network
  is slow, about 2 MB/min).
- **Hard blocker:** the sandbox is `aarch64` Linux. Google's Linux `aapt2`
  (Maven artifact) and SDK `build-tools` are x86_64-only, so the Android
  resource steps fail even with the SDK installed.

Pick one option:
1. **Run the loop on your Mac (recommended).** Android Studio already ships an
   SDK. Run `export ANDROID_HOME=~/Library/Android/sdk` and
   `export JAVA_HOME="/Applications/Android Studio.app/Contents/jbr/Contents/Home"`,
   make sure `local.properties` has `sdk.dir`, then start the loop from your
   terminal.
2. **Use an x86_64 sandbox/VM** (Linux amd64), then:
   ```bash
   sudo apt-get install -y openjdk-21-jdk-headless unzip
   mkdir -p ~/android-sdk/cmdline-tools && cd ~/android-sdk/cmdline-tools
   curl -LO https://dl.google.com/android/repository/commandlinetools-linux-16111833_latest.zip
   unzip commandlinetools-linux-*_latest.zip && mv cmdline-tools latest
   echo 'export ANDROID_HOME=$HOME/android-sdk' >> /etc/sandbox-persistent.sh
   echo 'export PATH=$ANDROID_HOME/cmdline-tools/latest/bin:$ANDROID_HOME/platform-tools:$PATH' >> /etc/sandbox-persistent.sh
   yes | sdkmanager --licenses
   sdkmanager "platform-tools" "platforms;android-36" "build-tools;36.0.0"
   ```
   Add `sdk.dir=/home/agent/android-sdk` to `local.properties`.
3. Stay on aarch64 and point AGP at an arm64 `aapt2` via
   `android.aapt2FromMavenOverride` in `~/.gradle/gradle.properties`. This
   option is fragile and not recommended.

In every case, `local.properties` also needs `GOOGLE_WEB_CLIENT_ID` and
`GOOGLE_API_KEY` (dummy quoted values are fine for builds and tests).

Done when `./gradlew :app:testDebugUnitTest assembleDebug` exits 0 in the
environment where the loop runs.

### T-002: Move dependency declarations to a Gradle version catalog
- Status: done
- Assignee: agent
- Depends on: T-001

Today, plugin and library coordinates are hardcoded in `build.gradle` and
`app/build.gradle`. Create `gradle/libs.versions.toml` and declare every
plugin and dependency through it (`alias(libs.plugins.x)`, `libs.x`). This
is a pure refactor: **resolved versions must not change**.

Acceptance:
- `app/build.gradle` and `build.gradle` contain no `group:artifact:version`
  string literals. Check with grep for `'[a-z0-9.\-]+:[a-zA-Z0-9.\-]+:[0-9]`.
- `./gradlew :app:dependencies --configuration debugRuntimeClasspath` output
  has the same content before and after the change. Save the "before" output to
  `backlog/T-002-deps-before.txt` and compare with tree glyphs stripped and
  lines sorted, since the catalog's lazy providers may reorder BOM constraint
  lines without changing what resolves:
  `diff <(sed -E 's/^[| +\\-]*//' before | sort) <(sed -E 's/^[| +\\-]*//' after | sort)`.
- Global gate passes.

### T-003: Make dependency versioning consistent
- Status: done
- Assignee: agent
- Depends on: T-002

After T-002, use the catalog so each version is defined once and related
artifacts share it:
- one `kotlin` version for the Kotlin Android, Compose, and serialization
  plugins and for `kotlin-bom`. Today the BOM is `2.0.21` while the plugins
  are `2.2.21`, so align the BOM to the plugin version;
- one `lifecycle` version for all `androidx.lifecycle` artifacts, and one
  `coil` version for all Coil artifacts;
- the Compose BOM is declared once and reused for `implementation` and
  `androidTestImplementation`.

Don't upgrade any other library versions. Upgrades are a separate,
human-approved task.

Acceptance: in the `[versions]` section each version key is unique, and no
version literal appears in `[libraries]`/`[plugins]` except through
`version.ref`. `debugRuntimeClasspath` only differs in the Kotlin stdlib
alignment, and that difference is documented in the artefact. Global gate
passes.

### T-005: Bump the Compose BOM to a release with Compose 1.11.x
- Status: done
- Assignee: agent
- Depends on: T-003

Proposed by the agent while working on T-004 (see `backlog/T-004.md`, *Blocker*). The latest
stable Navigation 3 (`1.2.2`) needs Compose `ui`/`runtime` ≥ 1.11 through
`navigationevent-compose`, so it resolves them above today's Compose BOM `2025.11.00`
(Compose 1.9.4). Bump `composeBom` in `gradle/libs.versions.toml` to the latest stable BOM
whose Compose UI/runtime is ≥ 1.11.2, so all Compose artifacts stay aligned. Change no other
versions.

Approved by the human on 2026-11-27 (option 3 in `backlog/T-004.md`). If the new BOM
transitively raises `androidx.lifecycle`, `androidx.activity` or `androidx.savedstate`, that
is approved too: raise the catalog's `lifecycle`/`activityCompose` versions to what actually
resolves, so the catalog matches the classpath, and document it in the artefact.

Acceptance: `debugRuntimeClasspath` resolves every `androidx.compose.*` artifact to a stable
(non-alpha/beta/rc) version from the new BOM, the resolved-version diff is documented in the
artefact, and the global gate passes.

### T-004: Migrate navigation to Jetpack Navigation 3
- Status: done
- Assignee: agent
- Depends on: T-005

Replace the hand-written navigation in
`ui/composable/common/NavigationComposable.kt` (a `rememberSaveable` current
screen, a custom back stack, and `createNavigation`/`Navigation`) with
`androidx.navigation3` (`NavDisplay`, a saveable back stack, and `NavKey`
destinations derived from `ui/model/Screen`). Add the libraries through the
version catalog, using the latest **stable** Navigation 3 release.

Behaviour to preserve (verify each point against the current code first):
- `Login` vs `MyWishes` follows `isAuthorizedFlow`;
- bottom bar and FAB only on `MyWishes`/`Friends`; the back arrow only on
  `Wishes`, `MyWish`, `Wish`, `NewWish`, `NewFriend` and only when there is
  something to go back to;
- the back stack keeps only `MyWishes`/`Friends`/`Wishes` entries and is
  cleared when you navigate from any other screen;
- the system back button behaves like the top-bar back arrow;
- the Save flow (`isSaveClicked`) and top-bar titles keep working.

Acceptance:
- `createNavigation`, `interface Navigation` and the custom back-stack list
  are gone (check with grep);
- the back-stack rules above are covered by a JVM unit test of the extracted
  back-stack logic, and the test passes;
- global gate passes.

### T-006: Upgrade AGP to 9.1+ and compileSdk to 37 to unblock Compose ≥ 1.12
- Status: proposed
- Assignee: agent
- Depends on: T-004

Proposed by the agent while working on T-005 (see `backlog/T-005.md`, *Implementation notes*).
Every stable Compose BOM after `2026.06.01` (Compose 1.12.x, and `2026.11.01` with Compose
1.13.0 / material3 1.5.0) fails `:app:checkDebugAarMetadata`. Its AARs require Android Gradle
plugin ≥ 9.1.0 and compileSdk ≥ 37, but the app is on AGP 8.12.3 and compileSdk 36. Upgrade
AGP (and Gradle, if AGP 9.1 needs a newer Gradle) and compileSdk, then bump the Compose BOM to
the latest stable release. AGP 9 has breaking DSL changes (for example, built-in Kotlin), so
this is more than a version bump and needs human approval.

Acceptance: `debugRuntimeClasspath` resolves Compose from the latest stable BOM, targetSdk is
unchanged unless approved separately, and the global gate passes.

### T-007: Make adding a friend work
- Status: todo
- Assignee: agent
- Depends on: -

Found during the T-004 device smoke test (2026-11-27). Adding a friend has never worked.
Two bugs:
- `AwlViewModel.saveFriend(name, login)` builds `User(id = "", name = name ?: login)`, so the
  share token (`login`) is thrown away. A friend's identity is their share token
  (`User.id` ↔ `UserDto.shareToken`).
- `LocalDataSourceImpl.addFriend` runs `friendList.getAndUpdate { dto -> dto?.copy(...) }`,
  which does nothing while the friend list is still `null` (always true before the first add).

Also check that the Friends screen shows the new friend right after Save, without a manual
reload.

Acceptance:
- a new test in `AwlViewModelTests` (fakes at data-source level, like the existing tests)
  adds a friend and asserts `friendListFlow` contains it with `id` equal to the entered
  token. It fails before the fix and passes after;
- a JVM test shows `LocalDataSourceImpl.addFriend` works when no friend list exists yet;
- global gate passes.

### T-008: Keep the current screen when the activity is recreated
- Status: todo
- Assignee: agent
- Depends on: -

Found during the T-004 device smoke test. On any activity recreation (configuration change
such as dark mode, and later rotation), the app jumps back to `MyWishes`, even though the
Navigation 3 back stack is restored. Cause: `LaunchedEffect(isAuthorized)` in
`NavigationComposable` runs again on recreation and calls `open(MyWishes)` or `open(Login)`
unconditionally.

Change it so auth state only redirects when it disagrees with the current screen: authorized
on `Login` → open `MyWishes`; not authorized on any other screen → open `Login`; otherwise
leave the back stack alone. Put the rule in testable code (for example in `ScreenBackStack`)
rather than in the composable.

Acceptance:
- JVM tests cover the rule: authorized + `Login` → `MyWishes`; authorized + `MyWish(0)` with
  `MyWishes` below it → unchanged; unauthorized + `MyWish(0)` → `Login`;
- the back-stack tests from T-004 still pass;
- global gate passes. If a device is available, show in the artefact that toggling dark
  mode (`adb shell cmd uimode night yes`, then `no`) on `MyWish` keeps `MyWish`.

### T-009: Fail the build when the Google keys are missing
- Status: todo
- Assignee: agent
- Depends on: -

Found during the T-004 device smoke test. A worktree had no `local.properties`. The build
and the whole gate passed, but the APK crashed on launch with
`NullPointerException: GOOGLE_WEB_CLIENT_ID must not be null` (`DI.kt:28`), because
`app/build.gradle` turns a missing key into a `null` `buildConfigField`.

Make `app/build.gradle` fail configuration with a clear message (which key, and that the
value must include its own double quotes) when `GOOGLE_WEB_CLIENT_ID` or `GOOGLE_API_KEY`
is missing from `local.properties`. Keep CI working: CI writes dummy quoted values, so it
must still pass. Update the `local.properties` section of `CLAUDE.md` if the behaviour it
describes changes.

Acceptance:
- with a key removed from a copy of `local.properties` (restore it afterwards; never commit
  it), `./gradlew assembleDebug` fails with a message naming the key, as shown in the
  artefact;
- with both keys present, global gate passes.

### T-010: Remove the unused kotlin-parcelize plugin
- Status: todo
- Assignee: agent
- Depends on: -

Since T-004, `Screen` is `@Serializable` (Navigation 3 needs that), and nothing uses
`@Parcelize`/`Parcelable`. Remove `alias(libs.plugins.kotlin.parcelize)` from
`app/build.gradle` and the `kotlin-parcelize` entry from `gradle/libs.versions.toml`.

Acceptance: `grep -rn "arcelize" app gradle` finds nothing; global gate passes.

### T-015: Upload wish edits to Google Drive
- Status: todo
- Assignee: agent
- Depends on: -

Known since before the backlog: `addWish`, `editWish` and
`deleteWish` in `InteractorDefault` only rewrite the in-memory local cache.
`RemoteRepository.upload(wishList)` (→ `RemoteDataSource.uploadMineWishList` →
`GoogleDriveRepository.upload`) exists but nothing calls it. So every change is lost when the
process dies, and friends never see it, because they download `wishlist_2.awl` from Drive.

Make each successful add/edit/delete upload the resulting full wish list to Drive.
Behaviour to implement (block if the code shows one of these can't hold):
- the local change stays when the upload fails; the result reports the failure so the
  ViewModel can show it (a simple error message is enough), and the next successful upload
  carries all pending changes because it sends the full list;
- uploads don't overlap or land out of order (for example, serialize them with a `Mutex`),
  so the last change wins on Drive;
- no attempt to merge edits from several devices: the latest upload wins. Record this as a
  known limitation in the artefact.

Update the `InteractorDefault` description in `CLAUDE.md` ("Architecture") to describe the upload behaviour.

Acceptance:
- `AwlViewModelTests` (or interactor tests with the same data-source fakes) show that after
  add, edit and delete the remote fake holds the same list as the local one, and that a
  failing remote upload keeps the local change and surfaces the error. These tests fail
  before the change;
- global gate passes. If a device is available, the artefact shows a wish added on the
  device still present after `adb shell am kill` and signing in again.

### T-011: Survive process death without logging the user out
- Status: todo
- Assignee: agent
- Depends on: T-008, T-015

Found during the T-004 device smoke test. When the system kills the app in the background
and the user returns, the app shows `Login`. The back stack itself restores fine (no crash),
but `LocalDataSourceImpl` is purely in memory, so `currentUser`, my wish list and the friend
list are gone and `isAuthorizedFlow` is false.

Triage first, then plan:
- find out what the `noserver` SDK (`../noserver`, `com.github.pvtitov:noserver:2.0.0`)
  offers for restoring a session without interactive sign-in (silent sign-in, a cached
  account or token). If it offers nothing, block with options rather than adding an SDK
  change here;
- persist the local cache on the device so it survives process death: the signed-in user /
  share token, my wish list, the friend list (it exists only locally today) and the cached
  friends' wish lists. Propose the storage (DataStore or a file) in the plan. After a
  restart, reads come from this local copy: **don't download from Drive again just because
  the process was killed.** Remote download stays what it is today, a fallback when the
  local copy has nothing (first sign-in);
- logout clears the persisted data;
- screens restored from the back stack carry indices into ViewModel lists
  (`MyWish(wishIndex)`, `Wishes(friendIndex)`, `Wish(...)`). After process death those lists
  may be empty or reloading, so a restored index must not crash or show the wrong item;
  fall back to the parent tab if the index is out of range.

Uploading wish edits to Drive is T-015, not this task. The persisted local list is the source
of truth after a restart, including changes whose upload failed; the next upload from T-015
carries them.

Acceptance:
- unit tests for the persistence and the index fallback, including one that simulates a
  restart (a new data-source instance over the same storage) and shows my wish list and
  friend list come back with **no** call to the remote fake;
- global gate passes;
- if a device is available, show in the artefact: add a wish, press Home, turn networking
  off (`adb shell svc wifi disable; adb shell svc data disable`),
  `adb shell am kill com.github.pvtitov.simplewishlist`, relaunch: still signed in and the
  wish is listed. Turn networking back on afterwards.

### T-012: Support rotation
- Status: todo
- Assignee: agent
- Depends on: T-008

`AndroidManifest.xml` locks `MainActivity` to `android:screenOrientation="portrait"`.
Remove the lock and make every screen usable in landscape (content scrolls rather than being
cut off, the FAB and bottom bar don't cover input fields, text entered in `NewWish`/`NewFriend`
survives rotation). Navigation state across recreation is handled by T-008.

Acceptance: lint passes without new orientation warnings; global gate passes. If a device is
available, the artefact shows each screen in landscape (screenshots in `backlog/`) and that
rotating on `NewWish` with text entered keeps the text and the screen.

### T-013: Give the loop agent a safe, dedicated test device
- Status: todo
- Assignee: human
- Depends on: -

The sandbox already lets the agent reach `adb` (verified 2026-11-27: a sandboxed session read
the emulator's boot ID), but nothing tells the agent a device exists, and the device the
agent would use is a personal one. Through `adb shell` on the device the agent has unfiltered
internet (bypassing the sandbox allowlist) and acts as whatever Google account is signed in.
`.claude/` and `scripts/` are off-limits to the agent, so a human (or an interactive session)
does this:
1. Create a dedicated AVD for the loop and sign it in with a throwaway Google test account
   only (added as a test user on the OAuth consent screen), never a personal account.
2. Pin the agent to it: set `ANDROID_SERIAL` to that AVD's serial in the `env` of the
   settings generated by `scripts/agent-loop.sh`.
3. In `scripts/agent/guard-bash.sh`, deny `adb` subcommands the agent has no need for:
   `forward`, `reverse`, and `push`/`install` of anything other than the build outputs
   under `app/build/outputs/`. Treat it as defence in depth: it narrows the casual paths but
   cannot stop a determined exfiltration through the device.
4. Tell the agent in `.claude/skills/backlog-task/SKILL.md` that a device may be attached
   (`adb devices`), that it may install the debug build and use `adb` for verification, and
   that device checks are recorded in the artefact but are never a substitute for the gate.
5. In Google Cloud Console, restrict `GOOGLE_API_KEY` to Android apps with package
   `com.github.pvtitov.simplewishlist` and your signing certificate fingerprints (debug and
   release), and to the APIs the app uses. Anything running on the device can reach the
   internet, so assume the key in `local.properties` can leak, and make a leaked key close to
   worthless.
6. Add a launch check to `scripts/agent-loop.sh` after the gate, run only when the pinned
   device is attached: `installDebug`, start `MainActivity`, wait a few seconds, and fail
   the loop if `adb logcat -b crash` shows a crash in `com.github.pvtitov.simplewishlist`.
   The gate passed on an APK that crashed on launch (missing keys, see T-009), and this
   catches that whole class of failure.

### T-014: Compose UI tests for navigation, including a friend's wish list
- Status: todo
- Assignee: agent
- Depends on: T-007, T-013

Today the friend screens (`Wishes(friendIndex)`, `Wish(friendIndex, wishIndex)`) have never
been run on a device, because adding a friend was broken (T-007). Only the JVM back-stack
tests cover their navigation. `androidTest` holds only the stock `ExampleInstrumentedTest`.

Add instrumented Compose UI tests (`app/src/androidTest`) running the real `AwlViewModel`
and `InteractorDefault` on fake data sources (same approach as `AwlViewModelTests`; this
needs a way to replace `DI.interactor` in instrumented tests, so keep that minimal). Cover:
- My Wishes → open a wish → back (system back and the top-bar arrow);
- Friends → friend → friend's wish list → single wish → back twice → Friends;
- the arrow and bottom bar visibility rules on each of those screens;
- system back on a tab leaves the activity.

Acceptance: `./gradlew connectedDebugAndroidTest` passes on the attached device (output
recorded in the artefact); global gate passes. If no device is available, block.

### T-016: Make AwlViewModel meet its requirements spec
- Status: proposed
- Assignee: agent
- Depends on: T-015

`docs/requirements/AwlViewModel.md` (merged from `v1.2`) specifies the desired `AwlViewModel`
behaviour, and `AwlViewModelTests` is written against it. 11 of those tests fail on the
current code, so the v1.2 merge `@Ignore`d them with the reason
`Spec <ID> not met yet; T-016 makes it pass`. They fail because:
- A5: logout doesn't clear `myWishListFlow` or the local cache, so the next session shows the
  previous user's list;
- L4: `loadMyWishList()` sets `isLoading = true` while logged out and never resets it. It
  collects `isAuthorizedFlow` forever, and the `delay`/`joinAll()` after `collect { }` is dead
  code (remove it as part of the fix);
- W1–W7: add/edit/delete don't update `myWishListFlow` without a reload, edit/delete have no
  loading cycle, nothing is uploaded (T-015), and the duplicate-wish rule (first occurrence
  only) isn't met.

Remove every `@Ignore` that names T-016 and make the production code satisfy the spec.
Don't change the spec or the assertions; if a requirement turns out to be wrong or
impossible, block and ask.

Acceptance:
- no `@Ignore` referring to T-016 remains, and all `AwlViewModelTests` pass;
- global gate passes.

### T-017: Load friends and their wish lists into the UI
- Status: proposed
- Assignee: agent
- Depends on: T-007

`AwlViewModel` never assigns `_friendListFlow` or `_wishListByFriendFlow`; they stay empty
lists, so the Friends tab and a friend's wish list (`Wishes(friendIndex)`,
`Wish(friendIndex, wishIndex)`) can't show anything even after T-007 fixes adding a friend.
`InteractorDefault` already reads friends from the local repository and downloads a friend's
list by share token (cache first).

Add a load path for friends and their wish lists (for example `loadFriends()`, triggered
when the Friends tab opens and after a friend is saved). Keep the lists index-aligned:
`wishListByFriendFlow[i]` belongs to `friendListFlow[i]`, because screens navigate by index.
Before writing tests, add the friends requirements to `docs/requirements/AwlViewModel.md`
(currently out of scope there) and get the human to approve them, the same way the auth and
my-wish-list requirements were written.

Acceptance:
- new `AwlViewModelTests` (data-source fakes) show friends and their wish lists emitted,
  index-aligned, and a failed download of one friend's list not hiding the others. They fail
  before the change;
- global gate passes.

### T-018: Show the signed-in user's avatar
- Status: proposed
- Assignee: agent
- Depends on: -

`Profile.avatarUrl` is always `null` (`// TODO get user avator url` in
`AwlViewModel.loginWithGoogle`), so the top bar never shows the user's picture. Triage first:
find out whether `noserver`'s `login()` result or the Google sign-in credential exposes a
profile photo URL. If it doesn't, block with the options (for example, extend `noserver`,
which is a separate repo and needs a human).

Acceptance:
- after a successful login `avatarUrlFlow` emits the URL from the sign-in result, covered by
  an `AwlViewModelTests` test with the data-source fakes;
- global gate passes.

### T-019: Migrate the project to Kotlin Multiplatform (shared domain + data)
- Status: proposed
- Assignee: agent
- Depends on: -

High priority (added by the human on 2026-11-29). Move the platform-independent code into a
new Kotlin Multiplatform module so it can later back an iOS app. This task covers **only the
shared module**: the Compose UI, `AwlViewModel`, navigation and `MainActivity` stay in `app`.
Porting the UI to Compose Multiplatform and creating an iOS app are separate follow-ups
(propose them as tasks; don't do them here).

Scope:
- add a `shared` module (`com.github.pvtitov.simplewishlist.shared` or similar) with
  `androidTarget()` plus `iosArm64()`/`iosSimulatorArm64()`/`iosX64()` targets. Use the
  KMP Android library plugin that matches the current AGP (8.12.3) — don't upgrade AGP
  here (that is T-006). Add every new plugin/library through `gradle/libs.versions.toml`;
- write the new module's build script in Kotlin DSL (`build.gradle.kts`). If mixing it
  with the existing Groovy scripts causes problems, converting `settings.gradle`,
  `build.gradle` and `app/build.gradle` to `.kts` is in scope; otherwise leave them and
  propose the conversion as a separate task;
- move to `commonMain`: `domain/` (models, `Status`, repository interfaces,
  `InteractorDefault`), `data/model` DTOs, `data/mapper`, `data/repository`
  (incl. `runCatchingCancellable`) and `LocalDataSourceImpl`. Replace JVM-only APIs
  (`java.util.concurrent` atomics, `ConcurrentHashMap`, `android.util.Log`) with
  multiplatform equivalents (e.g. `kotlinx.coroutines.sync.Mutex`, atomicfu, or a
  `Logger` interface with platform implementations);
- `noserver` (`GoogleDriveRepository`) is Android-only, so `RemoteDataSourceDefault` stays
  Android-side (`androidMain` or `app`) behind the existing `RemoteDataSource` interface in
  common code. No iOS remote implementation in this task;
- keep `DI` wiring by hand, including the test-shadow trick (see `CLAUDE.md`), or replace it
  with something equally simple if the move breaks it; document whatever you choose;
- move the interactor/data-layer tests that don't need Android to `commonTest`;
  `AwlViewModelTests` and `ScreenBackStackTests` stay in `app` and keep passing unchanged;
- no behaviour changes, no on-Drive format changes (`wishlist_2.awl` must serialize
  byte-identically), no unrelated dependency upgrades;
- update `CLAUDE.md` (overview, build system, architecture, tests). The agent can't write
  `.github/`, so put the `ci.yml` change needed to run the `shared` checks in the artefact
  for a human to apply.

Block (with options) in triage if: the KMP Android library plugin can't work with AGP
8.12.3, the iOS targets can't be configured or compiled in the loop's environment (if
iOS compilation needs Xcode and the environment lacks it, say so and ask whether to keep
the iOS targets declared but unverified), or the move would require changing `noserver`.

Acceptance:
- `./gradlew :shared:allTests` (or the JVM/Android test task for `shared` plus
  `:shared:compileKotlinIosSimulatorArm64` if iOS tests can't run) exits 0;
- `grep -rn "import android\.\|import java\.util\.concurrent" shared/src/commonMain` finds
  nothing;
- no `@Ignore` added and no test deleted (moved tests are listed in the artefact);
- the global gate passes, and the `shared` checks above pass too;
- the artefact contains the proposed `ci.yml` diff.
