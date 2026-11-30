package com.github.pvtitov.simplewishlist.domain.interactor

import com.github.pvtitov.simplewishlist.data.repository.LocalRepository
import com.github.pvtitov.simplewishlist.domain.model.Status
import com.github.pvtitov.simplewishlist.domain.model.User
import com.github.pvtitov.simplewishlist.domain.model.Wish
import com.github.pvtitov.simplewishlist.domain.repository.RemoteRepository
import com.github.pvtitov.simplewishlist.utils.DI
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock

class InteractorDefault(
    private val remoteRepository: RemoteRepository,
    private val localRepository: LocalRepository
) : Interactor {

    private val logger = DI.logger

    private val myWishListMutex = Mutex()

    override suspend fun login(): Status<User> {
        logger.debug(TAG, "login()")
        return remoteRepository.login().also { result ->
            when (result) {
                is Status.Success -> localRepository.onLogin(result.result)
                is Status.Failure -> logger.debug(TAG, "login() failed", result.error)
            }
        }
    }

    override suspend fun logout(): Status<Unit> {
        logger.debug(TAG, "logout()")
        val remoteResult = remoteRepository.logout()
        if (remoteResult is Status.Failure) {
            return Status.Failure(remoteResult.error)
        }
        val localResult = localRepository.onLogout()
        return if (localResult is Status.Failure) {
            Status.Failure(localResult.error)
        } else {
            Status.Success(Unit)
        }
    }

    override suspend fun getCurrentUser(): Status<User?> {
        logger.debug(TAG, "getCurrentUser()")
        return localRepository.getCurrentUser()
    }

    override suspend fun getMyWishList(): Status<List<Wish>> {
        logger.debug(TAG, "getMyWishList()")
        val localStatus = localRepository.getMyWishList()
        val localWishList = (localStatus as? Status.Success)?.result
        return if (localWishList != null) {
            Status.Success(localWishList)
        } else {
            remoteRepository.downloadMine().also { status ->
                if (status is Status.Success) {
                    localRepository.saveMyWishList(status.result)
                }
            }
        }
    }

    override suspend fun addWish(wish: Wish): Status<Unit> {
        logger.debug(TAG, "addWish(), wish = $wish")
        return changeMyWishList { wishList -> wishList + wish }
    }

    override suspend fun editWish(
        originalWish: Wish,
        modifiedWish: Wish
    ): Status<Unit> {
        logger.debug(
            TAG,
            "editWish(), original wish = $originalWish, modified wish = $modifiedWish"
        )
        return changeMyWishList { wishList ->
            val index = wishList.indexOf(originalWish)
            if (index == -1) {
                null
            } else {
                wishList.toMutableList().apply { set(index, modifiedWish) }.toList()
            }
        }
    }

    override suspend fun deleteWish(wish: Wish): Status<Unit> {
        logger.debug(TAG, "deleteWish(), wish = $wish")
        return changeMyWishList { wishList ->
            val index = wishList.indexOf(wish)
            if (index == -1) {
                null
            } else {
                wishList.toMutableList().apply { removeAt(index) }.toList()
            }
        }
    }

    /**
     * Applies [change] (which returns `null` when the wish to change isn't in the list), saves the
     * result locally and uploads it to Drive. A failed upload keeps the local change and returns
     * the upload's [Status.Failure].
     */
    private suspend fun changeMyWishList(change: (List<Wish>) -> List<Wish>?): Status<Unit> =
        // Held from reading the list to the end of its upload: two changes can't then compute
        // from the same old list, and their uploads can't overlap or land on Drive out of order.
        myWishListMutex.withLock {
            val wishList = when (val status = getMyWishList()) {
                is Status.Success -> status.result
                is Status.Failure -> return@withLock Status.Failure(status.error)
            }
            val modifiedWishList = change(wishList)
                ?: return@withLock Status.Failure(IllegalStateException("element not found"))
            val saveStatus = localRepository.saveMyWishList(modifiedWishList)
            if (saveStatus is Status.Failure) {
                return@withLock Status.Failure(saveStatus.error)
            }
            // Always the full list, so a successful upload also carries earlier changes whose
            // own upload failed.
            when (val uploadStatus = remoteRepository.upload(modifiedWishList)) {
                is Status.Success -> Status.Success(Unit)
                is Status.Failure -> {
                    logger.debug(TAG, "upload failed, local change kept", uploadStatus.error)
                    Status.Failure(uploadStatus.error)
                }
            }
        }

    override suspend fun getMyFriendList(): Status<List<User>> {
        logger.debug(TAG, "getMyFriendList()")
        return when (val status = localRepository.getFriendList()) {
            is Status.Failure -> Status.Failure(status.error)
            is Status.Success -> Status.Success(status.result ?: emptyList())
        }
    }

    override suspend fun getWishList(user: User): Status<List<Wish>> {
        logger.debug(TAG, "getWishList(), user = $user")
        val localStatus = localRepository.getWishList(user)
        val localWishList = (localStatus as? Status.Success)?.result
        return if (localWishList != null) {
            Status.Success(localWishList)
        } else {
            remoteRepository.download(user).also { status ->
                if (status is Status.Success) {
                    localRepository.saveWishList(user, status.result)
                }
            }
        }
    }

    override suspend fun addFriend(user: User): Status<User> {
        logger.debug(TAG, "addFriend(), user = $user")
        return localRepository.addFriend(user)
    }

    companion object {
        private const val TAG = "InteractorDefault"
    }
}