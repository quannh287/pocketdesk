package dev.pocketdesk

import android.app.AlarmManager
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent

/** The OS wakes the phone when a Pomodoro phase ends, so nothing in the app has to count down in the background. */
object TimerAlarm {
    private const val CHANNEL = "timer"
    private const val NOTIFICATION_ID = 2

    /** Arms one alarm at the phase end (`endsAt` in host time) or cancels it when nothing is running. */
    fun sync(ctx: Context, f: FocusState, hostNow: Long) {
        val am = ctx.getSystemService(AlarmManager::class.java)
        val pending = PendingIntent.getBroadcast(
            ctx, 0, Intent(ctx, Receiver::class.java).putExtra("phase", f.phase),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        val ends = f.endsAt
        // A phase already past has rung (or the app was closed through it); re-arming would ring twice.
        if (!f.isRunning || !f.isPomodoro || ends == null || ends <= hostNow) { am.cancel(pending); return }
        // The Mac's clock may differ from the phone's; shift into phone time.
        val at = System.currentTimeMillis() + (ends - hostNow)
        if (am.canScheduleExactAlarms()) am.setExactAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, at, pending)
        else am.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, at, pending)
    }

    class Receiver : BroadcastReceiver() {
        override fun onReceive(ctx: Context, intent: Intent) {
            val nm = ctx.getSystemService(NotificationManager::class.java)
            nm.createNotificationChannel(NotificationChannel(CHANNEL, ctx.getString(R.string.notif_timer_channel), NotificationManager.IMPORTANCE_HIGH))
            val focus = intent.getStringExtra("phase") == "focus"
            val overtime = intent.getBooleanExtra("overtime", false)
            val open = PendingIntent.getActivity(ctx, 0, Intent(ctx, MainActivity::class.java), PendingIntent.FLAG_IMMUTABLE)
            nm.notify(NOTIFICATION_ID, Notification.Builder(ctx, CHANNEL)
                .setSmallIcon(ctx.applicationInfo.icon)
                .setContentTitle(ctx.getString(if (overtime) R.string.notif_overtime_end_title else if (focus) R.string.notif_focus_end_title else R.string.notif_break_end_title))
                .setContentText(ctx.getString(if (overtime) R.string.notif_overtime_end_text else if (focus) R.string.notif_focus_end_text else R.string.notif_break_end_text))
                .setContentIntent(open)
                .setAutoCancel(true)
                .setCategory(Notification.CATEGORY_ALARM)
                .build())
        }
    }
}
