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
- Status: todo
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
