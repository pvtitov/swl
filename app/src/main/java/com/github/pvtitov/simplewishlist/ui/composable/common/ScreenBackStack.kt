package com.github.pvtitov.simplewishlist.ui.composable.common

import androidx.navigation3.runtime.NavKey
import com.github.pvtitov.simplewishlist.ui.model.Screen

/**
 * App navigation rules on top of a Navigation 3 back stack, whose last entry is the current
 * screen. Only [Screen.MyWishes], [Screen.Friends] and [Screen.Wishes] stay in the stack when
 * another screen is opened over them; opening a screen from anywhere else clears the history.
 */
class ScreenBackStack(private val entries: MutableList<NavKey>) {

    init {
        require(entries.isNotEmpty()) { "Back stack must contain the current screen" }
    }

    val current: Screen
        get() = entries.last() as Screen

    val isBackAvailable: Boolean
        get() = entries.size > 1 && when (current) {
            is Screen.Wishes,
            is Screen.MyWish,
            is Screen.Wish,
            is Screen.NewWish,
            is Screen.NewFriend -> true

            else -> false
        }

    /**
     * What `NavDisplay` should show. The history is hidden whenever the back arrow is, so that
     * NavDisplay's system-back handler is enabled exactly when the arrow is visible and system
     * back otherwise falls through to the activity.
     */
    val visibleEntries: List<NavKey>
        get() = if (isBackAvailable) entries.toList() else listOf(entries.last())

    fun open(screen: Screen) {
        when (current) {
            is Screen.Friends,
            is Screen.MyWishes,
            is Screen.Wishes -> Unit

            else -> entries.clear()
        }
        entries.add(screen)
    }

    /**
     * Redirects only when the auth state disagrees with the current screen. The caller re-runs
     * this on every activity recreation with an unchanged auth state, and the restored back
     * stack must survive that.
     */
    fun onAuthorizationChanged(isAuthorized: Boolean) {
        val isOnLogin = current is Screen.Login
        when {
            isAuthorized && isOnLogin -> open(Screen.MyWishes)
            !isAuthorized && !isOnLogin -> open(Screen.Login)
        }
    }

    fun back() {
        if (entries.size > 1) entries.removeAt(entries.lastIndex)
    }
}
