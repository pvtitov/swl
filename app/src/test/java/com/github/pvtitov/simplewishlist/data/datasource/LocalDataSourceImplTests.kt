package com.github.pvtitov.simplewishlist.data.datasource

import com.github.pvtitov.simplewishlist.data.model.UserDto
import kotlinx.coroutines.test.runTest
import org.junit.Test
import kotlin.test.assertEquals

class LocalDataSourceImplTests {

    @Test
    fun `WHEN addFriend with no friend list yet THEN list holds that friend`() = runTest {
        val dataSource = LocalDataSourceImpl()
        val friend = UserDto(name = "Bob", shareToken = "bob-token")

        dataSource.addFriend(friend)

        assertEquals(listOf(friend), dataSource.getFriendList()?.friendList)
    }

    @Test
    fun `WHEN addFriend twice THEN both friends listed in order`() = runTest {
        val dataSource = LocalDataSourceImpl()
        val bob = UserDto(name = "Bob", shareToken = "bob-token")
        val ann = UserDto(name = "Ann", shareToken = "ann-token")

        dataSource.addFriend(bob)
        dataSource.addFriend(ann)

        assertEquals(listOf(bob, ann), dataSource.getFriendList()?.friendList)
    }
}
