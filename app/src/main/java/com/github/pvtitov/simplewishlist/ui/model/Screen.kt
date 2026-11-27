package com.github.pvtitov.simplewishlist.ui.model

import androidx.compose.runtime.Stable
import androidx.navigation3.runtime.NavKey
import kotlinx.serialization.Serializable

@Stable
@Serializable
sealed interface Screen : NavKey {
    @Serializable
    data object Login : Screen
    @Serializable
    data object MyWishes : Screen
    @Serializable
    data object NewWish : Screen
    @Serializable
    data object NewFriend : Screen
    @Serializable
    data class MyWish(val wishIndex: Int) : Screen
    @Serializable
    data object Friends : Screen
    @Serializable
    data class Wishes(val friendIndex: Int) : Screen
    @Serializable
    data class Wish(val friendIndex: Int, val wishIndex: Int) : Screen
}
