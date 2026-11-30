package com.github.pvtitov.simplewishlist.ui.activity

import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import com.github.pvtitov.simplewishlist.ui.composable.common.NavigationComposable
import com.github.pvtitov.simplewishlist.utils.DI

class MainActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        // Needs a Context, so not in init {}. First, so it precedes anything restored or
        // composed below that reaches DI.interactor.
        DI.init(applicationContext)
        super.onCreate(savedInstanceState)

        enableEdgeToEdge()

        setContent {
            NavigationComposable()
        }
    }
}