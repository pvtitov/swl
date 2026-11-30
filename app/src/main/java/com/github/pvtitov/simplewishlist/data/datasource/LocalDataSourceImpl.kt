package com.github.pvtitov.simplewishlist.data.datasource

import com.github.pvtitov.simplewishlist.data.model.FriendListDto
import com.github.pvtitov.simplewishlist.data.model.LocalCacheDto
import com.github.pvtitov.simplewishlist.data.model.UserDto
import com.github.pvtitov.simplewishlist.data.model.WishListDto
import com.github.pvtitov.simplewishlist.utils.DI
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import kotlinx.serialization.json.Json
import java.io.File

/**
 * Keeps the local cache in memory and in [storageFile], so it survives process death. Every
 * change rewrites the whole file.
 */
class LocalDataSourceImpl(
    private val storageFile: File,
    // Tests pass their test dispatcher so that advanceUntilIdle() also waits for file I/O.
    private val dispatcherIo: CoroutineDispatcher = Dispatchers.IO,
) : LocalDataSource {
    private val logger = DI.logger

    private val mutex = Mutex()

    // null until first read from storageFile
    private var cache: LocalCacheDto? = null

    override suspend fun login(user: UserDto) {
        update { it.copy(currentUser = user) }
    }

    override suspend fun getCurrentUser(): UserDto? = read().currentUser

    override suspend fun getMyWishList(): WishListDto? = read().myWishList

    override suspend fun getFriendsWishList(friendsShareToken: String): WishListDto? =
        read().friendsWishLists[friendsShareToken]

    override suspend fun saveMyWishList(wishList: WishListDto) {
        update { it.copy(myWishList = wishList) }
    }

    override suspend fun saveFriendsWishList(friendsShareToken: String, wishList: WishListDto) {
        update { it.copy(friendsWishLists = it.friendsWishLists + (friendsShareToken to wishList)) }
    }

    override suspend fun addFriend(user: UserDto) {
        update { cache ->
            val friendList = cache.friendList ?: FriendListDto(emptyList())
            cache.copy(friendList = friendList.copy(friendList = friendList.friendList + user))
        }
    }

    override suspend fun getFriendList(): FriendListDto? = read().friendList

    override suspend fun logout() {
        mutex.withLock {
            withContext(dispatcherIo) {
                if (storageFile.exists() && !storageFile.delete()) error("can't delete $storageFile")
            }
            cache = LocalCacheDto()
        }
    }

    private suspend fun read(): LocalCacheDto = mutex.withLock { loadedCache() }

    private suspend fun update(change: (LocalCacheDto) -> LocalCacheDto) {
        mutex.withLock {
            val updated = change(loadedCache())
            write(updated)
            cache = updated
        }
    }

    private suspend fun loadedCache(): LocalCacheDto =
        cache ?: withContext(dispatcherIo) { load() }.also { cache = it }

    private fun load(): LocalCacheDto {
        if (!storageFile.exists()) return LocalCacheDto()
        return try {
            json.decodeFromString<LocalCacheDto>(storageFile.readText())
        } catch (e: Exception) {
            // An unreadable cache must not keep the app from starting; Drive still has my list.
            logger.error(TAG, "local cache unreadable, starting empty", e)
            LocalCacheDto()
        }
    }

    private suspend fun write(cache: LocalCacheDto) = withContext(dispatcherIo) {
        // Written next to the real file and renamed over it, so a process killed mid-write
        // leaves the previous complete file rather than a truncated one.
        val tempFile = File(storageFile.parentFile, storageFile.name + ".tmp")
        tempFile.writeText(json.encodeToString(cache))
        if (!tempFile.renameTo(storageFile)) {
            error("can't replace $storageFile")
        }
    }

    private companion object {
        private const val TAG = "LocalDataSourceImpl"
        private val json = Json { ignoreUnknownKeys = true }
    }
}
