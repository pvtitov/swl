package com.github.pvtitov.simplewishlist.ui.composable.screen

import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.dimensionResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.tooling.preview.Preview
import com.github.pvtitov.simplewishlist.R

@Composable
fun NewFriendScreen(
    onTopBarTitle: (String) -> Unit,
    isSaveClicked: Boolean,
    onSaveClickHandled: (String?, String) -> Unit
) {
    val (name, setName) = rememberSaveable { mutableStateOf<String?>(null) }
    val (login, setLogin) = rememberSaveable { mutableStateOf<String?>(null) }
    val nameField = stringResource(R.string.friend_field_name)
    val loginField = stringResource(R.string.friend_field_login)
    val paddingM = dimensionResource(id = R.dimen.padding_m)

    val topBarTitle = stringResource(R.string.new_friend_title)
    onTopBarTitle(topBarTitle)

    if (isSaveClicked && !login.isNullOrBlank()) {
        onSaveClickHandled(name, login)
    }

    // The Box keeps the fields centred while they fit; once they don't (landscape with the
    // keyboard up) the Column is capped at the available height and scrolls.
    Box(
        modifier = Modifier
            .fillMaxSize()
            .imePadding(),
        contentAlignment = Alignment.Center
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .verticalScroll(rememberScrollState())
                .padding(paddingM)
        ) {
            val modifier = Modifier.fillMaxWidth()

            OutlinedTextField(
                value = name ?: "",
                onValueChange = {
                    setName(it)
                },
                modifier = modifier,
                label = {
                    Text(nameField)
                },
                singleLine = true,
                keyboardOptions = KeyboardOptions(imeAction = ImeAction.Next),
            )

            OutlinedTextField(
                value = login ?: "",
                onValueChange = {
                    setLogin(it)
                },
                modifier = modifier,
                label = {
                    Text(loginField)
                },
                singleLine = true,
                keyboardOptions = KeyboardOptions(imeAction = ImeAction.Done),
            )
        }
    }
}

@Preview
@Composable
fun NewFriendScreenPreview() {
    NewFriendScreen(
        {},
        false,
        { _, _ -> }
    )
}