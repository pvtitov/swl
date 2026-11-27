# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Project overview

"Simple Wish List" (internal prefix `Awl`, e.g. `AwlViewModel`, `AwlTheme`) is an Android app (Kotlin, Jetpack Compose) for keeping a wish list and sharing it with friends without a dedicated backend. Each user's wish list is a JSON file in their own Google Drive, accessed through the external `noserver` SDK. Single Gradle module `app`, package `com.github.pvtitov.simplewishlist`.

Branch `v1.2` is a mid-rewrite (commit `bf58803`: "new design … Not fully functioning"). Expect stubs and half-wired paths; see "Known gaps" below before assuming a feature works end to end.

## Build system

Gradle 9.0 with **Groovy DSL** (`settings.gradle`, `build.gradle`, `app/build.gradle`) and no version catalog: versions are hardcoded in `app/build.gradle`. This conflicts with the global Kotlin-DSL/version-catalog defaults. Don't migrate it unless asked. AGP 8.12.3, Kotlin 2.2.21, compileSdk/targetSdk 36, minSdk 24, JVM 17, core library desugaring on.

```
./gradlew :app:assembleDebug
./gradlew :app:testDebugUnitTest
./gradlew :app:testDebugUnitTest --tests "*.AwlViewModelTests"
./gradlew :app:testDebugUnitTest --tests "*.AwlViewModelTests.WHEN login() successful THEN authorized"
./gradlew :app:lint
./gradlew connectedAndroidTest      # only the stock ExampleInstrumentedTest stub exists
```

No ktlint/detekt/Spotless and no CI (`.github/workflows` absent): nothing gates merges.

### Required local config

`gradle.properties` is tracked (sets `android.useAndroidX=true` and JVM args); every other `*.properties` except the wrapper's is gitignored. `local.properties` must define `GOOGLE_WEB_CLIENT_ID` and `GOOGLE_API_KEY`. `app/build.gradle` splices them **verbatim** into `buildConfigField "String", ...`, so the values must include their own surrounding double quotes. A missing key compiles to the literal `null`. Both are passed to `NoServer.configure(webClientId, apiKey)` in `utils/DI.init()`, which runs from `MainActivity`'s `init {}` block before any Drive access. The OAuth client ID belongs to this app's package and signing certificate, which is why the app supplies it rather than noserver.

### `noserver` dependency

`implementation 'com.github.pvtitov:noserver:2.0.0'`, resolved from JitPack (`settings.gradle`). Its source is the sibling repo `../noserver` (tags 1.0.0–2.0.0; tag 1.0.0's JitPack build was known-broken). If resolution fails, a local stopgap is `./gradlew publishToMavenLocal` in `../noserver` plus temporarily adding `mavenLocal()` to `settings.gradle`. App code uses `GoogleDriveRepository(fileName, default)` with `login()` (returns the user's share token), `download()`, `download(shareToken)`, `upload(...)` and `logout()`. Details live in that repo's README.

## Architecture

Clean-architecture layering with manual DI (no Hilt/Koin):

```
UI (Compose) → AwlViewModel → Interactor → {RemoteRepository, LocalRepository} → {RemoteDataSource, LocalDataSource}
```

- **Three model layers, each with its own `Wish`:** `data/model/*Dto` (`@Serializable`, the Drive JSON shape), `domain/model` (`Wish`, `User`, `Status`), and `ui/model` (`Wish` with `link`/`imageLink`, plus `Friend` and `Profile`). Mapping between data and domain lives in `data/mapper/MapperUtils.kt`. UI↔domain mapping is done inline in `AwlViewModel`, using `typealias DomainWish` to dodge the name clash. A domain `User.id` *is* the Drive share token (`UserDto.shareToken`).
- **`Status<T>`** (`Success`/`Failure`) is the error channel. Repositories wrap data-source calls in `runCatchingCancellable` (`data/repository/Utils.kt`), which rethrows `CancellationException`. Keep that when adding repository methods.
- **Name clash to watch:** `domain/repository/LocalRepository` is an interface, and `data/repository/LocalRepository` is the concrete class implementing it under the same simple name. `InteractorDefault` depends on the *concrete* data-layer class, not the domain interface. Remote uses the `RemoteRepository`/`RemoteRepositoryDefault` naming instead.
- **`InteractorDefault`** has cache-first reads: it uses the local list if present, otherwise downloads and caches. Add/edit/delete operate on the full list and write it to the **local** repository only.
- **`LocalDataSourceImpl`** is purely in-memory (AtomicReference/ConcurrentHashMap), with no persistence across process death.
- **`RemoteDataSourceDefault`** lazily builds `GoogleDriveRepository` on Drive file `wishlist_2.awl`.
- **`AwlViewModel`** is the single ViewModel for every screen, built via `AwlViewModel.Factory` from `DI.interactor`. It exposes `StateFlow`s (`isAuthorizedFlow`, `isLoadingFlow`, `myWishListFlow`, `friendListFlow`, `wishListByFriendFlow`, `avatarUrlFlow`). Actions are fire-and-forget `fun`s that launch on an injectable `dispatcherIo` (default `Dispatchers.IO`, which tests replace).
- **Navigation** is hand-rolled in `ui/composable/common/NavigationComposable.kt` with no navigation library. `ui/model/Screen` is a `@Parcelize` sealed interface. Current screen and back stack are `rememberSaveable` state, and only `MyWishes`/`Friends`/`Wishes` are pushed onto the back stack. Screens refer to items by **index** into the ViewModel's lists (`MyWish(wishIndex)`, `Wish(friendIndex, wishIndex)`). Login/logout navigation is driven by a `LaunchedEffect(isAuthorized)`. The top-bar Save button sets an `isSaveClicked` flag that the active screen consumes and acknowledges through `onSaveClickHandled`.
- **Logging** goes through `DI.logger` (`Logger` interface), never `android.util.Log` directly.

## Testing

`app/src/test/.../ui/viewmodel/AwlViewModelTests.kt` drives the real `AwlViewModel` → `InteractorDefault` → repositories stack, with hand-written **fakes** at the data-source boundary (`LocalDataSourceFake`, `RemoteDataSourceFake`, configured via `InitData`) and a `StandardTestDispatcher`. Follow this fake-the-data-source pattern rather than mocking. Mockito/MockK are on the classpath but unused.

**Test-source `DI` shadow:** `app/src/test/.../utils/DI.kt` declares the same FQN `com.github.pvtitov.simplewishlist.utils.DI` as the main one, and the test copy wins on the unit-test classpath. It swaps in `LoggerTest` (println) because `android.util.Log` isn't available on the JVM. If you add members to the main `DI`, mirror them in the test copy, or JVM tests will fail to compile or link.

## Known gaps (v1.2 WIP)

- Wish add/edit/delete never call `RemoteRepository.upload`, so changes stay in memory and are not synced to Drive.
- Nothing populates `friendListFlow` or `wishListByFriendFlow`. `saveFriend` creates `User(id = "")` (no share token). `LocalDataSourceImpl.addFriend` is a no-op while the friend list is `null`.
- `Profile.avatarUrl` is always `null` (TODO).
- In `loadMyWishList`, the code after `collect { }` (`delay`/`joinAll()`) is effectively dead.

## Repository hygiene

- `private/` (gitignored) holds release signing artifacts, built bundles and private notes. Never stage anything from it.
- `app/release/app-release.aab` **is tracked** (added in `bf58803`). Don't add more build outputs.
