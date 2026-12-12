package app.wendelin

import java.util.concurrent.CompletableFuture
import java.util.concurrent.TimeUnit
import java.util.concurrent.TimeoutException
import java.util.concurrent.atomic.AtomicInteger

/** Start every provider with one shared wait, then release all the requests. */
internal fun <T : Any> firstLocationFix(
    providers: List<String>,
    timeoutMs: Long,
    subscribe: (String, (T?) -> Unit) -> (() -> Unit)?,
): T? {
    if (providers.isEmpty()) return null
    val result = CompletableFuture<T?>()
    val remaining = AtomicInteger(providers.size)
    val releases = mutableListOf<() -> Unit>()
    try {
        for (provider in providers) {
            // Each one-shot subscription either reports once or fails to start.
            val complete: (T?) -> Unit = { fix ->
                if (fix != null || remaining.decrementAndGet() == 0) result.complete(fix)
            }
            val release = subscribe(provider, complete)
            if (release != null) releases.add(release) else complete(null)
        }
        return result.get(timeoutMs, TimeUnit.MILLISECONDS)
    } catch (_: TimeoutException) {
        return null
    } finally {
        releases.forEach { it() }
    }
}
