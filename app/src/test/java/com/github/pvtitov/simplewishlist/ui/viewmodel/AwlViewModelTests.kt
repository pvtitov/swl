package com.github.pvtitov.simplewishlist.ui.viewmodel

import com.github.pvtitov.simplewishlist.data.datasource.LocalDataSource
import com.github.pvtitov.simplewishlist.data.datasource.LocalDataSourceImpl
import com.github.pvtitov.simplewishlist.data.datasource.RemoteDataSource
import com.github.pvtitov.simplewishlist.data.model.FriendListDto
import com.github.pvtitov.simplewishlist.data.model.UserDto
import com.github.pvtitov.simplewishlist.data.model.WishDto
import com.github.pvtitov.simplewishlist.data.model.WishListDto
import com.github.pvtitov.simplewishlist.data.repository.LocalRepository
import com.github.pvtitov.simplewishlist.data.repository.RemoteRepositoryDefault
import com.github.pvtitov.simplewishlist.domain.interactor.InteractorDefault
import com.github.pvtitov.simplewishlist.ui.model.Friend
import com.github.pvtitov.simplewishlist.ui.model.Wish
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.launch
import kotlinx.coroutines.test.StandardTestDispatcher
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.advanceUntilIdle
import kotlinx.coroutines.test.resetMain
import kotlinx.coroutines.test.runTest
import kotlinx.coroutines.test.setMain
import org.junit.After
import org.junit.Ignore
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.File
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertTrue

/**
 * These tests are the specification of AwlViewModel's behaviour: auth (A), session restore after
 * a restart (S), loading my wish list (L), changing it (W) and adding a friend (F). Each name
 * starts with its requirement ID. Tests the code doesn't satisfy yet are `@Ignore`d with the
 * backlog task that will make them pass.
 *
 * "Loading cycle": `isLoadingFlow` is `true` synchronously when an action is called and `false`
 * once it finishes, whether it succeeds or fails.
 *
 * Decided but deliberately not tested: login/logout failures are silent because there is no
 * error flow (if one is added, A2 and A4 must assert the emitted error); add/edit/delete while
 * logged out and blank titles are unspecified.
 */
@OptIn(ExperimentalCoroutinesApi::class)
class AwlViewModelTests {

    private lateinit var viewModel: AwlViewModel
    private lateinit var remote: RemoteDataSourceFake

    @get:Rule
    val tempFolder = TemporaryFolder()

    @After
    fun tearDown() {
        Dispatchers.resetMain()
    }

    // region Auth

    @Test
    fun `A1 GIVEN logged out WHEN login succeeds THEN authorized`() = runTest {
        prepareViewModel(InitData(shouldLogin = false))
        assertFalse(viewModel.isAuthorizedFlow.value)

        assertLoadingCycle { viewModel.loginWithGoogle() }

        assertTrue(viewModel.isAuthorizedFlow.value)
    }

    @Test
    fun `A2 GIVEN logged out WHEN login fails THEN still not authorized`() = runTest {
        prepareViewModel(InitData(shouldLogin = false, loginFails = true))

        assertLoadingCycle { viewModel.loginWithGoogle() }

        assertFalse(viewModel.isAuthorizedFlow.value)
    }

    @Test
    fun `A3 GIVEN logged in WHEN logout succeeds THEN not authorized`() = runTest {
        prepareViewModel()
        assertTrue(viewModel.isAuthorizedFlow.value)

        assertLoadingCycle { viewModel.logout() }

        assertFalse(viewModel.isAuthorizedFlow.value)
    }

    @Test
    fun `A4 GIVEN logged in WHEN remote logout fails THEN still logged in with local data`() = runTest {
        prepareViewModel(InitData(myWishListLocal = dto("a"), logoutFails = true))
        assertLoadingCycle { viewModel.loadMyWishList() }

        assertLoadingCycle { viewModel.logout() }

        assertTrue(viewModel.isAuthorizedFlow.value)
        assertEquals(wishes("a"), viewModel.myWishListFlow.value)
    }

    @Ignore("Spec A5 not met yet; AWL-22 makes it pass")
    @Test
    fun `A5 GIVEN loaded list WHEN logout and login again THEN previous list cleared and remote list shown`() =
        runTest {
            prepareViewModel(InitData(myWishListRemote = dto("a")))
            assertLoadingCycle { viewModel.loadMyWishList() }
            assertEquals(wishes("a"), viewModel.myWishListFlow.value)

            assertLoadingCycle { viewModel.logout() }
            assertEquals(emptyList(), viewModel.myWishListFlow.value)

            remote.myWishList = dto("b")
            assertLoadingCycle { viewModel.loginWithGoogle() }
            assertLoadingCycle { viewModel.loadMyWishList() }
            assertEquals(wishes("b"), viewModel.myWishListFlow.value)
        }

    // endregion

    // region Session after a restart

    @Test
    fun `S1 GIVEN signed in with local data WHEN process restarts THEN session and lists restored without remote calls`() =
        runTest {
            val storage = File(tempFolder.root, "local_cache.json")
            prepareViewModel(InitData(myWishListRemote = dto(), localDataSource = LocalDataSourceImpl(storage, StandardTestDispatcher(testScheduler))))
            assertLoadingCycle { viewModel.addWish(wish("a")) }
            viewModel.saveFriend("Bob", "bob-share-token")
            advanceUntilIdle()

            // Process death: new data source over the same file, new remote, interactor and ViewModel.
            prepareViewModel(InitData(shouldLogin = false, localDataSource = LocalDataSourceImpl(storage, StandardTestDispatcher(testScheduler))))
            advanceUntilIdle()

            assertEquals(true, viewModel.authorizationStateFlow.value)
            assertTrue(viewModel.isAuthorizedFlow.value)
            assertEquals(wishes("a"), viewModel.myWishListFlow.value)
            assertEquals(
                listOf(Friend(name = "Bob", login = "bob-share-token", wishesCount = 0, imageLink = null)),
                viewModel.friendListFlow.value
            )
            assertLoadingCycle { viewModel.loadMyWishList() }
            assertEquals(wishes("a"), viewModel.myWishListFlow.value)
            assertEquals(0, remote.calls)
        }

    @Test
    fun `S2 GIVEN signed in with local data WHEN logout succeeds and process restarts THEN not authorized and no data`() =
        runTest {
            val storage = File(tempFolder.root, "local_cache.json")
            prepareViewModel(InitData(myWishListRemote = dto(), localDataSource = LocalDataSourceImpl(storage, StandardTestDispatcher(testScheduler))))
            assertLoadingCycle { viewModel.addWish(wish("a")) }
            assertLoadingCycle { viewModel.logout() }

            prepareViewModel(InitData(shouldLogin = false, localDataSource = LocalDataSourceImpl(storage, StandardTestDispatcher(testScheduler))))
            advanceUntilIdle()

            assertEquals(false, viewModel.authorizationStateFlow.value)
            assertFalse(viewModel.isAuthorizedFlow.value)
            assertEquals(emptyList(), viewModel.myWishListFlow.value)
        }

    @Test
    fun `S3 GIVEN signed in with local data WHEN remote logout fails and process restarts THEN still signed in with data`() =
        runTest {
            val storage = File(tempFolder.root, "local_cache.json")
            prepareViewModel(InitData(myWishListRemote = dto(), logoutFails = true, localDataSource = LocalDataSourceImpl(storage, StandardTestDispatcher(testScheduler))))
            assertLoadingCycle { viewModel.addWish(wish("a")) }
            assertLoadingCycle { viewModel.logout() }
            assertTrue(viewModel.isAuthorizedFlow.value)

            prepareViewModel(InitData(shouldLogin = false, localDataSource = LocalDataSourceImpl(storage, StandardTestDispatcher(testScheduler))))
            advanceUntilIdle()

            assertEquals(true, viewModel.authorizationStateFlow.value)
            assertEquals(wishes("a"), viewModel.myWishListFlow.value)
        }

    // endregion

    // region Load my wish list

    @Test
    fun `L1 GIVEN empty cache and remote list WHEN load THEN remote list emitted`() = runTest {
        prepareViewModel(InitData(myWishListRemote = dto("wish")))
        assertEquals(emptyList(), viewModel.myWishListFlow.value)

        assertLoadingCycle { viewModel.loadMyWishList() }

        assertEquals(wishes("wish"), viewModel.myWishListFlow.value)
    }

    @Test
    fun `L2 GIVEN cached list WHEN load THEN cached list emitted without download`() = runTest {
        prepareViewModel(InitData(myWishListLocal = dto("a"), myWishListRemote = dto("b")))

        assertLoadingCycle { viewModel.loadMyWishList() }

        assertEquals(wishes("a"), viewModel.myWishListFlow.value)
        assertEquals(0, remote.downloadMineCalls)
    }

    @Test
    fun `L3 GIVEN empty cache WHEN download fails THEN empty list emitted`() = runTest {
        prepareViewModel(InitData(myWishListRemote = dto("a"), downloadFails = true))

        assertLoadingCycle { viewModel.loadMyWishList() }

        assertEquals(emptyList(), viewModel.myWishListFlow.value)
    }

    @Ignore("Spec L4 not met yet; AWL-22 makes it pass")
    @Test
    fun `L4 GIVEN logged out WHEN load THEN nothing happens`() = runTest {
        prepareViewModel(InitData(shouldLogin = false, myWishListRemote = dto("a")))

        viewModel.loadMyWishList()
        assertFalse(viewModel.isLoadingFlow.value)
        advanceUntilIdle()

        assertFalse(viewModel.isLoadingFlow.value)
        assertEquals(emptyList(), viewModel.myWishListFlow.value)
        assertEquals(0, remote.downloadMineCalls)
    }

    // endregion

    // region Change my wish list

    @Ignore("Spec W1 not met yet; AWL-22 makes it pass")
    @Test
    fun `W1 GIVEN cached list WHEN add wish THEN list updated and uploaded`() = runTest {
        prepareViewModel(InitData(myWishListLocal = dto("a")))

        assertLoadingCycle { viewModel.addWish(wish("b")) }

        assertEquals(wishes("a", "b"), viewModel.myWishListFlow.value)
        assertEquals(dto("a", "b"), remote.uploads.lastOrNull())
    }

    @Ignore("Spec W2 not met yet; AWL-22 makes it pass")
    @Test
    fun `W2 GIVEN no local and one remote my wish WHEN add wish THEN remote list plus wish shown and uploaded`() =
        runTest {
            prepareViewModel(InitData(myWishListRemote = dto("wish")))

            assertLoadingCycle { viewModel.addWish(wish("wish_2")) }

            assertEquals(wishes("wish", "wish_2"), viewModel.myWishListFlow.value)
            assertEquals(dto("wish", "wish_2"), remote.uploads.lastOrNull())
        }

    @Ignore("Spec W3 not met yet; AWL-22 makes it pass")
    @Test
    fun `W3 GIVEN cached list WHEN edit wish THEN replaced in place and uploaded`() = runTest {
        prepareViewModel(InitData(myWishListLocal = dto("a", "b", "c")))

        assertLoadingCycle { viewModel.editWish(wish("b"), wish("x")) }

        assertEquals(wishes("a", "x", "c"), viewModel.myWishListFlow.value)
        assertEquals(dto("a", "x", "c"), remote.uploads.lastOrNull())
    }

    @Ignore("Spec W4 not met yet; AWL-22 makes it pass")
    @Test
    fun `W4 GIVEN cached list WHEN delete wish THEN removed and uploaded`() = runTest {
        prepareViewModel(InitData(myWishListLocal = dto("a", "b")))

        assertLoadingCycle { viewModel.deleteWish(wish("a")) }

        assertEquals(wishes("b"), viewModel.myWishListFlow.value)
        assertEquals(dto("b"), remote.uploads.lastOrNull())
    }

    @Ignore("Spec W5 not met yet; AWL-22 makes it pass")
    @Test
    fun `W5 GIVEN upload fails WHEN add wish THEN local change kept`() = runTest {
        prepareViewModel(InitData(myWishListLocal = dto("a"), uploadFails = true))

        assertLoadingCycle { viewModel.addWish(wish("b")) }

        assertEquals(wishes("a", "b"), viewModel.myWishListFlow.value)
    }

    @Ignore("Spec W6 not met yet; AWL-22 makes it pass")
    @Test
    fun `W6 GIVEN wish not in list WHEN edit THEN nothing changes and nothing uploaded`() = runTest {
        prepareViewModel(InitData(myWishListLocal = dto("a")))
        assertLoadingCycle { viewModel.loadMyWishList() }

        assertLoadingCycle { viewModel.editWish(wish("z"), wish("x")) }

        assertEquals(wishes("a"), viewModel.myWishListFlow.value)
        assertEquals(emptyList(), remote.uploads)
    }

    @Ignore("Spec W6 not met yet; AWL-22 makes it pass")
    @Test
    fun `W6 GIVEN wish not in list WHEN delete THEN nothing changes and nothing uploaded`() = runTest {
        prepareViewModel(InitData(myWishListLocal = dto("a")))
        assertLoadingCycle { viewModel.loadMyWishList() }

        assertLoadingCycle { viewModel.deleteWish(wish("z")) }

        assertEquals(wishes("a"), viewModel.myWishListFlow.value)
        assertEquals(emptyList(), remote.uploads)
    }

    @Ignore("Spec W7 not met yet; AWL-22 makes it pass")
    @Test
    fun `W7 GIVEN two identical wishes WHEN delete one THEN the other stays`() = runTest {
        prepareViewModel(InitData(myWishListLocal = dto("a", "a")))

        viewModel.deleteWish(wish("a"))
        advanceUntilIdle()

        assertEquals(wishes("a"), viewModel.myWishListFlow.value)
    }

    @Ignore("Spec W7 not met yet; AWL-22 makes it pass")
    @Test
    fun `W7 GIVEN two identical wishes WHEN edit one THEN only first occurrence changed`() = runTest {
        prepareViewModel(InitData(myWishListLocal = dto("a", "a")))

        viewModel.editWish(wish("a"), wish("x"))
        advanceUntilIdle()

        assertEquals(wishes("x", "a"), viewModel.myWishListFlow.value)
    }

    // endregion

    // region Friends

    @Test
    fun `F1 GIVEN no friends WHEN saveFriend THEN friend listed with share token as login`() = runTest {
        prepareViewModel()

        viewModel.saveFriend("Bob", "bob-share-token")
        advanceUntilIdle()

        assertEquals(
            listOf(Friend(name = "Bob", login = "bob-share-token", wishesCount = 0, imageLink = null)),
            viewModel.friendListFlow.value
        )
        assertEquals(1, viewModel.wishListByFriendFlow.value.size)
    }

    // endregion

    // region Infrastructure

    private class InitData(
        val shouldLogin: Boolean = true,
        val myWishListLocal: WishListDto? = null,
        val myWishListRemote: WishListDto? = null,
        val loginFails: Boolean = false,
        val logoutFails: Boolean = false,
        val downloadFails: Boolean = false,
        val uploadFails: Boolean = false,
        val localDataSource: LocalDataSource? = null,
    )

    private suspend fun TestScope.prepareViewModel(initData: InitData = InitData()) {
        val testDispatcher = StandardTestDispatcher(testScheduler)
        // viewModelScope (stateIn, loadMyWishList) runs on Main; route it onto the test scheduler.
        Dispatchers.setMain(testDispatcher)

        remote = RemoteDataSourceFake(initData)
        val interactor = InteractorDefault(
            remoteRepository = RemoteRepositoryDefault(remote),
            localRepository = LocalRepository(
                initData.localDataSource ?: LocalDataSourceFake(initData.myWishListLocal)
            ),
        )
        viewModel = AwlViewModel(interactor, testDispatcher)

        // isAuthorizedFlow uses WhileSubscribed: without a collector (the UI, in production)
        // its value never updates, so keep one alive for the whole test.
        backgroundScope.launch { viewModel.isAuthorizedFlow.collect {} }
        backgroundScope.launch { viewModel.authorizationStateFlow.collect {} }

        if (initData.shouldLogin) {
            viewModel.loginWithGoogle()
            viewModel.isAuthorizedFlow.first { isAuthorized -> isAuthorized }
            awaitNotLoading()
        }
    }

    private suspend fun assertLoadingCycle(action: () -> Unit) {
        action()
        assertTrue(viewModel.isLoadingFlow.value, "isLoading should be true right after the action")
        awaitNotLoading()
    }

    private suspend fun awaitNotLoading() {
        viewModel.isLoadingFlow.first { isLoading -> !isLoading }
    }

    private fun wish(title: String) = Wish(title, null, null, null)

    private fun wishes(vararg titles: String) = titles.map { wish(it) }

    private fun dto(vararg titles: String) = WishListDto(titles.map { WishDto(it) })

    private class LocalDataSourceFake(
        myWishList: WishListDto? = null
    ) : LocalDataSource {
        private var _user: UserDto? = null
        private var _myWishList: WishListDto? = myWishList
        private val _wishLists: MutableMap<String, WishListDto?> = mutableMapOf()
        private var _friendList: FriendListDto? = null

        override suspend fun login(user: UserDto) {
            this._user = user
        }

        override suspend fun getCurrentUser(): UserDto? {
            return _user
        }

        override suspend fun getMyWishList(): WishListDto? {
            return _myWishList
        }

        override suspend fun getFriendsWishList(friendsShareToken: String): WishListDto? {
            return _wishLists[friendsShareToken]
        }

        override suspend fun saveMyWishList(wishList: WishListDto) {
            _myWishList = wishList
        }

        override suspend fun saveFriendsWishList(
            friendsShareToken: String,
            wishList: WishListDto
        ) {
            _wishLists[friendsShareToken] = wishList
        }

        override suspend fun addFriend(user: UserDto) {
            _friendList = _friendList?.let { dto -> dto.copy(friendList = dto.friendList + user) }
                ?: FriendListDto(listOf(user))
        }

        override suspend fun getFriendList(): FriendListDto? {
            return _friendList
        }

        // Mirrors LocalDataSourceImpl.logout(), which drops the cached wish list.
        override suspend fun logout() {
            this._user = null
            this._myWishList = null
        }
    }

    private class RemoteDataSourceFake(
        private val initData: InitData
    ) : RemoteDataSource {

        var myWishList: WishListDto? = initData.myWishListRemote
        val uploads = mutableListOf<WishListDto>()
        var downloadMineCalls = 0
            private set
        var calls = 0
            private set

        private val _user = UserDto("Abc", "123")
        private val _wishLists: MutableMap<String, WishListDto?> = mutableMapOf()

        override suspend fun login(): UserDto {
            calls++
            delay(2000L)
            if (initData.loginFails) error("login failed")
            return _user
        }

        override suspend fun downloadMineWishList(): WishListDto? {
            calls++
            delay(2000L)
            downloadMineCalls++
            if (initData.downloadFails) error("download failed")
            return myWishList
        }

        override suspend fun downloadFriendsWishList(friendsShareToken: String): WishListDto? {
            calls++
            delay(2000L)
            return _wishLists[friendsShareToken]
        }

        override suspend fun uploadMineWishList(wishList: WishListDto) {
            calls++
            delay(2000L)
            if (initData.uploadFails) error("upload failed")
            uploads += wishList
        }

        override suspend fun logout() {
            calls++
            delay(2000L)
            if (initData.logoutFails) error("logout failed")
        }
    }

    // endregion
}
