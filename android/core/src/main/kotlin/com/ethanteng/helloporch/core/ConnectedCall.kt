package com.ethanteng.helloporch.core

import java.util.Locale

/** What a call screen says once its call is connected, with how long it has been on: "Video call · 4:12". */
enum class ConnectedCall(private val words: String) {
    VIDEO("Video call"), VOICE("Voice call"), PHONE("Phone call");

    /** "Video call · 4:12" in [language], or "Video call connected" until Porch knows when the call was answered. */
    fun status(seconds: Long?, language: BedsideLanguage): String =
        if (seconds == null) language.text("$words connected") else language.format("$words · %@", duration(seconds))

    companion object {
        /** 0:07, 2:14, 1:02:03. A clock a little behind never counts backwards. */
        fun duration(seconds: Long): String {
            val total = seconds.coerceAtLeast(0)
            return if (total >= 3600) String.format(Locale.ROOT, "%d:%02d:%02d", total / 3600, total / 60 % 60, total % 60)
                else String.format(Locale.ROOT, "%d:%02d", total / 60, total % 60)
        }
    }
}
