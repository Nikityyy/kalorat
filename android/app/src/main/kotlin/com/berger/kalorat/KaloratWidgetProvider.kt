package com.berger.kalorat

import android.appwidget.AppWidgetManager
import android.content.Context
import android.content.SharedPreferences
import android.content.res.Configuration
import android.widget.RemoteViews
import es.antonborri.home_widget.HomeWidgetLaunchIntent
import es.antonborri.home_widget.HomeWidgetProvider
import java.time.LocalDate
import java.time.LocalDateTime
import java.util.Locale

/**
 * The streak as of now. The app saves how long it is and its last day
 * (see widget_service.dart); a day that passed without the app being opened
 * is noticed here.
 */
private class Streak(data: SharedPreferences) {
    val days: Int
    val loggedToday: Boolean

    init {
        val dayStart = data.getInt("day_start_hour", 0).toLong()
        val today = LocalDateTime.now().minusHours(dayStart).toLocalDate()
        val last = runCatching { LocalDate.parse(data.getString("last_day", null)) }.getOrNull()
        loggedToday = last == today
        days = if (loggedToday || last == today.minusDays(1)) data.getInt("streak_count", 0) else 0
    }

    val icon get() = if (loggedToday) R.drawable.ic_lucide_flame else R.drawable.ic_lucide_flame_off
    val title
        get() = when {
            loggedToday -> R.string.widget_safe_title
            days > 0 -> R.string.widget_risk_title
            else -> R.string.widget_none_title
        }
    val text
        get() = when {
            loggedToday -> R.string.widget_safe_text
            days > 0 -> R.string.widget_risk_text
            else -> R.string.widget_none_text
        }
}

/** A widget showing the streak; opens the app when tapped. */
abstract class StreakWidgetProvider(private val layout: Int) : HomeWidgetProvider() {
    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray,
        widgetData: SharedPreferences,
    ) {
        val streak = Streak(widgetData)
        val views = RemoteViews(context.packageName, layout)
        views.setOnClickPendingIntent(
            R.id.widget_container,
            HomeWidgetLaunchIntent.getActivity(context, MainActivity::class.java),
        )
        views.setImageViewResource(R.id.widget_icon, streak.icon)
        views.setTextViewText(R.id.widget_streak, streak.days.toString())
        // The app's language, which may differ from the phone's.
        val words = widgetData.getString("language", null)?.let(context::inLanguage) ?: context
        views.setTextViewText(
            R.id.widget_streak_label,
            words.resources.getQuantityString(R.plurals.widget_day_streak, streak.days),
        )
        views.setTextViewText(R.id.widget_title, words.getString(streak.title))
        if (layout == R.layout.widget_medium) {
            views.setTextViewText(R.id.widget_text, words.getString(streak.text))
        }
        appWidgetIds.forEach { appWidgetManager.updateAppWidget(it, views) }
    }
}

private fun Context.inLanguage(language: String): Context =
    createConfigurationContext(
        Configuration(resources.configuration).apply { setLocale(Locale.forLanguageTag(language)) },
    )

class KaloratWidgetProvider : StreakWidgetProvider(R.layout.widget_small)

class KaloratWidgetMediumProvider : StreakWidgetProvider(R.layout.widget_medium)
