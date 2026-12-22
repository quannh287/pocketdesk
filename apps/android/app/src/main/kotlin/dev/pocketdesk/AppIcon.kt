package dev.pocketdesk

import android.content.ComponentName
import android.content.Context
import android.content.pm.PackageManager
import androidx.annotation.ColorRes
import androidx.annotation.DrawableRes
import androidx.annotation.StringRes

/** Each entry is the `.Icon<name>` activity-alias in the manifest; the enabled alias is the saved choice. */
enum class AppIcon(@StringRes val title: Int, @ColorRes val background: Int, @DrawableRes val foreground: Int) {
    Clay(R.string.icon_clay, R.color.ic_launcher_clay, R.mipmap.ic_launcher_clay_foreground),
    Flat(R.string.icon_flat, R.color.ic_launcher_flat, R.mipmap.ic_launcher_flat_foreground),
    Pocket(R.string.icon_pocket, R.color.ic_launcher_pocket, R.mipmap.ic_launcher_pocket_foreground),
    Dial(R.string.icon_dial, R.color.ic_launcher_dial, R.mipmap.ic_launcher_dial_foreground),
    Desk(R.string.icon_desk, R.color.ic_launcher_desk, R.mipmap.ic_launcher_desk_foreground),
    ;

    // The class sits in the namespace, not in the applicationId.
    private fun component(ctx: Context) = ComponentName(ctx.packageName, "dev.pocketdesk.Icon$name")

    fun apply(ctx: Context) {
        fun set(icon: AppIcon, state: Int) = ctx.packageManager.setComponentEnabledSetting(icon.component(ctx), state, PackageManager.DONT_KILL_APP)
        // Enable first: with no launcher entry, even briefly, the launcher drops the app from the home screen.
        set(this, PackageManager.COMPONENT_ENABLED_STATE_ENABLED)
        entries.filter { it != this }.forEach { set(it, PackageManager.COMPONENT_ENABLED_STATE_DISABLED) }
    }

    companion object {
        fun current(ctx: Context) = entries.find {
            ctx.packageManager.getComponentEnabledSetting(it.component(ctx)) == PackageManager.COMPONENT_ENABLED_STATE_ENABLED
        } ?: Clay
    }
}
