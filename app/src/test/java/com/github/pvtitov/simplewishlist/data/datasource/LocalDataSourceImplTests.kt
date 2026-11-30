package com.github.pvtitov.simplewishlist.data.datasource

import com.github.pvtitov.simplewishlist.data.model.UserDto
import com.github.pvtitov.simplewishlist.data.model.WishDto
import com.github.pvtitov.simplewishlist.data.model.WishListDto
import kotlinx.coroutines.test.runTest
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.File
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNull

class LocalDataSourceImplTests {

    @get:Rule
    val tempFolder = TemporaryFolder()

    private val storage: File by lazy { File(tempFolder.root, "local_cache.json") }

    @Test
    fun `WHEN addFriend with no friend list yet THEN list holds that friend`() = runTest {
        val dataSource = LocalDataSourceImpl(storage)
        val friend = UserDto(name = "Bob", shareToken = "bob-token")

        dataSource.addFriend(friend)

        assertEquals(listOf(friend), dataSource.getFriendList()?.friendList)
    }

    @Test
    fun `WHEN addFriend twice THEN both friends listed in order`() = runTest {
        val dataSource = LocalDataSourceImpl(storage)
        val bob = UserDto(name = "Bob", shareToken = "bob-token")
        val ann = UserDto(name = "Ann", shareToken = "ann-token")

        dataSource.addFriend(bob)
        dataSource.addFriend(ann)

        assertEquals(listOf(bob, ann), dataSource.getFriendList()?.friendList)
    }

    @Test
    fun `GIVEN saved data WHEN a new instance reads the same file THEN everything comes back`() = runTest {
        val me = UserDto(name = "Me", shareToken = "my-token")
        val bob = UserDto(name = "Bob", shareToken = "bob-token")
        val myWishList = WishListDto(listOf(WishDto("a"), WishDto("b", "desc", "img", "url")))
        val bobsWishList = WishListDto(listOf(WishDto("bike")))
        LocalDataSourceImpl(storage).apply {
            login(me)
            saveMyWishList(myWishList)
            addFriend(bob)
            saveFriendsWishList(bob.shareToken, bobsWishList)
        }

        val restarted = LocalDataSourceImpl(storage)

        assertEquals(me, restarted.getCurrentUser())
        assertEquals(myWishList, restarted.getMyWishList())
        assertEquals(listOf(bob), restarted.getFriendList()?.friendList)
        assertEquals(bobsWishList, restarted.getFriendsWishList(bob.shareToken))
    }

    @Test
    fun `GIVEN no file yet WHEN read THEN nothing is cached`() = runTest {
        val dataSource = LocalDataSourceImpl(storage)

        assertNull(dataSource.getCurrentUser())
        assertNull(dataSource.getMyWishList())
        assertNull(dataSource.getFriendList())
        assertNull(dataSource.getFriendsWishList("bob-token"))
    }

    @Test
    fun `WHEN logout THEN persisted data is cleared for this and later instances`() = runTest {
        val bob = UserDto(name = "Bob", shareToken = "bob-token")
        val dataSource = LocalDataSourceImpl(storage).apply {
            login(UserDto(shareToken = "my-token"))
            saveMyWishList(WishListDto(listOf(WishDto("a"))))
            addFriend(bob)
            saveFriendsWishList(bob.shareToken, WishListDto(listOf(WishDto("bike"))))
        }

        dataSource.logout()

        assertFalse(storage.exists())
        for (instance in listOf(dataSource, LocalDataSourceImpl(storage))) {
            assertNull(instance.getCurrentUser())
            assertNull(instance.getMyWishList())
            assertNull(instance.getFriendList())
            assertNull(instance.getFriendsWishList(bob.shareToken))
        }
    }

    @Test
    fun `GIVEN an unreadable file WHEN read THEN starts empty instead of failing`() = runTest {
        storage.writeText("{ not json")

        val dataSource = LocalDataSourceImpl(storage)

        assertNull(dataSource.getCurrentUser())
        assertNull(dataSource.getMyWishList())
    }
}
