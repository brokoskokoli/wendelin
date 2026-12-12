package app.wendelin

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class LocationFixRaceTest {
    @Test
    fun networkFixArrivesWithoutWaitingForGps() {
        val started = mutableListOf<String>()
        val released = mutableListOf<String>()
        val fix = firstLocationFix<String>(listOf("gps", "network"), 0) { provider, complete ->
            started.add(provider)
            if (provider == "network") complete("coarse fix")
            val release: () -> Unit = { released.add(provider) }
            release
        }

        assertEquals("coarse fix", fix)
        assertEquals(listOf("gps", "network"), started)
        assertEquals(started, released)
    }

    @Test
    fun failedNetworkDoesNotDiscardGpsFix() {
        lateinit var gps: (String?) -> Unit
        val fix = firstLocationFix<String>(listOf("gps", "network"), 0) { provider, complete ->
            if (provider == "gps") {
                gps = complete
            } else {
                complete(null)
                gps("gps fix")
            }
            ({})
        }

        assertEquals("gps fix", fix)
    }

    @Test
    fun timeoutReleasesAllStartedProviders() {
        val released = mutableListOf<String>()
        val fix = firstLocationFix<String>(listOf("gps", "network"), 0) { provider, _ ->
            { released.add(provider) }
        }

        assertNull(fix)
        assertEquals(listOf("gps", "network"), released)
    }
}
