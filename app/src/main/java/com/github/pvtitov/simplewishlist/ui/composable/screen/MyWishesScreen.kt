package com.github.pvtitov.simplewishlist.ui.composable.screen

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.dimensionResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.tooling.preview.Preview
import androidx.lifecycle.viewmodel.compose.viewModel
import com.github.pvtitov.simplewishlist.R
import com.github.pvtitov.simplewishlist.ui.composable.item.MyWishItem
import com.github.pvtitov.simplewishlist.ui.model.Wish
import com.github.pvtitov.simplewishlist.ui.viewmodel.AwlViewModel

@Composable
fun MyWishesScreen(
    wishes: List<Wish>,
    onMyWishClicked: (Int) -> Unit,
    onTopBarTitle: (String) -> Unit,
    onDeleteWish: (Wish) -> Unit
) {
    val paddingM = dimensionResource(R.dimen.padding_m)
    val paddingXxl = dimensionResource(R.dimen.padding_xxl)

    val topBarTitle = stringResource(R.string.my_wishes_title)
    onTopBarTitle(topBarTitle)

    val viewModel = viewModel<AwlViewModel>(factory = AwlViewModel.Factory)
    LaunchedEffect(true) {
        viewModel.loadMyWishList()
    }

    LazyColumn(
        modifier = Modifier.fillMaxSize(),
        // Room below the last item to scroll it out from under the FAB.
        contentPadding = PaddingValues(
            start = paddingM,
            top = paddingM,
            end = paddingM,
            bottom = paddingXxl
        ),
        verticalArrangement = Arrangement.spacedBy(paddingM)
    ) {
        wishes.forEachIndexed { index, wish ->
            item {
                MyWishItem(
                    wish = wish,
                    onClick = { onMyWishClicked(index) },
                    onDeleteWish = { onDeleteWish(wish) }
                )
            }
        }
    }
}

@Preview
@Composable
fun MyWishesScreenPreview() {
    MyWishesScreen(
        listOf(Wish("title", "description", null, null)),
        {},
        {},
        {}
    )
}