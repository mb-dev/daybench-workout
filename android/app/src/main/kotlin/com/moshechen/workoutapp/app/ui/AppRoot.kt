package com.moshechen.workoutapp.app.ui

import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.Composable
import com.moshechen.workoutapp.app.ui.home.HomePage

@Composable
fun AppRoot() {
    MaterialTheme {
        HomePage()
    }
}
