package com.github.pvtitov.simplewishlist.data.model

import kotlinx.serialization.Serializable

/** Everything the local data source keeps on the device, stored as one JSON file. */
@Serializable
data class LocalCacheDto(
    val currentUser: UserDto? = null,
    val myWishList: WishListDto? = null,
    val friendList: FriendListDto? = null,
    val friendsWishLists: Map<String, WishListDto> = emptyMap(),
)
