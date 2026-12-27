package com.sw1m813.sonara

/** Standalone JVM regression checks. Compile with RemoteVolume.kt and run RemoteVolumeTestKt. */
fun main() {
    val route = RemoteVolume.fromSnapshot(null, "one", 100, 67, false)
    check(route.displayed == 67)
    check(route.changeMute(true) && route.displayed == 0)
    check(!route.changeMute(true))
    check(route.step(false) == null && route.muted)
    check(route.changeMute(false) && route.displayed == 67)

    val update = RemoteVolume.fromSnapshot(route, "one", 100, 90, true)
    check(update === route && route.displayed == 0)
    check(route.step(true) == 5 && route.displayed == 5 && !route.muted)
    repeat(19) { check(route.step(true) == 5) }
    check(route.displayed == 100 && route.step(true) == null)
    repeat(20) { check(route.step(false) == -5) }
    check(route.displayed == 0 && route.muted && route.step(false) == null)
    check(route.changeMute(false) && route.displayed == 10)
    check(!route.changeMute(false))

    route.update(98, false)
    check(route.step(true) == 5 && route.displayed == 100)
    route.update(2, false)
    check(route.step(false) == -5 && route.displayed == 0)
    route.update(-1, false)
    check(route.muted && route.displayed == 0)
    route.update(123, false)
    check(!route.muted && route.displayed == 100)

    val other = RemoteVolume.fromSnapshot(route, "two", 100, 20, false)
    check(other !== route && other.displayed == 20 && route.displayed == 100)
    check(RemoteVolume.fromSnapshot(other, "two", 50, 90, false) !== other)
    check(RemoteVolume.fromSnapshot(null, null, 0, 90, false).max == 100)
}
