package com.github.pvtitov.simplewishlist.ui.composable.common

import androidx.navigation3.runtime.NavKey
import com.github.pvtitov.simplewishlist.ui.model.Screen
import org.junit.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertTrue

class ScreenBackStackTests {

    private fun backStackOf(vararg screens: Screen): Pair<MutableList<NavKey>, ScreenBackStack> {
        val entries = mutableListOf<NavKey>(*screens)
        return entries to ScreenBackStack(entries)
    }

    @Test
    fun `WHEN opening from MyWishes, Friends or Wishes THEN the previous screen is kept`() {
        val (entries, navigation) = backStackOf(Screen.MyWishes)

        navigation.open(Screen.Friends)
        navigation.open(Screen.Wishes(0))
        navigation.open(Screen.Wish(0, 1))

        assertEquals(
            listOf<NavKey>(Screen.MyWishes, Screen.Friends, Screen.Wishes(0), Screen.Wish(0, 1)),
            entries
        )
        assertEquals(Screen.Wish(0, 1), navigation.current)
    }

    @Test
    fun `WHEN opening from any other screen THEN the back stack is cleared`() {
        val others = listOf(
            Screen.Login,
            Screen.NewWish,
            Screen.NewFriend,
            Screen.MyWish(0),
            Screen.Wish(0, 0),
        )
        for (other in others) {
            val (entries, navigation) = backStackOf(Screen.MyWishes, Screen.Friends, other)

            navigation.open(Screen.MyWishes)

            assertEquals(listOf<NavKey>(Screen.MyWishes), entries, "opened from $other")
            assertFalse(navigation.isBackAvailable, "opened from $other")
        }
    }

    @Test
    fun `WHEN logging in from Login THEN MyWishes is the only entry`() {
        val (entries, navigation) = backStackOf(Screen.Login)

        navigation.open(Screen.MyWishes)

        assertEquals(listOf<NavKey>(Screen.MyWishes), entries)
    }

    @Test
    fun `WHEN authorized on Login THEN MyWishes is opened`() {
        val (entries, navigation) = backStackOf(Screen.Login)

        navigation.onAuthorizationChanged(isAuthorized = true)

        assertEquals(listOf<NavKey>(Screen.MyWishes), entries)
    }

    @Test
    fun `WHEN authorized on MyWish over MyWishes THEN the back stack is unchanged`() {
        val (entries, navigation) = backStackOf(Screen.MyWishes, Screen.MyWish(0))

        navigation.onAuthorizationChanged(isAuthorized = true)

        assertEquals(listOf<NavKey>(Screen.MyWishes, Screen.MyWish(0)), entries)
    }

    @Test
    fun `WHEN not authorized on MyWish THEN Login is opened`() {
        val (entries, navigation) = backStackOf(Screen.MyWishes, Screen.MyWish(0))

        navigation.onAuthorizationChanged(isAuthorized = false)

        assertEquals(listOf<NavKey>(Screen.Login), entries)
    }

    @Test
    fun `back arrow is available only on detail screens with history`() {
        val withArrow = listOf(
            Screen.Wishes(0),
            Screen.MyWish(0),
            Screen.Wish(0, 0),
            Screen.NewWish,
            Screen.NewFriend,
        )
        for (screen in withArrow) {
            assertTrue(backStackOf(Screen.Friends, screen).second.isBackAvailable, "$screen")
            assertFalse(backStackOf(screen).second.isBackAvailable, "$screen without history")
        }

        val withoutArrow = listOf(Screen.Login, Screen.MyWishes, Screen.Friends)
        for (screen in withoutArrow) {
            assertFalse(backStackOf(Screen.MyWishes, screen).second.isBackAvailable, "$screen")
        }
    }

    @Test
    fun `WHEN back THEN the previous kept screen is current again`() {
        val (entries, navigation) = backStackOf(Screen.MyWishes)
        navigation.open(Screen.Friends)
        navigation.open(Screen.Wishes(2))
        navigation.open(Screen.Wish(2, 3))

        navigation.back()
        assertEquals(Screen.Wishes(2), navigation.current)

        navigation.back()
        assertEquals(Screen.Friends, navigation.current)
        assertEquals(listOf<NavKey>(Screen.MyWishes, Screen.Friends), entries)
    }

    @Test
    fun `WHEN back with no history THEN nothing changes`() {
        val (entries, navigation) = backStackOf(Screen.MyWishes)

        navigation.back()

        assertEquals(listOf<NavKey>(Screen.MyWishes), entries)
    }

    @Test
    fun `system back is enabled exactly when the back arrow is shown`() {
        // NavDisplay enables system back when it is given more than one entry.
        val (_, onDetail) = backStackOf(Screen.MyWishes, Screen.NewWish)
        assertEquals(listOf<NavKey>(Screen.MyWishes, Screen.NewWish), onDetail.visibleEntries)

        val (_, onTab) = backStackOf(Screen.MyWishes, Screen.Friends)
        assertEquals(listOf<NavKey>(Screen.Friends), onTab.visibleEntries)
    }

    @Test
    fun `GIVEN restored MyWish past the end of my list WHEN fallBackIfOutOfRange THEN MyWishes`() {
        val (entries, navigation) = backStackOf(Screen.MyWish(2))

        navigation.fallBackIfOutOfRange(myWishCount = 2, wishCountsByFriend = emptyList())

        assertEquals(listOf<NavKey>(Screen.MyWishes), entries)
    }

    @Test
    fun `GIVEN restored Wishes past the end of the friend list WHEN fallBackIfOutOfRange THEN Friends`() {
        val (entries, navigation) = backStackOf(Screen.MyWishes, Screen.Friends, Screen.Wishes(1))

        navigation.fallBackIfOutOfRange(myWishCount = 0, wishCountsByFriend = listOf(3))

        assertEquals(listOf<NavKey>(Screen.Friends), entries)
    }

    @Test
    fun `GIVEN restored Wish out of range WHEN fallBackIfOutOfRange THEN Friends`() {
        for (wish in listOf(Screen.Wish(0, 3), Screen.Wish(1, 0))) {
            val (entries, navigation) = backStackOf(Screen.Friends, Screen.Wishes(wish.friendIndex), wish)

            navigation.fallBackIfOutOfRange(myWishCount = 0, wishCountsByFriend = listOf(3))

            assertEquals(listOf<NavKey>(Screen.Friends), entries, "restored $wish")
        }
    }

    @Test
    fun `GIVEN indices in range WHEN fallBackIfOutOfRange THEN back stack unchanged`() {
        val stacks = listOf<List<Screen>>(
            listOf(Screen.MyWishes, Screen.MyWish(1)),
            listOf(Screen.Friends, Screen.Wishes(1)),
            listOf(Screen.Friends, Screen.Wishes(1), Screen.Wish(1, 0)),
            listOf(Screen.MyWishes),
            listOf(Screen.Login),
        )
        for (stack in stacks) {
            val (entries, navigation) = backStackOf(*stack.toTypedArray())

            navigation.fallBackIfOutOfRange(myWishCount = 2, wishCountsByFriend = listOf(0, 1))

            assertEquals<List<NavKey>>(stack, entries, "restored $stack")
        }
    }
}
