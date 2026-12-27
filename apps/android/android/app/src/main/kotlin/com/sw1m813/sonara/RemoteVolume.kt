package com.sw1m813.sonara

/** One Connect output. Keep the pre-mute level separate from Android's displayed level. */
internal class RemoteVolume private constructor(val peerId: String?, val max: Int) {
    companion object {
        /** A different route needs a new provider. A volume update only changes its display. */
        fun fromSnapshot(
            previous: RemoteVolume?,
            peerId: String?,
            max: Int,
            volume: Int,
            muted: Boolean,
        ): RemoteVolume {
            val limit = if (max > 0) max else 100
            val route = previous?.takeIf { it.peerId == peerId && it.max == limit }
                ?: RemoteVolume(peerId, limit)
            route.update(volume, muted)
            return route
        }
    }

    private var level = 0
    var muted = true
        private set
    val displayed: Int get() = if (muted) 0 else level

    fun update(volume: Int, muted: Boolean) {
        level = volume.coerceIn(0, max)
        this.muted = muted || level == 0
    }

    /** Return a relative step so rapid presses need not wait for a peer snapshot. */
    fun step(raise: Boolean): Int? {
        val amount = (max / 20).coerceAtLeast(1)
        val delta = if (raise) amount else -amount
        if ((raise && displayed == max) || (!raise && displayed == 0)) return null
        update(if (raise && max - displayed < amount) max else displayed + delta, false)
        return delta
    }

    fun changeMute(value: Boolean): Boolean {
        if (value == muted) return false
        if (!value && level == 0) level = (max / 10).coerceAtLeast(1)
        muted = value
        return true
    }
}
