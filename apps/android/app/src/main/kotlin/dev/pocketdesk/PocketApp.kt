package dev.pocketdesk

import android.app.Application

class PocketApp : Application() {
    val core: PocketCore by lazy { PocketCore(this) }

    override fun onCreate() {
        super.onCreate()
        core
    }
}
