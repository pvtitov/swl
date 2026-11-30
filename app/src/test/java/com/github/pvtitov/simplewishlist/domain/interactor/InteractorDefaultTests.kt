package com.github.pvtitov.simplewishlist.domain.interactor

import com.github.pvtitov.simplewishlist.data.datasource.LocalDataSourceImpl
import com.github.pvtitov.simplewishlist.data.datasource.RemoteDataSource
import com.github.pvtitov.simplewishlist.data.model.UserDto
import com.github.pvtitov.simplewishlist.data.model.WishDto
import com.github.pvtitov.simplewishlist.data.model.WishListDto
import com.github.pvtitov.simplewishlist.data.repository.LocalRepository
import com.github.pvtitov.simplewishlist.data.repository.RemoteRepositoryDefault
import com.github.pvtitov.simplewishlist.domain.model.Status
import com.github.pvtitov.simplewishlist.domain.model.Wish
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.test.StandardTestDispatcher
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.advanceUntilIdle
import kotlinx.coroutines.test.runTest
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.File
import kotlin.test.assertEquals
import kotlin.test.assertIs

@OptIn(ExperimentalCoroutinesApi::class)
class InteractorDefaultTests {

    private lateinit var interactor: InteractorDefault
    private lateinit var local: LocalDataSourceImpl
    private lateinit var remote: RemoteDataSourceFake

    @get:Rule
    val tempFolder = TemporaryFolder()

    @Test
    fun `WHEN add wish THEN remote holds the local list`() = runTest {
        prepare(myWishListLocal = dto("a"))

        val result = interactor.addWish(wish("b"))

        assertIs<Status.Success<Unit>>(result)
        assertEquals(dto("a", "b"), local.getMyWishList())
        assertEquals(local.getMyWishList(), remote.uploads.lastOrNull())
    }

    @Test
    fun `WHEN add wish before the list was loaded THEN remote list plus wish uploaded`() = runTest {
        prepare(myWishListRemote = dto("a"))

        interactor.addWish(wish("b"))

        assertEquals(dto("a", "b"), local.getMyWishList())
        assertEquals(local.getMyWishList(), remote.uploads.lastOrNull())
    }

    @Test
    fun `WHEN edit wish THEN remote holds the local list`() = runTest {
        prepare(myWishListLocal = dto("a", "b", "c"))

        val result = interactor.editWish(wish("b"), wish("x"))

        assertIs<Status.Success<Unit>>(result)
        assertEquals(dto("a", "x", "c"), local.getMyWishList())
        assertEquals(local.getMyWishList(), remote.uploads.lastOrNull())
    }

    @Test
    fun `WHEN delete wish THEN remote holds the local list`() = runTest {
        prepare(myWishListLocal = dto("a", "b"))

        val result = interactor.deleteWish(wish("a"))

        assertIs<Status.Success<Unit>>(result)
        assertEquals(dto("b"), local.getMyWishList())
        assertEquals(local.getMyWishList(), remote.uploads.lastOrNull())
    }

    @Test
    fun `GIVEN upload fails WHEN add wish THEN local change kept and error returned`() = runTest {
        prepare(myWishListLocal = dto("a"))
        remote.uploadFails = true

        val result = interactor.addWish(wish("b"))

        assertIs<Status.Failure>(result)
        assertEquals(UPLOAD_ERROR, result.error?.message)
        assertEquals(dto("a", "b"), local.getMyWishList())
        assertEquals(emptyList(), remote.uploads)
    }

    @Test
    fun `GIVEN an earlier upload failed WHEN next change uploads THEN it carries all pending changes`() =
        runTest {
            prepare(myWishListLocal = dto("a"))
            remote.uploadFails = true
            interactor.addWish(wish("b"))
            remote.uploadFails = false

            interactor.deleteWish(wish("a"))

            assertEquals(listOf(dto("b")), remote.uploads)
            assertEquals(local.getMyWishList(), remote.uploads.last())
        }

    @Test
    fun `WHEN changes run concurrently THEN uploads do not overlap and the last one wins`() = runTest {
        prepare(myWishListLocal = dto())

        launch { interactor.addWish(wish("a")) }
        launch { interactor.addWish(wish("b")) }
        launch { interactor.editWish(wish("a"), wish("x")) }
        advanceUntilIdle()

        assertEquals(1, remote.maxConcurrentUploads)
        assertEquals(dto("x", "b"), local.getMyWishList())
        assertEquals(local.getMyWishList(), remote.uploads.last())
    }

    private suspend fun TestScope.prepare(
        myWishListLocal: WishListDto? = null,
        myWishListRemote: WishListDto? = null,
    ) {
        local = LocalDataSourceImpl(
            File(tempFolder.root, "local_cache.json"),
            StandardTestDispatcher(testScheduler)
        )
        myWishListLocal?.let { local.saveMyWishList(it) }
        remote = RemoteDataSourceFake(myWishListRemote)
        interactor = InteractorDefault(
            remoteRepository = RemoteRepositoryDefault(remote),
            localRepository = LocalRepository(local),
        )
        assertIs<Status.Success<*>>(interactor.login())
    }

    private fun wish(title: String) = Wish(title)

    private fun dto(vararg titles: String) = WishListDto(titles.map { WishDto(it) })

    private class RemoteDataSourceFake(
        private val myWishList: WishListDto?
    ) : RemoteDataSource {

        var uploadFails = false
        val uploads = mutableListOf<WishListDto>()
        var maxConcurrentUploads = 0
            private set
        private var concurrentUploads = 0

        override suspend fun login(): UserDto {
            delay(2000L)
            return UserDto("Abc", "123")
        }

        override suspend fun downloadMineWishList(): WishListDto? {
            delay(2000L)
            return myWishList
        }

        override suspend fun downloadFriendsWishList(friendsShareToken: String): WishListDto? {
            delay(2000L)
            return null
        }

        override suspend fun uploadMineWishList(wishList: WishListDto) {
            concurrentUploads++
            maxConcurrentUploads = maxOf(maxConcurrentUploads, concurrentUploads)
            try {
                delay(2000L)
                if (uploadFails) error(UPLOAD_ERROR)
                uploads += wishList
            } finally {
                concurrentUploads--
            }
        }

        override suspend fun logout() {
            delay(2000L)
        }
    }

    private companion object {
        const val UPLOAD_ERROR = "upload failed"
    }
}
