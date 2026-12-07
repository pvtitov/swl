package com.github.pvtitov.simplewishlist.ui.viewmodel

import androidx.lifecycle.ViewModel
import androidx.lifecycle.ViewModelProvider
import androidx.lifecycle.viewModelScope
import androidx.lifecycle.viewmodel.initializer
import androidx.lifecycle.viewmodel.viewModelFactory
import com.github.pvtitov.simplewishlist.domain.interactor.Interactor
import com.github.pvtitov.simplewishlist.domain.model.Status
import com.github.pvtitov.simplewishlist.domain.model.User
import com.github.pvtitov.simplewishlist.ui.model.Friend
import com.github.pvtitov.simplewishlist.ui.model.Profile
import com.github.pvtitov.simplewishlist.ui.model.Wish
import com.github.pvtitov.simplewishlist.utils.DI
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.CoroutineExceptionHandler
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.SharingStarted
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.filter
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.flow.stateIn
import kotlinx.coroutines.joinAll
import kotlinx.coroutines.launch

typealias DomainWish = com.github.pvtitov.simplewishlist.domain.model.Wish

class AwlViewModel(
    private val interactor: Interactor,
    dispatcherIo: CoroutineDispatcher = Dispatchers.IO
) : ViewModel() {

    private val logger = DI.logger

    private val defaultContext = dispatcherIo + CoroutineExceptionHandler { _, e ->
        logger.error(TAG, "error in coroutine: $e", e)
        _isLoadingFlow.value = false
    }
    private val _profileFlow = MutableStateFlow<Profile?>(null)

    val isAuthorizedFlow: StateFlow<Boolean> = _profileFlow
        .map { it != null }
        .stateIn(
            viewModelScope,
            SharingStarted.WhileSubscribed(5000L),
            _profileFlow.value != null
        )

    val avatarUrlFlow: StateFlow<String?> = _profileFlow
        .map { it?.avatarUrl }
        .stateIn(
            viewModelScope,
            SharingStarted.WhileSubscribed(5000L),
            _profileFlow.value?.avatarUrl
        )

    private val _isSessionRestoredFlow = MutableStateFlow(false)

    /**
     * Like [isAuthorizedFlow], but `null` until the session left by an earlier process has been
     * restored, so the UI can wait before redirecting a restored back stack to Login.
     */
    val authorizationStateFlow: StateFlow<Boolean?> = combine(
        _isSessionRestoredFlow,
        _profileFlow
    ) { isRestored, profile -> if (isRestored) profile != null else null }
        .stateIn(
            viewModelScope,
            SharingStarted.WhileSubscribed(5000L),
            null
        )

    private val _isLoadingFlow = MutableStateFlow(false)
    val isLoadingFlow = _isLoadingFlow.asStateFlow()

    private val _myWishListFlow = MutableStateFlow<List<Wish>>(emptyList())
    val myWishListFlow = _myWishListFlow.asStateFlow()

    private val _friendListFlow = MutableStateFlow<List<Friend>>(emptyList())
    val friendListFlow = _friendListFlow.asStateFlow()

    private val _wishListByFriendFlow = MutableStateFlow<List<List<Wish>>>(emptyList())
    val wishListByFriendFlow = _wishListByFriendFlow.asStateFlow()

    init {
        restoreSession()
    }

    /**
     * Signs the user in again from the local cache after process death, without Drive: the
     * lists come from the local cache too. The Drive client itself is re-created on demand by
     * the next Drive call.
     */
    private fun restoreSession() {
        viewModelScope.launch(defaultContext) {
            try {
                val user = (interactor.getCurrentUser() as? Status.Success)?.result ?: return@launch
                logger.debug(TAG, "restoring session")
                // Lists first: screens restored with indices into them need them once authorized.
                val myWishList = (interactor.getMyWishList() as? Status.Success)?.result
                _myWishListFlow.value = myWishList?.map { it.toUiWish() } ?: emptyList()
                (interactor.getMyFriendList() as? Status.Success)?.result?.let { showFriends(it) }
                _profileFlow.value = Profile(avatarUrl = null)
            } finally {
                _isSessionRestoredFlow.value = true
            }
        }
    }

    fun logout() {
        logger.debug(TAG, "logout()")
        _isLoadingFlow.value = true
        viewModelScope.launch(defaultContext) {
            // On failure the interactor keeps the persisted session, so staying signed in here
            // keeps the UI consistent with what the next process start will restore.
            val result = interactor.logout()
            if (result is Status.Success) {
                _profileFlow.value = null
            } else {
                logger.debug(TAG, "log out failed, result = $result")
            }
            _isLoadingFlow.value = false
        }
    }

    fun loginWithGoogle() {
        logger.debug(TAG, "loginWithGoogle()")
        _isLoadingFlow.value = true
        viewModelScope.launch(defaultContext) {
            val result = interactor.login()
            val user = (result as? Status.Success)?.result
            if (user != null) {
                logger.debug(TAG, "logged in successfully, user = $user")
                _profileFlow.value = Profile(
                    // TODO get user avator url
                    avatarUrl = null
                )
            } else {
                logger.debug(TAG, "log in failed, result = $result")
            }
            _isLoadingFlow.value = false
        }
    }

    fun loadMyWishList() {
        logger.debug(TAG, "loadMyWishList()")
        _isLoadingFlow.value = true
        viewModelScope.launch {
            isAuthorizedFlow
                .filter { isAuthorized -> isAuthorized }
                .collect {
                    val myWishList = (interactor.getMyWishList() as? Status.Success)?.result

                    val wishList = myWishList?.map { it.toUiWish() } ?: emptyList()
                    _myWishListFlow.value = wishList
                    _isLoadingFlow.value = false
                }

            delay(TIMEOUT)
            if (!isAuthorizedFlow.value) {
                joinAll()
            }
        }
    }

    fun addWish(wish: Wish) {
        logger.debug(TAG, "addWish(), wish = $wish")
        _isLoadingFlow.value = true
        viewModelScope.launch(defaultContext) {
            interactor.addWish(
                DomainWish(
                    title = wish.title ?: "",
                    description = wish.description,
                    imageUrl = wish.imageLink,
                    url = wish.link,
                )
            )
            _isLoadingFlow.value = false
        }
    }

    fun saveFriend(name: String?, login: String) {
        logger.debug(TAG, "saveFriend(), name = $name, login = $login")
        viewModelScope.launch(defaultContext) {
            // A friend's identity is their share token: User.id maps to UserDto.shareToken.
            interactor.addFriend(User(id = login, name = name ?: login))
            val friends = (interactor.getMyFriendList() as? Status.Success)?.result ?: return@launch
            showFriends(friends)
        }
    }

    private fun showFriends(friends: List<User>) {
        _friendListFlow.value = friends.map { user ->
            Friend(name = user.name ?: user.id, login = user.id, wishesCount = 0, imageLink = null)
        }
        // Screen.Wishes(i) reads wishListByFriend[i]; keep it index-aligned until friends'
        // wish lists are actually loaded (AWL-23).
        _wishListByFriendFlow.value = friends.map { emptyList() }
    }

    private fun DomainWish.toUiWish() = Wish(
        title = title,
        description = description,
        link = url,
        imageLink = imageUrl
    )

    fun editWish(original: Wish, modified: Wish) {
        logger.debug(TAG, "editWish(), original wish = $original, modified wish = $modified")
        viewModelScope.launch(defaultContext) {
            interactor.editWish(
                originalWish = with(original) {
                    DomainWish(
                        title = title ?: "",
                        description = description,
                        imageUrl = imageLink,
                        url = link,
                    )
                },
                modifiedWish = with(modified) {
                    DomainWish(
                        title = title ?: "",
                        description = description,
                        imageUrl = imageLink,
                        url = link,
                    )
                }
            )
        }
    }

    fun deleteWish(wish: Wish) {
        logger.debug(TAG, "deleteWish(), wish = $wish")
        viewModelScope.launch(defaultContext) {
            interactor.deleteWish(
                wish = with(wish) {
                    DomainWish(
                        title = title ?: "",
                        description = description,
                        imageUrl = imageLink,
                        url = link,
                    )
                }
            )
        }
    }

    companion object {
        val Factory: ViewModelProvider.Factory = viewModelFactory {
            initializer {
                AwlViewModel(
                    interactor = DI.interactor
                )
            }
        }

        private const val TAG = "AwlViewModel"
        private const val TIMEOUT = 3000L
    }
}